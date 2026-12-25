#import "backup.h"

#import <BackgroundTasks/BackgroundTasks.h>
#import <Network/Network.h>

#include <algorithm>
#include <atomic>
#include <format>
#include <set>

#import "dialogs.h"
#import "downloads.h"
#import "emulators.h"
#import "game_facts.h"
#import "host.h"
#import "room.h"
#import "save_backup.h"
#import "save_history.h"
#import "sent_marks.h"
#import "switch_games.h"

namespace fs = std::filesystem;

namespace xenith {

NSNotificationName const BackupsChanged = @"XenithBackupsChanged";

namespace {

NSString* const kSettings = @"AutomaticBackup", * const kLast = @"BackupLastRun", * const kStoppedGames = @"BackupStoppedGames";

std::string Text(id value) { return [value isKindOfClass:NSString.class] ? [value UTF8String] : ""; }
double Now() { return NSDate.date.timeIntervalSince1970; }
NSUserDefaults* Defaults() { return NSUserDefaults.standardUserDefaults; }
void Tell() { [NSNotificationCenter.defaultCenter postNotificationName:BackupsChanged object:nil]; }
bool Playing() { return GameIsRunning() || EmulatedGameRunning(); }
NSString* Things(size_t count, NSString* one, NSString* many) { return [NSString stringWithFormat:@"%zu %@", count, count == 1 ? one : many]; }

SaveBook& Book() {
  static SaveBook book(BackupsFolder() / "saves.json");
  return book;
}
fs::path Staging() { return BackupsFolder() / "outgoing"; }

// Everything that waits for a drive, one piece at a time: a check never meets a backup that is just being changed.
dispatch_queue_t Worker() {
  static dispatch_queue_t queue = dispatch_queue_create("org.xenith.backup", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
  return queue;
}

// ---- When it may run. Main thread, but for the atomics ---

bool g_wifi = false;
std::atomic<bool> g_allowed{false};
BGTask* g_task;  // iOS gave some time in the background

// ---- What it is doing ---

bool g_started = false, g_open = false;  // the library has had time to find its games
bool g_now = false;                      // asked for by the player
bool g_working = false;                  // the worker has the saves
bool g_saves_due = true, g_list_due = false;
double g_saves_looked = 0, g_retry_at = 0;
DriveResult g_problem;   // of the drive as a whole
double g_away_since = 0;
size_t g_sent_games = 0, g_sent_saves = 0;  // in this run
NSString* g_doing;       // "Saves of Halo"
struct Failure {
  DriveResult result;
  double when;
};
std::map<std::string, Failure> g_failed;        // by game, tried again after an hour
std::map<std::string, std::string> g_save_failed;  // by title

void Advance();
void StepIn(double seconds) {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ Advance(); });
}

bool Charging() {
#if XENITH_PREVIEW
  if (id set = [Defaults() objectForKey:@"PreviewCharging"]) {
    return [set boolValue];
  }
#endif
  const UIDeviceBatteryState state = UIDevice.currentDevice.batteryState;
  return state == UIDeviceBatteryStateCharging || state == UIDeviceBatteryStateFull;
}
bool WiFi() {
#if XENITH_PREVIEW
  if (id set = [Defaults() objectForKey:@"PreviewWiFi"]) {
    return [set boolValue];
  }
#endif
  return g_wifi;
}

// What it waits for, or nothing.
NSString* WhyNot(const BackupSettings& settings) {
  return Playing() ? @"Goes on after your game."
       : settings.wifi && !WiFi() ? @"Goes on when this device is on Wi-Fi."
       : settings.charging && !g_now && !Charging() ? @"Goes on when this device is charging." : nil;
}

NSString* DriveName(const BackupPlace& place) {
  const Drive* drive = DriveNamed(place.drive);
  return drive ? Str(drive->name) : @"the drive";
}

bool IsOff(const BackupSettings& settings, const std::string& console) { return settings.off.contains(console); }

// The saves to look after. An emulator keeps those of all its games together.
std::vector<SaveSource> Sources(const BackupSettings& settings) {
  std::map<std::string, std::set<std::string>> consoles;  // of a unit
  std::map<std::string, std::string> console;
  for (const Game* game : LibraryGames()) {
    if (const auto unit = SaveUnitOf(*game)) {
      consoles[unit->id].insert(game->console);
      console[unit->id] = game->console;
    }
  }
  std::vector<SaveSource> all;
  for (const SaveUnit& unit : SaveUnits()) {
    const auto found = consoles.find(unit.id);
    if (found != consoles.end() && std::ranges::all_of(found->second, [&](const std::string& one) { return IsOff(settings, one); })) {
      continue;
    }
    std::string name = "Xbox 360";
    if (unit.set && unit.id.starts_with("emulator-")) {
      for (const Emulator& emulator : Emulators()) {
        name = "emulator-" + emulator.console == unit.id ? emulator.name.UTF8String : name;
      }
    } else if (console.contains(unit.id)) {
      name = ConsoleTitle(console[unit.id]).UTF8String;
    }
    const SaveUnit one = unit;
    all.push_back({unit.id, unit.title, name, [one] { return SavesPrint(one); }, [one](const fs::path& target) {
      int count = 0;
      return WriteBackup(target, {one}, false, count);
    }});
  }
  return all;
}

// What goes into the list on the drive.
NSArray* GamesAt(const BackupPlace& place) {
  NSMutableArray* all = [NSMutableArray array];
  for (const SentMark& mark : SentMarks()) {
    if (mark.drive == place.drive && mark.share == place.share && !mark.copied) {
      [all addObject:@{@"title" : Str(mark.title), @"folder" : Str(mark.to), @"when" : @(mark.when)}];
    }
  }
  return all;
}

bool AnythingAt(const BackupPlace& place) {
  return std::ranges::any_of(Book().All(), [&](const KeptSave& one) { return one.place == place && one.there; }) ||
         std::ranges::any_of(SentMarks(), [&](const SentMark& one) {
           return one.drive == place.drive && one.share == place.share && !one.copied && one.to.starts_with(place.Below("Games"));
         });
}

// The next game that is not on the drive, or null. `left` counts them all.
const Game* NextGame(const BackupSettings& settings, uint64_t& size, size_t& left) {
  left = 0;
  const Game* next = nullptr;
  if (!settings.games) {
    return nullptr;
  }
  std::set<std::string> there;
  for (const SentMark& mark : SentMarks()) {
    if (mark.drive == settings.place.drive && !mark.Lost()) {
      there.insert(mark.game);
    }
  }
  for (const Download& item : Downloads()) {
    if (item.up() && !item.by_itself && item.from.drive == settings.place.drive && item.state != DownloadState::Done) {
      there.insert(item.game);  // the player sends it
    }
  }
  NSArray* stopped = [Defaults() arrayForKey:kStoppedGames];
  for (const Facts& facts : LibraryFacts()) {
    const Game* game = facts.removable && facts.size > 0 ? LibraryGame(facts.id) : nullptr;
    if (!game || there.contains(facts.id) || IsOff(settings, game->console) || [stopped containsObject:Str(facts.id)]) {
      continue;
    }
    const auto failed = g_failed.find(facts.id);
    if (failed != g_failed.end() && Now() - failed->second.when < 3600) {
      continue;
    }
    ++left;
    if (!next) {
      next = game;
      size = facts.size;
    }
  }
  return next;
}

void EndTask(bool good) {
  if (BGTask* task = g_task) {
    g_task = nil;
    [task setTaskCompletedWithSuccess:good];
  }
}

// iOS decides whether and when; often at night, while the phone charges.
void AskForTime() {
  const BackupSettings settings = AutomaticBackup();
  NSString* identifier = [NSBundle.mainBundle.bundleIdentifier stringByAppendingString:@".backup"];
  if (!settings.on) {
    [BGTaskScheduler.sharedScheduler cancelTaskRequestWithIdentifier:identifier];
    return;
  }
  BGProcessingTaskRequest* request = [[BGProcessingTaskRequest alloc] initWithIdentifier:identifier];
  request.requiresNetworkConnectivity = YES;
  request.requiresExternalPower = settings.charging;
  NSError* error = nil;
  if (![BGTaskScheduler.sharedScheduler submitTaskRequest:request error:&error]) {
    Log(std::string("automatic backup: no time in the background: ") + (error.localizedDescription.UTF8String ?: ""));
  }
}

// iOS wants to know who takes it before the app has finished launching, so this runs with the program's start.
__attribute__((constructor)) void TakeTask() {
  @autoreleasepool {
    NSString* identifier = [NSBundle.mainBundle.bundleIdentifier stringByAppendingString:@".backup"];
    if (![[NSBundle.mainBundle objectForInfoDictionaryKey:@"BGTaskSchedulerPermittedIdentifiers"] containsObject:identifier]) {
      return;
    }
    [BGTaskScheduler.sharedScheduler registerForTaskWithIdentifier:identifier usingQueue:dispatch_get_main_queue() launchHandler:^(BGTask* task) {
      g_task = task;
      task.expirationHandler = ^{
        g_allowed = false;  // the worker lets go at once
        dispatch_async(dispatch_get_main_queue(), ^{
          AllowAutomaticUploads(false, "Goes on when Xenith is opened.");
          EndTask(false);
        });
      };
      Log("automatic backup: iOS gave time in the background");
      g_saves_due = true;
      Advance();
    }];
  }
}

// Nothing is left, or nothing can be done now.
void EndRun(bool complete) {
  if (complete) {
    NSDictionary* before = [Defaults() dictionaryForKey:kLast];
    const bool news = g_sent_games || g_sent_saves || !before;
    [Defaults() setObject:@{@"when" : @(Now()), @"games" : news ? @(g_sent_games) : before[@"games"], @"saves" : news ? @(g_sent_saves) : before[@"saves"],
                            @"sent" : news ? @(Now()) : before[@"sent"] ?: @0} forKey:kLast];
    g_sent_games = g_sent_saves = 0;
    g_now = false;
  }
  if (g_task) {
    AskForTime();
    EndTask(complete);
  }
  Tell();
}

struct Pass {
  DriveResult result;
  size_t sent = 0;
  bool again = false, listed = false;
  std::map<std::string, std::string> failed;
};

void RunPass(const BackupSettings settings, const Drive drive) {
  const std::vector<SaveSource> sources = settings.saves && g_saves_due ? Sources(settings) : std::vector<SaveSource>();
  NSArray* games = GamesAt(settings.place);
  const bool known = AnythingAt(settings.place) && !g_now, list = g_list_due || Book().ListsOf(settings.place).empty();
  const DriveLogin login = LoginFor(drive);
  g_saves_due = false;
  g_saves_looked = Now();
  g_working = true;
  g_problem = {};
  UIApplication* app = UIApplication.sharedApplication;
  __block UIBackgroundTaskIdentifier grace = [app beginBackgroundTaskWithName:@"Backup" expirationHandler:^{
    [app endBackgroundTask:grace];
    grace = UIBackgroundTaskInvalid;
  }];
  Tell();
  dispatch_async(Worker(), ^{
    Pass pass;
    const auto going = [] { return g_allowed && !Playing(); };
    DriveLine line(login, settings.place.share, going);
    // A folder that is gone with everything in it is no reason to send it all once more: perhaps it is another disk.
    if (!settings.place.folder.empty()) {
      RemoteFile there;
      pass.result = line.Run([&](NetDrive& net) { return net.Look(settings.place.folder, there); });
      if (pass.result.problem == DriveProblem::Missing) {
        pass.result = known ? DriveResult{DriveProblem::Missing, "The folder " + settings.place.folder + " is no longer on the drive. Back Up Now makes it again."} : DriveResult{};
      }
    } else {
      std::vector<RemoteFile> files;
      pass.result = line.Run([&](NetDrive& net) { return net.List("", files); });
    }
    for (const SaveSource& source : sources) {
      if (!pass.result) {
        break;
      }
      if (!going()) {
        pass.result = {DriveProblem::Stopped, ""};
        break;
      }
      const std::string print = source.print();
      if (!SaveIsDue(Book(), settings.place, source, print, size_t(settings.keep))) {
        continue;
      }
      NSString* title = Str(source.title);
      dispatch_async(dispatch_get_main_queue(), ^{
        g_doing = [@"Saves of " stringByAppendingString:title];
        Tell();
      });
      const SaveOutcome out = SendSaves(Book(), line, settings.place, source, size_t(settings.keep), Staging(), Now());
      pass.sent += out.sent;
      pass.again = pass.again || out.changing;
      if (out.result.problem == DriveProblem::Local || out.result.problem == DriveProblem::Changed || out.result.problem == DriveProblem::Exists ||
          out.result.problem == DriveProblem::Other) {
        pass.failed[source.title] = out.result.text;  // this one only
      } else {
        pass.result = out.result;
      }
      Log(std::format("automatic backup, saves of {}: {}", source.unit, out.sent ? "sent" : out.changing ? "changing, later" : out.result ? "in order" : "problem " + std::to_string(int(out.result.problem)) + " " + out.result.text));
    }
    if (pass.result && (pass.sent || list) && going()) {
      pass.listed = bool(WriteList(Book(), line, settings.place, games, Staging()));
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (grace != UIBackgroundTaskInvalid) {
        [app endBackgroundTask:grace];
        grace = UIBackgroundTaskInvalid;
      }
      g_working = false;
      g_doing = nil;
      g_sent_saves += pass.sent;
      g_save_failed = pass.failed;
      g_list_due = g_list_due && !pass.listed;
      if (pass.again || !pass.result) {
        g_saves_due = true;
      }
      if (pass.result) {
        g_away_since = 0;
        g_retry_at = 0;
      } else if (pass.result.problem != DriveProblem::Stopped) {
        g_problem = pass.result;
        g_away_since = pass.result.problem == DriveProblem::Unreachable ? (g_away_since ? g_away_since : Now()) : 0;
        g_retry_at = Now() + (pass.result.problem == DriveProblem::Unreachable ? 60 : 900);
        g_now = false;
        EndRun(false);
        return;
      }
      if (pass.again) {
        StepIn(20);
      }
      Tell();
      Advance();
    });
  });
}

