#import "downloads.h"

#import <BackgroundTasks/BackgroundTasks.h>
#import <Security/Security.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <filesystem>
#include <format>
#include <fstream>
#include <optional>
#include <set>
#include <sstream>
#include <thread>

#include <sys/stat.h>

#import "archives.h"
#import "backup.h"
#import "dialogs.h"
#import "drive_pages.h"
#import "switch_games.h"
#import "emulators.h"
#include "file_check.h"
#import "game_facts.h"
#import "host.h"
#import "sent_marks.h"
#include "shelf_rules.h"
#import "style.h"

namespace fs = std::filesystem;
using namespace room;

namespace xenith {

NSNotificationName const DownloadsChanged = @"XenithDownloadsChanged";

namespace {

NSString* const kDrives = @"NetworkDrives", * const kSources = @"GameSources", * const kKeychain = @"org.xenith.network-drive";

std::string Text(id value) { return [value isKindOfClass:NSString.class] ? [value UTF8String] : ""; }

// ---- The drives ---

NSDictionary* PasswordQuery(const std::string& drive) {
  return @{(id)kSecClass : (id)kSecClassGenericPassword, (id)kSecAttrService : kKeychain, (id)kSecAttrAccount : Str(drive)};
}

void SetPassword(const std::string& drive, NSString* password) {
  SecItemDelete((CFDictionaryRef)PasswordQuery(drive));
  if (password.length) {
    NSMutableDictionary* item = [PasswordQuery(drive) mutableCopy];
    item[(id)kSecValueData] = [password dataUsingEncoding:NSUTF8StringEncoding];
    item[(id)kSecAttrAccessible] = (id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    if (const OSStatus status = SecItemAdd((CFDictionaryRef)item, nullptr); status != errSecSuccess) {
      Log("network drive: the password could not be kept (" + std::to_string(status) + ")");
    }
  }
}

std::string Password(const std::string& drive) {
  NSMutableDictionary* query = [PasswordQuery(drive) mutableCopy];
  query[(id)kSecReturnData] = @YES;
  CFTypeRef found = nullptr;
  if (SecItemCopyMatching((CFDictionaryRef)query, &found) != errSecSuccess || !found) {
    return "";
  }
  NSData* data = CFBridgingRelease(found);
  return std::string(static_cast<const char*>(data.bytes), data.length);
}

// ---- The queue ---

std::vector<Download> g_items;  // main thread
bool (^g_import)(NSArray<NSURL*>*, ImportFinished);
std::string g_working;             // the one the worker has
std::atomic<int> g_stop{0};        // counts up to have the worker let go of what it does
double g_retry_at = 0;             // the drive did not answer: not before this
int g_retries = 0;
// Automatic Backup's uploads: a drive of theirs that is away holds up nothing the player asked for.
std::atomic<bool> g_auto_allowed{false};
std::string g_auto_why;
double g_auto_retry_at = 0, g_auto_away = 0;
int g_auto_retries = 0;
void (^g_auto_ended)(const std::string&, const DriveResult&);
// Unpacking. It cannot go on where it stopped, so a pause has it wait where it is, as long as nothing else wants the worker.
std::atomic<bool> g_unpack_hold{false}, g_unpack_end{false};
std::map<std::string, std::vector<fs::path>> g_found;  // by download: what of its unpacked files goes to the importer
std::atomic<int> g_import_problems{0};
double g_opened = 0;               // when Xenith began, on the clock of CACurrentMediaTime
id g_background;                   // BGContinuedProcessingTask, iOS 26

fs::path Work(const std::string& id) {
  static const fs::path root = [] {
    NSURL* support = [NSFileManager.defaultManager URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask
                                                 appropriateForURL:nil create:YES error:nil];
    NSURL* folder = [support URLByAppendingPathComponent:@"Downloads" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    [folder setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    return fs::path(folder.fileSystemRepresentation);
  }();
  return root / id;
}
fs::path Finished(const std::string& id) { return DocumentsFolder() / "Downloads" / id; }

Download* Find(const std::string& id) {
  const auto at = std::ranges::find(g_items, id, &Download::id);
  return at == g_items.end() ? nullptr : &*at;
}

NSArray<NSString*>* const kStates = @[ @"waiting", @"waiting", @"paused", @"ready", @"failed", @"done" ];

void Save() {
  NSMutableArray* all = [NSMutableArray array];
  for (const Download& item : g_items) {
    NSMutableArray* paths = [NSMutableArray array];
    for (const std::string& path : item.from.paths) {
      [paths addObject:Str(path)];
    }
    [all addObject:@{@"id" : Str(item.id), @"name" : Str(item.name), @"drive" : Str(item.from.drive), @"share" : Str(item.from.share), @"paths" : paths, @"into" : Str(item.from.into), @"count" : @(item.from.count),
                     @"state" : kStates[NSUInteger(item.state)], @"problem" : Str(item.problem), @"outcome" : Str(item.outcome), @"size" : @(item.size), @"game" : Str(item.game), @"to" : Str(item.to), @"here" : @(item.up() ? item.here : 0), @"byItself" : @(item.by_itself), @"packed" : @(item.packed)}];
  }
  [all writeToFile:Str((Work("queue.plist")).string()) atomically:YES];
}

uint64_t SizeHere(const std::string& id) {
  uint64_t size = 0;
  std::error_code ec;
  for (const fs::path& folder : {Work(id), Finished(id)}) {
    for (const auto& file : fs::recursive_directory_iterator(folder, ec)) {
      size += file.is_regular_file(ec) ? file.file_size(ec) : 0;
    }
  }
  return size;
}

void Load() {
  for (NSDictionary* one in [NSArray arrayWithContentsOfFile:Str(Work("queue.plist").string())]) {
    Download item;
    item.id = Text(one[@"id"]);
    item.name = Text(one[@"name"]);
    item.from = {Text(one[@"drive"]), Text(one[@"share"]), {}};
    item.from.into = Text(one[@"into"]);
    item.from.count = [one[@"count"] unsignedIntegerValue];
    for (NSString* path in one[@"paths"]) {
      item.from.paths.push_back(Text(path));
    }
    const NSUInteger state = [kStates indexOfObject:one[@"state"] ?: @""];
    item.state = state == NSNotFound ? DownloadState::Paused : DownloadState(state);
    if (item.state == DownloadState::Importing) {
      item.state = DownloadState::Waiting;  // its files are complete, so it goes straight to the import
    }
    item.problem = Text(one[@"problem"]);
    item.outcome = Text(one[@"outcome"]);
    item.size = [one[@"size"] unsignedLongLongValue];
    item.game = Text(one[@"game"]);
    item.to = Text(one[@"to"]);
    item.by_itself = [one[@"byItself"] boolValue];
    item.packed = [one[@"packed"] boolValue];
    if (item.packed && item.state != DownloadState::Done && !item.id.empty()) {
      std::error_code ec;
      fs::remove_all(Finished(item.id), ec);  // unpacked again from the archive, which is still here
    }
    if (item.id.empty() || (item.from.paths.empty() && !item.up())) {
      continue;
    }
    item.here = item.up() ? [one[@"here"] unsignedLongLongValue] : item.state == DownloadState::Done ? item.size : SizeHere(item.id);
    g_items.push_back(std::move(item));
  }
}

void Changed(bool save = true) {
  if (save) {
    Save();
  }
  [NSNotificationCenter.defaultCenter postNotificationName:DownloadsChanged object:nil];
}

void Next();

void NextIn(double seconds) {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ Next(); });
}

bool Playing() { return GameIsRunning() || EmulatedGameRunning(); }

// iOS 26 lets a long copy the player started go on in the background, with its progress on the screen.
void UpdateBackground() {
  if (@available(iOS 26.0, *)) {
    const Download* item = Find(g_working);
    BGContinuedProcessingTask* task = g_background;
    static bool registered, asked;
    if (!item) {
      if (task && !BackupWasAskedFor() && std::ranges::none_of(g_items, [](const Download& one) { return one.state == DownloadState::Waiting; })) {
        g_background = nil;
        asked = false;
        [task setTaskCompletedWithSuccess:YES];
      }
      return;
    }
    if (task) {
      task.progress.totalUnitCount = std::max<int64_t>(1, int64_t(item->size + item->unpacked_size));
      task.progress.completedUnitCount = int64_t(std::min(item->here, item->size) + std::min(item->unpacked, item->unpacked_size));
      if (static std::string shown; shown != item->name + (item->unpacking ? "/" : "")) {
        shown = item->name + (item->unpacking ? "/" : "");
        [task updateTitle:item->by_itself ? @"Backing up" : item->unpacking ? @"Unpacking" : @"Copying games" subtitle:Str(item->name)];
      }
      return;
    }
    NSString* identifier = [NSBundle.mainBundle.bundleIdentifier stringByAppendingString:@".downloads"];
    if (!registered) {
      registered = true;
      asked = ![BGTaskScheduler.sharedScheduler registerForTaskWithIdentifier:identifier usingQueue:dispatch_get_main_queue()
                                                                launchHandler:^(BGTask* begun) {
        g_background = begun;
        begun.expirationHandler = ^{
          dispatch_async(dispatch_get_main_queue(), ^{
            BGTask* ending = g_background;
            g_background = nil;
            [ending setTaskCompletedWithSuccess:NO];  // the copy goes on when Xenith is opened again
          });
        };
        UpdateBackground();
      }];
    }
    if (!asked && (!item->by_itself || BackupWasAskedFor()) && UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
      asked = true;  // once per opening of Xenith: a player who stopped it there meant it
      BGContinuedProcessingTaskRequest* request = [[BGContinuedProcessingTaskRequest alloc]
          initWithIdentifier:identifier title:item->by_itself ? @"Backing up" : @"Copying games" subtitle:Str(item->name)];
      request.strategy = BGContinuedProcessingTaskRequestSubmissionStrategyFail;
      NSError* error = nil;
      if (![BGTaskScheduler.sharedScheduler submitTaskRequest:request error:&error]) {
        Log(std::string("downloads: not in the background: ") + (error.localizedDescription.UTF8String ?: ""));
      }
    }
  }
}

bool CopyIsShown() { return g_background != nil; }

struct Result {
  DriveResult drive;
  std::vector<std::string> paths;  // with what a .cue named
  uint64_t size = 0;
  bool packed = false;       // it was an archive
  std::vector<fs::path> found;  // and these are its games, in Finished
  std::vector<KeptFile> kept;    // the files of a folder, as they are on the drive
  std::optional<SentMark> same;  // it was there already, from when the game had another name
};

// On the worker's thread, with the parts of an archive complete in Work: unpacks it, and has its games in Finished when all of
// it went well. The archive stays until they are in the library.
Result UnpackAll(const Download& item, Result result, const std::vector<fs::path>& parts, const std::function<void(uint64_t, uint64_t)>& tell) {
  const fs::path staging = Work(item.id) / "unpacked", to = Finished(item.id);
  std::error_code ec;
  fs::remove_all(staging, ec);  // of a time it was not finished
  fs::remove_all(to, ec);
  result.packed = true;
  auto told = std::chrono::steady_clock::time_point();
  UnpackedGames games = UnpackGames(parts, staging, [&](uint64_t done, uint64_t whole) {
    if (const auto now = std::chrono::steady_clock::now(); now - told > std::chrono::milliseconds(400)) {
      told = now;
      tell(done, whole);
    }
    while ((g_unpack_hold || Playing()) && !g_unpack_end) {
      std::this_thread::sleep_for(std::chrono::milliseconds(200));
    }
    return !g_unpack_end;
  });
  if (!games.result) {
    const bool stopped = games.result.problem == UnpackProblem::Stopped;
    result.drive = {stopped ? DriveProblem::Stopped : DriveProblem::Local, games.result.text};
    if (!stopped) {
      result.drive.text += " The archive was kept.";
    }
    if (games.result.problem == UnpackProblem::Damaged) {
      fs::remove(Work(item.id) / ".complete", ec);  // the next try looks whether the drive has a better one
    }
    return result;
  }
  fs::create_directories(to.parent_path(), ec);
  fs::rename(staging, to, ec);
  if (ec) {
    fs::remove_all(staging, ec);
    result.drive = {DriveProblem::Local, "This phone could not move the unpacked files. The archive was kept."};
    return result;
  }
  for (const fs::path& file : games.files) {
    result.found.push_back(to / file.lexically_relative(staging));
  }
  result.drive = {};
  return result;
}

// Every file below a folder of the drive, each named by its path in there.
DriveResult ListAll(NetDrive& drive, const std::string& folder, const std::string& below, std::vector<RemoteFile>& files, const std::function<bool()>& going, int depth = 0) {
  std::vector<RemoteFile> inside;
  if (const DriveResult result = drive.List(below.empty() ? folder : folder + "/" + below, inside); !result) {
    return result;
  }
  for (RemoteFile& file : inside) {
    if (!going()) {
      return {DriveProblem::Stopped, ""};
    }
    if (file.name.empty() || file.name == ".." || file.name.find('/') != std::string::npos) {
      continue;
    }
    file.name = below.empty() ? file.name : below + "/" + file.name;
    if (!file.folder) {
      files.push_back(std::move(file));
    } else if (depth < 32) {
      if (const DriveResult result = ListAll(drive, folder, file.name, files, going, depth + 1); !result) {
        return result;
      }
    }
  }
  return {};
}

// On the worker's thread. Copies every file of one download into its folder.
Result CopyAll(const Download& item, const DriveLogin& login, int stop, const std::function<void(uint64_t, uint64_t, double)>& tell,
               const std::function<void(uint64_t, uint64_t)>& tell_unpacking) {
  Result result{.paths = item.from.paths};
  const fs::path folder = Work(item.id);
  std::error_code ec;
  fs::create_directories(folder, ec);
  if (std::ifstream complete(folder / ".complete"); complete) {  // an archive that is all here: the drive is not needed
    std::vector<fs::path> parts;
    for (std::string name; std::getline(complete, name);) {
      parts.push_back(folder / name);
      result.size += fs::file_size(parts.back(), ec);
      ec ? parts.clear() : void();
    }
    complete.close();
    if (!parts.empty()) {
      return UnpackAll(item, std::move(result), parts, tell_unpacking);
    }
    result.size = 0;
  }
  NetDrive drive;
  if (result.drive = drive.Open(login, item.from.share); !result.drive) {
    return result;
  }
  std::vector<std::string> paths = result.paths;  // also an archive's other parts, which the download itself does not keep
  const std::string face = fs::path(paths.front()).filename().string();
  const bool archive = paths.size() == 1 && IsArchiveName(face);
  if (archive) {
    const fs::path place = fs::path(paths.front()).parent_path();
    std::vector<RemoteFile> beside;
    if (result.drive = drive.List(place.string(), beside); !result.drive) {
      return result;
    }
    std::vector<std::string> names;
    for (const RemoteFile& file : beside) {
      if (!file.folder) {
        names.push_back(file.name);
      }
    }
    const ArchiveSet set = PartsOf(face, names);
    if (!set.missing.empty()) {
      result.drive = {DriveProblem::Missing, "The archive has several parts, and " + set.missing + " is not on the drive."};
      return result;
    }
    paths.clear();
    for (const std::string& name : set.parts) {
      paths.push_back((place / name).string());
    }
  }
  // How large it is, and what belongs to it.
  std::vector<RemoteFile> files;
  uint64_t whole = 0;
  const auto look = [&](const std::string& path) {
    RemoteFile file;
    result.drive = drive.Look(path, file);
    whole += file.size;
    files.push_back(std::move(file));
    return bool(result.drive);
  };
  if (const std::string& into = item.from.into; !into.empty()) {
    const std::string top = paths.front();
    if (result.drive = ListAll(drive, top, "", files, [stop] { return g_stop.load() == stop && !Playing(); }); !result.drive) {
      return result;
    }
    if (files.empty() || files.size() < item.from.count) {
      result.drive = {DriveProblem::Missing, "Only " + std::to_string(files.size()) + " of the game's " + std::to_string(item.from.count) + " files are on the drive."};
      return result;
    }
    paths.clear();
    for (RemoteFile& file : files) {
      paths.push_back(top + "/" + file.name);
      result.kept.push_back({paths.back(), file.size});
      whole += file.size;
      file.name = into + "/" + file.name;
      fs::create_directories((folder / file.name).parent_path(), ec);
    }
  } else {
    for (const std::string& path : std::vector(paths)) {
      if (!look(path)) {
        return result;
      }
    }
  }
  const auto stamp_of = [](const RemoteFile& file) { return std::to_string(file.size) + " " + std::to_string(file.changed); };
  // The stamp says which file of the drive this one is. An archive's stays, as it may have to be compared again.
  const auto is_here = [&](const RemoteFile& file) {
    std::error_code no;
    if (!fs::exists(folder / file.name, no) || fs::file_size(folder / file.name, no) != file.size) {
      return false;
    }
    std::string marked;
    std::getline(std::ifstream(folder / (file.name + ".stamp")), marked);
    return !archive || marked == stamp_of(file);
  };
  // What an archive will need, from its list on the drive: one that cannot be unpacked, or for which there is no room, is not
  // copied at all. A list that cannot be read now is no reason against it.
  const bool will_unpack = archive && (files.size() > 1 || WillBeUnpacked(face, whole));
  if (will_unpack && !std::ranges::all_of(files, is_here)) {
    DriveArchive there(drive, login, item.from.share, paths, files, [stop] { return g_stop.load() == stop && !Playing(); });
    PackedList list;
    const UnpackResult looked = ListArchive(there.Parts(), list);
    if (g_stop.load() != stop) {
      result.drive = {DriveProblem::Stopped, ""};
      return result;
    }
    if (!looked && !there.Failed() && looked.problem != UnpackProblem::Source) {
      result.drive = {DriveProblem::Local, looked.text + " It was not copied."};
      return result;
    }
    if (there.Lost() && !(result.drive = drive.Open(login, item.from.share))) {
      return result;
    }
    if (looked) {
      uint64_t have = 0;
      for (const RemoteFile& file : files) {
        std::error_code no;
        const uint64_t part = is_here(file) ? file.size : fs::file_size(folder / (file.name + ".part"), no);
        have += no ? 0 : std::min(part, file.size);
      }
      const uint64_t need = whole - have + list.bytes + kRoomToKeep, free = fs::space(folder, ec).available;
      if (!ec && free < need) {
        result.drive = {DriveProblem::Local, std::string("This phone needs ") + ByteText(need - free).UTF8String + " more free space: the archive has " + ByteText(whole).UTF8String +
                                                 ", and its games " + ByteText(list.bytes).UTF8String + "."};
        return result;
      }
      tell_unpacking(0, list.bytes);
    }
  }
  uint64_t before = 0;
  auto told = std::chrono::steady_clock::now();
  uint64_t told_at = 0;
  double speed = 0;
  bool begun = false;
  for (size_t i = 0; i < files.size(); ++i) {
    const std::string name = files[i].name;
    const fs::path part = folder / (name + ".part"), done = folder / name;
    if (is_here(files[i])) {
      before += files[i].size;
    } else {
      struct stat info {};
      const uint64_t have = stat(part.c_str(), &info) == 0 ? uint64_t(info.st_size) : 0;
      const uint64_t need = whole - before - std::min(have, whole - before), free = fs::space(folder, ec).available;
      if (!ec && free < need + 1'000'000'000) {
        result.drive = {DriveProblem::Local, std::string("This phone needs ") + ByteText(need + 1'000'000'000 - free).UTF8String + " more free space for it."};
        return result;
      }
      // A file under the same name that is another one now begins again.
      const fs::path stamp = folder / (name + ".stamp");
      const std::string mark = stamp_of(files[i]);
      std::string marked;
      std::getline(std::ifstream(stamp), marked);
      if (marked != mark) {
        fs::remove(part, ec);
        std::ofstream(stamp) << mark;
      }
      result.drive = drive.Copy(paths[i], files[i], part, [&](uint64_t here) {
        const auto now = std::chrono::steady_clock::now();
        const double seconds = std::chrono::duration<double>(now - told).count();
        if (!begun || seconds >= 0.4) {
          if (begun) {
            const double fresh = double(before + here - std::min(told_at, before + here)) / seconds;
            speed = speed > 0 ? speed * 0.7 + fresh * 0.3 : fresh;
          }
          begun = true;
          told = now;
          told_at = before + here;
          tell(told_at, whole, speed);
        }
        return g_stop.load() == stop && !Playing();
      });
      if (!result.drive) {
        return result;
      }
      fs::rename(part, done, ec);
      if (!archive) {
        fs::remove(stamp, ec);
      }
      before += files[i].size;
    }
    // The other files of a disc made of several.
    std::string ending = fs::path(name).extension().string();
    std::ranges::transform(ending, ending.begin(), [](unsigned char c) { return char(std::tolower(c)); });
    if (ending == ".cue" || ending == ".m3u" || ending == ".gdi") {
      std::ifstream in(done);
      std::stringstream text;
      text << in.rdbuf();
      for (const std::string& other : FilesNamedIn(text.str(), ending)) {
        const std::string path = (fs::path(paths[i]).parent_path() / other).string();
        if (std::ranges::find(paths, path) == paths.end()) {
          paths.push_back(path);
          result.paths.push_back(path);
          if (!look(path)) {
            result.drive.text = "The disc needs " + other + ", which is not on the drive.";
            return result;
          }
        }
      }
    }
  }
  result.size = whole;
  if (archive && (files.size() > 1 || HasToBeUnpacked(folder / files.front().name))) {
    std::vector<fs::path> parts;
    std::ofstream complete(folder / ".complete");
    for (const RemoteFile& file : files) {
      complete << file.name << "\n";
      parts.push_back(folder / file.name);
    }
    complete.close();
    return UnpackAll(item, std::move(result), parts, tell_unpacking);
  }
  // Complete: to where the import finds it.
  const fs::path to = Finished(item.id);
  fs::create_directories(to, ec);
  if (!item.from.into.empty()) {
    fs::remove_all(to / item.from.into, ec);
    fs::rename(folder / item.from.into, to / item.from.into, ec);
    if (ec) {
      result.drive = {DriveProblem::Local, "This phone could not move the finished files."};
      return result;
    }
    fs::remove_all(folder, ec);
    return result;
  }
  for (const RemoteFile& file : files) {
    fs::rename(folder / file.name, to / file.name, ec);
    if (ec) {
      result.drive = {DriveProblem::Local, "This phone could not move the finished file."};
      return result;
    }
  }
  fs::remove_all(folder, ec);
  return result;
}

// The other way of CopyAll. `paths` in the result: what is on the drive now.
Result SendAll(const Download& item, const std::vector<fs::path>& game, const std::string& name, const DriveLogin& login, int stop,
               const std::vector<SentMark>& others, const std::function<void(uint64_t, uint64_t, double)>& tell,
               const std::function<void(const std::string&)>& doing) {
  Result result;
  const std::vector<FileToSend> files = FilesToSend(game, item.to, name);
  for (const FileToSend& file : files) {
    result.size += file.size;
    result.paths.push_back(file.path);
  }
  if (files.empty()) {
    result.drive = {DriveProblem::Local, "Its files are no longer on this phone."};
    return result;
  }
  const auto going = [&] { return g_stop.load() == stop && !Playing() && (!item.by_itself || g_auto_allowed); };
  // Reading a whole game takes a while: says how far it is, for each percent.
  uint64_t read = 0;
  int shown = -1;
  const auto reading = [&](const char* what) {
    read = 0;
    shown = -1;
    return [&, what](uint64_t size) {
      read += size;
      if (const int percent = result.size ? int(std::min<uint64_t>(100, read * 100 / result.size)) : 0; percent != shown) {
        shown = percent;
        doing(std::format("{}  ·  {}%", what, percent));
      }
    };
  };
  // An emulator's game that was renamed is a new one to Xenith, but its files are on the drive.
  if (item.by_itself && !item.here) {
    DriveLine line(login, item.from.share, going);
    std::vector<std::vector<KeptFile>> known;
    for (const SentMark& other : others) {
      known.push_back(MarkFiles(other));
    }
    // All at once: most Xbox 360 discs have one of three sizes, and the game was read again for each of that size.
    size_t which = 0;
    if (const std::vector<KeptFile> same = SameFilesThere(line, game, known, &which, reading("Checking the game")); !same.empty()) {
      result.same = others[which];
      result.paths.clear();
      for (const KeptFile& file : same) {
        result.paths.push_back(file.path);
      }
      SentMark mark = others[which];
      mark.game = item.game;
      KeepMarkFiles(mark, same);
      return result;
    }
    if (!going()) {
      result.drive = {DriveProblem::Stopped, ""};
      return result;
    }
  }
  // Only now: a drive may close a connection on which nothing was asked for a while.
  doing("");
  NetDrive drive;
  if (result.drive = drive.Open(login, item.from.share); !result.drive) {
    return result;
  }
  // What is there already, and whether the rest fits, before the first byte goes.
  std::vector<bool> there(files.size());
  uint64_t before = 0, begun = 0;
  std::set<std::string> folders;
  for (size_t i = 0; i < files.size(); ++i) {
    if (!going()) {
      result.drive = {DriveProblem::Stopped, ""};
      return result;
    }
    RemoteFile file;
    result.drive = drive.Look(files[i].path, file);
    if (result.drive && !file.folder && file.size == files[i].size) {
      if (item.by_itself && !item.here) {  // not sent by this one: it may be another game of that name and size
        DriveLine line(login, item.from.share, going);
        std::string its;
        if (result.drive = line.HashThere(files[i].path, file, its, reading("Comparing with the drive")); !result.drive) {
          return result;
        }
        if (its != KeptHashOf(files[i].file, going)) {
          result.drive = going() ? DriveResult{DriveProblem::Exists, "The drive has another " + file.name + " in this folder. It was left as it is."}
                                 : DriveResult{DriveProblem::Stopped, ""};
          return result;
        }
      }
      there[i] = true;
      before += file.size;
      continue;
    }
    if (result.drive) {
      result.drive = {DriveProblem::Exists, "The drive has another " + file.name + " in this folder. It was left as it is; choose another folder."};
      return result;
    }
    if (result.drive.problem != DriveProblem::Missing) {
      return result;
    }
    folders.insert(fs::path(files[i].path).parent_path().string());
    if (files.size() < 20 && drive.Look(PartName(files[i].file, files[i].path), file)) {
      begun += std::min(file.size, files[i].size);
    }
  }
  const uint64_t need = result.size - before - begun;
  uint64_t free = 0;
  if (NetDrive::Free(login, item.from.share, free) && free > 0 && free < need) {
    result.drive = {DriveProblem::Full, std::string("The drive needs ") + ByteText(need - free).UTF8String + " more free space for it."};
    return result;
  }
  for (const std::string& folder : folders) {
    if (result.drive = drive.MakeFolder(folder); !result.drive) {
      return result;
    }
  }
  auto told = std::chrono::steady_clock::now();
  uint64_t told_at = 0;
  double speed = 0;
  bool first = true;
  for (size_t i = 0; i < files.size(); ++i) {
    if (there[i]) {
      continue;
    }
    result.drive = drive.Send(files[i].file, files[i].path, [&](uint64_t here) {
      const auto now = std::chrono::steady_clock::now();
      const double seconds = std::chrono::duration<double>(now - told).count();
      if (first || seconds >= 0.4) {
        if (!first) {
          const double fresh = double(before + here - std::min(told_at, before + here)) / seconds;
          speed = speed > 0 ? speed * 0.7 + fresh * 0.3 : fresh;
        }
        first = false;
        told = now;
        told_at = before + here;
        tell(told_at, result.size, speed);
      }
      return going();
    });
    if (!result.drive) {
      return result;
    }
    before += files[i].size;
  }
  // What was sent, to be able to tell later whether it still is that, also when the game has left this phone.
  std::vector<KeptFile> sent;
  const auto finishing = reading("Finishing");
  for (const FileToSend& file : files) {
    if (!going()) {
      result.drive = {DriveProblem::Stopped, ""};  // the files are found there the next time
      return result;
    }
    sent.push_back({file.path, file.size, KeptHashOf(file.file, going, finishing)});
  }
  KeepMarkFiles({.game = item.game, .drive = item.from.drive, .share = item.from.share, .to = item.to}, sent);
  result.drive = {};
  return result;
}

NSArray<NSURL*>* FilesOf(const std::string& id) {
  NSMutableArray<NSURL*>* files = [NSMutableArray array];
  if (const auto found = g_found.find(id); found != g_found.end()) {
    for (const fs::path& file : found->second) {
      [files addObject:[NSURL fileURLWithPath:Str(file.string())]];
    }
    return files;
  }
  std::error_code ec;
  const Download* item = Find(id);
  const std::string into = item ? item->from.into : "";
  for (const auto& file : fs::directory_iterator(Finished(id), ec)) {
    if (into.empty() ? file.is_regular_file(ec) : file.is_directory(ec) && file.path().filename() == into) {
      [files addObject:[NSURL fileURLWithPath:Str(file.path().string())]];
    }
  }
  return files;
}

// The game is on the drive as well now: it can leave the phone and be fetched again.
void Arrived(Download& item, const Result& result) {
  const std::vector<std::string>& paths = result.paths;
  const std::string to = result.same ? result.same->to : item.to;
  const Drive* drive = DriveNamed(item.from.drive);
  item.state = DownloadState::Done;
  item.outcome = "Now on " + (drive ? drive->name : std::string("the drive")) + ", in " + (to.empty() ? item.from.share : to) + ".";
  Log("upload " + item.game + ": done, " + std::to_string(paths.size()) + " files");
  const Game* game = LibraryGame(item.game);
  // Remembered for the Send Games page, also when the drive is taken off the list. Once for each folder; what was lost
  // on this drive is made good.
  for (const SentMark& old : SentMarksOf(item.game)) {
    if (old.Lost() && old.drive == item.from.drive && old.share == item.from.share && old.to != to) {
      ForgetMark(old);
    }
  }
  KeepMark({.game = item.game, .title = game ? game->title : item.name, .drive = item.from.drive, .name = drive ? drive->name : "", .share = item.from.share,
            .to = to, .when = NSDate.date.timeIntervalSince1970, .found = Found::Fine, .checked = NSDate.date.timeIntervalSince1970});
  if (game && !item.by_itself) {  // Automatic Backup sends them itself, and again after each game
    SendShaders(*game, item.from.drive, item.from.share, to);
  }
  if (!game || IsSwitch(*game)) {
    return;  // SourceOf knows a native Switch game's folder from the mark
  }
  NSMutableArray* all = [NSMutableArray array];
  for (const std::string& path : paths) {
    [all addObject:Str(path)];
  }
  NSMutableDictionary* sources = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kSources] mutableCopy] ?: [NSMutableDictionary dictionary];
  sources[Str(item.game)] = @{@"drive" : Str(item.from.drive), @"share" : Str(item.from.share), @"paths" : all};
  [NSUserDefaults.standardUserDefaults setObject:sources forKey:kSources];
}

bool Complete(const Download& item) {
  std::error_code ec;
  if (item.packed) {
    return g_found.contains(item.id);
  }
  return !item.up() && !fs::exists(Work(item.id), ec) && FilesOf(item.id).count >= item.from.paths.size();
}

void Import(const std::string id) {  // a copy, for the blocks
  Download* item = Find(id);
  if (!item) {
    return;
  }
  // What was unpacked goes again when it did not all get into the library; the archive is then still here.
  const auto drop_unpacked = [id] {
    std::error_code ec;
    fs::remove_all(Finished(id), ec);
    g_found.erase(id);
  };
  // A damaged copy, or one that was damaged on the drive already, is not worth an import.
  for (NSURL* file in FilesOf(id)) {
    if (file.hasDirectoryPath) {
      continue;
    }
    const FileReport report = CheckFile(file.fileSystemRepresentation);
    if (report.state == FileState::Short || report.state == FileState::Broken || report.state == FileState::Empty) {
      item->state = DownloadState::Failed;
      item->problem = (item->packed ? std::string(file.lastPathComponent.UTF8String) + " in the archive is damaged" : std::string("The file on the drive is damaged")) +
                      (report.detail.empty() ? "." : ": " + report.detail + ".") + (item->packed ? " The archive was kept." : "");
      drop_unpacked();
      item->here = item->packed ? item->here : 0;
      Changed();
      Next();
      return;
    }
  }
  item->state = DownloadState::Importing;
  item->here = item->size;
  item->problem.clear();
  g_import_problems = 0;
  const bool begun = !Playing() && g_import && g_import(FilesOf(id), ^(std::vector<std::string> games, NSString* text, bool worked) {
    Download* done = Find(id);
    if (!done) {
      return;
    }
    if (!done->from.into.empty()) {  // the importer names only the games it knows by their discs
      games.clear();
      for (const Game* game : LibraryGames()) {
        if (IsSwitch(*game) && game->title_id == done->from.into && HasSwitchData(*game)) {
          games.push_back(game->id);
        }
      }
      worked = worked && !games.empty();
    }
    // An archive goes only when all that was in it is in the library.
    const bool all = worked && !(done->packed && g_import_problems.load());
    done->state = all ? DownloadState::Done : DownloadState::Failed;
    (all ? done->outcome : done->problem) = Text(text);
    if (done->packed) {
      drop_unpacked();
      if (all) {
        std::error_code ec;
        fs::remove_all(Work(id), ec);
        done->unpacked = done->unpacked_size = 0;
      } else {
        done->problem += " The archive was kept.";
      }
    }
    if (worked) {
      std::error_code ec;
      fs::remove_all(Finished(id), ec);  // what the import has no more use for, such as an install disc
      NSMutableDictionary* sources = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kSources] mutableCopy] ?: [NSMutableDictionary dictionary];
      for (const std::string& game : games) {
        NSMutableOrderedSet* paths = [NSMutableOrderedSet orderedSet];
        NSDictionary* known = sources[Str(game)];
        if ([known[@"drive"] isEqual:Str(done->from.drive)] && [known[@"share"] isEqual:Str(done->from.share)]) {
          [paths addObjectsFromArray:known[@"paths"]];  // the game's other disc
        }
        for (const std::string& path : done->from.paths) {
          [paths addObject:Str(path)];
        }
        sources[Str(game)] = @{@"drive" : Str(done->from.drive), @"share" : Str(done->from.share), @"paths" : paths.array, @"into" : Str(done->from.into), @"count" : @(done->from.count)};
      }
      [NSUserDefaults.standardUserDefaults setObject:sources forKey:kSources];
      for (const std::string& game : games) {  // it was just there, whatever a check said before
        for (SentMark mark : SentMarksOf(game)) {
          if (mark.Lost() && mark.drive == done->from.drive && mark.share == done->from.share) {
            mark.found = Found::Unknown;
            UpdateMark(mark);
          }
        }
      }
    }
    for (const std::string& game : worked ? games : std::vector<std::string>()) {
      FetchShaders(game, done->from.drive, done->from.share, done->from.paths, ^(bool any) {
        if (Download* item = Find(id); any && item && item->state == DownloadState::Done && !item->outcome.ends_with("shaders are back too.")) {
          item->outcome += " Its shaders are back too.";
          Changed();
        }
      });
    }
    Log("download " + done->name + ": " + (all ? "imported" : "not imported: " + done->problem));
    Changed();
    Next();
  });
  if (!begun) {
    item->state = DownloadState::Waiting;
    item->problem = Playing() ? "Will be added after your game." : "Waits for another import.";
    NextIn(3);
  }
  Changed();
}

// Off the list, whatever became of it. The page of Automatic Backup says it, not the queue.
void EndAutomatic(const std::string id, const DriveResult result) {
  const Download* item = Find(id);
  const std::string game = item ? item->game : "";
  std::erase_if(g_items, [&](const Download& one) { return one.id == id; });
  if (!result && result.problem != DriveProblem::Stopped) {
    Log("automatic backup of " + game + ": " + result.text);
  }
  Changed();
  if (g_auto_ended) {
    g_auto_ended(game, result);
  }
  Next();
}

void Next() {
  // What the player asked for goes first; Automatic Backup's take the time that is left.
  const auto asked = std::ranges::find_if(g_items, [](const Download& item) { return item.state == DownloadState::Waiting && !item.by_itself; });
  const double now = CACurrentMediaTime();
  if (!g_working.empty()) {
    if (const Download* working = Find(g_working); working && working->unpacking && working->state == DownloadState::Paused && asked != g_items.end()) {
      g_unpack_end = true;  // the paused one makes room, and unpacks again later
    } else if (working && working->by_itself && asked != g_items.end() && g_retry_at <= now) {
      ++g_stop;
    }
    return;
  }
  if (std::ranges::any_of(g_items, [](const Download& item) { return item.state == DownloadState::Importing; })) {
    return;
  }
  auto at = asked;
  if (at == g_items.end() || (g_retry_at > now && !Complete(*at))) {
    const auto by_itself = std::ranges::find_if(g_items, [](const Download& item) { return item.state == DownloadState::Waiting && item.by_itself; });
    if (by_itself != g_items.end() && g_auto_allowed && g_auto_retry_at <= now && !Playing()) {
      if (at != g_items.end()) {
        NextIn(g_retry_at - now + 0.05);
      }
      at = by_itself;
    } else if (by_itself != g_items.end() && g_auto_allowed && !Playing()) {
      NextIn(g_auto_retry_at - now + 0.05);
    }
  }
  if (at == g_items.end()) {
    UpdateBackground();
    return;
  }
  if (Playing()) {
    if (at->problem != "Goes on after your game.") {
      at->problem = "Goes on after your game.";
      Changed();
    }
    NextIn(3);
    return;
  }
  if (Complete(*at)) {
    Import(at->id);
    return;
  }
  if (const double wait = g_retry_at - now; wait > 0 && !at->by_itself) {
    NextIn(wait + 0.05);
    return;
  }
  const Drive* drive = DriveNamed(at->from.drive);
  if (!drive && at->by_itself) {
    EndAutomatic(at->id, {DriveProblem::Refused, "Its drive is no longer in Xenith."});
    return;
  }
  if (!drive) {
    at->state = DownloadState::Failed;
    at->problem = "Its drive is no longer in Xenith. Add the drive again.";
    Changed();
    NextIn(0);
    return;
  }
  std::vector<fs::path> files;
  std::string name;
  if (at->up()) {
    const Game* game = LibraryGame(at->game);
    if (!game && CACurrentMediaTime() - g_opened < 30) {  // the emulators are still looking for their games
      NextIn(2);
      return;
    }
    files = game ? GameFiles(*game) : std::vector<fs::path>();
    if (files.empty() && at->by_itself) {
      EndAutomatic(at->id, {DriveProblem::Local, "Its files are no longer on this phone."});
      return;
    }
    if (files.empty()) {
      at->state = DownloadState::Failed;
      at->problem = "Its files are no longer on this phone.";
      Changed();
      NextIn(0);
      return;
    }
    name = NameOnDrive(*game);
  }
  at->state = DownloadState::Copying;
  at->problem.clear();
  at->speed = 0;
  at->doing.clear();
  g_working = at->id;
  g_unpack_hold = g_unpack_end = false;
  const Download item = *at;
  const DriveLogin login = LoginFor(*drive);
  const int stop = g_stop.load();
  std::vector<SentMark> others;  // of the same drive
  if (item.by_itself) {
    others = SentMarks();
    std::erase_if(others, [&](const SentMark& one) {
      return one.drive != item.from.drive || one.share != item.from.share || one.game == item.game || one.Lost() || one.copied;
    });
  }
  // Leaving Xenith gives a copy some seconds more, also without a background task.
  UIApplication* app = UIApplication.sharedApplication;
  __block UIBackgroundTaskIdentifier grace = [app beginBackgroundTaskWithName:@"Copy" expirationHandler:^{
    [app endBackgroundTask:grace];
    grace = UIBackgroundTaskInvalid;
  }];
  Changed();
  UpdateBackground();
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    const auto tell = [&item](uint64_t here, uint64_t whole, double speed) {
      const std::string id = item.id;
      dispatch_async(dispatch_get_main_queue(), ^{
        if (Download* now = Find(id); now && g_working == id) {
          now->here = here;
          now->size = whole;
          now->speed = speed;
          now->doing.clear();
          (now->by_itself ? g_auto_retries : g_retries) = 0;
          g_auto_away = now->by_itself ? 0 : g_auto_away;
          UpdateBackground();
          Changed(false);
        }
      });
    };
    const auto doing = [&item](const std::string& what) {
      const std::string id = item.id, text = what;
      dispatch_async(dispatch_get_main_queue(), ^{
        if (Download* now = Find(id); now && g_working == id) {
          now->doing = text;
          now->speed = 0;
          Changed(false);
        }
      });
    };
    const double began = CACurrentMediaTime();
    const auto tell_unpacking = [&item](uint64_t done, uint64_t whole) {
      const std::string id = item.id;
      dispatch_async(dispatch_get_main_queue(), ^{
        if (Download* now = Find(id); now && g_working == id) {
          const bool began = done && !now->unpacking;
          now->unpacking = now->unpacking || done;
          now->unpacked = done;
          now->unpacked_size = whole;
          if (now->unpacking) {
            now->size = now->size ? now->size : SizeHere(id);
            now->here = now->size;
            now->speed = 0;
            now->problem.clear();
          }
          UpdateBackground();
          Changed(began);
        }
      });
    };
    const Result result = item.up() ? SendAll(item, files, name, login, stop, others, tell, doing) : CopyAll(item, login, stop, tell, tell_unpacking);
    if (!result.drive) {
      Log(std::format("{} {}: broke off after {:.0f} s: {}", item.up() ? "upload" : "download", item.up() ? item.game : item.name, CACurrentMediaTime() - began,
                      result.drive.problem == DriveProblem::Stopped ? "something else goes first" : result.drive.text));
    }
    const std::string id = item.id;
    dispatch_async(dispatch_get_main_queue(), ^{
      g_working.clear();
      if (grace != UIBackgroundTaskInvalid) {
        [app endBackgroundTask:grace];
        grace = UIBackgroundTaskInvalid;
      }
      Download* now = Find(id);
      if (!now) {  // removed meanwhile
        std::error_code ec;
        fs::remove_all(Work(id), ec);
        fs::remove_all(Finished(id), ec);
        Next();
        return;
      }
      if (!now->up()) {
        if (!result.kept.empty() && result.drive) {  // what Check My Backups compares with
          now->from.count = result.kept.size();
          for (const Game* game : LibraryGames()) {
            if (IsSwitch(*game) && game->title_id == now->from.into) {
              KeepMarkFiles({.game = game->id, .drive = now->from.drive, .share = now->from.share, .to = fs::path(result.paths.front()).parent_path().string()}, result.kept);
            }
          }
        }
        now->from.paths = result.paths;
        now->packed = result.packed;
      }
      if (!result.found.empty()) {
        g_found[id] = result.found;
      }
      now->speed = 0;
      now->doing.clear();
      now->unpacking = false;
      now->unpacked = 0;
      if (now->state != DownloadState::Copying) {  // paused meanwhile
        Changed();
        Next();
        return;
      }
      switch (result.drive.problem) {
        case DriveProblem::None:
          now->size = now->here = result.size;
          now->state = DownloadState::Waiting;
          if (now->up()) {
            Arrived(*now, result);
          }
          if (now->by_itself) {
            if (result.same && !LibraryGame(result.same->game)) {
              ForgetMark(*result.same);  // the same game under its name from before
            }
            EndAutomatic(id, {});
            return;
          }
          Changed();
          break;
        case DriveProblem::Stopped:
          now->state = DownloadState::Waiting;  // for a game, or another one goes first
          break;
        case DriveProblem::Unreachable: {
          // The drive sleeps, or the phone left the house. Tries again by itself, less and less often.
          const double waits[] = {1, 3, 8, 20, 45};
          now->state = DownloadState::Waiting;
          if (now->by_itself) {
            const double longer[] = {2, 10, 30, 120, 600};
            g_auto_away = g_auto_away ? g_auto_away : NSDate.date.timeIntervalSince1970;
            now->problem = g_auto_retries < 2 ? "" : result.drive.text;
            g_auto_retry_at = CACurrentMediaTime() + longer[std::min(g_auto_retries++, 4)];
            break;
          }
          now->problem = g_retries < 2 ? "" : "The drive does not answer. Xenith keeps trying.";
          g_retry_at = CACurrentMediaTime() + waits[std::min(g_retries++, 4)];
          break;
        }
        case DriveProblem::Changed:
          now->state = DownloadState::Waiting;
          (now->by_itself ? g_auto_retry_at : g_retry_at) = CACurrentMediaTime() + 5;  // it may still be written there
          break;
        default:
          if (now->by_itself) {
            // Another file has the name: a folder of its own, once.
            const std::string own = FolderName(name) + " 2";
            if (result.drive.problem == DriveProblem::Exists && now->to.find(own) == std::string::npos) {
              now->to += (now->to.empty() ? "" : "/") + own + DateName(NSDate.date.timeIntervalSince1970).substr(1);
              now->state = DownloadState::Waiting;
              break;
            }
            EndAutomatic(id, result.drive);
            return;
          }
          now->state = DownloadState::Failed;
          now->problem = result.drive.text;
          Log((now->up() ? "upload " : "download ") + now->name + ": " + now->problem);
      }
      Changed();
      Next();
    });
  });
}

