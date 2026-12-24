#import "save_history.h"

#include <sys/stat.h>

#include <algorithm>
#include <format>
#include <system_error>

#import "dialogs.h"
#import "emulators.h"
#import "host.h"
#include "save_sync_step.h"
#import "style.h"

namespace xenith {

namespace fs = std::filesystem;

NSNotificationName const SavesSynced = @"XenithSavesSynced";

namespace {

NSString* const kAutomatic = @"SaveHistoryOff";  // set when the player turned it off
NSString* const kFolder = @"SaveSyncFolder";     // a bookmark
NSString* const kFolderName = @"SaveSyncFolderName";
NSString* const kFolderInside = @"Xenith Saves";
constexpr size_t kKept = 5;
constexpr uint64_t kKeptBytes = 100u << 20;  // of one game; the newest always stays

struct Waiting {
  SaveUnit unit;
  bool choose = false;  // both sides changed
  NSString* from = nil;
  NSString* print = nil;
};

std::vector<Waiting> g_waiting;  // main thread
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

NSString* DeviceName() {
  static NSString* const own = IsDuo() ? @"iPhone Duo" : UIDevice.currentDevice.name;
  return own;
}

NSString* DeviceID() {
  NSString* known = [Defaults() stringForKey:@"SaveSyncDevice"];
  if (!known) {
    known = NSUUID.UUID.UUIDString;
    [Defaults() setObject:known forKey:@"SaveSyncDevice"];
  }
  return known;
}

NSURL* OpenFolder() {
  NSData* bookmark = [Defaults() dataForKey:kFolder];
  BOOL stale = NO;
  NSURL* url = bookmark ? [NSURL URLByResolvingBookmarkData:bookmark options:NSURLBookmarkResolutionWithoutUI relativeToURL:nil
                                        bookmarkDataIsStale:&stale error:nil] : nil;
  if (!url || ![url startAccessingSecurityScopedResource]) {
    return nil;
  }
  if (stale) {
    if (NSData* fresh = [url bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:nil]) {
      [Defaults() setObject:fresh forKey:kFolder];
    }
  }
  return url;
}

// With the file coordinator, which fetches a file that is only in the cloud and waits for one being written.
std::string CopyFile(NSURL* from, NSURL* to) {
  NSError* error = nil;
  __block NSError* failed = nil;
  [[NSFileCoordinator new] coordinateReadingItemAtURL:from options:0 writingItemAtURL:to
                                              options:NSFileCoordinatorWritingForReplacing error:&error
                                           byAccessor:^(NSURL* source, NSURL* target) {
    NSFileManager* files = NSFileManager.defaultManager;
    NSURL* part = [target URLByAppendingPathExtension:@"part"];
    [files removeItemAtURL:part error:nil];
    NSError* problem = nil;
    if (![files copyItemAtURL:source toURL:part error:&problem] || rename(part.fileSystemRepresentation, target.fileSystemRepresentation) != 0) {
      failed = problem ?: [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
      [files removeItemAtURL:part error:nil];
    }
  }];
  error = error ?: failed;
  return error ? error.localizedDescription.UTF8String : "";
}

NSURL* FileIn(NSURL* folder, const SaveUnit& unit, NSString* ending) {
  return [[folder URLByAppendingPathComponent:kFolderInside isDirectory:YES]
      URLByAppendingPathComponent:[Str(unit.id) stringByAppendingString:ending]];
}

// The note beside a backup in the folder. `unreadable` when there is one that could not be read now.
NSDictionary* Note(NSURL* folder, const SaveUnit& unit, bool& unreadable) {
  __block NSData* data = nil;
  NSURL* file = FileIn(folder, unit, @".json");
  NSError* error = nil;
  __block NSError* failed = nil;
  [[NSFileCoordinator new] coordinateReadingItemAtURL:file options:0 error:&error byAccessor:^(NSURL* ready) {
    NSError* problem = nil;
    data = [NSData dataWithContentsOfURL:ready options:0 error:&problem];
    failed = problem;
  }];
  error = error ?: failed;
  const bool missing = [error.domain isEqual:NSCocoaErrorDomain] && (error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError);
  NSDictionary* note = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  if (![note isKindOfClass:NSDictionary.class] || Text(note[@"print"]).empty()) {
    unreadable = !missing;
    return nil;
  }
  return note;
}

std::string Send(NSURL* folder, const SaveUnit& unit, const std::string& print) {
  const fs::path packed = fs::path(NSTemporaryDirectory().fileSystemRepresentation) / ("send-" + unit.id + ".zip");
  const fs::path note = fs::path(packed).replace_extension(".json");
  int count = 0;
  std::string problem = WriteBackup(packed, {unit}, false, count);
  if (problem.empty() && count) {
    NSData* data = [NSJSONSerialization dataWithJSONObject:@{
      @"print" : Str(print), @"device" : DeviceName(), @"deviceID" : DeviceID(), @"title" : Str(unit.title),
      @"date" : @(NSDate.date.timeIntervalSince1970)} options:0 error:nil];
    [data writeToFile:Str(note.string()) atomically:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:[folder URLByAppendingPathComponent:kFolderInside isDirectory:YES]
                           withIntermediateDirectories:YES attributes:nil error:nil];
    // The note last: it says that the file beside it is complete.
    problem = CopyFile([NSURL fileURLWithPath:Str(packed.string())], FileIn(folder, unit, @".zip"));
    if (problem.empty()) {
      problem = CopyFile([NSURL fileURLWithPath:Str(note.string())], FileIn(folder, unit, @".json"));
    }
  }
  std::error_code ec;
  fs::remove(packed, ec);
  fs::remove(note, ec);
  if (problem.empty()) {
    [Defaults() setObject:Str(print) forKey:Key("SaveSyncAgreed", unit)];
  }
  return problem;
}

void Tell() { [NSNotificationCenter.defaultCenter postNotificationName:SavesSynced object:nil]; }

bool Playing() { return EmulatedGameRunning() || GameIsRunning(); }

// Takes the folder's saves, or keeps the ones here and sends them. Main thread.
void Decide(const Waiting& waiting, bool take, void (^done)(NSString* problem)) {
  const Waiting one = waiting;
  dispatch_async(Queue(), ^{
    std::string problem;
    NSURL* folder = OpenFolder();
    if (!folder) {
      problem = "The sync folder cannot be reached now.";
    } else if (take) {
      const fs::path copy = fs::path(NSTemporaryDirectory().fileSystemRepresentation) / ("take-" + one.unit.id + ".zip");
      problem = Keep(one.unit);  // what is here now stays in the history
      if (problem.empty()) {
        problem = CopyFile(FileIn(folder, one.unit, @".zip"), [NSURL fileURLWithPath:Str(copy.string())]);
      }
      if (problem.empty()) {
        problem = RestoreUnit(copy, one.unit);
      }
      if (problem.empty()) {
        // The file and its note can be from two moments, with a cloud between them: only equal contents are settled.
        const std::string now = Fingerprint(one.unit);
        if (now == Text(one.print)) {
          [Defaults() setObject:one.print forKey:Key("SaveSyncAgreed", one.unit)];
        }
      }
      std::error_code ec;
      fs::remove(copy, ec);
    } else {
      problem = Send(folder, one.unit, Fingerprint(one.unit));
    }
    [folder stopAccessingSecurityScopedResource];
    Log(std::format("save sync {}: {} {}", one.unit.id, take ? "take" : "keep", problem.empty() ? "done" : problem));
    dispatch_async(dispatch_get_main_queue(), ^{
      if (problem.empty()) {
        std::erase_if(g_waiting, [&](const Waiting& other) { return other.unit.id == one.unit.id; });
      }
      Tell();
      done(problem.empty() ? nil : Str(problem));
    });
  });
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

void SavesMayHaveChanged(const Game& game) {
  const auto unit = SaveUnitOf(game);
  if (!unit) {
    return;
  }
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

static NSString* UseFolder(NSURL* url) {
  const BOOL scoped = [url startAccessingSecurityScopedResource];
  NSError* error = nil;
  NSData* bookmark = [url bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:&error];
  if (scoped) {
    [url stopAccessingSecurityScopedResource];
  }
  if (!bookmark) {
    return error.localizedDescription ?: @"";
  }
  [Defaults() setObject:bookmark forKey:kFolder];
  [Defaults() setObject:url.lastPathComponent forKey:kFolderName];
  return nil;
}

#if XENITH_PREVIEW
void SyncWithForTest(NSString* folder) { UseFolder([NSURL fileURLWithPath:folder isDirectory:YES]); }
#endif

void SyncSaves(void (^found)(void)) {
  if (g_syncing || Playing() || ![Defaults() dataForKey:kFolder]) {
    return;
  }
  g_syncing = true;
  g_state = @"Looking for changes";
  Tell();
  const std::vector<SaveUnit> units = SaveUnits();
  dispatch_async(Queue(), ^{
    __block std::vector<Waiting> waiting;
    int sent = 0;
    std::string problem;
    NSURL* folder = OpenFolder();
    if (!folder) {
      problem = "The folder cannot be reached now.";
    }
    for (const SaveUnit& unit : folder ? units : std::vector<SaveUnit>()) {
      const std::string here = Fingerprint(unit);
      if (here.empty() && !UnitEntries(unit, false).empty()) {
        problem = unit.title + ": its saves could not be read.";  // never taken for "no saves"
        continue;
      }
      bool unreadable = false;
      NSDictionary* note = Note(folder, unit, unreadable);
      if (unreadable) {
        problem = unit.title + ": the folder's copy could not be read.";
        continue;
      }
      const std::string there = Text(note[@"print"]);
      switch (NextSyncStep(here, there, Text([Defaults() stringForKey:Key("SaveSyncAgreed", unit)]))) {
        case SyncStep::Nothing:
          if (!here.empty() && here == there) {
            [Defaults() setObject:Str(here) forKey:Key("SaveSyncAgreed", unit)];
          }
          break;
        case SyncStep::Send:
          if (const std::string failed = Send(folder, unit, here); failed.empty()) {
            ++sent;
          } else {
            problem = unit.title + ": " + failed;
          }
          break;
        case SyncStep::Take:
        case SyncStep::Choose:
          waiting.push_back({unit, !here.empty() && NextSyncStep(here, there, Text([Defaults() stringForKey:Key("SaveSyncAgreed", unit)])) == SyncStep::Choose,
                             [note[@"device"] isKindOfClass:NSString.class] ? note[@"device"] : @"another device", note[@"print"]});
          break;
      }
    }
    [folder stopAccessingSecurityScopedResource];
    Log(std::format("save sync: {} sent, {} waiting{}", sent, waiting.size(), problem.empty() ? "" : ", " + problem));
    dispatch_async(dispatch_get_main_queue(), ^{
      g_syncing = false;
      // Asked once for each version: the page keeps listing what was left for later.
      NSArray<NSString*>* asked = [Defaults() stringArrayForKey:@"SaveSyncAsked"];
      NSMutableArray<NSString*>* now = [NSMutableArray array];
      bool fresh = false;
      for (const Waiting& one : waiting) {
        NSString* name = [NSString stringWithFormat:@"%s %@", one.unit.id.c_str(), one.print];
        fresh |= ![asked containsObject:name];
        [now addObject:name];
      }
      [Defaults() setObject:now forKey:@"SaveSyncAsked"];
      g_waiting = waiting;
      g_state = !problem.empty() ? Str(problem)
          : [@"Last looked " stringByAppendingString:[NSDateFormatter localizedStringFromDate:NSDate.date dateStyle:NSDateFormatterNoStyle
                                                                                    timeStyle:NSDateFormatterShortStyle]];
      Tell();
      if (fresh && found) {
        found();
      }
    });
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
                         : unit.id.starts_with("emulator-")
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
      [self text:[NSString stringWithFormat:one.choose ? @"%@ was played here and on %@ since the last sync." : @"%@ has newer saves from %@.",
                                            Str(one.unit.title), one.from]];
      [self buttons:one.choose ? @[
        style::Button([@"Use " stringByAppendingString:one.from], @"arrow.down", false, ^{ [weakSelf decide:waiting take:true]; }),
        style::Button(@"Keep This Phone’s", @"iphone", false, ^{ [weakSelf decide:waiting take:false]; }),
      ] : @[ style::Button(@"Use Them", @"arrow.down", true, ^{ [weakSelf decide:waiting take:true]; }) ]];
    }
  }

  [self section:@"Sync" note:@"Keeps the saves in a folder you choose, for example in iCloud Drive. Choose the same folder in Xenith on "
                             @"your other devices. Nothing is replaced without asking you."];
  NSString* name = [Defaults() dataForKey:kFolder] ? [Defaults() stringForKey:kFolderName] : nil;
  if (name) {
    [self text:[NSString stringWithFormat:@"Folder: %@. %@", name, g_state ? [g_state stringByAppendingString:@"."] : @""]];
  }
  void (^choose)(void) = ^{
    PickFiles(weakSelf, @[ UTTypeFolder ], false, ^(NSArray<NSURL*>* urls) {
      if (NSString* problem = UseFolder(urls.firstObject)) {
        ShowText(weakSelf, @"The folder cannot be used", problem);
        return;
      }
      SyncSaves(nil);
      [weakSelf reload];
    });
  };
  [self buttons:name ? @[
    style::Button(@"Sync Now", @"arrow.triangle.2.circlepath", false, ^{ SyncSaves(nil); }),
    style::Button(@"Stop Syncing", nil, false, ^{
      [Defaults() removeObjectForKey:kFolder];
      [Defaults() removeObjectForKey:kFolderName];
      g_waiting.clear();
      [weakSelf reload];
    }),
  ] : @[ style::Button(@"Choose Folder", @"folder", false, choose) ]];

  [self section:@"Automatic Backups" note:nil];
  [self row:@"After Each Game" help:@"Keeps the last saves of each game on this phone. Save states are not included."
      choices:@[ @"Off", @"On" ] chosen:[Defaults() boolForKey:kAutomatic] ? 0 : 1 action:^(NSInteger index) {
        [Defaults() setBool:index == 0 forKey:kAutomatic];
      }];
  for (const SaveUnit& unit : SaveUnits()) {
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