void Advance() {
  if (!g_open) {
    return;
  }
  const BackupSettings settings = AutomaticBackup();
  const Drive* drive = settings.on ? DriveNamed(settings.place.drive) : nullptr;
  if (!drive) {
    g_allowed = false;
    AllowAutomaticUploads(false, "");
    EndTask(true);
    return;
  }
  NSString* why = WhyNot(settings);
  g_allowed = !why;
  AllowAutomaticUploads(!why, why ? why.UTF8String : "");
  if (why) {
    if (!Playing()) {
      EndTask(false);
    }
    Tell();
    return;
  }
  if (g_working || Now() < g_retry_at) {
    return;
  }
  // The saves are looked at after a game, on opening Xenith, and now and then.
  if (settings.saves && Now() - g_saves_looked > 600) {
    g_saves_due = true;
  }
  if (std::ranges::any_of(Downloads(), &Download::by_itself)) {
    if (settings.saves && g_saves_due) {
      RunPass(settings, *drive);  // small, on a connection of its own
    }
    return;
  }
  uint64_t size = 0;
  size_t left = 0;
  const Game* game = NextGame(settings, size, left);
  // Before the first game of a run the folder is looked at, with the saves.
  static double looked = 0;
  if (g_saves_due || (game && Now() - looked > 120)) {
    looked = Now();
    RunPass(settings, *drive);
    return;
  }
  if (game) {
    looked = Now();
    Log("automatic backup: sends " + game->id);
    AddAutomaticUpload(*drive, settings.place.share, settings.place.Below("Games/" + FolderName(ConsoleTitle(game->console).UTF8String)), *game, size);
    Tell();
    return;
  }
  if (g_list_due) {
    RunPass(settings, *drive);
    return;
  }
  EndRun(true);
}