// The unfinished file of one that is taken off the list goes from the drive, if the drive is there.
void ForgetHalf(const Download& item, double after) {
  const Drive* drive = DriveNamed(item.from.drive);
  const Game* game = LibraryGame(item.game);
  if (!drive || !game) {
    return;
  }
  const DriveLogin login = LoginFor(*drive);
  const std::string share = item.from.share, to = item.to;
  const std::string name = NameOnDrive(*game);
  const std::vector<fs::path> files = GameFiles(*game);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(after * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NetDrive drive;
    if (!drive.Open(login, share)) {
      return;
    }
    for (const FileToSend& file : FilesToSend(files, to, name)) {
      const std::string part = PartName(file.file, file.path);
      RemoteFile there;
      if (const DriveResult found = drive.Look(part, there); found) {
        drive.Remove(part);
        return;  // one at a time is sent
      } else if (found.problem != DriveProblem::Missing) {
        return;
      }
    }
  });
}

// The worker lets go; whoever is first then goes on.
void LetGo() {
  ++g_stop;
  g_retry_at = 0;
  g_retries = 0;
}

}  // namespace

// One file goes as it is; a game of several gets a folder of its own there. A native Switch game's data are folders.
std::vector<FileToSend> FilesToSend(const std::vector<fs::path>& files, const std::string& folder, const std::string& name) {
  std::vector<FileToSend> all;
  std::error_code ec;
  const std::string front = folder.empty() ? "" : folder + "/";
  const std::string own = files.size() == 1 && fs::is_regular_file(files.front(), ec) ? front : front + name + "/";
  for (const fs::path& each : files) {
    if (!fs::is_directory(each, ec)) {
      all.push_back({each, own + each.filename().string(), fs::file_size(each, ec)});
      continue;
    }
    for (auto at = fs::recursive_directory_iterator(each, ec); !ec && at != fs::recursive_directory_iterator(); at.increment(ec)) {
      if (at->is_regular_file(ec) && !at->path().filename().string().starts_with(".")) {
        all.push_back({at->path(), own + (each.filename() / at->path().lexically_relative(each)).string(), at->file_size(ec)});
      }
    }
  }
  return all;
}

