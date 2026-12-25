#import "save_history.h"

#include <map>
#include <sys/stat.h>

#include <algorithm>
#include <format>
#include <functional>
#include <system_error>

#import "backup.h"
#import "cloud_sync.h"
#import "dialogs.h"
#import "emulators.h"
#import "host.h"
#include "sync_rules.h"
#import "style.h"

namespace xenith {

namespace fs = std::filesystem;

NSNotificationName const SavesSynced = @"XenithSavesSynced";

namespace {

NSString* const kAutomatic = @"SaveHistoryOff";  // set when the player turned it off
constexpr size_t kKept = 5;
constexpr uint64_t kKeptBytes = 100u << 20;  // of one game; the newest always stays

struct Waiting {
  SaveUnit unit;
  NSString* from = nil;    // the other device's name
  NSString* device = nil;  // and its folder
  NSString* print = nil;
  std::optional<std::string> base;  // see OfferStep
};

// Who syncs, as last seen. Main thread.
struct Meeting {
  CloudKind kind = CloudKind::None;
  NSArray<NSDictionary*>* devices = @[];  // {id, name}
  NSString* main = @"";                   // id, empty when none was chosen
  NSString* main_name = @"";
};
Meeting g_meeting;

std::vector<Waiting> g_waiting;  // main thread

// What was chosen for one of them. It stays listed, in its place, with what became of it: a list that closes up puts the
// next game under the finger. Main thread.
struct Choice {
  bool take = false, working = true;
};
std::map<std::string, Choice> g_choices;
std::string ChoiceKey(const Waiting& one) { return one.unit.id + " " + one.device.UTF8String; }

// Those settled are no longer listed.
void ForgetSettled() {
  std::erase_if(g_waiting, [](const Waiting& one) {
    const auto found = g_choices.find(ChoiceKey(one));
    return found != g_choices.end() && !found->second.working;
  });
  std::erase_if(g_choices, [](const auto& choice) { return !choice.second.working; });
}
NSString* g_state = nil;         // main thread
bool g_syncing = false;          // main thread

NSUserDefaults* Defaults() { return NSUserDefaults.standardUserDefaults; }
NSString* Key(const char* what, const SaveUnit& unit) { return [NSString stringWithFormat:@"%s.%s", what, unit.id.c_str()]; }
std::string Text(id value) { return [value isKindOfClass:NSString.class] ? [value UTF8String] : ""; }

// All work with saves in order, one piece at a time.
dispatch_queue_t Queue() {
  static dispatch_queue_t queue = dispatch_queue_create("org.xenith.saves", dispatch_queue_attr_make_with_qos_class(
      DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
  return queue;
}

fs::path HistoryFolder(const SaveUnit& unit) {
  NSString* library = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject;
  return fs::path(library.fileSystemRepresentation) / "SaveHistory" / unit.id;
}

// Newest first.
std::vector<fs::path> History(const SaveUnit& unit) {
  std::vector<fs::path> files;
  std::error_code ec;
  for (const auto& entry : fs::directory_iterator(HistoryFolder(unit), ec)) {
    if (entry.path().extension() == ".zip") {
      files.push_back(entry.path());
    }
  }
  std::ranges::sort(files, std::greater{});
  return files;
}

// Reads the saves only when a file's size or date differs from the last time.
std::string Fingerprint(const SaveUnit& unit) {
  const auto entries = UnitEntries(unit, false);
  if (entries.empty()) {
    return {};
  }
  size_t seen = entries.size();
  const auto mix = [&](size_t value) { seen = seen * 1099511628211u + value; };
  for (const ArchiveEntry& entry : entries) {
    struct stat info {};
    stat(entry.file.c_str(), &info);
    mix(std::hash<std::string>()(entry.name));
    mix(size_t(info.st_size));
    mix(size_t(info.st_mtimespec.tv_sec));
    mix(size_t(info.st_mtimespec.tv_nsec));
  }
  NSString* state = [NSString stringWithFormat:@"%zx", seen];
  NSArray* before = [Defaults() arrayForKey:Key("SavesSeen", unit)];
  if (before.count == 2 && [before[0] isEqual:state]) {
    return Text(before[1]);
  }
  const std::string print = SavesFingerprint(entries);
  if (!print.empty()) {
    [Defaults() setObject:@[ state, Str(print) ] forKey:Key("SavesSeen", unit)];
  }
  return print;
}

// On the queue. Keeps what the unit has now, unless the history's newest already is that.
std::string Keep(const SaveUnit& unit) {
  const std::string print = Fingerprint(unit);
  if (print.empty() || (Text([Defaults() stringForKey:Key("SaveHistoryNewest", unit)]) == print && !History(unit).empty())) {
    return {};
  }
  std::error_code ec;
  const fs::path folder = HistoryFolder(unit);
  fs::create_directories(folder, ec);
  NSDateFormatter* format = [NSDateFormatter new];
  format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  format.dateFormat = @"yyyy-MM-dd HH.mm.ss";
  const std::string name = [format stringFromDate:NSDate.date].UTF8String;
  const fs::path making = folder / (name + ".part");
  int count = 0;
  std::string problem = WriteBackup(making, {unit}, false, count);
  if (problem.empty()) {
    fs::rename(making, folder / (name + ".zip"), ec);
    problem = ec ? ec.message() : "";
  }
  if (!problem.empty()) {
    fs::remove(making, ec);
    Log("save history " + unit.id + ": " + problem);
    return problem;
  }
  [Defaults() setObject:Str(print) forKey:Key("SaveHistoryNewest", unit)];
  uint64_t bytes = 0;
  size_t kept = 0;
  for (const fs::path& file : History(unit)) {
    bytes += fs::file_size(file, ec);
    if (kept > 0 && (kept >= kKept || bytes > kKeptBytes)) {
      fs::remove(file, ec);
    } else {
      ++kept;
    }
  }
  Log(std::format("save history {}: kept, {} in all", unit.id, kept));
  return {};
}

NSURL* FileOf(const Cloud& cloud, NSString* device, const SaveUnit& unit, NSString* ending) {
  return [[[cloud.root URLByAppendingPathComponent:device] URLByAppendingPathComponent:@"Saves"]
      URLByAppendingPathComponent:[Str(unit.id) stringByAppendingString:ending]];
}

NSDictionary* ReadJSON(NSURL* file, bool& unreadable) {
  NSData* data = ReadCoordinated(file, unreadable);
  NSDictionary* value = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  if (data && ![value isKindOfClass:NSDictionary.class]) {
    unreadable = true;
    return nil;
  }
  return value;
}

std::string WriteJSON(NSDictionary* value, NSURL* file) {
  return WriteCoordinated([NSJSONSerialization dataWithJSONObject:value options:0 error:nil], file);
}

bool IsClassic(const SaveUnit& unit) { return unit.set && !unit.set->game.empty(); }

// Of a classic game, its saves without where it was left; empty when it has only that.
std::string SavesAlone(const SaveUnit& unit) {
  auto entries = UnitEntries(unit, false);
  std::erase_if(entries, [](const ArchiveEntry& entry) { return entry.name.contains("/files/States/"); });
  return entries.empty() ? "" : SavesFingerprint(entries);
}

// Which classic games a device has saves of: {<unit id>: {game, title}}. The others cannot know of a game they lack.
NSURL* ListOf(const Cloud& cloud, NSString* device) {
  return [[[cloud.root URLByAppendingPathComponent:device] URLByAppendingPathComponent:@"Saves"] URLByAppendingPathComponent:@"classics.json"];
}

// Those of another device that are not in `units` yet. Its list is a file someone could have made.
void AddClassics(const Cloud& cloud, NSString* device, const SaveUnit& classics, std::vector<SaveUnit>& units) {
  bool unreadable = false;
  NSDictionary* list = ReadJSON(ListOf(cloud, device), unreadable);
  for (NSString* id in list) {
    NSDictionary* one = [list[id] isKindOfClass:NSDictionary.class] ? list[id] : nil;
    const std::string game = Text(one[@"game"]), title = Text(one[@"title"]);
    const size_t slash = game.find('/');
    if (slash == std::string::npos || slash == 0 || slash + 1 == game.size() || game.find('/', slash + 1) != std::string::npos ||
        game.front() == '.' || game[slash + 1] == '.' || game.size() > 300) {
      continue;
    }
    SaveUnit unit = ClassicUnit(classics, game, title.empty() ? game.substr(slash + 1) : title);
    if (unit.id == id.UTF8String && std::ranges::find(units, unit.id, &SaveUnit::id) == units.end()) {
      units.push_back(std::move(unit));
    }
  }
}

// Puts this device's saves into its own folder of the cloud.
std::string Publish(const Cloud& cloud, const SaveUnit& unit, const std::string& print) {
  const fs::path packed = fs::path(NSTemporaryDirectory().fileSystemRepresentation) / ("send-" + unit.id + ".zip");
  int count = 0;
  std::string problem = WriteBackup(packed, {unit}, false, count);
  if (problem.empty() && Fingerprint(unit) != print) {
    problem = "Its saves changed meanwhile.";
  }
  if (problem.empty() && count) {
    // The note last: it says that the file beside it is complete.
    problem = CopyCoordinated([NSURL fileURLWithPath:Str(packed.string())], FileOf(cloud, DeviceID(), unit, @".zip"));
    if (problem.empty()) {
      NSMutableDictionary* note = [@{@"print" : Str(print), @"title" : Str(unit.title), @"date" : @(NSDate.date.timeIntervalSince1970)} mutableCopy];
      note[@"base"] = [Defaults() stringForKey:Key("CloudBase", unit)];  // see OfferStep
      note[@"took"] = [Defaults() dictionaryForKey:Key("CloudTook", unit)];  // device: its saves that were taken here, see AgreedNow
      if (IsClassic(unit)) {
        note[@"saves"] = Str(SavesAlone(unit));
      }
      problem = WriteJSON(note, FileOf(cloud, DeviceID(), unit, @".json"));
    }
  }
  std::error_code ec;
  fs::remove(packed, ec);
  if (problem.empty()) {
    [Defaults() setObject:Str(print) forKey:Key("CloudSent", unit)];
  }
  return problem;
}

// The saves this device offered are no longer its own: it follows the main one again. The file stays.
std::string Withdraw(const Cloud& cloud, const SaveUnit& unit) {
  NSString* sent = [Defaults() stringForKey:Key("CloudSent", unit)];
  if (!sent) {
    return {};
  }
  const std::string problem = WriteJSON(@{@"print" : sent, @"title" : Str(unit.title), @"withdrawn" : @YES}, FileOf(cloud, DeviceID(), unit, @".json"));
  if (problem.empty()) {
    [Defaults() removeObjectForKey:Key("CloudSent", unit)];
  }
  return problem;
}

// Remembers what was taken from another device, for the note that goes with this one's saves.
void Took(NSString* device, const SaveUnit& unit, const std::string& print) {
  NSMutableDictionary* took = [[Defaults() dictionaryForKey:Key("CloudTook", unit)] mutableCopy] ?: [NSMutableDictionary dictionary];
  took[device] = Str(print);
  [Defaults() setObject:took forKey:Key("CloudTook", unit)];
  // Settled: not asked about again when more was saved here before the other device looked.
  [Defaults() setObject:Str(print) forKey:[NSString stringWithFormat:@"CloudDeclined.%@.%s", device, unit.id.c_str()]];
}

// The bases from which this device has taken or refused another one's saves.
NSString* UsedKey(NSString* device, const SaveUnit& unit) { return [NSString stringWithFormat:@"CloudUsed.%@.%s", device, unit.id.c_str()]; }

std::vector<std::string> UsedBases(NSString* device, const SaveUnit& unit) {
  std::vector<std::string> used;
  for (NSString* base in [Defaults() stringArrayForKey:UsedKey(device, unit)]) {
    used.push_back(base.UTF8String);
  }
  return used;
}

void UseBase(NSString* device, const SaveUnit& unit, const std::optional<std::string>& base) {
  if (!base) {
    return;
  }
  NSMutableArray* used = [[Defaults() stringArrayForKey:UsedKey(device, unit)] mutableCopy] ?: [NSMutableArray array];
  [used removeObject:Str(*base)];
  [used addObject:Str(*base)];
  if (used.count > 50) {
    [used removeObjectAtIndex:0];
  }
  [Defaults() setObject:used forKey:UsedKey(device, unit)];
}

std::optional<std::string> BaseOf(NSDictionary* note) {
  return [note[@"base"] isKindOfClass:NSString.class] ? std::optional(Text(note[@"base"])) : std::nullopt;
}

// Fetches another device's saves and checks that they are the ones `print` stands for. `copy` is the caller's to delete.
std::string Fetch(const Cloud& cloud, NSString* device, const SaveUnit& unit, fs::path& copy) {
  copy = fs::path(NSTemporaryDirectory().fileSystemRepresentation) / ("take-" + unit.id + ".zip");
  return CopyCoordinated(FileOf(cloud, device, unit, @".zip"), [NSURL fileURLWithPath:Str(copy.string())]);
}

void Tell() { [NSNotificationCenter.defaultCenter postNotificationName:SavesSynced object:nil]; }

bool Playing() { return EmulatedGameRunning() || GameIsRunning(); }

// Runs `act` on the main thread unless a game is running: none can start meanwhile.
bool WhileIdle(const std::function<void()>& act) {
  __block bool idle = false;
  const std::function<void()>* const run = &act;
  dispatch_sync(dispatch_get_main_queue(), ^{
    idle = !Playing();
    if (idle) {
      (*run)();
    }
  });
  return idle;
}

// The classic consoles' part offers it at the game's next start (XenithRetro.mm). The word "Device" keeps the note here.
void OfferToCarryOn(const SaveUnit& unit, NSString* name) {
  const bool left = std::ranges::any_of(UnitEntries(unit, false), [](const ArchiveEntry& entry) { return entry.name.ends_with(".last.state"); });
  NSUserDefaults* part = [[NSUserDefaults alloc] initWithSuiteName:@"org.xenith.emulator.retro"];
  NSMutableDictionary* offers = [[part dictionaryForKey:@"CarryOnFromDevice"] mutableCopy] ?: [NSMutableDictionary dictionary];
  offers[Str(unit.set->game)] = left ? (name.length ? name : @"your other device") : nil;
  [part setObject:offers forKey:@"CarryOnFromDevice"];
}

// On the queue. Puts another device's saves in place of the ones here, which `here` stands for and which go into the
// history first. Nothing happens when a game is running or was played meanwhile.
std::string Take(const Cloud& cloud, NSString* device, NSString* name, const SaveUnit& unit, const std::string& here, const std::string& print) {
  fs::path copy;
  std::string problem = Keep(unit);
  if (problem.empty()) {
    problem = Fetch(cloud, device, unit, copy);
  }
  if (problem.empty() && !WhileIdle([&] {
        if (Fingerprint(unit) != here) {
          problem = "Its saves changed meanwhile.";
          return;
        }
        problem = RestoreUnit(copy, unit);
        if (problem.empty() && IsClassic(unit)) {
          OfferToCarryOn(unit, name);
        }
        // The file and its note can be from two moments, with a cloud between them: only equal contents are settled.
        if (problem.empty() && Fingerprint(unit) == print) {
          [Defaults() setObject:Str(print) forKey:Key("CloudAgreed", unit)];
        }
      })) {
    problem = "A game is running.";
  }
  std::error_code ec;
  fs::remove(copy, ec);
  return problem;
}

// Takes the other device's saves, or keeps the ones here. Main thread.
void Decide(const Waiting& waiting, bool take, void (^done)(NSString* problem)) {
  const Waiting one = waiting;
  const std::string key = ChoiceKey(one);
  if (g_choices.contains(key)) {
    return;  // tapped again
  }
  g_choices[key] = {.take = take};
  if ([g_meeting.main isEqual:DeviceID()]) {
    UseBase(one.device, one.unit, one.base);
  }
  Tell();
  const bool main = [g_meeting.main isEqual:DeviceID()];
  dispatch_async(Queue(), ^{
    std::string problem;
    if (take) {
      const Cloud cloud = OpenCloud();
      problem = cloud.root ? Take(cloud, one.device, one.from, one.unit, Fingerprint(one.unit), Text(one.print)) : "The sync folder cannot be reached now.";
      if (main && problem.empty()) {
        Took(one.device, one.unit, Fingerprint(one.unit));
      }
      CloseCloud(cloud);
    } else {
      [Defaults() setObject:one.print forKey:main ? [NSString stringWithFormat:@"CloudDeclined.%@.%s", one.device, one.unit.id.c_str()]
                                                   : Key("CloudAgreed", one.unit)];
    }
    Log(std::format("save sync {}: {} {}", one.unit.id, take ? "take" : "keep", problem.empty() ? "done" : problem));
    dispatch_async(dispatch_get_main_queue(), ^{
      if (problem.empty()) {
        g_choices[key].working = false;
      } else {
        g_choices.erase(key);
      }
      Tell();
      done(problem.empty() ? nil : Str(problem));
    });
  });
}

// The devices in the cloud, this one among them.
NSArray<NSDictionary*>* DevicesIn(const Cloud& cloud, std::string& problem) {
  NSMutableArray<NSDictionary*>* devices = [NSMutableArray arrayWithObject:@{@"id" : DeviceID(), @"name" : DeviceName()}];
  for (NSURL* folder in [NSFileManager.defaultManager contentsOfDirectoryAtURL:cloud.root includingPropertiesForKeys:nil
                                                                       options:NSDirectoryEnumerationSkipsHiddenFiles error:nil]) {
    NSString* id = folder.lastPathComponent;
    if ([id isEqual:DeviceID()] || ![[NSUUID alloc] initWithUUIDString:id]) {
      continue;
    }
    bool unreadable = false;
    NSDictionary* device = ReadJSON([folder URLByAppendingPathComponent:@"device.json"], unreadable);
    if (unreadable) {
      problem = "A device's folder could not be read.";
    } else if (device) {
      [devices addObject:@{@"id" : id, @"name" : [device[@"name"] isKindOfClass:NSString.class] ? device[@"name"] : @"another device"}];
    }
  }
  return devices;
}

NSString* When(const fs::path& file) {
  NSDateFormatter* read = [NSDateFormatter new];
  read.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  read.dateFormat = @"yyyy-MM-dd HH.mm.ss";
  NSDate* date = [read dateFromString:Str(file.stem().string())];
  return date ? [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle]
              : Str(file.stem().string());
}

}  // namespace

std::string SavesPrint(const SaveUnit& unit) { return Fingerprint(unit); }

void RestoreKept(const SaveUnit& unit, const fs::path& archive, void (^done)(NSString*)) {
  const SaveUnit one = unit;
  const fs::path file = archive;
  dispatch_async(Queue(), ^{
    std::string problem = Keep(one);
    if (problem.empty() && !WhileIdle([&] { problem = RestoreUnit(file, one); })) {
      problem = "A game is running.";
    }
    Log("saves from the drive, " + one.id + ": " + (problem.empty() ? "restored" : problem));
    dispatch_async(dispatch_get_main_queue(), ^{ done(problem.empty() ? nil : Str(problem)); });
  });
}

void SavesMayHaveChanged(const Game& game) {
  const auto unit = SaveUnitOf(game);
  if (!unit) {
    return;
  }
  SavesWereWritten();
  const SaveUnit kept = *unit;
  UIApplication* app = UIApplication.sharedApplication;
  __block UIBackgroundTaskIdentifier task = UIBackgroundTaskInvalid;
  const auto end = ^{
    [app endBackgroundTask:task];
    task = UIBackgroundTaskInvalid;
  };
  task = [app beginBackgroundTaskWithName:@"Saves" expirationHandler:end];
  if (![Defaults() boolForKey:kAutomatic]) {
    dispatch_async(Queue(), ^{ Keep(kept); });
  }
  dispatch_async(Queue(), ^{ dispatch_async(dispatch_get_main_queue(), end); });
}

#if XENITH_PREVIEW
void SyncWithForTest(NSString* folder) { UseCloudFolder([NSURL fileURLWithPath:folder isDirectory:YES]); }
#endif

void SyncSaves(void (^found)(void)) {
  if (g_syncing || Playing()) {
    return;
  }
  g_syncing = true;
  g_state = @"Syncing";
  Tell();
  const std::vector<SaveUnit> known_units = SaveUnits();
  UIApplication* app = UIApplication.sharedApplication;
  __block UIBackgroundTaskIdentifier task = UIBackgroundTaskInvalid;
  const auto end = ^{
    [app endBackgroundTask:task];
    task = UIBackgroundTaskInvalid;
  };
  task = [app beginBackgroundTaskWithName:@"Sync" expirationHandler:end];
  dispatch_async(Queue(), ^{
    // The classic consoles sync game by game.
    std::vector<SaveUnit> units = known_units;
    std::optional<SaveUnit> classics;
    NSMutableDictionary* const list = [NSMutableDictionary dictionary];
    if (const auto all = std::ranges::find(units, kClassics, &SaveUnit::id); all != units.end()) {
      classics = *all;
      units.erase(all);
      for (SaveUnit& unit : ClassicUnits(*classics)) {
        list[Str(unit.id)] = @{@"game" : Str(unit.set->game), @"title" : Str(unit.title)};
        units.push_back(std::move(unit));
      }
    }
    std::vector<Waiting> waiting;
    int sent = 0, taken = 0;
    std::string problem;
    Meeting meeting;
    NSString* const me = DeviceID();
    const Cloud cloud = OpenCloud();
    meeting.kind = cloud.kind;
    if (cloud.kind != CloudKind::None && !cloud.root) {
      problem = "The folder cannot be reached now.";
    }
    if (!cloud.root) {  // said once per start: why nothing is synced
      static bool said = false;
      if (!std::exchange(said, true)) {
        Log(std::string("save sync: none, ") + (cloud.kind != CloudKind::None ? "the chosen folder cannot be reached"
            : ICloudIsOff() ? "switched off" : NSFileManager.defaultManager.ubiquityIdentityToken ? "iCloud Drive answers, but not for this app"
            : "no iCloud account with iCloud Drive for this app"));
      }
    }
    bool unreadable = false;
    if (cloud.root) {
      NSURL* const chosen = [cloud.root URLByAppendingPathComponent:@"main.json"];
      NSDictionary* main = ReadJSON(chosen, unreadable);
      if (unreadable) {
        problem = "The cloud could not be read now.";
      } else {
        if (!main && IsDuo() && cloud.kind == CloudKind::ICloud) {  // the owner's own two phones
          main = @{@"id" : me, @"name" : DeviceName()};
          problem = WriteJSON(main, chosen);
        }
        meeting.main = Str(Text(main[@"id"])) ?: @"";
        meeting.main_name = Str(Text(main[@"name"])) ?: @"";
        NSDictionary* own = @{@"name" : DeviceName()};
        NSURL* const card = [[cloud.root URLByAppendingPathComponent:me] URLByAppendingPathComponent:@"device.json"];
        bool closed = false;
        const bool known = ReadJSON(card, closed) != nil;
        if (!known && !closed) {  // another cloud, or one that was emptied: everything is sent again
          for (const SaveUnit& unit : units) {
            [Defaults() removeObjectForKey:Key("CloudSent", unit)];
          }
          [Defaults() removeObjectForKey:@"CloudClassics"];
          ForgetWhatWasSent();
        }
        if (!closed && (!known || ![[Defaults() dictionaryForKey:@"CloudDevice"] isEqual:own])) {
          if (const std::string failed = WriteJSON(own, card);
              failed.empty()) {
            [Defaults() setObject:own forKey:@"CloudDevice"];
          } else {
            problem = failed;
          }
        }
        meeting.devices = DevicesIn(cloud, problem);
      }
    }
    if (cloud.root && !unreadable && classics) {
      for (NSDictionary* device in meeting.devices) {
        if (![device[@"id"] isEqual:me]) {
          AddClassics(cloud, device[@"id"], *classics, units);
        }
      }
    }
    const bool is_main = [meeting.main isEqual:me], follows = meeting.main.length && !is_main;
    for (const SaveUnit& unit : cloud.root && !unreadable ? units : std::vector<SaveUnit>()) {
      std::string here = Fingerprint(unit);
      if (here.empty() && !UnitEntries(unit, false).empty()) {
        problem = unit.title + ": its saves could not be read.";  // never taken for "no saves"
        continue;
      }
      std::string there;
      if (follows) {
        bool closed = false;
        NSDictionary* note = ReadJSON(FileOf(cloud, meeting.main, unit, @".json"), closed);
        if (closed) {
          problem = unit.title + ": the main device's saves could not be read.";
          continue;
        }
        there = [note[@"withdrawn"] boolValue] ? "" : Text(note[@"print"]);
        const std::string before = Text([Defaults() stringForKey:Key("CloudAgreed", unit)]), sent_last = Text([Defaults() stringForKey:Key("CloudSent", unit)]);
        NSDictionary* took = [note[@"took"] isKindOfClass:NSDictionary.class] ? note[@"took"] : nil;
        if (SentWasTaken(here, there, before, sent_last)) {
          [Defaults() setObject:Str(there) forKey:Key("CloudBase", unit)];
        }
        if (const std::string agreed = AgreedNow(here, there, before, sent_last, Text(took[DeviceID()])); agreed != before) {
          [Defaults() setObject:Str(agreed) forKey:Key("CloudAgreed", unit)];
        }
        SyncStep step = FollowStep(here, there, Text([Defaults() stringForKey:Key("CloudAgreed", unit)]));
        // The first meeting over a classic game with the same saves: where it was left on the main device counts, and what
        // is here becomes its session before.
        if (step == SyncStep::Choose && IsClassic(unit) && before.empty() && sent_last.empty() && [note[@"saves"] isKindOfClass:NSString.class] &&
            Text(note[@"saves"]) == SavesAlone(unit)) {
          step = SyncStep::Take;
        }
        switch (step) {
          case SyncStep::Nothing:
            break;
          case SyncStep::Take:
            if (const std::string failed = Take(cloud, meeting.main, meeting.main_name, unit, here, there); failed.empty()) {
              ++taken;
              here = Fingerprint(unit);
            } else {
              problem = unit.title + ": " + failed;
              continue;
            }
            break;
          case SyncStep::Choose:
            waiting.push_back({unit, meeting.main_name, meeting.main, Str(there)});
            break;
        }
        if (there.empty() && ![Defaults() stringForKey:Key("CloudBase", unit)]) {
          [Defaults() setObject:@"" forKey:Key("CloudBase", unit)];  // the main device has none so far
        }
        if (!here.empty() && here == there) {
          [Defaults() setObject:Str(here) forKey:Key("CloudAgreed", unit)];
          [Defaults() setObject:Str(here) forKey:Key("CloudBase", unit)];
          if (const std::string failed = Withdraw(cloud, unit); !failed.empty()) {
            problem = failed;
          }
        }
      }
      // What was only taken from the main device is not offered back to it.
      const bool own = !here.empty() && here != there && (!follows || here != Text([Defaults() stringForKey:Key("CloudAgreed", unit)]));
      if (own && Text([Defaults() stringForKey:Key("CloudSent", unit)]) != here) {
        if (const std::string failed = Publish(cloud, unit, here); failed.empty()) {
          ++sent;
        } else {
          problem = unit.title + ": " + failed;
        }
      }
      for (NSDictionary* device in is_main ? meeting.devices : @[]) {
        NSString* const id = device[@"id"];
        if ([id isEqual:me]) {
          continue;
        }
        bool closed = false;
        NSDictionary* note = ReadJSON(FileOf(cloud, id, unit, @".json"), closed);
        NSString* declined = [Defaults() stringForKey:[NSString stringWithFormat:@"CloudDeclined.%@.%s", id, unit.id.c_str()]];
        if (closed) {
          continue;
        }
        const std::string offered = Text(note[@"print"]);
        const std::optional<std::string> base = BaseOf(note);
        switch (OfferStep(here, offered, Text(declined), [note[@"withdrawn"] boolValue], base, UsedBases(id, unit))) {
          case SyncStep::Nothing:
            break;
          case SyncStep::Take:
            if (const std::string failed = Take(cloud, id, device[@"name"], unit, here, offered); failed.empty()) {
              UseBase(id, unit, base);
              ++taken;
              here = Fingerprint(unit);
              Took(id, unit, here);
              Log("save sync " + unit.id + ": goes on from the other device's saves");
              // At once, or the other device would not know.
              if (const std::string unsent = here.empty() ? "" : Publish(cloud, unit, here); !unsent.empty()) {
                problem = unit.title + ": " + unsent;
              }
            } else {
              problem = unit.title + ": " + failed;
            }
            break;
          case SyncStep::Choose:
            waiting.push_back({unit, device[@"name"], id, note[@"print"], base});
            break;
        }
      }
    }
    if (cloud.root && !unreadable && classics) {
      for (const SaveUnit& unit : ClassicUnits(*classics)) {  // those taken now too
        if (!list[Str(unit.id)]) {
          list[Str(unit.id)] = @{@"game" : Str(unit.set->game), @"title" : Str(unit.title)};
        }
      }
      NSString* const where = cloud.root.path;  // another cloud gets it again
      if (![[Defaults() dictionaryForKey:@"CloudClassics"] isEqual:@{@"where" : where, @"list" : list}]) {
        if (const std::string failed = WriteJSON(list, ListOf(cloud, me)); failed.empty()) {
          [Defaults() setObject:@{@"where" : where, @"list" : list} forKey:@"CloudClassics"];
        } else {
          problem = failed;
        }
      }
    }
    if (cloud.root) {
      Log(std::format("save sync ({}, {}): {} sent, {} taken, {} waiting{}", cloud.kind == CloudKind::ICloud ? "iCloud" : "folder",
                      is_main ? "main" : follows ? "follows" : "no main device", sent, taken, waiting.size(), problem.empty() ? "" : ", " + problem));
      if (!unreadable) {
        if (const std::string failed = SyncState(cloud, meeting.devices, meeting.main, WhileIdle); !failed.empty()) {
          problem = failed;
        }
      }
    }
    CloseCloud(cloud);
    dispatch_async(dispatch_get_main_queue(), ^{
      g_syncing = false;
      g_meeting = meeting;
      end();
      if (!cloud.root && problem.empty()) {
        g_state = nil;
        g_waiting.clear();
        Tell();
        return;
      }
      // Asked once for each version: the page keeps listing what was left for later.
      NSArray<NSString*>* asked = [Defaults() stringArrayForKey:@"SaveSyncAsked"];
      NSMutableArray<NSString*>* now = [NSMutableArray array];
      bool fresh = false;
      for (const Waiting& one : waiting) {
        NSString* name = [NSString stringWithFormat:@"%s %@ %@", one.unit.id.c_str(), one.device, one.print];
        fresh |= ![asked containsObject:name];
        [now addObject:name];
      }
      [Defaults() setObject:now forKey:@"SaveSyncAsked"];
      ForgetSettled();
      g_waiting = waiting;
      g_state = !problem.empty() ? Str(problem)
          : [@"Last synced " stringByAppendingString:[NSDateFormatter localizedStringFromDate:NSDate.date dateStyle:NSDateFormatterNoStyle
                                                                                    timeStyle:NSDateFormatterShortStyle]];
      Tell();
      if (fresh && found) {
        found();
      }
    });
  });
}

// Makes this the device the others follow. Main thread.
static void BecomeMain(void (^done)(NSString* problem)) {
  dispatch_async(Queue(), ^{
    const Cloud cloud = OpenCloud();
    const std::string problem = cloud.root ? WriteJSON(@{@"id" : DeviceID(), @"name" : DeviceName()}, [cloud.root URLByAppendingPathComponent:@"main.json"])
                                           : "The cloud cannot be reached now.";
    CloseCloud(cloud);
    Log("sync: this is the main device" + (problem.empty() ? "" : ", not written: " + problem));
    dispatch_async(dispatch_get_main_queue(), ^{ done(problem.empty() ? nil : Str(problem)); });
  });
}

}  // namespace xenith

using namespace xenith;

// The kept versions of one game's saves.
@interface SaveHistoryPage : RowsPage
- (instancetype)initWithUnit:(const SaveUnit&)unit changed:(void (^)(void))changed;
@end

@implementation SaveHistoryPage {
  SaveUnit _unit;
  void (^_changed)(void);
}

- (instancetype)initWithUnit:(const SaveUnit&)unit changed:(void (^)(void))changed {
  self = [super initWithTitle:Str(unit.title)];
  _unit = unit;
  _changed = changed;
  return self;
}

- (void)build {
  __weak SaveHistoryPage* weakSelf = self;
  const SaveUnit unit = _unit;
  [self text:@"Tap a version to put it back. What the game has now is kept here first."];
  for (const std::filesystem::path& file : History(unit)) {
    std::error_code ec;
    [self item:When(file) line:nil value:ByteText(std::filesystem::file_size(file, ec)) image:nil action:^{
      Ask(weakSelf, @"Put these saves back?",
          WithControllerHint([NSString stringWithFormat:@"%@ goes back to its saves of %@.", Str(unit.title), When(file)], @"Restore", @"Cancel"),
          @"Restore", @"Cancel", true, ^{
            dispatch_async(Queue(), ^{
              // A copy: keeping what is there now may push the oldest version out.
              const std::filesystem::path copy = std::filesystem::path(NSTemporaryDirectory().fileSystemRepresentation) / "history.zip";
              std::error_code problem;
              std::filesystem::copy_file(file, copy, std::filesystem::copy_options::overwrite_existing, problem);
              std::string failed = problem ? problem.message() : Keep(unit);
              if (failed.empty()) {
                failed = RestoreUnit(copy, unit);
              }
              std::filesystem::remove(copy, problem);
              Log("restore " + unit.id + " from its history: " + (failed.empty() ? "done" : failed));
              dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf reload];
                if (SaveHistoryPage* page = weakSelf) {
                  page->_changed();
                }
                ShowText(weakSelf, failed.empty() ? @"Saves restored" : @"Nothing was restored",
                         !failed.empty() ? Str(failed)
                         : unit.id.starts_with("emulator-") && unit.id != kClassics
                             ? @"Close Xenith and open it again before you play, so that the emulator reads them."
                             : @"The game uses them from its next start.");
              });
            });
          });
    }];
  }
}
@end