void GameEnded(const std::string& game, const DriveResult& result) {
  if (result) {
    ++g_sent_games;
    g_list_due = true;
    g_failed.erase(game);
  } else if (result.problem == DriveProblem::Stopped) {
    if (AutomaticBackup().on) {  // the player took it off the list: not again until they ask
      NSMutableArray* stopped = [[Defaults() arrayForKey:kStoppedGames] mutableCopy] ?: [NSMutableArray array];
      [stopped addObject:Str(game)];
      [Defaults() setObject:stopped forKey:kStoppedGames];
    }
  } else {
    g_failed[game] = {result, Now()};
  }
  Tell();
  dispatch_async(dispatch_get_main_queue(), ^{ Advance(); });
}

}  // namespace

BackupSettings AutomaticBackup() {
  NSDictionary* kept = [Defaults() dictionaryForKey:kSettings];
  const auto flag = [&](NSString* key, bool otherwise) { return kept[key] ? bool([kept[key] boolValue]) : otherwise; };
  BackupSettings settings;
  settings.on = flag(@"on", false);
  settings.games = flag(@"games", true);
  settings.saves = flag(@"saves", true);
  settings.charging = flag(@"charging", true);
  settings.wifi = flag(@"wifi", true);
  settings.keep = kept[@"keep"] ? std::max(1, [kept[@"keep"] intValue]) : 5;
  settings.place = {Text(kept[@"drive"]), Text(kept[@"share"]), Text(kept[@"folder"])};
  for (NSString* console in kept[@"off"]) {
    settings.off.insert(console.UTF8String);
  }
  return settings;
}