std::string NameOnDrive(const Game& game) {
  return CleanName(game.title + (IsSwitch(game) && !game.title_id.empty() ? " [" + game.title_id + "]" : ""));
}

std::vector<Drive> Drives() {
  std::vector<Drive> all;
  for (NSDictionary* one in [NSUserDefaults.standardUserDefaults arrayForKey:kDrives]) {
    all.push_back({Text(one[@"id"]), Text(one[@"name"]), Text(one[@"host"]), Text(one[@"user"])});
  }
  return all;
}

const Drive* DriveNamed(const std::string& id) {
  static Drive found;
  for (const Drive& drive : Drives()) {
    if (drive.id == id) {
      found = drive;
      return &found;
    }
  }
  return nullptr;
}

static void StoreDrives(const std::vector<Drive>& drives) {
  NSMutableArray* all = [NSMutableArray array];
  for (const Drive& drive : drives) {
    [all addObject:@{@"id" : Str(drive.id), @"name" : Str(drive.name), @"host" : Str(drive.host), @"user" : Str(drive.user)}];
  }
  [NSUserDefaults.standardUserDefaults setObject:all forKey:kDrives];
}

void SaveDrive(const Drive& drive, NSString* password) {
  std::vector<Drive> all = Drives();
  const auto at = std::ranges::find(all, drive.id, &Drive::id);
  at == all.end() ? all.push_back(drive) : void(*at = drive);
  StoreDrives(all);
  if (password) {
    SetPassword(drive.id, password);
  }
}

