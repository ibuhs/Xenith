#import "linked_folder.h"

#include <sys/stat.h>

#include <algorithm>
#include <format>
#include <system_error>

#import "dialogs.h"
#import "host.h"

namespace xenith {

namespace fs = std::filesystem;

NSNotificationName const LinkedFolderChanged = @"XenithLinkedFolderChanged";

namespace {

NSString* const kBookmark = @"LinkedFolder";      // what iOS gives to find the folder again
NSString* const kName = @"LinkedFolderName";
NSString* const kKnown = @"LinkedFolderKnown";    // images already identified, by path in the folder

NSString* const kVersion = @"Version";
NSString* const kImages = @"Images";

LinkedFolder g_linked;
NSURL* g_url = nil;  // access to it is open while this is set
NSMutableArray<void (^)(void)>* g_waiting = nil;

struct Scan {
  bool readable = false;
  std::vector<LinkedDisc> discs;
  std::vector<std::string> notes;
  int other_games = 0;
  int archives = 0;
  int not_downloaded = 0;
  NSMutableDictionary* known = [NSMutableDictionary dictionary];
};

// Looks at every disc image below the folder. One that has not changed since the last time is not read
// again.
Scan LookThrough(const fs::path& folder, NSDictionary<NSString*, NSArray*>* known) {
  Scan scan;
  std::error_code ec;
  fs::directory_iterator probe(folder, ec);
  scan.readable = !ec;
  if (ec) {
    return scan;
  }
  std::vector<fs::path> images;
  for (auto at = fs::recursive_directory_iterator(folder, fs::directory_options::skip_permission_denied, ec);
       !ec && at != fs::recursive_directory_iterator(); at.increment(ec)) {
    const std::string name = at->path().filename().string();
    if (name.starts_with(".")) {
      scan.not_downloaded += name.ends_with(".iso.icloud");
      at.disable_recursion_pending();
      continue;
    }
    if (at.depth() > 5) {
      at.disable_recursion_pending();
    }
    std::string ending = at->path().extension().string();
    std::ranges::transform(ending, ending.begin(), [](unsigned char c) { return char(std::tolower(c)); });
    if (ending == ".iso") {
      images.push_back(at->path());
    } else if (ending == ".7z" || ending == ".zip" || ending == ".rar") {
      ++scan.archives;
    }
  }
  if (ec) {  // the drive was pulled out meanwhile
    scan.readable = false;
    return scan;
  }
  std::ranges::sort(images);
  for (const fs::path& image : images) {
    struct stat info {};
    if (stat(image.c_str(), &info) != 0 || !S_ISREG(info.st_mode)) {
      continue;
    }
    if (info.st_flags & SF_DATALESS) {  // in a cloud, only its name is here
      ++scan.not_downloaded;
      continue;
    }
    NSString* key = Str(image.lexically_relative(folder).string());
    NSArray* before = known[key];
    NSArray* state = @[ @(info.st_size), @(info.st_mtimespec.tv_sec) ];
    if (before.count == 5 && [[before subarrayWithRange:NSMakeRange(0, 2)] isEqualToArray:state]) {
      const std::string id = [before[2] UTF8String];
      if (id.empty()) {
        scan.known[key] = before;
        [before[4] length] ? scan.notes.push_back([before[4] UTF8String]) : void(++scan.other_games);
        continue;
      }
      const auto game = std::ranges::find(Games(), id, &Game::id);
      if (game != Games().end()) {
        scan.discs.push_back({&*game, [before[3] intValue], image});
        scan.known[key] = before;
        continue;
      }
    }
    const DiscMatch match = MatchDisc(Games(), image);
    if (match.game) {
      scan.discs.push_back({match.game, match.disc, image});
      scan.known[key] = [state arrayByAddingObjectsFromArray:@[ Str(match.game->id), @(match.disc), @"" ]];
    } else {
      match.other_game ? void(++scan.other_games) : scan.notes.push_back(match.note);
      scan.known[key] = [state arrayByAddingObjectsFromArray:@[ @"", @0, match.other_game ? @"" : Str(match.note) ]];
    }
  }
  return scan;
}

void Changed() { [NSNotificationCenter.defaultCenter postNotificationName:LinkedFolderChanged object:nil]; }

void CloseFolder() {
  [g_url stopAccessingSecurityScopedResource];
  g_url = nil;
}

void Remember(NSURL* url) {
  NSError* error = nil;
  NSData* bookmark = [url bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:&error];
  if (bookmark) {
    [NSUserDefaults.standardUserDefaults setObject:bookmark forKey:kBookmark];
    [NSUserDefaults.standardUserDefaults setObject:url.lastPathComponent forKey:kName];
  } else {
    Log(std::string("linked folder not remembered: ") + error.localizedDescription.UTF8String);
  }
}

// Opens the remembered folder. False when its drive is away.
bool Reopen() {
  NSData* bookmark = [NSUserDefaults.standardUserDefaults dataForKey:kBookmark];
  g_linked.linked = bookmark != nil;
  g_linked.name = [NSUserDefaults.standardUserDefaults stringForKey:kName].UTF8String ?: "";
  if (!bookmark) {
    return false;
  }
  std::error_code ec;
  if (g_url && fs::is_directory(g_url.fileSystemRepresentation, ec)) {
    return true;
  }
  CloseFolder();
  BOOL stale = NO;
  NSURL* url = [NSURL URLByResolvingBookmarkData:bookmark options:NSURLBookmarkResolutionWithoutUI relativeToURL:nil
                             bookmarkDataIsStale:&stale error:nil];
  if (!url) {
    return false;
  }
  if ([url startAccessingSecurityScopedResource]) {
    g_url = url;
  }
  if (!fs::is_directory(url.fileSystemRepresentation, ec)) {
    CloseFolder();
    return false;
  }
  g_url = url;
  if (stale) {
    Remember(url);
  }
  return true;
}

}  // namespace

const LinkedFolder& Linked() { return g_linked; }

void ScanLinkedFolder(void (^done)(void)) {
  g_waiting = g_waiting ?: [NSMutableArray array];
  if (done) {
    [g_waiting addObject:done];
  }
  if (g_linked.scanning) {
    return;
  }
  const bool open = Reopen();
  const auto finish = ^{
    NSArray<void (^)(void)>* waiting = [g_waiting copy];
    [g_waiting removeAllObjects];
    Changed();
    for (void (^block)(void) in waiting) {
      block();
    }
  };
  if (!open) {
    if (g_linked.available) {
      Log("linked folder is away");
    }
    g_linked.available = false;
    g_linked.discs.clear();
    finish();
    return;
  }
  g_linked.scanning = true;
  const fs::path folder = g_url.fileSystemRepresentation;
  // Another version of Xenith can have more games.
  NSString* version = NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] ?: @"";
  NSDictionary* saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:kKnown];
  NSDictionary* known = [saved[kVersion] isEqual:version] ? saved[kImages] : @{};
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    const CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    __block Scan scan = LookThrough(folder, known);
    const double seconds = CFAbsoluteTimeGetCurrent() - start;
    dispatch_async(dispatch_get_main_queue(), ^{
      g_linked.scanning = false;
      if (!g_linked.linked) {  // unlinked meanwhile
        finish();
        return;
      }
      const bool news = g_linked.available != scan.readable || g_linked.discs.size() != scan.discs.size();
      g_linked.available = scan.readable;
      g_linked.discs = scan.discs;
      g_linked.notes = scan.notes;
      g_linked.other_games = scan.other_games;
      g_linked.archives = scan.archives;
      g_linked.not_downloaded = scan.not_downloaded;
      if (scan.readable) {
        [NSUserDefaults.standardUserDefaults setObject:@{kVersion : version, kImages : scan.known} forKey:kKnown];
        UpdateLinks(Games(), GamesFolder(), scan.discs, true);
      }
      if (news) {
        Log(std::format("linked folder: {}, {} discs, {} images not used, {:.1f} s",
                        scan.readable ? "open" : "not readable", scan.discs.size(), scan.notes.size() + size_t(scan.other_games), seconds));
      }
      finish();
    });
  });
}