void SetAutomaticBackup(const BackupSettings& settings) {
  const BackupSettings before = AutomaticBackup();
  NSMutableArray* off = [NSMutableArray array];
  for (const std::string& console : settings.off) {
    [off addObject:Str(console)];
  }
  [Defaults() setObject:@{@"on" : @(settings.on), @"games" : @(settings.games), @"saves" : @(settings.saves), @"charging" : @(settings.charging), @"wifi" : @(settings.wifi),
                          @"keep" : @(settings.keep), @"drive" : Str(settings.place.drive), @"share" : Str(settings.place.share), @"folder" : Str(settings.place.folder), @"off" : off}
                 forKey:kSettings];
  UIDevice.currentDevice.batteryMonitoringEnabled = settings.on;
  if (before.on != settings.on || before.place != settings.place || before.games != settings.games || before.off != settings.off) {
    g_allowed = g_allowed && settings.on;
    g_failed.clear();
    g_problem = {};
    g_retry_at = g_away_since = 0;
    // What is under way was for the choice before. It is turned off first, so that this is not taken for the player's no.
    NSArray* stopped = [Defaults() arrayForKey:kStoppedGames];
    DropAutomaticUploads();
    [Defaults() setObject:stopped forKey:kStoppedGames];
    AskForTime();
  }
  g_saves_due = true;
  Tell();
  StepIn(0.5);
}

void StartAutomaticBackup() {
  if (g_started) {
    return;
  }
  g_started = true;
  SetAutomaticUploadEnded(^(const std::string& game, const DriveResult& result) { GameEnded(game, result); });
  UIDevice.currentDevice.batteryMonitoringEnabled = AutomaticBackup().on;
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center addObserverForName:UIDeviceBatteryStateDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification*) { Advance(); }];
  [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification*) {
    g_saves_due = true;
    g_retry_at = 0;
    StepIn(1);
  }];
  [center addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification*) {
    if (AutomaticBackup().on) {
      AskForTime();
    }
  }];
  nw_path_monitor_t monitor = nw_path_monitor_create();
  nw_path_monitor_set_queue(monitor, dispatch_get_main_queue());
  nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
    const bool before = g_wifi;
    g_wifi = nw_path_get_status(path) == nw_path_status_satisfied && (nw_path_uses_interface_type(path, nw_interface_type_wifi) || nw_path_uses_interface_type(path, nw_interface_type_wired));
    if (before != g_wifi) {
      g_retry_at = 0;
      Advance();
    }
  });
  nw_path_monitor_start(monitor);
  static nw_path_monitor_t kept = monitor;
  (void)kept;
  // The emulators are still looking for their games; and the sizes have to be known.
#if XENITH_PREVIEW
  const double first = 4;
#else
  const double first = 20;
#endif
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(first * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    if (AutomaticBackup().on) {
      MeasureLibrary(^{
        g_open = true;
        Advance();
      });
    } else {
      g_open = true;
    }
  });
  // New games, a charger the system said nothing about, a drive that is back.
  static NSTimer* timer = [NSTimer scheduledTimerWithTimeInterval:first == 4 ? 5 : 60 repeats:YES block:^(NSTimer*) {
    if (!g_open || !AutomaticBackup().on || Playing()) {
      Advance();
      return;
    }
    MeasureLibrary(^{ Advance(); });
  }];
  (void)timer;
}

void BackUpNow() {
  g_now = true;
  g_saves_due = true;
  g_retry_at = g_away_since = 0;
  g_problem = {};
  g_failed.clear();
  g_save_failed.clear();
  [Defaults() removeObjectForKey:kStoppedGames];
  Tell();
  MeasureLibrary(^{
    g_open = true;
    Advance();
  });
}

bool BackupWasAskedFor() { return g_now && AutomaticBackup().on; }

void SavesWereWritten() {
  g_saves_due = true;
  StepIn(8);  // after the history on this phone, which reads the same files
}

std::vector<std::pair<std::string, NSString*>> BackupConsoles() {
  std::vector<std::pair<std::string, NSString*>> all;
  for (const Game* game : LibraryGames()) {
    if (!std::ranges::any_of(all, [&](const auto& one) { return one.first == game->console; })) {
      all.push_back({game->console, ConsoleTitle(game->console)});
    }
  }
  return all;
}

