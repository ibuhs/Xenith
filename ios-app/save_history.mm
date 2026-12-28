#import "save_history.h"

#include <sys/stat.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <format>
#include <functional>
#include <mutex>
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

// Who syncs, as last seen. Main thread.
struct Meeting {
  CloudKind kind = CloudKind::None;
  NSArray<NSDictionary*>* devices = @[];  // {id, name}
  NSString* main = @"";                   // id, empty when none was chosen
  NSString* main_name = @"";
};
Meeting g_meeting;

NSString* g_state = nil;         // main thread
bool g_syncing = false;          // main thread
bool g_again = false;            // main thread: asked for during a sync
int g_late = 0;                  // main thread: syncs in a row that found saves which had not arrived whole
bool g_looked = false;           // main thread: a sync has ended since the start
std::atomic<bool> g_seen_all = false;  // the running sync has looked at every game
std::atomic<bool> g_leave = false;  // a game starts: the rest of the sync comes after it

// A game that waits for its saves. The sync looks at those first.
struct Start {
  std::string unit;
  void (^done)(bool play) = nil;
  UIViewController* __weak from = nil;
  NSString* title = nil;
};
std::optional<Start> g_start;    // main thread
std::mutex g_first_lock;
std::string g_first, g_first_newer;  // the unit, and the device with a newer save of it, both under the lock

NSUserDefaults* Defaults() { return NSUserDefaults.standardUserDefaults; }
NSString* Key(const char* what, const SaveUnit& unit) { return [NSString stringWithFormat:@"%s.%s", what, unit.id.c_str()]; }
bool IsClassic(const SaveUnit& unit) { return unit.set && !unit.set->game.empty(); }
bool Playing() { return EmulatedGameRunning() || GameIsRunning(); }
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

// ---- When the saves here were made, see sync_rules.h

NSString* TouchKey(const std::string& unit) { return [NSString stringWithFormat:@"SavesTouched.%s", unit.c_str()]; }

std::optional<SaveStamp> StampOf(const SaveUnit& unit) {
  NSArray* known = [Defaults() arrayForKey:Key("SavesStamp", unit)];
  return known.count == 2 ? std::optional<SaveStamp>({Text(known[0]), [known[1] doubleValue]}) : std::nullopt;
}

void SetStamp(const SaveUnit& unit, const SaveStamp& stamp) {
  if (const auto before = StampOf(unit); !before || before->print != stamp.print || before->when != stamp.when) {
    [Defaults() setObject:@[ Str(stamp.print), @(stamp.when) ] forKey:Key("SavesStamp", unit)];
  }
}

// The date of the newest file, never one in the future.
double Written(const SaveUnit& unit) {
  double newest = 0;
  for (const ArchiveEntry& entry : UnitEntries(unit, false)) {
    struct stat info {};
    if (stat(entry.file.c_str(), &info) == 0) {
      newest = std::max(newest, double(info.st_mtimespec.tv_sec));
    }
  }
  return std::min(newest, std::floor(NSDate.date.timeIntervalSince1970));
}

bool Touched(const SaveUnit& unit) {
  return [Defaults() objectForKey:TouchKey(unit.id)] || (IsClassic(unit) && [Defaults() objectForKey:TouchKey(kClassics)]);
}

// On the queue. A unit without a stamp is one from before there were any: the first sync gives it one.
SaveStamp Restamp(const SaveUnit& unit, const SaveStamp& last, const std::string& here) {
  const SaveStamp now = StampNow(last, here, Touched(unit), here == last.print ? 0 : Written(unit));
  SetStamp(unit, now);
  return now;
}