void ForgetDrive(const std::string& id) {
  std::vector<Drive> all = Drives();
  std::erase_if(all, [&](const Drive& drive) { return drive.id == id; });
  StoreDrives(all);
  SetPassword(id, nil);
}

DriveLogin LoginFor(const Drive& drive) {
  DriveLogin login{drive.host, drive.user, Password(drive.id), ""};
  if (const size_t at = login.user.find_first_of("\\/"); at != std::string::npos) {  // "WORKGROUP\name"
    login.domain = login.user.substr(0, at);
    login.user = login.user.substr(at + 1);
  }
  return login;
}

std::vector<Backup> BackupsOf(const std::string& game) {
  std::vector<Backup> all;
  for (const SentMark& mark : SentMarksOf(game)) {
    const Drive* drive = DriveNamed(mark.drive);
    if (mark.copied && !drive && !mark.when) {
      continue;  // copied from a drive that is no longer in Xenith
    }
    all.push_back({drive ? drive->name : mark.name.empty() ? "a drive" : mark.name, mark.to.empty() ? mark.share : mark.to, mark.when, mark.found});
  }
  std::ranges::stable_partition(all, [](const Backup& one) { return !one.Lost(); });
  return all;
}

Source SourceOf(const std::string& game) {
  NSDictionary* known = [NSUserDefaults.standardUserDefaults dictionaryForKey:kSources][Str(game)];
  Source source;
  if ([known isKindOfClass:NSDictionary.class] && DriveNamed(Text(known[@"drive"]))) {
    source.drive = Text(known[@"drive"]);
    source.share = Text(known[@"share"]);
    for (NSString* path in known[@"paths"]) {
      source.paths.push_back(Text(path));
    }
    source.into = Text(known[@"into"]);
    source.count = [known[@"count"] unsignedIntegerValue];
  } else if (const Game* one = LibraryGame(game); one && IsSwitch(*one) && !one->title_id.empty()) {  // sent from here
    for (const SentMark& mark : SentMarksOf(game)) {
      if (!mark.Lost() && DriveNamed(mark.drive)) {
        return {.drive = mark.drive, .share = mark.share, .paths = {FolderOf(mark, NameOnDrive(*one))}, .into = one->title_id, .count = MarkFiles(mark).size()};
      }
    }
  }
  return source;
}