BackupState StateOfBackup() {
  const BackupSettings settings = AutomaticBackup();
  BackupState state;
  NSMutableArray* left = [NSMutableArray array];
  bool full = false;
  for (const auto& [id, failure] : g_failed) {
    const Game* game = LibraryGame(id);
    full = full || failure.result.problem == DriveProblem::Full;
    [left addObject:[NSString stringWithFormat:@"%@: %@", game ? Str(game->title) : @"A game", Str(failure.result.text)]];
  }
  for (const auto& [title, text] : g_save_failed) {
    [left addObject:[NSString stringWithFormat:@"Saves of %@: %@", Str(title), Str(text)]];
  }
  state.left = left;
  if (NSDictionary* last = [Defaults() dictionaryForKey:kLast]) {
    const size_t games = [last[@"games"] unsignedLongValue], saves = [last[@"saves"] unsignedLongValue];
    NSString* sent = games && saves ? [NSString stringWithFormat:@"%@ and %@ sent", Things(games, @"game", @"games"), Things(saves, @"save backup", @"save backups")]
                   : games ? [Things(games, @"game", @"games") stringByAppendingString:@" sent"]
                   : saves ? [Things(saves, @"save backup", @"save backups") stringByAppendingString:@" sent"] : @"nothing new to send";
    const double when = [last[@"when"] doubleValue], at = [last[@"sent"] doubleValue];
    state.last = when - at < 60 ? [NSString stringWithFormat:@"%@, %@", room::Ago(when), sent]
                                : [NSString stringWithFormat:@"%@, nothing new. Before that: %@ %@.", room::Ago(when), sent, room::Ago(at)];
  }
  if (!settings.on) {
    state.title = @"Off";
    state.line = @"Turn it on and new games and changed saves go to your drive by themselves.";
    return state;
  }
  const Drive* drive = DriveNamed(settings.place.drive);
  if (!drive) {
    state.kind = BackupState::Problem;
    state.title = @"Its drive is no longer in Xenith";
    state.line = @"Choose where backups go.";
    return state;
  }
  if (NSString* why = WhyNot(settings)) {
    state.kind = BackupState::Waiting;
    state.title = @"Waiting";
    state.line = why;
    return state;
  }
  const auto automatic = std::ranges::find_if(Downloads(), &Download::by_itself);
  const double away = g_away_since ? g_away_since : AutomaticUploadAwaySince();
  if (away || g_problem.problem != DriveProblem::None) {
    state.kind = BackupState::Problem;
    state.title = away ? @"Drive not reachable" : g_problem.problem == DriveProblem::Full ? @"The drive is full" : @"The backup cannot go on";
    state.line = away ? [NSString stringWithFormat:@"%@ has not answered since %@. Xenith keeps trying.", DriveName(settings.place),
                             [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:away] dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle]]
               : g_problem.problem == DriveProblem::Full ? @"Make room on it. Xenith tries again later, or tap Back Up Now." : Str(g_problem.text);
    return state;
  }
  uint64_t size = 0;
  size_t games = 0;
  NextGame(settings, size, games);
  if (automatic != Downloads().end() && automatic->state == DownloadState::Paused) {
    state.kind = BackupState::Waiting;
    state.title = @"Paused";
    state.line = [NSString stringWithFormat:@"%@ is paused in Downloads.", Str(automatic->name)];
    return state;
  }
  if (automatic != Downloads().end()) {
    state.kind = BackupState::Working;
    state.title = [@"Sending " stringByAppendingString:Str(automatic->name)];
    NSString* more = games > 1 ? [NSString stringWithFormat:@"  ·  %zu more", games - 1] : @"";
    state.line = automatic->size && automatic->here ? [NSString stringWithFormat:@"%@ of %@%@", ByteText(automatic->here), ByteText(automatic->size), more]
                                                    : [@"To " stringByAppendingString:[DriveName(settings.place) stringByAppendingString:more]];
    return state;
  }
  if (g_working || g_now) {
    state.kind = BackupState::Working;
    state.title = g_doing ?: @"Looking for changes";
    state.line = [@"To " stringByAppendingString:DriveName(settings.place)];
    return state;
  }
  if (full) {
    state.kind = BackupState::Problem;
    state.title = @"The drive is full";
    state.line = @"Make room on it. Xenith tries again later, or tap Back Up Now.";
  } else if (left.count) {
    state.kind = BackupState::Problem;
    state.title = @"Not everything could be sent";
    state.line = @"See below. The rest is on your drive.";
  } else if (games || !state.last) {
    state.kind = BackupState::Working;
    state.title = @"Starts in a moment";
    state.line = games ? [Things(games, @"game", @"games") stringByAppendingString:@" to send"] : @"";
  } else {
    state.kind = BackupState::Done;
    NSUInteger stopped = [Defaults() arrayForKey:kStoppedGames].count;
    state.title = stopped ? @"Up to date, but for what you stopped" : @"Everything is backed up";
    state.line = stopped ? @"Back Up Now sends that too." : [@"On " stringByAppendingString:DriveName(settings.place)];
  }
  return state;
}

#pragma mark - Check My Backups