std::string LinkFolder(NSURL* folder, void (^done)(void)) {
  if (g_linked.scanning) {
    return "Xenith is still looking through the folder linked before. Try again in a moment.";
  }
  const BOOL scoped = [folder startAccessingSecurityScopedResource];
  std::error_code ec;
  if (!fs::is_directory(folder.fileSystemRepresentation, ec)) {
    if (scoped) {
      [folder stopAccessingSecurityScopedResource];
    }
    return "The folder could not be opened.";
  }
  UnlinkFolder();
  g_url = folder;
  Remember(folder);
  g_linked.name = folder.lastPathComponent.UTF8String;
  ScanLinkedFolder(^{
    if (g_linked.discs.empty()) {
      done();
      return;
    }
    const fs::path disc = g_linked.discs.front().path;
    g_linked.scanning = true;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      const ReadSpeed speed = MeasureReading(disc);
      dispatch_async(dispatch_get_main_queue(), ^{
        g_linked.scanning = false;
        g_linked.speed = speed;
        Log(std::format("linked folder reads {:.0f} MB/s, {:.1f} ms for a jump", speed.in_a_row / 1e6, speed.jump * 1e3));
        Changed();
        done();
      });
    });
  });
  return {};
}

void ReopenLinkedFolder() {
  if ([NSUserDefaults.standardUserDefaults dataForKey:kBookmark]) {
    ScanLinkedFolder(nil);
  }
}

void UnlinkFolder() {
  CloseFolder();
  const bool scanning = g_linked.scanning;
  g_linked = {};
  g_linked.scanning = scanning;
  for (NSString* key in @[ kBookmark, kName, kKnown ]) {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
  }
  UpdateLinks(Games(), GamesFolder(), {}, true);
  Changed();
}

fs::path LinkedDiscPath(const Game& game, int disc) {
  const auto found = std::ranges::find_if(
      g_linked.discs, [&](const LinkedDisc& linked) { return linked.game == &game && linked.disc == disc; });
  return g_linked.available && found != g_linked.discs.end() ? found->path : fs::path();
}

}  // namespace xenith
