#import "backups_elsewhere.h"

#include <algorithm>
#include <map>
#include <memory>
#include <set>

#import "cloud_sync.h"
#import "dialogs.h"
#import "emulators.h"
#import "game_facts.h"
#import "host.h"
#import "sent_marks.h"
#import "switch_games.h"

namespace xenith {

NSNotificationName const ElsewhereChanged = @"XenithElsewhereChanged";

struct OwnMark {
  SentMark mark;
  std::string title, console, into, name;
  std::vector<std::string> paths;  // where it was copied from, when nothing better is known
};
struct OwnMarks {
  std::vector<OwnMark> marks;
  NSDictionary* drives;
};

namespace {

NSString* const kElsewhere = @"BackupsElsewhere";  // {device: {name, backups: {drives, games}}}

std::string T(id value) { return [value isKindOfClass:NSString.class] ? [value UTF8String] : ""; }
double N(id value) { return [value isKindOfClass:NSNumber.class] ? [value doubleValue] : 0; }
NSDictionary* D(id value) { return [value isKindOfClass:NSDictionary.class] ? value : @{}; }

// A list from the cloud names files on the player's drive, never a way out of its folders.
bool PlainPath(const std::string& path) {
  if (path.empty() || path.front() == '/') {
    return false;
  }
  for (size_t at = 0; at <= path.size();) {
    const size_t end = std::min(path.find('/', at), path.size());
    const std::string part = path.substr(at, end - at);
    if (part.empty() || part == "." || part == "..") {
      return false;
    }
    at = end + 1;
  }
  return true;
}

// A PS Vita or ScummVM game lies on the drive as a folder of many files, which the import does not take.
bool ComesBack(const Source& from, const std::string& console) {
  if (!from.into.empty()) {
    return true;
  }
  const std::string folder = from.paths.front().substr(0, from.paths.front().rfind('/') + 1);
  return console != "vita" && console != "scummvm" &&
         std::ranges::all_of(from.paths, [&](const std::string& path) { return path.substr(0, path.rfind('/') + 1) == folder; });
}

ElsewhereLook g_look = ElsewhereLook::Done;
int g_look_run = 0;
double g_look_began = 0;

bool IsTitleId(const std::string& text) {
  return text.size() == 16 && std::ranges::all_of(text, [](unsigned char c) { return std::isxdigit(c); });
}

std::vector<ElsewhereBackup> All() {
  std::vector<ElsewhereBackup> all;
  NSDictionary* devices = D([NSUserDefaults.standardUserDefaults dictionaryForKey:kElsewhere]);
  for (NSString* device in [devices.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    NSDictionary *backups = D(D(devices[device])[@"backups"]), *drives = D(backups[@"drives"]), *games = D(backups[@"games"]);
    for (NSString* game in games) {
      NSDictionary* one = D(games[game]);
      NSString* id = [one[@"drive"] isKindOfClass:NSString.class] ? one[@"drive"] : @"";
      NSDictionary* drive = D(drives[id]);
      ElsewhereBackup backup{.game = game.UTF8String, .title = T(one[@"title"]), .console = T(one[@"console"]),
                             .drive = {T(id), T(drive[@"name"]), T(drive[@"host"]), T(drive[@"user"])},
                             .from = {.drive = T(id), .share = T(one[@"share"]), .into = T(one[@"into"]), .count = size_t(N(one[@"files"]))},
                             .size = uint64_t(N(one[@"size"])), .when = N(one[@"when"]), .device = T(D(devices[device])[@"name"])};
      for (NSString* path in [one[@"paths"] isKindOfClass:NSArray.class] ? one[@"paths"] : @[]) {
        backup.from.paths.push_back(T(path));
      }
      if (backup.drive.host.empty() || backup.from.paths.empty() || !std::ranges::all_of(backup.from.paths, PlainPath) ||
          (!backup.from.into.empty() && (!IsTitleId(backup.from.into) || backup.from.paths.size() != 1)) || !ComesBack(backup.from, backup.console)) {
        continue;
      }
      all.push_back(std::move(backup));
    }
  }
  return all;
}

}  // namespace

std::shared_ptr<OwnMarks> OwnBackupMarks(bool with_user) {
  auto own = std::make_shared<OwnMarks>();
  NSMutableDictionary* drives = [NSMutableDictionary dictionary];
  std::set<std::string> games;
  for (const SentMark& mark : SentMarks()) {
    const Drive* drive = DriveNamed(mark.drive);
    if (!drive || mark.Lost() || games.contains(mark.game)) {
      continue;
    }
    const Game* game = LibraryGame(mark.game);
    OwnMark one{.mark = mark, .title = game ? game->title : mark.title, .console = game ? game->console : ""};
    if (one.title.empty()) {
      continue;
    }
    const Source source = SourceOf(mark.game);
    // By its ID: the Switch part may not have named its games yet.
    if (const std::string front = "switch-"; mark.game.starts_with(front) && IsTitleId(mark.game.substr(front.size()))) {
      one.into = mark.game.substr(front.size());
      std::ranges::transform(one.into, one.into.begin(), [](unsigned char c) { return char(std::toupper(c)); });  // as its folder is called
      one.name = game ? NameOnDrive(*game) : CleanName(one.title + " [" + one.into + "]");
      one.console = one.console.empty() ? "switch" : one.console;
    } else if (source.drive == mark.drive && source.share == mark.share) {
      one.paths = source.paths;
    }
    games.insert(mark.game);
    drives[Str(drive->id)] = @{@"name" : Str(drive->name), @"host" : Str(drive->host), @"user" : with_user ? Str(drive->user) : @""};
    own->marks.push_back(std::move(one));
  }
  own->drives = drives;
  return own;
}

NSDictionary* BackupsForOthers(const OwnMarks& own) {
  NSMutableDictionary *games = [NSMutableDictionary dictionary], *drives = [NSMutableDictionary dictionary];
  for (const OwnMark& one : own.marks) {
    const std::vector<KeptFile> files = MarkFiles(one.mark);
    uint64_t size = 0;
    for (const KeptFile& file : files) {
      size += file.size == kAnySize ? 0 : file.size;
    }
    NSMutableArray* paths = [NSMutableArray array];
    if (!one.into.empty()) {
      [paths addObject:Str(FolderOf(one.mark, one.name))];
    } else if (!one.paths.empty()) {
      for (const std::string& path : one.paths) {
        [paths addObject:Str(path)];
      }
    } else {
      for (const KeptFile& file : files) {
        [paths addObject:Str(file.path)];
      }
    }
    if (!paths.count) {
      continue;
    }
    drives[Str(one.mark.drive)] = own.drives[Str(one.mark.drive)];
    games[Str(one.mark.game)] = @{
      @"title" : Str(one.title), @"console" : Str(one.console), @"drive" : Str(one.mark.drive), @"share" : Str(one.mark.share), @"paths" : paths,
      @"into" : Str(one.into), @"files" : @(files.size()), @"size" : @(size), @"when" : @(one.mark.when),
    };
  }
  return @{@"drives" : drives, @"games" : games};
}

void KeepBackupsOfOthers(NSDictionary<NSString*, NSDictionary*>* fresh, NSSet<NSString*>* devices) {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  NSDictionary* before = D([defaults dictionaryForKey:kElsewhere]);
  NSMutableDictionary* now = [before mutableCopy];
  for (NSString* device in before) {
    if (![devices containsObject:device]) {
      [now removeObjectForKey:device];
    }
  }
  [now addEntriesFromDictionary:fresh];
  if (![now isEqual:before]) {
    [defaults setObject:now forKey:kElsewhere];
    [NSNotificationCenter.defaultCenter postNotificationName:ElsewhereChanged object:nil];
  }
}

ElsewhereLook LookOfBackups() { return g_look; }

int DevicesWithBackups() {
  int count = 0;
  NSDictionary* devices = D([NSUserDefaults.standardUserDefaults dictionaryForKey:kElsewhere]);
  for (NSString* device in devices) {
    count += D(D(D(devices[device])[@"backups"])[@"games"]).count != 0;
  }
  return count;
}

void LookForBackups() {
  const double now = NSProcessInfo.processInfo.systemUptime;
  if (GameIsRunning() || EmulatedGameRunning() || (g_look == ElsewhereLook::Looking && now - g_look_began < 60)) {
    return;  // after a minute it is asked again: a file of the cloud may never come
  }
  g_look = ElsewhereLook::Looking;
  g_look_began = now;
  const int run = ++g_look_run;
  [NSNotificationCenter.defaultCenter postNotificationName:ElsewhereChanged object:nil];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    const Cloud cloud = OpenCloud();
    NSMutableDictionary<NSString*, NSDictionary*>* fresh = [NSMutableDictionary dictionary];
    NSMutableSet<NSString*>* devices = [NSMutableSet set];
    std::string told;
    bool failed = false;
    if (cloud.root) {
      NSError* problem = nil;
      for (NSURL* folder in [NSFileManager.defaultManager contentsOfDirectoryAtURL:cloud.root includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:&problem]) {
        NSString* id = folder.lastPathComponent;
        if ([id isEqual:DeviceID()] || ![[NSUUID alloc] initWithUUIDString:id]) {
          continue;
        }
        [devices addObject:id];
        bool unreadable = false, nameless = false;
        NSData* data = ReadCoordinated([folder URLByAppendingPathComponent:@"state.plist"], unreadable);
        NSDictionary* state = data ? D([NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil]) : @{};
        NSData* card = ReadCoordinated([folder URLByAppendingPathComponent:@"device.json"], nameless);
        NSString* name = card ? D([NSJSONSerialization JSONObjectWithData:card options:0 error:nil])[@"name"] : nil;
        name = [name isKindOfClass:NSString.class] ? name : @"another device";
        failed |= unreadable;
        if (state[@"backups"]) {
          fresh[id] = @{@"name" : name, @"backups" : D(state[@"backups"])};
        }
        told += "; " + T(name) + (unreadable ? ": could not be read" : state[@"backups"] ? ": " + std::to_string(D(D(state[@"backups"])[@"games"]).count) + " games" : ": no list yet");
      }
      failed |= problem != nil;
    }
    const bool there = cloud.root != nil, wanted = cloud.kind != CloudKind::None;
    CloseCloud(cloud);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (there && !failed) {
        KeepBackupsOfOthers(fresh, devices);
      } else if (fresh.count) {
        NSMutableSet* all = [NSMutableSet setWithArray:D([NSUserDefaults.standardUserDefaults dictionaryForKey:kElsewhere]).allKeys];
        [all addObjectsFromArray:fresh.allKeys];
        KeepBackupsOfOthers(fresh, all);
      }
      Log("backups elsewhere: " + (there ? std::to_string(devices.count) + " other devices" + told : std::string("no cloud")) + ", in " +
          std::to_string(int(NSProcessInfo.processInfo.systemUptime - now)) + " s; " + std::to_string(GamesElsewhere().size()) + " to get here");
      if (run == g_look_run) {
        g_look = there && !failed ? ElsewhereLook::Done : wanted ? ElsewhereLook::Failed : ElsewhereLook::NoCloud;
      }
      [NSNotificationCenter.defaultCenter postNotificationName:ElsewhereChanged object:nil];
    });
  });
}