namespace {

CheckProgress g_check;
std::atomic<int> g_check_stop{0};
std::map<std::string, std::string> g_away;  // by id: drives that did not answer in the last check, and why

std::string IdOf(const SentMark& mark) { return "game\n" + mark.Key(); }
std::string IdOf(const KeptSave& save) { return "save\n" + save.place.drive + "\n" + save.place.share + "\n" + save.path; }

struct Job {
  std::string id;
  std::optional<SentMark> mark;
  std::optional<KeptSave> save;
  NSString* title;
  std::string drive, share;
  DriveLogin login;
  bool known = false;            // the drive is in Xenith
  std::vector<fs::path> files;   // on this phone
  std::string name;
};

// Main thread.
Job JobOf(const SentMark& mark) {
  Job job{.id = IdOf(mark), .mark = mark, .drive = mark.drive, .share = mark.share};
  const Game* game = LibraryGame(mark.game);
  job.title = game ? Str(game->title) : mark.title.empty() ? Str(mark.game) : Str(mark.title);
  if (game) {
    job.files = GameFiles(*game);
    job.name = NameOnDrive(*game);
  }
  if (const Drive* drive = DriveNamed(mark.drive)) {
    job.known = true;
    job.login = LoginFor(*drive);
  }
  return job;
}

// On a worker. What the mark stands for, with what can be told of the files for one that did not note them.
std::vector<KeptFile> FilesOf(const Job& job, NSArray* source) {
  std::vector<KeptFile> files = MarkFiles(*job.mark);
  if (files.empty() && job.mark->copied) {
    for (NSString* path in source) {
      files.push_back({Text(path)});
    }
  } else if (files.empty()) {
    for (const FileToSend& file : FilesToSend(job.files, job.mark->to, job.name)) {
      files.push_back({file.path, file.size});
    }
  }
  return files;
}

std::map<std::string, fs::path> Here(const Job& job) {
  std::map<std::string, fs::path> here;
  for (const FileToSend& file : FilesToSend(job.files, job.mark->to, job.name)) {
    here[file.path] = file.file;
    here.emplace(file.file.filename().string(), file.file);
  }
  return here;
}

Verdict Look(DriveLine& line, const Job& job, NSArray* source, bool thorough, const std::function<void(uint64_t)>& read) {
  std::vector<KeptFile> files = job.save ? std::vector<KeptFile>{{job.save->path, job.save->size, job.save->hash}} : FilesOf(job, source);
  const std::map<std::string, fs::path> here = job.mark ? Here(job) : std::map<std::string, fs::path>();
  const std::vector<KeptFile> before = files;
  const Verdict verdict = CheckFiles(line, files, thorough, [&](const KeptFile& file) {
    const auto at = here.find(file.path);
    const auto name = here.find(fs::path(file.path).filename().string());
    return at != here.end() ? at->second : name != here.end() ? name->second : fs::path();
  }, read);
  if (job.mark && verdict.found == Found::Fine) {
    KeepMarkFiles(*job.mark, files);
  }
  return verdict;
}

NSArray* SourcePaths(const std::string& game) {
  NSMutableArray* all = [NSMutableArray array];
  for (const std::string& path : SourceOf(game).paths) {
    [all addObject:Str(path)];
  }
  return all;
}

const SentMark* FindMark(const std::string& id) {
  static SentMark found;
  for (const SentMark& mark : SentMarks()) {
    if (IdOf(mark) == id) {
      found = mark;
      return &found;
    }
  }
  return nullptr;
}

NSString* PlaceText(const std::string& drive, const std::string& name, const std::string& share, const std::string& folder) {
  const Drive* one = DriveNamed(drive);
  return [NSString stringWithFormat:@"%@, %@", one ? Str(one->name) : name.empty() ? @"a drive" : Str(name), Str(folder.empty() ? share : folder)];
}

}  // namespace

std::vector<CheckedBackup> CheckedBackups() {
  std::vector<CheckedBackup> all;
  std::set<std::string> here;  // games with their files on this phone
  for (const Facts& facts : LibraryFacts()) {
    if (facts.removable && facts.size > 0) {
      here.insert(facts.id);
    }
  }
  const auto add = [&](CheckedBackup one) {
    if (const auto away = g_away.find(one.id); away != g_away.end()) {
      one.found = Found::Unreachable;
      one.detail = Str(away->second);
    }
    all.push_back(std::move(one));
  };
  for (const SentMark& mark : SentMarks()) {
    const Game* game = LibraryGame(mark.game);
    if (mark.copied && !DriveNamed(mark.drive)) {
      continue;
    }
    add({.id = IdOf(mark), .game = mark.game, .title = game ? Str(game->title) : mark.title.empty() ? Str(mark.game) : Str(mark.title),
         .place = PlaceText(mark.drive, mark.name, mark.share, mark.to), .found = mark.found, .detail = Str(mark.detail), .when = mark.when,
         .checked = mark.checked, .can_send = here.contains(mark.game) && DriveNamed(mark.drive)});
  }
  for (const KeptSave& save : Book().All()) {
    if (save.there) {
      add({.id = IdOf(save), .title = Str(save.title), .place = PlaceText(save.place.drive, "", save.place.share, fs::path(save.path).parent_path().string()),
           .found = save.found, .detail = @"", .when = save.when, .checked = save.checked, .saves = true, .can_send = AutomaticBackup().on && save.place == AutomaticBackup().place});
    }
  }
  std::ranges::stable_sort(all, [](const CheckedBackup& a, const CheckedBackup& b) {
    const NSComparisonResult order = [a.title localizedStandardCompare:b.title];
    return a.saves != b.saves ? !a.saves : order != NSOrderedSame ? order == NSOrderedAscending : a.when > b.when;
  });
  return all;
}