// On the queue, when a game has ended. Whatever writes to the saves later is no playing.
void StampAfterPlay(const SaveUnit& unit) {
  for (const SaveUnit& one : unit.id == kClassics ? ClassicUnits(unit) : std::vector<SaveUnit>{unit}) {
    const std::string here = Fingerprint(one);
    if (const auto last = StampOf(one); last && !here.empty()) {
      Restamp(one, *last, here);
    } else if (!last && !here.empty() && [Defaults() boolForKey:@"SavesStamped"]) {
      Restamp(one, {}, here);
    }
  }
  if (!Playing()) {
    [Defaults() removeObjectForKey:TouchKey(unit.id)];
  }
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
std::string Publish(const Cloud& cloud, const SaveUnit& unit, const SaveStamp& stamp) {
  const std::string& print = stamp.print;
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
      NSDictionary* note = @{@"print" : Str(print), @"title" : Str(unit.title), @"date" : @(NSDate.date.timeIntervalSince1970), @"when" : @(stamp.when)};
      problem = WriteJSON(note, FileOf(cloud, DeviceID(), unit, @".json"));
    }
  }
  std::error_code ec;
  fs::remove(packed, ec);
  if (problem.empty()) {
    [Defaults() setObject:@(stamp.when) forKey:Key("CloudKnown", unit)];
  }
  return problem;
}

// Fetches another device's saves and checks that they are the ones `print` stands for. `copy` is the caller's to delete.
std::string Fetch(const Cloud& cloud, NSString* device, const SaveUnit& unit, fs::path& copy) {
  copy = fs::path(NSTemporaryDirectory().fileSystemRepresentation) / ("take-" + unit.id + ".zip");
  return CopyCoordinated(FileOf(cloud, device, unit, @".zip"), [NSURL fileURLWithPath:Str(copy.string())]);
}

// What the saves in such a file are. The cloud brings a note and the file beside it one after the other: an older file than
// the note says must not be taken for the newer save.
std::string PrintOf(const fs::path& archive, const SaveUnit& unit) {
  const fs::path folder = fs::path(NSTemporaryDirectory().fileSystemRepresentation) / ("look-" + unit.id);
  std::error_code ec;
  fs::remove_all(folder, ec);
  std::vector<ArchiveEntry> entries;
  const std::string problem = ReadArchive(archive, [&](const std::string& name) {
    if (!name.starts_with(unit.id + "/") || name == unit.id + "/settings.plist") {
      return fs::path();  // the list, and what does not count as saves
    }
    entries.push_back({.name = name, .file = folder / name});
    return folder / name;
  });
  const std::string print = problem.empty() && !entries.empty() ? SavesFingerprint(entries) : "";
  fs::remove_all(folder, ec);
  return print;
}

constexpr const char* kLate = "The newer save has not arrived whole yet.";

void Tell() { [NSNotificationCenter.defaultCenter postNotificationName:SavesSynced object:nil]; }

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
// history first. Nothing happens when a game is running or was played meanwhile, or while the file is not the one of `there`.
std::string Take(const Cloud& cloud, NSString* device, NSString* name, const SaveUnit& unit, const std::string& here, const SaveStamp& there) {
  fs::path copy;
  std::string problem = Fetch(cloud, device, unit, copy);
  if (problem.empty() && PrintOf(copy, unit) != there.print) {
    problem = kLate;
  }
  if (problem.empty()) {
    problem = Keep(unit);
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
        if (problem.empty()) {
          SetStamp(unit, {Fingerprint(unit), there.when});
          [Defaults() setObject:@(there.when) forKey:Key("CloudKnown", unit)];
          [Defaults() removeObjectForKey:TouchKey(unit.id)];
        }
      })) {
    problem = "A game is running.";
  }
  std::error_code ec;
  fs::remove(copy, ec);
  return problem;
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

// The sync has looked at the saves of `unit` ("" when it has ended), or takes too long: the game that waits can start.
void StartWaiting(const std::string& unit) {
  if (!g_start || (!unit.empty() && unit != g_start->unit)) {
    return;
  }
  const Start start = *std::exchange(g_start, std::nullopt);
  std::string newer;
  {
    const std::lock_guard lock(g_first_lock);
    newer = std::exchange(g_first_newer, "");
    g_first.clear();
  }
  if (newer.empty() || !start.from) {
    g_leave = true;
    start.done(true);
    return;
  }
  start.done(false);
  Ask(start.from, @"A newer save is on its way",
      WithControllerHint([NSString stringWithFormat:@"%s has a newer save of %@ that has not arrived here yet. If you play now, you go on from the older one, and it replaces the newer one.",
                                                    newer.c_str(), start.title], @"Play Anyway", @"Wait"),
      @"Play Anyway", @"Wait", true, ^{
        g_leave = true;
        start.done(true);
      });
}

}  // namespace