const std::vector<Download>& Downloads() { return g_items; }

static bool Add(const Source& from, uint64_t size) {
  for (Download& item : g_items) {
    if (item.from.drive == from.drive && item.from.share == from.share && std::ranges::find(item.from.paths, from.paths.front()) != item.from.paths.end()) {
      if (item.state == DownloadState::Done) {
        std::erase_if(g_items, [id = item.id](const Download& one) { return one.id == id; });
        break;
      }
      return false;
    }
  }
  const std::string name = fs::path(from.paths.front()).filename().string();
  Download item{.id = NSUUID.UUID.UUIDString.UTF8String, .name = !from.into.empty() ? name : IsArchiveName(name) ? ArchiveTitle(name) : fs::path(name).stem().string(), .from = from};
  item.size = size;
  g_items.push_back(std::move(item));
  Changed();
  Next();
  return true;
}

bool AddDownload(const Drive& drive, const std::string& share, const std::string& path, uint64_t size) {
  return Add({drive.id, share, {path}}, size);
}

bool AddUpload(const Drive& drive, const std::string& share, const std::string& folder, const Game& game, uint64_t size) {
  for (const Download& item : g_items) {
    if (item.game == game.id && item.from.drive == drive.id && item.from.share == share && item.to == folder && !item.by_itself) {
      if (item.state != DownloadState::Done && item.state != DownloadState::Failed) {
        return false;
      }
      std::erase_if(g_items, [id = item.id](const Download& one) { return one.id == id; });
      break;
    }
  }
  Download item{.id = NSUUID.UUID.UUIDString.UTF8String, .name = game.title, .from = {drive.id, share, {}}};
  item.size = size;
  item.game = game.id;
  item.to = folder;
  g_items.push_back(std::move(item));
  Changed();
  Next();
  return true;
}

