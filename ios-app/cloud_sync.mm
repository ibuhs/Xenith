#import "cloud_sync.h"

#import <Network/Network.h>
#import <UIKit/UIKit.h>

#include <atomic>
#include <filesystem>
#include <format>
#include <fstream>
#include <set>
#include <vector>

#import "achievements.h"
#import "backups_elsewhere.h"
#import "emulators.h"
#import "dialogs.h"
#import "host.h"
#import "play_time.h"
#include "sync_rules.h"

namespace xenith {

namespace fs = std::filesystem;

namespace {

NSString* const kFolder = @"SaveSyncFolder";  // a bookmark
NSString* const kFolderName = @"SaveSyncFolderName";
NSString* const kOff = @"CloudSyncOff";
NSString* const kInside = @"Xenith Sync";

std::atomic<bool> g_icloud{false};

NSUserDefaults* Defaults() { return NSUserDefaults.standardUserDefaults; }
NSFileManager* Files() { return NSFileManager.defaultManager; }
NSURL* In(NSURL* folder, NSString* path) { return [folder URLByAppendingPathComponent:path]; }
NSString* Text(id value) { return [value isKindOfClass:NSString.class] ? value : @""; }
NSDictionary* Dictionary(id value) { return [value isKindOfClass:NSDictionary.class] ? value : @{}; }

// This device's notes about the sync: what was taken from whom.
fs::path OwnFolder() {
  NSString* support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
  const fs::path folder = fs::path(support.fileSystemRepresentation) / "Sync";
  std::error_code ec;
  fs::create_directories(folder, ec);
  return folder;
}

NSMutableDictionary* ReadPlist(const fs::path& file) {
  NSData* data = [NSData dataWithContentsOfFile:Str(file.string())];
  id value = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListMutableContainers format:nil error:nil] : nil;
  return [value isKindOfClass:NSMutableDictionary.class] ? value : [NSMutableDictionary dictionary];
}

NSData* PlistData(NSDictionary* value) {
  return [NSPropertyListSerialization dataWithPropertyList:value format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
}

NSString* PrintOf(NSData* data) {
  uint64_t print = 1469598103934665603u;
  const auto* bytes = static_cast<const uint8_t*>(data.bytes);
  for (NSUInteger i = 0; i < data.length; ++i) {
    print = (print ^ bytes[i]) * 1099511628211u;
  }
  return [NSString stringWithFormat:@"%llx-%lu", print, static_cast<unsigned long>(data.length)];
}

// A file of the cloud or another device names a game or a file here: never a way out of the folder it belongs in.
bool PlainName(NSString* name) {
  return name.length && ![name containsString:@"/"] && ![name hasPrefix:@"."];
}
bool PlainPath(NSString* path) {
  if (!path.length || [path hasPrefix:@"/"]) {
    return false;
  }
  for (NSString* part in [path componentsSeparatedByString:@"/"]) {
    if (!PlainName(part)) {
      return false;
    }
  }
  return true;
}

// Every game Xenith knows now, copied on the main thread when a sync begins: the emulators' list changes there.
std::vector<Game> g_games;

std::vector<const Game*> AllGames() {
  std::vector<const Game*> all;
  for (const Game& game : g_games) {
    all.push_back(&game);
  }
  return all;
}

// ---- Settings

// Xenith's own settings that are the player's taste, not this phone's state.
bool IsTaste(NSString* key) {
  static NSSet<NSString*>* const names = [NSSet setWithObjects:@"Favourites", @"Collections", @"XenithControls", @"MovingArt", @"Theme", @"ThemeBackground", @"SortByName",
      @"CoversPerRow", @"UprightPlay", @"UprightPicture", @"XenithCloudPicture", @"XenithCloudPad", @"XenithAddedApps", @"XenithHiddenAppTiles",
      @"Metal.BackgroundShaderCompilation", @"UprightGridOnly", @"SmartTabs", @"TabOrder", @"HomeRows", @"ContinueInTabs", @"RecapOff", nil];
  return [names containsObject:key] || [key hasPrefix:@"PadSkin."] || [key hasPrefix:@"Journal."];
}

// Of a game or an emulator everything goes, except what belongs to one phone and what nobody else should read.
bool StaysHere(NSString* key) {
  static NSArray<NSString*>* const words = @[ @"token", @"secret", @"password", @"credential", @"username", @"bookmark", @"path",
      @"folder", @"device", @"demoted", @"jit", @"pairing", @"crash", @"lastrun", @"seen" ];
  NSString* low = key.lowercaseString;
  if ([key hasPrefix:@"NS"] || [key hasPrefix:@"Apple"] || [key hasPrefix:@"com.apple."] || [key isEqual:@"XenithAchievements"]) {
    return true;
  }
  for (NSString* word in words) {
    if ([low containsString:word]) {
      return true;
    }
  }
  return false;
}

NSDictionary<NSString*, NSString*>* Domains() {  // name in the cloud: name here
  NSMutableDictionary* all = [NSMutableDictionary dictionaryWithObject:NSBundle.mainBundle.bundleIdentifier forKey:@"xenith"];
  for (const Emulator& emulator : Emulators()) {
    NSString* part = [@"org.xenith.emulator." stringByAppendingString:Str(emulator.console)];
    all[part] = part;
  }
  for (NSString* part in @[ @"retro", @"xbox", @"xbox360", @"ps2", @"psp", @"wii", @"wiiu", @"switch", @"vita" ]) {
    all[[@"org.xenith.emulator." stringByAppendingString:part]] = [@"org.xenith.emulator." stringByAppendingString:part];
  }
  for (const Game* game : AllGames()) {
    all[[@"game." stringByAppendingString:Str(game->id)]] = GameDefaultsName(*game);
  }
  return all;
}

NSUserDefaults* Suite(NSString* domain) {
  return [domain isEqual:NSBundle.mainBundle.bundleIdentifier] ? Defaults() : [[NSUserDefaults alloc] initWithSuiteName:domain];
}

NSDictionary* SettingsHere() {
  NSMutableDictionary* all = [NSMutableDictionary dictionary];
  NSDictionary<NSString*, NSString*>* domains = Domains();
  for (NSString* name in domains) {
    const bool own = [name isEqual:@"xenith"];
    NSDictionary* values = [Defaults() persistentDomainForName:domains[name]];
    NSMutableDictionary* kept = [NSMutableDictionary dictionary];
    for (NSString* key in values) {
      if (own ? IsTaste(key) : !StaysHere(key)) {
        kept[key] = values[key];
      }
    }
    if (kept.count) {
      all[name] = kept;
    }
  }
  return all;
}

// What the main device changed since it was last followed; what was changed only here stays.
int ApplySettings(NSDictionary* theirs, NSDictionary* before) {
  int changed = 0;
  NSDictionary<NSString*, NSString*>* domains = Domains();
  for (NSString* name in domains) {
    const bool own = [name isEqual:@"xenith"];
    NSDictionary *now = Dictionary(theirs[name]), *then = Dictionary(before[name]);
    if (!now.count) {
      continue;  // nothing known of it there
    }
    NSUserDefaults* suite = Suite(domains[name]);
    NSMutableSet<NSString*>* keys = [NSMutableSet setWithArray:now.allKeys];
    [keys addObjectsFromArray:then.allKeys];
    for (NSString* key in keys) {
      if (!(own ? IsTaste(key) : !StaysHere(key)) || [now[key] isEqual:then[key]]) {
        continue;
      }
      id here = [suite objectForKey:key];
      if (now[key] ? [here isEqual:now[key]] : ![here isEqual:then[key]]) {
        continue;
      }
      now[key] ? [suite setObject:now[key] forKey:key] : [suite removeObjectForKey:key];
      ++changed;
    }
  }
  return changed;
}

// ---- Achievements

NSDictionary* AchievementsHere() {
  NSMutableDictionary* all = [NSMutableDictionary dictionary];
  for (const Game* game : AllGames()) {
    if (NSArray* list = SavedAchievements(*game); list.count) {
      all[Str(game->id)] = list;
    }
  }
  return all;
}

int ApplyAchievements(NSDictionary* theirs) {
  int changed = 0;
  for (const Game* game : AllGames()) {
    id list = theirs[Str(game->id)];
    if ([list isKindOfClass:NSArray.class] && AddAchievements(*game, list)) {
      ++changed;
    }
  }
  return changed;
}

// ---- Files

fs::path CoversFolder() {
  NSString* library = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject;
  return fs::path(library.fileSystemRepresentation) / "Covers";
}

// {name: print} of the covers the player chose.
NSDictionary<NSString*, NSString*>* CoversHere() {
  NSMutableDictionary* all = [NSMutableDictionary dictionary];
  std::error_code ec;
  for (const auto& file : fs::directory_iterator(CoversFolder(), ec)) {
    NSString* name = Str(file.path().filename().string());
    if (file.is_regular_file(ec) && PlainName(name)) {
      if (NSData* data = [NSData dataWithContentsOfFile:Str(file.path().string())]) {
        all[name] = PrintOf(data);
      }
    }
  }
  return all;
}

// {"<game>/<path below its caches>": file} of the stores the games record.
std::vector<std::pair<std::string, fs::path>> StoresHere() {
  std::vector<std::pair<std::string, fs::path>> all;
  for (const Game& native : Games()) {
    const Game* game = &native;
    const fs::path caches = GameCaches(*game);
    std::error_code ec;
    for (auto at = fs::recursive_directory_iterator(caches, ec); !ec && at != fs::recursive_directory_iterator(); at.increment(ec)) {
      std::error_code gone;
      if (at->is_regular_file(gone) && at->path().parent_path().filename() == "shareable") {
        all.emplace_back(game->id + "/" + at->path().lexically_relative(caches).string(), at->path());
      }
    }
  }
  return all;
}

NSString* StoreText(uint64_t print) { return [NSString stringWithFormat:@"%llx", print]; }

// The print of a store, read again only when the file changed.
NSString* StorePrintOf(const std::string& name, const fs::path& file, NSMutableDictionary* known) {
  std::error_code ec;
  NSString* state = [NSString stringWithFormat:@"%ju %lld", uintmax_t(fs::file_size(file, ec)),
                                               static_cast<long long>(fs::last_write_time(file, ec).time_since_epoch().count())];
  NSArray* before = known[Str(name)];
  if ([before isKindOfClass:NSArray.class] && before.count == 2 && [before[0] isEqual:state]) {
    return before[1];
  }
  const uint64_t print = StorePrint(ReadWhole(file));
  if (!print) {
    return nil;
  }
  known[Str(name)] = @[ state, StoreText(print) ];
  return StoreText(print);
}

const Game* GameNamed(const std::string& id) {
  for (const Game& game : Games()) {
    if (game.id == id) {
      return &game;
    }
  }
  return nullptr;
}

// Mobile data and Low Data Mode are not for hundreds of megabytes of shaders.
bool PlentyOfNetwork() {
  static std::atomic<bool> plenty{false};
  static dispatch_semaphore_t known = dispatch_semaphore_create(0);
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    nw_path_monitor_t monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
      plenty = nw_path_get_status(path) == nw_path_status_satisfied && !nw_path_is_expensive(path) && !nw_path_is_constrained(path);
      dispatch_semaphore_signal(known);
    });
    nw_path_monitor_start(monitor);
    static nw_path_monitor_t kept = monitor;
    (void)kept;
    dispatch_semaphore_wait(known, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
  });
  return plenty;
}

}  // namespace