std::string SavesPrint(const SaveUnit& unit) { return Fingerprint(unit); }

void TouchSaves(const std::string& unit) { [Defaults() setBool:YES forKey:TouchKey(unit)]; }

void ChoseSaves(const SaveUnit& unit) {
  TouchSaves(unit.id);
  if (const auto stamp = StampOf(unit)) {
    SetStamp(unit, {"", stamp->when});
  }
}

void RestoreKept(const SaveUnit& unit, const fs::path& archive, void (^done)(NSString*)) {
  const SaveUnit one = unit;
  const fs::path file = archive;
  dispatch_async(Queue(), ^{
    std::string problem = Keep(one);
    if (problem.empty() && !WhileIdle([&] {
          ChoseSaves(one);
          problem = RestoreUnit(file, one);
        })) {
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
  dispatch_async(Queue(), ^{
    StampAfterPlay(kept);
    dispatch_async(dispatch_get_main_queue(), end);
  });
}

#if XENITH_PREVIEW
void SyncWithForTest(NSString* folder) { UseCloudFolder([NSURL fileURLWithPath:folder isDirectory:YES]); }
#endif

void SyncSaves() {
  if (Playing()) {
    return;
  }
  if (g_syncing) {
    g_again = true;
    return;
  }
  g_syncing = true;
  g_leave = g_seen_all = false;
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
    int sent = 0, taken = 0, late = 0;
    bool left = false;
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
            [Defaults() removeObjectForKey:Key("CloudKnown", unit)];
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
    for (NSDictionary* device in cloud.root && !unreadable ? meeting.devices : @[]) {
      if (![device[@"id"] isEqual:me]) {
        FetchAhead([[cloud.root URLByAppendingPathComponent:device[@"id"]] URLByAppendingPathComponent:@"Saves"], @"json");
      }
    }
#if XENITH_PREVIEW
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--slowsync"]) {
      [NSThread sleepForTimeInterval:600];
    }
#endif
    // Before there were stamps the main device's saves counted, and so they do for the first time.
    const bool no_main = !meeting.main.length;
    const auto stamp_in = [&](NSDictionary* note, NSString* device) -> SaveStamp {
      if (!note || [note[@"withdrawn"] boolValue]) {
        return {};
      }
      const auto number = [](id value) { return [value isKindOfClass:NSNumber.class] ? std::floor([value doubleValue]) : 0.0; };
      return {Text(note[@"print"]), note[@"when"] ? number(note[@"when"]) : no_main || [device isEqual:meeting.main] ? number(note[@"date"]) : 0};
    };
    std::vector<SaveUnit> rest = cloud.root && !unreadable ? units : std::vector<SaveUnit>();
    std::ranges::reverse(rest);
    while (!rest.empty()) {
      if (g_leave || !WhileIdle([] {})) {
        left = true;
        break;
      }
      auto next = rest.end() - 1;
      bool first = false;
      {
        const std::lock_guard lock(g_first_lock);
        if (const auto wanted = std::ranges::find(rest, g_first, &SaveUnit::id); wanted != rest.end()) {
          next = wanted;
          first = true;
        } else if (!g_first.empty()) {  // no saves of it anywhere, or this sync has just looked at them
          const std::string none = g_first;
          dispatch_async(dispatch_get_main_queue(), ^{ StartWaiting(none); });
        }
      }
      const SaveUnit unit = *next;
      rest.erase(next);
      const std::string here = Fingerprint(unit);
      if (here.empty() && !UnitEntries(unit, false).empty()) {
        problem = unit.title + ": its saves could not be read.";  // never taken for "no saves"
        continue;
      }
      std::optional<SaveStamp> last = StampOf(unit);
      if (!last && !here.empty()) {
        bool closed = false;
        const SaveStamp own = stamp_in(ReadJSON(FileOf(cloud, me, unit, @".json"), closed), me);
        last = SaveStamp{here, own.print == here ? own.when : no_main || is_main || Touched(unit) ? Written(unit) : 0};
        if (own.print == here) {
          [Defaults() setObject:@(own.when) forKey:Key("CloudKnown", unit)];
        }
      }
      SaveStamp mine = Restamp(unit, last.value_or(SaveStamp{}), here);
      SaveStamp best = mine;
      NSDictionary* from = nil;
      for (NSDictionary* device in meeting.devices) {
        if ([device[@"id"] isEqual:me]) {
          continue;
        }
        bool closed = false;
        NSDictionary* note = ReadJSON(FileOf(cloud, device[@"id"], unit, @".json"), closed);
        const SaveStamp there = stamp_in(note, device[@"id"]);
        if (closed) {
          problem = unit.title + ": the saves of " + Text(device[@"name"]) + " could not be read.";
        } else if (Newer(there, best) &&
                   (note[@"when"] || ![[Defaults() stringForKey:[NSString stringWithFormat:@"CloudDeclined.%@.%s", device[@"id"], unit.id.c_str()]] isEqual:Str(there.print)])) {
          best = there;
          from = device;
        }
      }
      if (from) {
        if (first) {
          const std::lock_guard lock(g_first_lock);
          g_first_newer = Text(from[@"name"]);
        }
        const std::string failed = Take(cloud, from[@"id"], from[@"name"], unit, here, best);
        if (failed.empty()) {
          ++taken;
          mine = StampOf(unit).value_or(best);
          Log("save sync " + unit.id + ": now the one from " + Text(from[@"name"]) + (here.empty() ? "" : "; the one from before is in the earlier copies"));
        } else {
          failed == kLate ? void(++late) : void(problem = unit.title + ": " + failed);
          Log("save sync " + unit.id + ": " + failed);
        }
        if (first) {
          if (failed.empty()) {
            const std::lock_guard lock(g_first_lock);
            g_first_newer.clear();
          }
        }
      } else if (NSNumber* known = [Defaults() objectForKey:Key("CloudKnown", unit)]; !mine.print.empty() && (!known || mine.when > known.doubleValue)) {
        if (const std::string failed = Publish(cloud, unit, mine); failed.empty()) {
          ++sent;
        } else {
          problem = unit.title + ": " + failed;
        }
      }
      if (first) {
        dispatch_async(dispatch_get_main_queue(), ^{ StartWaiting(unit.id); });
      }
    }
    g_seen_all = true;
    if (cloud.root && !unreadable && !left) {
      [Defaults() setBool:YES forKey:@"SavesStamped"];  // a unit without a stamp is a new one from now on
      WhileIdle([&] {
        for (const SaveUnit& unit : known_units) {
          [Defaults() removeObjectForKey:TouchKey(unit.id)];
        }
      });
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
      Log(std::format("save sync ({}, {}): {} sent, {} taken, {} not here yet{}{}", cloud.kind == CloudKind::ICloud ? "iCloud" : "folder",
                      is_main ? "main" : follows ? "follows" : "no main device", sent, taken, late, left ? ", stopped for a game" : "", problem.empty() ? "" : ", " + problem));
      if (!unreadable && !left) {
        if (const std::string failed = SyncState(cloud, meeting.devices, meeting.main, WhileIdle); !failed.empty()) {
          problem = failed;
        }
      }
    }
    CloseCloud(cloud);
    dispatch_async(dispatch_get_main_queue(), ^{
      g_syncing = false;
      g_looked = true;
      g_meeting = meeting;
      end();
      StartWaiting("");
      g_late = late ? g_late + 1 : 0;
      if (std::exchange(g_again, false)) {
        dispatch_async(dispatch_get_main_queue(), ^{ SyncSaves(); });
      } else if (g_late && g_late < 10) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ SyncSaves(); });
      }
      if (!cloud.root && problem.empty()) {
        g_state = nil;
        Tell();
        return;
      }
      g_state = !problem.empty() ? Str(problem) : late ? @"A newer save is on its way from your other device"
          : [@"Last synced " stringByAppendingString:[NSDateFormatter localizedStringFromDate:NSDate.date dateStyle:NSDateFormatterNoStyle
                                                                                    timeStyle:NSDateFormatterShortStyle]];
      Tell();
    });
  });
}