bool AddAutomaticUpload(const Drive& drive, const std::string& share, const std::string& folder, const Game& game, uint64_t size) {
  if (std::ranges::any_of(g_items, [&](const Download& item) {
        return item.by_itself || (item.game == game.id && item.from.drive == drive.id && item.state != DownloadState::Done && item.state != DownloadState::Failed);
      })) {
    return false;
  }
  Download item{.id = NSUUID.UUID.UUIDString.UTF8String, .name = game.title, .from = {drive.id, share, {}}};
  item.size = size;
  item.game = game.id;
  item.to = folder;
  item.by_itself = true;
  g_items.push_back(std::move(item));
  g_auto_retry_at = 0;
  g_auto_retries = 0;
  Changed();
  Next();
  return true;
}

void AllowAutomaticUploads(bool allowed, const std::string& why) {
  const bool same = g_auto_allowed == allowed && g_auto_why == why;
  g_auto_allowed = allowed;  // the worker looks at it between two blocks
  g_auto_why = allowed ? "" : why;
  if (same) {
    if (allowed) {
      Next();  // something may have ended meanwhile, a game or an upload of the player's
    }
    return;
  }
  for (Download& item : g_items) {
    if (item.by_itself && (item.state == DownloadState::Waiting || item.state == DownloadState::Copying)) {
      item.problem = g_auto_why;
      Changed();
    }
  }
  if (allowed) {
    g_auto_retry_at = 0;
    Next();
  }
}

void DropAutomaticUploads() {
  for (const Download& item : std::vector(g_items)) {
    if (item.by_itself) {
      RemoveDownload(item.id);
    }
  }
}

void SetAutomaticUploadEnded(void (^ended)(const std::string&, const DriveResult&)) { g_auto_ended = [ended copy]; }
double AutomaticUploadAwaySince() { return g_auto_away; }

bool GetFrom(const Source& from, uint64_t size) { return from && Add(from, size); }

bool GetAgain(const std::string& game) {
  const Source source = SourceOf(game);
  if (!source) {
    return false;
  }
  // Each disc is a download of its own; what a .cue names comes by itself.
  bool sheet = false;
  for (const std::string& path : source.paths) {
    const std::string ending = fs::path(path).extension().string();
    sheet = sheet || ending == ".cue" || ending == ".m3u" || ending == ".gdi";
  }
  if (sheet || !source.into.empty()) {
    Add(source, 0);
  } else {
    for (const std::string& path : source.paths) {
      Add({source.drive, source.share, {path}}, 0);
    }
  }
  return true;
}

void PauseDownload(const std::string& id) {
  if (Download* item = Find(id); item && (item->state == DownloadState::Waiting || item->state == DownloadState::Copying)) {
    item->state = DownloadState::Paused;
    item->problem.clear();
    if (g_working == id && item->unpacking) {
      g_unpack_hold = true;
    } else if (g_working == id) {
      LetGo();
    }
    Changed();
  }
}

void ResumeDownload(const std::string& id) {
  if (Download* item = Find(id); item && (item->state == DownloadState::Paused || item->state == DownloadState::Failed)) {
    if (g_working == id && item->unpacking && !g_unpack_end) {
      item->state = DownloadState::Copying;  // it only waited
      g_unpack_hold = false;
      Changed();
      return;
    }
    item->state = DownloadState::Waiting;
    item->problem.clear();
    (item->by_itself ? g_auto_retry_at : g_retry_at) = 0;
    (item->by_itself ? g_auto_retries : g_retries) = 0;
    Changed();
    Next();
  }
}

void PauseAllDownloads(bool pause) {
  for (const Download& item : std::vector(g_items)) {
    pause ? PauseDownload(item.id) : item.state == DownloadState::Paused ? ResumeDownload(item.id) : void();
  }
}

void RemoveDownload(const std::string& id) {
  const Download* item = Find(id);
  if (!item || item->state == DownloadState::Importing) {
    return;
  }
  if (item->up() && item->here > 0 && item->state != DownloadState::Done) {
    ForgetHalf(*item, g_working == id ? 3 : 0);
  }
  const std::string automatic = item->by_itself ? item->game : "";
  std::erase_if(g_items, [&](const Download& one) { return one.id == id; });
  if (!automatic.empty() && g_auto_ended) {
    g_auto_ended(automatic, {DriveProblem::Stopped, ""});
  }
  if (g_working == id) {
    g_unpack_end = true;
    LetGo();  // the worker removes the files when it has let go of them
  } else {
    g_found.erase(id);
    std::error_code ec;
    fs::remove_all(Work(id), ec);
    fs::remove_all(Finished(id), ec);
  }
  Changed();
  Next();
}

void MoveDownloadUp(const std::string& id) {
  const auto at = std::ranges::find(g_items, id, &Download::id);
  if (at == g_items.end() || at->state == DownloadState::Importing) {
    return;
  }
  std::rotate(g_items.begin(), at, at + 1);
  const Download* working = Find(g_working);
  if (working && !working->unpacking && g_working != id && g_items.front().state == DownloadState::Waiting) {
    LetGo();  // (one that unpacks is finished first, as it would have to begin again)
  }
  Changed();
  Next();
}

void ClearFinishedDownloads() {
  std::erase_if(g_items, [](const Download& item) { return item.state == DownloadState::Done; });
  Changed();
}

size_t ActiveDownloads() {
  return size_t(std::ranges::count_if(g_items, [](const Download& item) {
    return (item.state == DownloadState::Waiting && !item.by_itself) || item.state == DownloadState::Copying || item.state == DownloadState::Importing;
  }));
}

void SetDownloadImporter(bool (^importer)(NSArray<NSURL*>*, ImportFinished)) { g_import = [importer copy]; }

void NoteImportProblem() { ++g_import_problems; }
bool ImportNow(NSArray<NSURL*>* files, ImportFinished done) { return !Playing() && g_import && g_import(files, done); }

bool CopyIsShownByTheSystem() { return CopyIsShown(); }

void OpenDownloads() {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    g_opened = CACurrentMediaTime();
    Load();
    dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:DownloadsChanged object:nil]; });  // also when all of it is paused
    // Folders of downloads that are no longer in the list.
    std::error_code ec;
    for (const fs::path& root : {Work(""), Finished("")}) {
      std::vector<fs::path> gone;
      for (const auto& folder : fs::directory_iterator(root, ec)) {
        const std::string name = folder.path().filename().string();
        if (folder.is_directory(ec) && [[NSUUID alloc] initWithUUIDString:Str(name)] && !Find(name)) {
          gone.push_back(folder.path());
        }
      }
      for (const fs::path& folder : gone) {
        fs::remove_all(folder, ec);
      }
    }
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification*) {
      g_retry_at = g_auto_retry_at = 0;  // the network may be back
      Next();
    }];
    NextIn(1);
    StartAutomaticBackup();
  });
}

}  // namespace xenith