CheckProgress ProgressOfCheck() { return g_check; }

void StopCheck() {
  ++g_check_stop;
  g_check.note = @"Stopped. What was looked at so far is below.";
}

void CheckBackups(bool thorough) {
  if (g_check.running) {
    return;
  }
  auto jobs = std::make_shared<std::vector<Job>>();
  NSMutableDictionary<NSString*, NSArray*>* sources = [NSMutableDictionary dictionary];
  for (const SentMark& mark : SentMarks()) {
    if (mark.copied && !DriveNamed(mark.drive)) {
      continue;
    }
    jobs->push_back(JobOf(mark));
    sources[Str(mark.game)] = SourcePaths(mark.game);
  }
  for (const KeptSave& save : Book().All()) {
    if (save.there) {
      Job job{.id = IdOf(save), .save = save, .title = [@"Saves of " stringByAppendingString:Str(save.title)], .drive = save.place.drive, .share = save.place.share};
      if (const Drive* drive = DriveNamed(save.place.drive)) {
        job.known = true;
        job.login = LoginFor(*drive);
      }
      jobs->push_back(std::move(job));
    }
  }
  std::ranges::stable_sort(*jobs, {}, [](const Job& job) { return job.drive + "\n" + job.share; });  // one connection after the other
  g_check = {.running = true, .thorough = thorough, .all = jobs->size()};
  g_away.clear();
  const int stop = g_check_stop.load();
  UIApplication.sharedApplication.idleTimerDisabled = thorough;
  Tell();
  dispatch_async(Worker(), ^{
    const auto going = [stop] { return g_check_stop == stop && !Playing(); };
    std::unique_ptr<DriveLine> line;
    std::string open, away;
    uint64_t read = 0, told = 0;
    size_t looked = 0;
    for (const Job& job : *jobs) {
      if (!going()) {
        break;
      }
      const std::string where = job.drive + "\n" + job.share;
      if (!line || open != where) {
        line = std::make_unique<DriveLine>(job.login, job.share, going);
        open = where;
        away = job.known ? "" : "Its drive is no longer in Xenith.";
      }
      NSString* title = job.title;
      dispatch_async(dispatch_get_main_queue(), ^{
        g_check.now = title;
        Tell();
      });
      Verdict verdict{Found::Unreachable, away};
      if (away.empty()) {
        verdict = Look(*line, job, job.mark ? sources[Str(job.mark->game)] : nil, thorough, [&](uint64_t more) {
          read += more;
          if (read - told > 20'000'000) {
            told = read;
            const uint64_t now = read;
            dispatch_async(dispatch_get_main_queue(), ^{
              g_check.read = now;
              Tell();
            });
          }
        });
        if (verdict.found == Found::Unreachable) {
          away = verdict.detail.empty() ? "The drive does not answer." : verdict.detail;
          verdict.detail = away;
        }
      }
      ++looked;
      const Job one = job;
      const bool whole = going() || verdict.found == Found::Fine;
      dispatch_async(dispatch_get_main_queue(), ^{
        g_check.done = looked;
        if (verdict.found == Found::Unreachable) {
          g_away[one.id] = verdict.detail;
        } else if (whole) {
          if (one.mark) {
            const SentMark* now = FindMark(one.id);
            if (now && now->when == one.mark->when) {  // not sent again meanwhile
              SentMark mark = *now;
              mark.found = verdict.found;
              mark.detail = verdict.detail;
              mark.checked = Now();
              UpdateMark(mark);
            }
          } else {
            Book().Found(*one.save, verdict.found, Now());
          }
        }
        Tell();
      });
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      NSString* note = g_check.note ?: g_check.done < g_check.all && Playing() ? @"Stopped for your game." : nil;
      g_check = {.running = false, .thorough = thorough, .done = g_check.done, .all = g_check.all, .read = read, .note = note};
      UIApplication.sharedApplication.idleTimerDisabled = NO;
      Log(std::format("check of backups ({}): {} of {} looked at, {} bytes read", thorough ? "thorough" : "fast", g_check.done, g_check.all, read));
      Tell();
    });
  });
}

NSString* SendBackupAgain(const std::string& id) {
  if (id.starts_with("save\n")) {
    if (!AutomaticBackup().on) {
      return @"Turn on Automatic Backup to send saves again.";
    }
    BackUpNow();
    return nil;
  }
  const SentMark* mark = FindMark(id);
  const Game* game = mark ? LibraryGame(mark->game) : nullptr;
  const Drive* drive = mark ? DriveNamed(mark->drive) : nullptr;
  if (!game || GameFiles(*game).empty()) {
    return @"The game is not on this phone any more.";
  }
  if (!drive) {
    return @"Its drive is no longer in Xenith. Add the drive again.";
  }
  uint64_t size = 0;
  for (const Facts& facts : LibraryFacts()) {
    size = facts.id == game->id ? facts.size : size;
  }
  // Nothing there is written over: where the files are different, the game goes into a folder of its own.
  std::string to = mark->to;
  if (mark->found == Found::Different) {
    to += (to.empty() ? "" : "/") + FolderName(game->title) + " " + DateName(Now());
  }
  AddUpload(*drive, mark->share, to, *game, size);
  return nil;
}