void BeforePlaying(UIViewController* from, const Game& game, void (^waits)(void), void (^done)(bool play)) {
  const auto all = SaveUnitOf(game);
  if (!all || g_start || (g_syncing && g_seen_all) || (g_looked && g_meeting.kind == CloudKind::None) || (g_looked && g_meeting.devices.count < 2)) {
    done(true);
    return;
  }
  std::string unit = all->id;
  if (unit == kClassics) {
    const std::string stem = std::filesystem::path(game.file).stem().string();
    unit = ClassicUnit(*all, game.console + "/" + stem, game.title).id;
    if (game.console == "3ds") {  // known by their number
      for (const SaveUnit& one : ClassicUnits(*all)) {
        unit = one.set->game.starts_with("3ds/") && one.title == stem ? one.id : unit;
      }
    }
  }
  static int number = 0;
  const int mine = ++number;
  g_start = Start{unit, done, from, Str(game.title)};
  {
    const std::lock_guard lock(g_first_lock);
    g_first = unit;
    g_first_newer.clear();
  }
  waits();
  if (!g_syncing) {
    SyncSaves();
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    if (mine == number && g_start) {
      Log("save sync: no answer in time before a game");
      StartWaiting(g_start->unit);
    }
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
                ChoseSaves(unit);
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
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reload) name:SavesSynced object:nil];
  return self;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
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
      [self text:@"Each game has one save on all your devices: the one you played last, wherever that was. What it replaces is kept in the backups below."];
      [self text:main ? @"This is the main device. The others follow its settings and collections."
          : g_meeting.main.length ? [NSString stringWithFormat:@"Settings and collections follow %@.", g_meeting.main_name]
                                  : @"Choose the main device, whose settings the others follow: open this page on it and tap Make This the Main Device."];
    }
  }
  void (^choose)(void) = ^{
    PickFiles(weakSelf, @[ UTTypeFolder ], false, ^(NSArray<NSURL*>* urls) {
      if (NSString* problem = UseCloudFolder(urls.firstObject)) {
        ShowText(weakSelf, @"The folder cannot be used", problem);
        return;
      }
      SyncSaves();
      [weakSelf reload];
    });
  };
  NSMutableArray* keys = [NSMutableArray array];
  if (on) {
    [keys addObject:style::Button(@"Sync Now", @"arrow.triangle.2.circlepath", false, ^{ SyncSaves(); })];
    if (g_meeting.kind != CloudKind::None && ![g_meeting.main isEqual:DeviceID()]) {
      [keys addObject:style::Button(@"Make This the Main Device", @"star", false, ^{
        Ask(weakSelf, @"Make this the main device?", WithControllerHint(@"Your other devices will follow its settings from now on. Saves stay as they are: the one played last counts.",
                                                                       @"Make Main", @"Cancel"), @"Make Main", @"Cancel", false, ^{
          BecomeMain(^(NSString* problem) {
            problem ? ShowText(weakSelf, @"Not changed", problem) : SyncSaves();
          });
        });
      })];
    }
    [keys addObject:style::Button(@"Stop Syncing", nil, false, ^{
      name ? ForgetCloudFolder() : SetICloudOff(true);
      g_meeting = {};
      [weakSelf reload];
    })];
  } else {
    if (icloud) {
      [keys addObject:style::Button(@"Sync with iCloud", @"icloud", true, ^{
        SetICloudOff(false);
        SyncSaves();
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