// ---- The cloud

Cloud OpenCloud() {
  if (NSData* bookmark = [Defaults() dataForKey:kFolder]) {
    BOOL stale = NO;
    NSURL* url = [NSURL URLByResolvingBookmarkData:bookmark options:NSURLBookmarkResolutionWithoutUI relativeToURL:nil
                               bookmarkDataIsStale:&stale error:nil];
    if (!url || ![url startAccessingSecurityScopedResource]) {
      return {.kind = CloudKind::Folder};
    }
    if (stale) {
      if (NSData* fresh = [url bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:nil]) {
        [Defaults() setObject:fresh forKey:kFolder];
      }
    }
    return {CloudKind::Folder, In(url, kInside), url};
  }
  // nil without the entitlement, and when nobody is signed in to iCloud.
  NSURL* container = [Files() URLForUbiquityContainerIdentifier:nil];
  g_icloud = container != nil;
  if (!container || ICloudIsOff()) {
    return {};
  }
  return {CloudKind::ICloud, In(container, kInside), nil};
}

void CloseCloud(const Cloud& cloud) { [cloud.scoped stopAccessingSecurityScopedResource]; }
bool ICloudIsThere() { return g_icloud; }
bool ICloudIsOff() { return [Defaults() boolForKey:kOff]; }
void SetICloudOff(bool off) { [Defaults() setBool:off forKey:kOff]; }