void ForgetBackup(const std::string& id) {
  g_away.erase(id);
  if (const SentMark* mark = FindMark(id)) {
    ForgetMark(SentMark(*mark));
  } else {
    for (const KeptSave& save : Book().All()) {
      if (IdOf(save) == id) {
        Book().Drop(save);
      }
    }
  }
  Tell();
}

void ConfirmBackups(const std::vector<std::string>& games, void (^done)(std::map<std::string, Confirmed>)) {
  auto jobs = std::make_shared<std::vector<Job>>();
  NSMutableDictionary<NSString*, NSArray*>* sources = [NSMutableDictionary dictionary];
  auto all = std::make_shared<std::map<std::string, Confirmed>>();
  for (const std::string& game : games) {
    (*all)[game] = {false, @"It is not on a drive."};
    for (const SentMark& mark : SentMarksOf(game)) {
      jobs->push_back(JobOf(mark));
    }
    sources[Str(game)] = SourcePaths(game);
  }
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    std::map<std::string, std::unique_ptr<DriveLine>> lines;
    std::map<std::string, std::string> away;
    std::map<std::string, Verdict> verdicts;
    for (const Job& job : *jobs) {
      Confirmed& one = (*all)[job.mark->game];
      if (one.there) {
        continue;
      }
      const std::string where = job.drive + "\n" + job.share;
      if (!job.known) {
        one.why = @"Its drive is no longer in Xenith.";
        continue;
      }
      if (away.contains(where)) {
        one.why = @"The drive is not reachable now.";
        continue;
      }
      auto& line = lines[where];
      if (!line) {
        line = std::make_unique<DriveLine>(job.login, job.share, [] { return !Playing(); });
      }
      const Verdict verdict = Look(*line, job, sources[Str(job.mark->game)], false, nullptr);
      // What is there has to be what is here, and not what the game was before it was replaced.
      bool same = true;
      if (!job.mark->copied) {
        std::vector<uint64_t> here, there;
        for (const FileToSend& file : FilesToSend(job.files, "", "")) {
          here.push_back(file.size);
        }
        for (const KeptFile& file : MarkFiles(*job.mark)) {
          there.push_back(file.size);
        }
        std::ranges::sort(here);
        std::ranges::sort(there);
        same = here == there;
      }
      one.there = verdict.found == Found::Fine && same;
      switch (verdict.found) {
        case Found::Fine: one.why = @"The drive has other files of it than this phone."; break;
        case Found::Missing: one.why = @"It is no longer on the drive."; break;
        case Found::Different: one.why = @"The file on the drive is a different one."; break;
        case Found::Unreachable: one.why = @"The drive is not reachable now."; away[where] = ""; break;
        case Found::Unknown: one.why = @"It could not be checked."; break;
      }
      verdicts[job.id] = verdict;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      for (const auto& [id, verdict] : verdicts) {
        if (const SentMark* mark = FindMark(id); mark && (verdict.found == Found::Fine || verdict.found == Found::Missing || verdict.found == Found::Different)) {
          SentMark now = *mark;
          now.found = verdict.found;
          now.detail = verdict.detail;
          now.checked = Now();
          UpdateMark(now);
        }
      }
      Tell();
      done(*all);
    });
  });
}

#pragma mark - Restore

namespace {
std::optional<SaveUnit> UnitFor(const SavedGame& game, const SavedVersion& version) {
  for (const SaveUnit& unit : SaveUnits()) {
    if (version.unit.empty() ? FolderName(unit.title) == game.title : unit.id == version.unit) {
      return unit;
    }
  }
  return std::nullopt;
}
}  // namespace

void ListBackups(const BackupPlace& place, void (^done)(std::vector<SavedGame>, NSString*)) {
  const Drive* drive = DriveNamed(place.drive);
  if (!drive) {
    done({}, @"Its drive is no longer in Xenith. Add the drive again.");
    return;
  }
  const DriveLogin login = LoginFor(*drive);
  const BackupPlace at = place;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    DriveLine line(login, at.share, [] { return true; });
    NSMutableArray* lists = [NSMutableArray array];
    std::vector<SavedGame> games;
    DriveResult result = ReadLists(line, at, BackupsFolder() / "reading", lists);
    if (result) {
      result = ListSaves(Book(), line, at, lists, games);
    }
    dispatch_async(dispatch_get_main_queue(), ^{ done(games, result ? nil : Str(result.text)); });
  });
}

bool CanRestore(const SavedGame& game, const SavedVersion& version) { return bool(UnitFor(game, version)); }

void RestoreBackup(const BackupPlace& place, const SavedGame& game, const SavedVersion& version, void (^done)(NSString*)) {
  const std::optional<SaveUnit> unit = UnitFor(game, version);
  const Drive* drive = DriveNamed(place.drive);
  if (!unit || !drive) {
    done(!unit ? @"This device does not have that game." : @"Its drive is no longer in Xenith. Add the drive again.");
    return;
  }
  const SaveUnit into = *unit;
  const DriveLogin login = LoginFor(*drive);
  const std::string share = place.share;
  const SavedVersion one = version;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    const fs::path file = fs::path(NSTemporaryDirectory().fileSystemRepresentation) / "restore-backup.zip";
    DriveLine line(login, share, [] { return true; });
    const DriveResult result = FetchSave(line, one, file);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!result) {
        done(Str(result.text));
        return;
      }
      RestoreKept(into, file, ^(NSString* problem) {
        std::error_code ec;
        fs::remove(file, ec);
        done(problem);
      });
    });
  });
}

}  // namespace xenith