// ---- The page ---

using xenith::Download;
using xenith::DownloadState;

static NSNotificationName const DownloadsSeen = @"XenithDownloadsSeen";

// Of the step it is at: the copy, or the unpacking.
static CGFloat ShareOf(const Download& item) {
  const uint64_t done = item.unpacking ? item.unpacked : item.here, whole = item.unpacking ? item.unpacked_size : item.size;
  return whole ? CGFloat(done) / CGFloat(whole) : 0;
}

@implementation DownloadsPage {
  TrophyRing* _ring;
  UILabel *_share, *_line;
  NSMutableDictionary<NSString*, RoomCard*>* _cards;
  std::string _shape;  // what the page was built from, without the progress
  BOOL _allNext;       // every game that waits for Automatic Backup, not only the first ones
}

- (instancetype)init {
  self = [super initWithTitle:@"Downloads" color:Hex(0x5AB6FF)];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:xenith::DownloadsChanged object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:xenith::BackupsChanged object:nil];
  return self;
}

- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  [NSNotificationCenter.defaultCenter postNotificationName:DownloadsSeen object:nil];
}

- (std::string)shape {
  std::string shape;
  for (const Download& item : xenith::Downloads()) {
    shape += item.id + char('0' + int(item.state)) + (item.unpacking ? "u" : "") + item.problem;
  }
  for (const xenith::BackupNext& next : xenith::NextBackups()) {
    shape += "|" + next.game;
  }
  return shape + (xenith::NextBackupsWait().UTF8String ?: "");
}

- (NSString*)lineOf:(const Download&)item {
  switch (item.state) {
    case DownloadState::Copying: {
      if (item.unpacking) {
        return [NSString stringWithFormat:@"Unpacking  ·  %@ of %@", ByteText(item.unpacked), ByteText(item.unpacked_size)];
      }
      if (!item.doing.empty()) {
        return Str(item.doing);
      }
      if (!item.size || item.speed <= 0) {
        return @"Connecting";
      }
      NSString* left = Str(xenith::LengthText(double(item.size - std::min(item.here, item.size)) / item.speed));
      return [NSString stringWithFormat:@"%@ of %@  ·  %@/s  ·  %@ left", ByteText(item.here), ByteText(item.size), ByteText(uint64_t(item.speed)), left];
    }
    case DownloadState::Importing: return @"Adding it to your library";
    case DownloadState::Done: return Str(item.outcome);
    case DownloadState::Failed: return Str(item.problem);
    case DownloadState::Paused:
      if (item.unpacking) {
        return [NSString stringWithFormat:@"Paused at unpacking %.0f%%", item.unpacked_size ? std::floor(100.0 * double(item.unpacked) / double(item.unpacked_size)) : 0];
      }
      return item.here ? [NSString stringWithFormat:@"Paused at %@ of %@", ByteText(item.here), ByteText(item.size)] : @"Paused";
    case DownloadState::Waiting:
      return item.problem.empty() ? (item.size ? [item.up() ? @"To the drive  ·  " : @"Next  ·  " stringByAppendingString:ByteText(item.size)] : @"Next") : Str(item.problem);
  }
}

- (void)showHead {
  uint64_t size = 0, here = 0;
  double speed = 0;
  for (const Download& item : xenith::Downloads()) {
    if (item.state != DownloadState::Done && item.state != DownloadState::Failed) {
      size += item.size + (item.unpacking ? item.unpacked_size : 0);
      here += std::min(item.here, item.size) + (item.unpacking ? std::min(item.unpacked, item.unpacked_size) : 0);
      speed = std::max(speed, item.speed);
    }
  }
  for (const xenith::BackupNext& next : xenith::NextBackups()) {
    size += next.size;
  }
  const CGFloat share = size ? CGFloat(here) / CGFloat(size) : 1;
  [_ring setShare:share animated:NO];
  _share.text = [NSString stringWithFormat:@"%.0f%%", std::floor(share * 100)];
  _line.text = !size ? @"Add or send games" : speed > 0 ? [NSString stringWithFormat:@"%@ to go at %@/s", ByteText(size - here), ByteText(uint64_t(speed))]
                                               : [NSString stringWithFormat:@"%@ to go", ByteText(size - here)];
}

- (void)changed {
  if (!self.viewLoaded) {
    return;
  }
  if (_shape != [self shape]) {
    [self rebuild];
    return;
  }
  for (const Download& item : xenith::Downloads()) {  // only the numbers
    RoomCard* card = _cards[Str(item.id)];
    card.line.text = [self lineOf:item];
    card.progress = card.progress < 0 ? -1 : ShareOf(item);
    [card setNeedsLayout];
  }
  [self showHead];
}

- (void)ask:(const std::string&)id {
  const auto& all = xenith::Downloads();
  const auto at = std::ranges::find(all, id, &Download::id);
  if (at == all.end() || at->state == DownloadState::Importing) {
    return;
  }
  const std::string one = id;
  const bool resumes = at->state == DownloadState::Paused || at->state == DownloadState::Failed, done = at->state == DownloadState::Done;
  UIAlertController* sheet = [UIAlertController alertControllerWithTitle:Str(at->name) message:nil preferredStyle:UIAlertControllerStyleAlert];
  sheet.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  if (!done) {
    [sheet addAction:[UIAlertAction actionWithTitle:resumes ? (at->state == DownloadState::Failed ? @"Try Again" : @"Resume") : @"Pause"
                                              style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
                                                resumes ? xenith::ResumeDownload(one) : xenith::PauseDownload(one);
                                              }]];
    if (at != all.begin() && !resumes) {
      [sheet addAction:[UIAlertAction actionWithTitle:@"Copy This One First" style:UIAlertActionStyleDefault
                                              handler:^(UIAlertAction*) { xenith::MoveDownloadUp(one); }]];
    }
  }
  [sheet addAction:[UIAlertAction actionWithTitle:done ? @"Remove from List" : at->up() ? @"Stop Sending" : @"Remove Download" style:done ? UIAlertActionStyleDefault : UIAlertActionStyleDestructive
                                          handler:^(UIAlertAction*) { xenith::RemoveDownload(one); }]];
  [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:sheet animated:YES completion:nil];
}

// A game that Automatic Backup has not handed to the queue yet.
- (void)askNext:(const std::string&)game title:(NSString*)title {
  const std::string one = game;
  UIAlertController* sheet = [UIAlertController alertControllerWithTitle:title message:@"Automatic Backup sends it to your drive." preferredStyle:UIAlertControllerStyleAlert];
  sheet.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  const auto& all = xenith::NextBackups();
  if (!all.empty() && all.front().game != one) {
    [sheet addAction:[UIAlertAction actionWithTitle:@"Send This One Next" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) { xenith::BackUpFirst(one); }]];
  }
  [sheet addAction:[UIAlertAction actionWithTitle:@"Leave Out Until Back Up Now" style:UIAlertActionStyleDestructive handler:^(UIAlertAction*) { xenith::LeaveOutOfBackup(one); }]];
  [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:sheet animated:YES completion:nil];
}