NSString* UseCloudFolder(NSURL* url) {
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

void ForgetCloudFolder() {
  [Defaults() removeObjectForKey:kFolder];
  [Defaults() removeObjectForKey:kFolderName];
}

NSString* CloudFolderName() { return [Defaults() dataForKey:kFolder] ? [Defaults() stringForKey:kFolderName] : nil; }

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

std::string CopyCoordinated(NSURL* from, NSURL* to) {
  [Files() createDirectoryAtURL:to.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
  NSError* error = nil;
  __block NSError* failed = nil;
  [[NSFileCoordinator new] coordinateReadingItemAtURL:from options:0 writingItemAtURL:to
                                              options:NSFileCoordinatorWritingForReplacing error:&error
                                           byAccessor:^(NSURL* source, NSURL* target) {
    NSURL* part = [target URLByAppendingPathExtension:@"part"];
    [Files() removeItemAtURL:part error:nil];
    NSError* problem = nil;
    if (![Files() copyItemAtURL:source toURL:part error:&problem] || rename(part.fileSystemRepresentation, target.fileSystemRepresentation) != 0) {
      failed = problem ?: [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
      [Files() removeItemAtURL:part error:nil];
    }
  }];
  error = error ?: failed;
  return error ? error.localizedDescription.UTF8String : "";
}

std::string WriteCoordinated(NSData* data, NSURL* to) {
  if (!data) {
    return "Nothing to write.";
  }
  [Files() createDirectoryAtURL:to.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
  NSError* error = nil;
  __block NSError* failed = nil;
  [[NSFileCoordinator new] coordinateWritingItemAtURL:to options:NSFileCoordinatorWritingForReplacing error:&error byAccessor:^(NSURL* target) {
    NSError* problem = nil;
    if (![data writeToURL:target options:NSDataWritingAtomic error:&problem]) {
      failed = problem;
    }
  }];
  error = error ?: failed;
  return error ? error.localizedDescription.UTF8String : "";
}

NSData* ReadCoordinated(NSURL* file, bool& unreadable) {
  __block NSData* data = nil;
  NSError* error = nil;
  __block NSError* failed = nil;
  [[NSFileCoordinator new] coordinateReadingItemAtURL:file options:0 error:&error byAccessor:^(NSURL* ready) {
    NSError* problem = nil;
    data = [NSData dataWithContentsOfURL:ready options:0 error:&problem];
    failed = data ? nil : problem;
  }];
  error = error ?: failed;
  const bool missing = [error.domain isEqual:NSCocoaErrorDomain] && (error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError);
  unreadable = !data && !missing;
  return data;
}

void FetchAhead(NSURL* folder, NSString* ending) {
  for (NSURL* file in [Files() contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil options:0 error:nil]) {
    if ([file.pathExtension isEqual:ending]) {
      [Files() startDownloadingUbiquitousItemAtURL:file error:nil];  // a file that is here, or no file of iCloud's: nothing happens
    }
  }
}

// ---- Everything but the saves

void ForgetWhatWasSent() {
  const fs::path file = OwnFolder() / "notes.plist";
  NSMutableDictionary* notes = ReadPlist(file);
  [notes removeObjectForKey:@"sent"];
  [notes removeObjectForKey:@"state"];
  [PlistData(notes) writeToFile:Str(file.string()) atomically:YES];
}

std::string SyncState(const Cloud& cloud, NSArray<NSDictionary*>* devices, NSString* main,
                      const std::function<bool(const std::function<void()>&)>& idle) {
  std::string problem;
  NSString* const me = DeviceID();
  NSURL* const mine = In(cloud.root, me);
  const fs::path notes_file = OwnFolder() / "notes.plist";
  NSMutableDictionary* const notes = ReadPlist(notes_file);  // {applied: {settings}, covers: {}, shaders: {}, stores: {}, sent: {}}
  const auto part = [&](NSString* name) -> NSMutableDictionary* {
    if (![notes[name] isKindOfClass:NSMutableDictionary.class]) {
      notes[name] = [NSMutableDictionary dictionary];
    }
    return notes[name];
  };
  const auto save_notes = [&] { [PlistData(notes) writeToFile:Str(notes_file.string()) atomically:YES]; };
  const auto fail = [&](const std::string& what) { if (!what.empty()) problem = what; };
  int settings = 0, unlocked = 0, covers = 0;
  size_t shaders = 0;

  std::shared_ptr<OwnMarks> own_marks;
  if (!idle([&] {
        own_marks = OwnBackupMarks(cloud.kind == CloudKind::ICloud);
        g_games = Games();
        for (const Game* game : EmulatedGames()) {
          g_games.push_back(*game);
        }
      })) {
    return problem;
  }

  // First what the others have, so that what goes out holds it too.
  NSMutableDictionary<NSString*, NSDictionary*>* states = [NSMutableDictionary dictionary];
  for (NSDictionary* device in devices) {
    NSString* id = device[@"id"];
    if ([id isEqual:me]) {
      continue;
    }
    bool unreadable = false;
    NSData* data = ReadCoordinated(In(In(cloud.root, id), @"state.plist"), unreadable);
    if (unreadable) {
      fail("What " + std::string(Text(device[@"name"]).UTF8String) + " sent could not be read.");
    }
    NSDictionary* state = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil] : nil;
    if ([state isKindOfClass:NSDictionary.class] && [state[@"format"] intValue] == 1) {
      states[id] = state;
    }
  }
  NSMutableDictionary* applied = part(@"applied");
  // Where the others' games are on a drive. Not a setting: it goes no further than here.
  NSMutableDictionary<NSString*, NSDictionary*>* backups = [NSMutableDictionary dictionary];
  NSMutableSet<NSString*>* others = [NSMutableSet set];
  for (NSDictionary* device in devices) {
    [others addObject:device[@"id"]];
    if (NSDictionary* theirs = states[device[@"id"]]) {
      backups[device[@"id"]] = @{@"name" : Text(device[@"name"]), @"backups" : Dictionary(theirs[@"backups"])};
    }
  }
  [others removeObject:me];
  if (!idle([&] {
        KeepBackupsOfOthers(backups, others);
        for (NSString* id in states) {
          SetPlayElsewhere(id, Dictionary(states[id][@"play"]));
          unlocked += ApplyAchievements(Dictionary(states[id][@"achievements"]));
        }
        if (NSDictionary* theirs = ![main isEqual:me] ? states[main] : nil) {
          settings = ApplySettings(Dictionary(theirs[@"settings"]), Dictionary(applied[main]));
          applied[main] = Dictionary(theirs[@"settings"]);
        }
      })) {
    return problem;
  }
  save_notes();

  if (NSDictionary* theirs = ![main isEqual:me] ? states[main] : nil) {
    // Covers: the main device's, unless another was chosen here.
    NSDictionary *wanted = Dictionary(theirs[@"covers"]), *here = CoversHere();
    NSMutableDictionary* taken = part(@"covers");
    for (NSString* name in wanted) {
      if (!PlainName(name) || [wanted[name] isEqual:here[name]] || [wanted[name] isEqual:taken[name]] ||
          (here[name] && ![here[name] isEqual:taken[name]])) {
        continue;
      }
      const std::string failed = CopyCoordinated(In(In(In(cloud.root, main), @"Covers"), name),
                                                 [NSURL fileURLWithPath:Str((CoversFolder() / name.UTF8String).string())]);
      if (failed.empty()) {
        taken[name] = wanted[name];
        ++covers;
      }
      fail(failed);
    }
    // The achievements' pictures, which a game only writes when it runs here.
    NSDictionary* pictures = Dictionary(theirs[@"pictures"]);
    for (const Game* game : AllGames()) {
      NSURL* folder = AchievementPictures(*game);
      NSString* id = Str(game->id);
      if (![pictures[id] isKindOfClass:NSArray.class] || [folder checkResourceIsReachableAndReturnError:nil]) {
        continue;
      }
      for (NSString* name in pictures[id]) {
        if ([name isKindOfClass:NSString.class] && PlainName(name)) {
          fail(CopyCoordinated(In(In(In(In(cloud.root, main), @"Achievements"), id), name), In(folder, name)));
        }
      }
    }
  }
  save_notes();

  // Recorded shaders, from every device to every other.
  NSMutableDictionary *known = part(@"stores"), *merged = part(@"shaders");
  const bool plenty = PlentyOfNetwork();
  for (NSString* id in plenty ? states.allKeys : @[]) {
    NSDictionary* theirs = Dictionary(states[id][@"shaders"]);
    for (NSString* name in theirs) {
      NSString* const seen = [NSString stringWithFormat:@"%@/%@", id, name];
      const NSRange slash = [name rangeOfString:@"/"];
      if (slash.location == NSNotFound || !PlainPath(name) || [merged[seen] isEqual:theirs[name]]) {
        continue;
      }
      const Game* game = GameNamed([name substringToIndex:slash.location].UTF8String);
      const fs::path inside = [name substringFromIndex:slash.location + 1].UTF8String;
      if (!game || inside.parent_path().filename() != "shareable") {
        continue;
      }
      const fs::path file = GameCaches(*game) / inside;
      std::error_code ec;
      if (fs::exists(file, ec) && [StorePrintOf(name.UTF8String, file, known) isEqual:theirs[name]]) {
        merged[seen] = theirs[name];
        continue;
      }
      if (!idle([] {})) {
        save_notes();
        return problem;
      }
      const fs::path copy = fs::path(NSTemporaryDirectory().fileSystemRepresentation) / "sync-store";
      if (const std::string failed = CopyCoordinated(In(In(In(cloud.root, id), @"Shaders"), name), [NSURL fileURLWithPath:Str(copy.string())]);
          !failed.empty()) {
        fail(failed);
        continue;
      }
      const std::vector<uint8_t> incoming = ReadWhole(copy);
      fs::remove(copy, ec);
      if (![StoreText(StorePrint(incoming)) isEqual:theirs[name]]) {
        continue;  // the list and the file are from two moments; next time
      }
      const std::vector<uint8_t> have = ReadWhole(file);
      const StoreMerge result = MergeStore(have, incoming);
      bool done = result.usable && result.added == 0;
      if (result.added) {
        fs::create_directories(file.parent_path(), ec);
        const fs::path making = file.string() + ".sync";
        std::ofstream(making, std::ios::binary | std::ios::trunc)
            .write(reinterpret_cast<const char*>(result.merged.data()), std::streamsize(result.merged.size()));
        if (fs::file_size(making, ec) == result.merged.size()) {
          // The driver adds to the file while a game runs: put in place only while none does, over what was read.
          idle([&] {
            std::error_code gone;
            const uintmax_t size = fs::file_size(file, gone);
            if ((gone ? 0 : size) == have.size()) {
              fs::rename(making, file, gone);
              done = !gone;
            }
          });
        }
        std::error_code left;
        fs::remove(making, left);
        shaders += done ? result.added : 0;
      }
      if (done || !result.usable) {  // another driver version's: asked for again once it changes
        merged[seen] = theirs[name];
      }
    }
  }
  save_notes();

  // Now this device's own.
  NSMutableDictionary* sent = part(@"sent");
  NSDictionary<NSString*, NSString*>* covers_here = CoversHere();
  for (NSString* name in covers_here) {
    NSString* path = [@"Covers/" stringByAppendingString:name];
    if (![sent[path] isEqual:covers_here[name]]) {
      const std::string failed = CopyCoordinated([NSURL fileURLWithPath:Str((CoversFolder() / name.UTF8String).string())], In(mine, path));
      if (failed.empty()) {
        sent[path] = covers_here[name];
      }
      fail(failed);
    }
  }
  NSMutableDictionary* pictures = [NSMutableDictionary dictionary];
  for (const Game* game : AllGames()) {
    NSURL* folder = AchievementPictures(*game);
    NSArray<NSString*>* names = [Files() contentsOfDirectoryAtPath:folder.path error:nil];
    if (!names.count) {
      continue;
    }
    NSString* path = [@"Achievements/" stringByAppendingString:Str(game->id)];
    bool complete = true;
    if (![sent[path] isEqual:@(names.count)]) {
      for (NSString* name in names) {
        const std::string failed = CopyCoordinated(In(folder, name), In(In(mine, path), name));
        complete &= failed.empty();
        fail(failed);
      }
      if (complete) {
        sent[path] = @(names.count);
      }
    }
    if (complete) {
      pictures[Str(game->id)] = names;
    }
  }
  NSMutableDictionary* stores = [NSMutableDictionary dictionary];
  NSDictionary* mains = ![main isEqual:me] ? Dictionary(states[main][@"shaders"]) : @{};
  for (const auto& [name, file] : StoresHere()) {
    NSString* print = StorePrintOf(name, file, known);
    NSString* path = [@"Shaders/" stringByAppendingString:Str(name)];
    if (!print || [mains[Str(name)] isEqual:print]) {
      continue;  // the main device has exactly these
    }
    if (![sent[path] isEqual:print]) {
      if (!plenty) {
        continue;
      }
      if (!idle([] {})) {
        break;
      }
      const std::string failed = CopyCoordinated([NSURL fileURLWithPath:Str(file.string())], In(mine, path));
      if (!failed.empty()) {
        fail(failed);
        continue;
      }
      sent[path] = print;
    }
    stores[Str(name)] = print;
  }
  save_notes();

  NSDictionary* state = @{
    @"format" : @1, @"settings" : SettingsHere(), @"achievements" : AchievementsHere(), @"play" : PlayHere(),
    @"covers" : covers_here, @"pictures" : pictures, @"shaders" : stores,
    @"backups" : BackupsForOthers(*own_marks),
  };
  if (![state isEqual:Dictionary(notes[@"state"])]) {
    const std::string failed = WriteCoordinated(PlistData(state), In(mine, @"state.plist"));
    if (failed.empty()) {
      notes[@"state"] = state;
      save_notes();
    }
    fail(failed);
  }
  Log(std::format("sync: {} settings, {} games' achievements, {} covers and {} shader entries taken; {} stores here{}{}", settings,
                  unlocked, covers, shaders, stores.count, plenty ? "" : ", no shaders on this network", problem.empty() ? "" : "; " + problem));
  return problem;
}

}  // namespace xenith