std::optional<Drive> DriveHere(const Drive& elsewhere) {
  if (const Drive* same = DriveNamed(elsewhere.id)) {
    return *same;
  }
  for (const Drive& drive : Drives()) {
    if ([Str(drive.host) caseInsensitiveCompare:Str(elsewhere.host)] == NSOrderedSame) {
      return drive;
    }
  }
  return std::nullopt;
}

std::optional<ElsewhereBackup> BackupElsewhere(const std::string& game) {
  std::optional<ElsewhereBackup> best;  // on a drive that is known here, before one that is not; then the last one
  for (ElsewhereBackup& one : All()) {
    if (one.game == game && (!best || std::pair(DriveHere(one.drive).has_value(), one.when) > std::pair(DriveHere(best->drive).has_value(), best->when))) {
      best = std::move(one);
    }
  }
  return best;
}

std::vector<ElsewhereBackup> GamesElsewhere() {
  std::map<std::string, bool> here;  // the games of the library, and whether their files are here
  for (const Facts& facts : LibraryFacts()) {
    here[facts.id] = facts.ready;
  }
  // An emulator's game may have another ID here, as that comes from its file's place: known by the file on the drive too.
  std::set<std::string> taken;
  for (const auto& [game, ready] : here) {
    if (!ready || !game.starts_with("emu-")) {
      continue;
    }
    const Source source = SourceOf(game);
    for (const std::string& path : source.paths) {
      taken.insert(source.drive + "\n" + source.share + "\n" + path);
    }
    for (const SentMark& mark : SentMarksOf(game)) {
      for (const KeptFile& file : MarkFiles(mark)) {
        taken.insert(mark.drive + "\n" + mark.share + "\n" + file.path);
      }
    }
  }
  std::set<std::string> seen;
  std::vector<ElsewhereBackup> all;
  for (const ElsewhereBackup& one : All()) {
    const auto known = here.find(one.game);
    // An emulator's game is in the library only with its file. A port or a Switch game has to be in this Xenith.
    if (!seen.insert(one.game).second || (known != here.end() ? known->second : !one.game.starts_with("emu-"))) {
      continue;
    }
    if (const auto drive = DriveHere(one.drive); drive && one.game.starts_with("emu-") && taken.contains(drive->id + "\n" + one.from.share + "\n" + one.from.paths.front())) {
      continue;
    }
    if (auto best = BackupElsewhere(one.game)) {
      all.push_back(std::move(*best));
    }
  }
  std::ranges::sort(all, [](const ElsewhereBackup& a, const ElsewhereBackup& b) { return [Str(a.title) localizedStandardCompare:Str(b.title)] == NSOrderedAscending; });
  return all;
}

std::vector<Drive> DrivesElsewhere() {
  std::vector<Drive> all;
  for (const ElsewhereBackup& one : All()) {
    if (!DriveHere(one.drive) && !std::ranges::contains(all, one.drive.host, &Drive::host)) {
      all.push_back(one.drive);
    }
  }
  return all;
}

bool GetFromDrive(const ElsewhereBackup& backup) {
  const std::optional<Drive> drive = DriveHere(backup.drive);
  if (!drive) {
    return false;
  }
  Source from = backup.from;
  from.drive = drive->id;
  return GetFrom(from, backup.size);
}

}  // namespace xenith