@implementation SavesPage {
  void (^_changed)(void);
}

- (instancetype)initWithChanged:(void (^)(void))changed {
  self = [super initWithTitle:@"Saves"];
  _changed = changed;
  ForgetSettled();
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reload) name:SavesSynced object:nil];
  return self;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)decide:(const Waiting&)waiting take:(bool)take {
  __weak SavesPage* weakSelf = self;
  Decide(waiting, take, ^(NSString* problem) {
    if (SavesPage* page = weakSelf) {
      page->_changed();
      if (problem) {
        ShowText(page, @"The saves were not changed", problem);
      }
    }
  });
}

- (void)build {
  __weak SavesPage* weakSelf = self;
  void (^changed)(void) = _changed;
  [self section:@"All Games" note:@"One file with the saves of every Xbox 360, Switch and emulated game, and the Xbox 360 games' "
                                  @"settings. It holds no games, BIOS files or keys."];
  [self buttons:@[
    style::Button(@"Export All Saves", @"arrow.up.doc", true, ^{ BackUpAllSaves(weakSelf); }),
    style::Button(@"Restore Saves", @"arrow.down.doc", false, ^{ RestoreSaves(weakSelf, changed); }),
  ]];

  if (!g_waiting.empty()) {
    [self section:@"From Your Other Devices" note:@"What you replace stays in the backups below."];
    for (const Waiting& one : g_waiting) {
      const Waiting waiting = one;
      const auto chosen = g_choices.find(ChoiceKey(one));
      if (chosen != g_choices.end()) {
        const Choice choice = chosen->second;
        [self text:[NSString stringWithFormat:choice.working ? @"%@: one moment…"
                                              : choice.take  ? @"%@ now has the saves from %@."
                                                             : @"%@ keeps this phone’s saves.", Str(one.unit.title), one.from]];
        UIButton* const said = style::Button(choice.working ? (choice.take ? @"Replacing the Saves…" : @"Keeping…") : @"Done",
                                             choice.working ? @"hourglass" : @"checkmark", false, ^{});
        said.enabled = NO;
        [self buttons:@[ said ]];
        continue;
      }
      [self text:[NSString stringWithFormat:@"%@ has other saves from %@.", Str(one.unit.title), one.from]];
      [self buttons:@[
        style::Button([@"Use " stringByAppendingString:one.from], @"arrow.down", false, ^{ [weakSelf decide:waiting take:true]; }),
        style::Button(@"Keep This Phone’s", @"iphone", false, ^{ [weakSelf decide:waiting take:false]; }),
      ]];
    }
  }

  NSString* const name = CloudFolderName();
  const bool icloud = !name && ICloudIsThere(), on = name || (icloud && !ICloudIsOff());
  [self section:@"Sync" note:icloud
      ? @"Through your own iCloud, with your other devices: saves, achievements, play time, favorites, collections, skins, button places, "
        @"settings, covers and recorded shaders. Games are not sent."
      : @"Through a folder you choose, for example in iCloud Drive: saves, achievements, play time, favorites, collections, skins, button "
        @"places, settings, covers and recorded shaders. Games are not sent. Choose the same folder in Xenith on your other devices."];
  if (on) {
    [self text:[NSString stringWithFormat:@"%@. %@", name ? [@"Folder: " stringByAppendingString:name] : @"iCloud",
                                          g_state ? [g_state stringByAppendingString:@"."] : @""]];
    const bool main = [g_meeting.main isEqual:DeviceID()];
    if (g_meeting.kind != CloudKind::None) {
      [self text:main ? @"This is the main device. The others follow it. What you play on them comes here by itself when they had this device’s newest saves; otherwise you are asked here."
          : g_meeting.main.length ? [NSString stringWithFormat:@"This device follows %@. Saves made here go there by themselves if this one had its newest saves before you played; otherwise you are asked.", g_meeting.main_name]
                                  : @"Choose the main device: open this page on it and tap Make This the Main Device."];
    }
  }
  void (^choose)(void) = ^{
    PickFiles(weakSelf, @[ UTTypeFolder ], false, ^(NSArray<NSURL*>* urls) {
      if (NSString* problem = UseCloudFolder(urls.firstObject)) {
        ShowText(weakSelf, @"The folder cannot be used", problem);
        return;
      }
      SyncSaves(nil);
      [weakSelf reload];
    });
  };
  NSMutableArray* keys = [NSMutableArray array];
  if (on) {
    [keys addObject:style::Button(@"Sync Now", @"arrow.triangle.2.circlepath", false, ^{ SyncSaves(nil); })];
    if (g_meeting.kind != CloudKind::None && ![g_meeting.main isEqual:DeviceID()]) {
      [keys addObject:style::Button(@"Make This the Main Device", @"star", false, ^{
        Ask(weakSelf, @"Make this the main device?", WithControllerHint(@"Your other devices will follow its saves and settings from now on.",
                                                                       @"Make Main", @"Cancel"), @"Make Main", @"Cancel", false, ^{
          BecomeMain(^(NSString* problem) {
            problem ? ShowText(weakSelf, @"Not changed", problem) : SyncSaves(nil);
          });
        });
      })];
    }
    [keys addObject:style::Button(@"Stop Syncing", nil, false, ^{
      name ? ForgetCloudFolder() : SetICloudOff(true);
      g_waiting.clear();
      g_choices.clear();
      g_meeting = {};
      [weakSelf reload];
    })];
  } else {
    if (icloud) {
      [keys addObject:style::Button(@"Sync with iCloud", @"icloud", true, ^{
        SetICloudOff(false);
        SyncSaves(nil);
        [weakSelf reload];
      })];
    }
    [keys addObject:style::Button(@"Choose Folder", @"folder", false, choose)];
  }
  [self buttons:keys];

  [self section:@"Automatic Backups" note:nil];
  [self row:@"After Each Game" help:@"Keeps the last saves of each game on this phone. Save states are not included."
      choices:@[ @"Off", @"On" ] chosen:[Defaults() boolForKey:kAutomatic] ? 0 : 1 action:^(NSInteger index) {
        [Defaults() setBool:index == 0 forKey:kAutomatic];
      }];
  std::vector<SaveUnit> units = SaveUnits();
  if (const auto classics = std::ranges::find(units, kClassics, &SaveUnit::id); classics != units.end()) {
    const auto games = ClassicUnits(*classics);  // kept one by one when another device's saves replaced them
    units.insert(units.end(), games.begin(), games.end());
  }
  for (const SaveUnit& unit : units) {
    const auto files = History(unit);
    if (!files.empty()) {
      const SaveUnit shown = unit;
      [self item:Str(unit.title) line:[@"Newest: " stringByAppendingString:When(files.front())]
           value:[NSString stringWithFormat:@"%zu", files.size()] image:nil action:^{
             [weakSelf presentViewController:[[SaveHistoryPage alloc] initWithUnit:shown changed:changed] animated:YES completion:nil];
           }];
    }
  }
}
@end