- (void)build {
  __weak DownloadsPage* weakSelf = self;
  const std::vector<xenith::BackupNext> nexts = xenith::NextBackups();
  _shape = [self shape];
  _cards = [NSMutableDictionary dictionary];
  const auto& all = xenith::Downloads();
  const auto drives = ^{ [weakSelf presentViewController:[DrivesPage new] animated:YES completion:nil]; };
  const auto send = ^{ [weakSelf presentViewController:[[SendPage alloc] initWithPlace:nil] animated:YES completion:nil]; };
  if (all.empty() && nexts.empty()) {
    [self text:@"Pick games on a network drive and they are copied to this phone here, one after the other, or send games from this phone to a "
               @"drive. You can close this page, and leave Xenith: a copy goes on where it stopped."];
    [self buttons:@[ style::Button(@"Network Drives", @"externaldrive.connected.to.line.below", true, drives), style::Button(@"Send Games", @"arrow.up", false, send) ]];
    return;
  }
  UIView* head = [UIView new];
  _ring = [[TrophyRing alloc] initWithFrame:CGRectMake(0, 0, 104, 104)];
  _ring.thickness = 11;
  _ring.from = Hex(0x5AB6FF);
  _ring.to = Hex(0x62E6E8);
  _share = Words(22, UIFontWeightHeavy, UIColor.whiteColor);
  _share.textAlignment = NSTextAlignmentCenter;
  _share.frame = _ring.frame;
  const size_t active = xenith::ActiveDownloads(), coming = active + nexts.size();
  UILabel* big = Words(20, UIFontWeightHeavy, UIColor.whiteColor, 2);
  big.text = active ? coming == 1 ? @"1 game on its way" : [NSString stringWithFormat:@"%zu games on their way", coming]
           : coming ? coming == 1 ? @"1 game to back up" : [NSString stringWithFormat:@"%zu games to back up", coming] : @"Nothing is being copied";
  big.frame = CGRectMake(122, 22, [self wide] - 122, 30);
  _line = Words(14, UIFontWeightMedium, style::Quiet());
  _line.frame = CGRectMake(122, 56, [self wide] - 122, 20);
  for (UILabel* label in @[ big, _line ]) {
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.6;
  }
  for (UIView* view in @[ _ring, _share, big, _line ]) {
    [head addSubview:view];
  }
  [self put:head height:104 gap:18];
  [self showHead];

  const bool paused = std::ranges::any_of(all, [](const Download& item) { return item.state == DownloadState::Paused; });
  const bool finished = std::ranges::any_of(all, [](const Download& item) { return item.state == DownloadState::Done; });
  NSMutableArray<UIButton*>* buttons = [NSMutableArray array];
  if (active) {
    [buttons addObject:style::Button(@"Pause All", @"pause.fill", false, ^{ xenith::PauseAllDownloads(true); })];
  }
  if (paused) {
    [buttons addObject:style::Button(@"Resume All", @"play.fill", true, ^{ xenith::PauseAllDownloads(false); })];
  }
  [buttons addObject:style::Button(@"Add Games", @"plus", !active && !paused, drives)];
  [buttons addObject:style::Button(@"Send Games", @"arrow.up", false, send)];
  if (finished) {
    [buttons addObject:style::Button(@"Clear Finished", @"checkmark", false, ^{ xenith::ClearFinishedDownloads(); })];
  }
  [self buttons:buttons];

  const auto group = [&](NSString* title, auto&& belongs) {
    NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
    __weak DownloadsPage* page = self;  // of its own: a block here would reach the lambda's reference, which is gone when it runs
    for (const Download& item : all) {
      if (!belongs(item.state)) {
        continue;
      }
      const std::string id = item.id;
      const bool failed = item.state == DownloadState::Failed, done = item.state == DownloadState::Done;
      RoomCard* card = [[RoomCard alloc]
          initWithSymbol:failed ? @"exclamationmark.triangle.fill" : done ? @"checkmark" : item.state == DownloadState::Paused ? @"pause.fill" : item.unpacking ? @"doc.zipper" : item.up() ? @"arrow.up" : @"arrow.down"
                   color:Hex(failed ? 0xFF8A5B : done ? 0x8CFA1A : item.state == DownloadState::Paused ? 0x9AA59C : item.up() ? 0xFF8A5B : 0x5AB6FF)
                   title:Str(item.name) line:[self lineOf:item] value:nil action:^{ [page ask:id]; }];
      if (!done && !failed) {
        card.progress = ShareOf(item);
      }
      self->_cards[Str(id)] = card;
      [cards addObject:card];
    }
    if (cards.count) {
      [self heading:title];
      [self cards:cards];
    }
  };
  group(@"In the Queue", [](DownloadState state) { return state != DownloadState::Done && state != DownloadState::Failed; });
  if (!nexts.empty()) {
    [self heading:@"Next in Automatic Backup"];
    if (NSString* why = xenith::NextBackupsWait()) {
      [self text:why];
    }
    constexpr size_t kFirst = 8;
    const size_t shown = _allNext || nexts.size() <= kFirst + 2 ? nexts.size() : kFirst;
    NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
    for (size_t i = 0; i < shown; ++i) {
      const std::string game = nexts[i].game;
      NSString* title = Str(nexts[i].title);
      [cards addObject:[[RoomCard alloc] initWithSymbol:@"arrow.up" color:Hex(0x9AA59C) title:title
                                                   line:[NSString stringWithFormat:@"%zu of %zu  ·  %@", i + 1, nexts.size(), ByteText(nexts[i].size)]
                                                  value:nil action:^{ [weakSelf askNext:game title:title]; }]];
    }
    [self cards:cards];
    if (shown < nexts.size()) {
      [self buttons:@[ style::Button([NSString stringWithFormat:@"Show All %zu", nexts.size()], @"list.bullet", false, ^{
              if (DownloadsPage* page = weakSelf) {
                page->_allNext = YES;
                [page rebuild];
              }
            }) ]];
    }
  }
  group(@"Need a Look", [](DownloadState state) { return state == DownloadState::Failed; });
  group(@"Finished", [](DownloadState state) { return state == DownloadState::Done; });
}
@end

@implementation TransferBar {
  UIVisualEffectView* _glass;
  TrophyRing* _ring;
  UIImageView* _mark;
  UILabel *_title, *_line;
  std::map<std::string, DownloadState> _before;  // to notice what has just finished
  NSString* _finished;
  std::string _failed;  // the last one the player has not looked at
  NSInteger _round;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  _glass = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
  _glass.userInteractionEnabled = NO;
  _glass.clipsToBounds = YES;
  _glass.layer.cornerCurve = kCACornerCurveContinuous;
  _glass.layer.borderWidth = 1;
  [self addSubview:_glass];
  _ring = [[TrophyRing alloc] initWithFrame:CGRectMake(9, 9, 38, 38)];
  _ring.thickness = 4;
  _mark = [UIImageView new];
  _mark.contentMode = UIViewContentModeCenter;
  _mark.frame = _ring.frame;
  _title = Words(15, UIFontWeightBold, UIColor.whiteColor);
  _line = Words(12.5, UIFontWeightMedium, style::Quiet());
  _title.lineBreakMode = NSLineBreakByTruncatingMiddle;
  _line.lineBreakMode = NSLineBreakByTruncatingTail;
  for (UIView* view in @[ _ring, _mark, _title, _line ]) {
    view.userInteractionEnabled = NO;
    [self addSubview:view];
  }
  self.isAccessibilityElement = YES;
  self.accessibilityTraits = UIAccessibilityTraitButton | UIAccessibilityTraitUpdatesFrequently;
  self.accessibilityHint = @"Opens Downloads";
  for (const Download& item : xenith::Downloads()) {
    _before[item.id] = item.state;
  }
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:xenith::DownloadsChanged object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(seen) name:DownloadsSeen object:nil];
  [self changed];
  return self;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  _glass.frame = self.bounds;
  _glass.layer.cornerRadius = self.bounds.size.height / 2;
  const CGFloat wide = self.bounds.size.width - 58 - 22;
  _title.frame = CGRectMake(58, 9, wide, 20);
  _line.frame = CGRectMake(58, 29, wide, 17);
}

- (void)setHighlighted:(BOOL)highlighted {
  [super setHighlighted:highlighted];
  _glass.alpha = highlighted ? 0.6 : 1;
}

- (void)seen {
  _failed.clear();
  _finished = nil;
  [self changed];
}

- (void)changed {
  const Download* now = nullptr;  // the one to name: what moves, else what waits, else what is paused
  const Download* failed = nullptr;
  uint64_t size = 0, here = 0;
  size_t others = 0;
  const auto rank = [](DownloadState state) {
    return state == DownloadState::Copying ? 4 : state == DownloadState::Importing ? 3 : state == DownloadState::Waiting ? 2 : state == DownloadState::Paused ? 1 : 0;
  };
  std::map<std::string, DownloadState> states;
  for (const Download& item : xenith::Downloads()) {
    const auto old = _before.find(item.id);
    if (old != _before.end() && old->second != item.state) {
      if (item.state == DownloadState::Done) {
        [self finished:Str(item.name)];
      } else if (item.state == DownloadState::Failed) {
        _failed = item.id;
      }
    }
    if (item.by_itself && item.state != DownloadState::Copying) {
      continue;  // nothing the player waits for
    }
    states[item.id] = item.state;
    if (item.id == _failed && item.state == DownloadState::Failed) {
      failed = &item;
    }
    if (const int is = rank(item.state)) {
      size += item.size;
      here += std::min(item.here, item.size);
      ++others;
      if (!now || is > rank(now->state)) {
        now = &item;
      }
    }
  }
  _before = std::move(states);
  if (now && now->by_itself) {
    others += xenith::NextBackups().size();
  }

  NSString *title = nil, *line = nil, *symbol = nil;
  UIColor *from = Hex(0x5AB6FF), *to = Hex(0x62E6E8);
  CGFloat share = size ? CGFloat(here) / CGFloat(size) : 0;
  if (now && now->state != DownloadState::Paused) {
    NSString* name = Str(now->name);
    NSString* more = others > 1 ? [NSString stringWithFormat:@"  ·  %zu more", others - 1] : @"";
    symbol = now->up() ? @"arrow.up" : @"arrow.down";
    if (now->up()) {
      from = Hex(0xFF9A5A);
      to = Hex(0xFFD36B);
    }
    if (now->state == DownloadState::Importing) {
      title = [@"Adding " stringByAppendingString:name];
      line = [@"To your library" stringByAppendingString:more];
    } else if (now->unpacking) {
      share = ShareOf(*now);
      symbol = @"doc.zipper";
      title = [@"Unpacking " stringByAppendingString:name];
      line = [NSString stringWithFormat:@"%.0f%%%@", std::floor(share * 100), more];
    } else if (now->state == DownloadState::Waiting) {
      title = [@"Waiting: " stringByAppendingString:name];
      line = now->problem.empty() ? [@"Starts by itself" stringByAppendingString:more] : Str(now->problem);
    } else {
      title = [now->up() ? @"Sending " : @"Downloading " stringByAppendingString:name];
      line = now->speed > 0 && size ? [NSString stringWithFormat:@"%.0f%%  ·  %@/s%@", std::floor(share * 100), ByteText(uint64_t(now->speed)), more]
                                    : [(now->doing.empty() ? @"Connecting" : Str(now->doing)) stringByAppendingString:more];
    }
  } else if (failed) {
    title = [Str(failed->name) stringByAppendingString:failed->up() ? @" was not sent" : @" was not added"];
    line = @"Tap to see why";
    symbol = @"exclamationmark";
    from = to = Hex(0xFF6B5A);
    share = 1;
  } else if (_finished) {
    title = _finished;
    line = @"Finished";
    symbol = @"checkmark";
    from = to = style::Accent();
    share = 1;
  } else if (now) {
    title = others == 1 ? [@"Paused: " stringByAppendingString:Str(now->name)] : [NSString stringWithFormat:@"%zu games paused", others];
    line = [NSString stringWithFormat:@"%.0f%%  ·  Tap to go on", std::floor(share * 100)];
    symbol = @"pause.fill";
    from = to = [UIColor colorWithWhite:0.75 alpha:1];
  }
  const BOOL needed = title != nil;
  if (needed) {  // kept while it fades out
    _title.text = title;
    _line.text = line;
    _mark.image = [UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightHeavy]];
    _mark.tintColor = from;
    _ring.from = from;
    _ring.to = to;
    [_ring setNeedsLayout];
    [_ring setShare:share animated:NO];
    _glass.layer.borderColor = [from colorWithAlphaComponent:0.35].CGColor;
    self.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", title, line];
  }
  if (needed != _needed) {
    _needed = needed;
    if (_neededChanged) {
      _neededChanged();
    }
  }
}

- (void)finished:(NSString*)name {
  _finished = name;
  const NSInteger round = ++_round;
  __weak TransferBar* weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    TransferBar* bar = weakSelf;
    if (bar && bar->_round == round) {
      bar->_finished = nil;
      [bar changed];
    }
  });
}
@end
