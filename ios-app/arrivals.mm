#import "arrivals.h"

#include <algorithm>
#include <deque>

#import "dialogs.h"
#import "downloads.h"
#import "file_check.h"
#import "host.h"
#import "save_backup.h"
#import "switch_games.h"

namespace fs = std::filesystem;

namespace xenith {

namespace {

using Done = void (^)(std::vector<std::string>, NSString*, bool);
struct Lot {
  std::string id;
  Done done;
};
std::deque<Lot> g_lots;
bool g_busy = false;

// A game's files are imported together; a folder of a Switch game stays one.
void Collect(const fs::path& folder, NSMutableArray<NSURL*>* files) {
  std::error_code ec;
  std::vector<fs::path> here;
  for (const auto& entry : fs::directory_iterator(folder, ec)) {
    here.push_back(entry.path());
  }
  std::ranges::sort(here);
  for (const fs::path& path : here) {
    if (!fs::is_directory(path, ec)) {
      [files addObject:[NSURL fileURLWithPath:Str(path.string())]];
    } else if (HasSwitchPart() && IsSwitchFolder(path)) {
      [files addObject:[NSURL fileURLWithPath:Str(path.string()) isDirectory:YES]];
    } else {
      Collect(path, files);
    }
  }
}

void Next();

void Finish(const Lot& lot, std::vector<std::string> games, NSString* text, bool worked) {
  Log("arrival " + lot.id + (worked ? ": imported" : ": not imported, ") + (worked ? "" : text.UTF8String));
  DropArrival(lot.id);
  lot.done(std::move(games), text, worked);
  g_busy = false;
  Next();
}

void Try(const Lot lot, NSArray<NSURL*>* files) {
  if (!ImportNow(files, ^(std::vector<std::string> games, NSString* text, bool worked) { Finish(lot, std::move(games), text, worked); })) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ Try(lot, files); });
  }
}

void Next() {
  if (g_busy || g_lots.empty()) {
    return;
  }
  g_busy = true;
  const Lot lot = g_lots.front();
  g_lots.pop_front();
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSMutableArray<NSURL*>* files = [NSMutableArray array];
    Collect(ArrivalFolder(lot.id), files);
    NSString* wrong = files.count ? nil : @"Nothing arrived.";
    for (NSURL* file in files) {
      if (!file.hasDirectoryPath && !wrong) {
        const FileReport report = CheckFile(file.fileSystemRepresentation);
        if (report.state == FileState::Short || report.state == FileState::Broken || report.state == FileState::Empty) {
          wrong = [NSString stringWithFormat:@"%@ is damaged%@", file.lastPathComponent,
                                             report.detail.empty() ? @"." : [NSString stringWithFormat:@": %@.", Str(report.detail)]];
        }
      }
    }
    NSString* backup = nil;
    if (!wrong && files.count == 1 && !files.firstObject.hasDirectoryPath && IsSavesBackup(files.firstObject)) {
      const fs::path from = files.firstObject.fileSystemRepresentation, to = DocumentsFolder() / from.filename();
      std::error_code ec;
      if (!fs::exists(to, ec)) {
        fs::rename(from, to, ec);
        backup = ec ? nil : @"This is a backup of saves. It is in Xenith’s folder now: restore it in Settings, under Saves.";
      } else {
        backup = @"This backup of saves is in Xenith’s folder already.";
      }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (wrong || backup) {
        Finish(lot, {}, wrong ?: backup, backup != nil);
        return;
      }
      Try(lot, files);
    });
  });
}

}  // namespace

fs::path ArrivalFolder(const std::string& lot) { return DocumentsFolder() / "Downloads" / lot; }

void DropArrival(const std::string& lot) {
  std::error_code ec;
  if (!lot.empty()) {
    fs::remove_all(ArrivalFolder(lot), ec);
  }
}

int64_t RoomOnPhone() {
  NSNumber* room = nil;
  [[NSURL fileURLWithPath:NSHomeDirectory()] getResourceValue:&room forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:nil];
  return room.longLongValue > 0 ? room.longLongValue : INT64_MAX;
}

void ImportArrival(const std::string& lot, Done done) {
  g_lots.push_back({lot, [done copy]});
  Next();
}

bool ArrivalsWaiting() { return g_busy || !g_lots.empty(); }

}  // namespace xenith
