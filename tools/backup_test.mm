// One step of a backup from a Mac, against a drive that tools/backup_test.py runs, spoils and takes away. Prints JSON.
//   clang++ -std=c++23 -O1 -fobjc-arc -Iios-app -Ilocal/network/macosx/include tools/backup_test.mm ios-app/{backup_core.mm,net_drive.cpp,
//     remote_drive.cpp,ftp_drive.cpp,web_drive.mm,save_archive.cpp,save_sets.cpp,game_files.cpp,importer.cpp} local/network/macosx/libsmb2.dylib ... -o <program>
#import "backup_core.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <fstream>
#include <thread>

#include "save_archive.h"
#include "save_sets.h"

using namespace xenith;
namespace fs = std::filesystem;

static void Print(NSDictionary* what) {
  NSData* data = [NSJSONSerialization dataWithJSONObject:what options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes error:nil];
  std::printf("%s\n", [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String);
}
static NSString* S(const std::string& text) { return [NSString stringWithUTF8String:text.c_str()]; }

static std::vector<ArchiveEntry> Entries(const fs::path& folder) {
  std::vector<ArchiveEntry> all;
  for (const auto& one : fs::recursive_directory_iterator(folder)) {
    if (one.is_regular_file()) {
      all.push_back({fs::relative(one.path(), folder).string(), {}, one.path()});
    }
  }
  std::ranges::sort(all, {}, &ArchiveEntry::name);
  return all;
}

// <program> <host> <share> <folder> <state folder> <seconds before it stops, 0 for never> save|check|list|same|restore|manifest ...
int main(int argc, char** argv) {
  @autoreleasepool {
    const std::vector<std::string> args(argv, argv + argc);
    const auto begun = std::chrono::steady_clock::now();
    const double limit = std::stod(args[5]);
    const Going going = [&] { return limit == 0 || std::chrono::duration<double>(std::chrono::steady_clock::now() - begun).count() < limit; };
    const fs::path state = args[4], staging = state / "outgoing";
    SaveBook book(state / "book.json");
    DriveLine line({args[1], "player", "secret"}, args[2], going);
    const BackupPlace place{args[1], args[2], args[3]};
    const std::string& what = args[6];
    if (what == "save") {  // <unit> <title> <console> <folder with the saves> <how many to keep> <date> [a file that changes meanwhile]
      const fs::path saves = args[10];
      const SaveSource source{args[7], args[8], args[9],
                              [&] { return fs::exists(saves) ? SavesFingerprint(Entries(saves)) : ""; },
                              [&](const fs::path& target) {
                                const std::string problem = WriteArchive(target, Entries(saves));
                                if (args.size() > 13) {
                                  std::ofstream(saves / args[13], std::ios::app) << "more";
                                }
                                return problem;
                              }, std::getenv("TOP") ? std::getenv("TOP") : "Saves"};
      const size_t keep = std::stoul(args[11]);
      const bool due = SaveIsDue(book, place, source, source.print(), keep);
      const SaveOutcome out = due ? SendSaves(book, line, place, source, keep, staging, std::stod(args[12])) : SaveOutcome{};
      Print(@{@"due" : @(due), @"problem" : @(int(out.result.problem)), @"text" : S(out.result.text), @"sent" : @(out.sent), @"changing" : @(out.changing), @"removed" : @(out.removed)});
    } else if (what == "manifest") {
      const DriveResult result = WriteList(book, line, place, @[], staging);
      Print(@{@"problem" : @(int(result.problem)), @"text" : S(result.text)});
    } else if (what == "check") {  // <list of files> <thorough 0|1> <folder of the phone's copies or "">
      std::vector<KeptFile> files = FilesFromList([NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:S(args[7])] options:0 error:nil]);
      const ::Verdict verdict = CheckFiles(line, files, args[8] == "1", [&](const KeptFile& file) {
        const fs::path here = fs::path(args[9]) / fs::path(file.path).filename();
        return !args[9].empty() && fs::exists(here) ? here : fs::path();
      });
      Print(@{@"found" : FoundName(verdict.found), @"detail" : S(verdict.detail), @"files" : FilesToList(files)});
    } else if (what == "same") {  // <list of files> <the phone's files...>
      const std::vector<std::vector<KeptFile>> known = {FilesFromList([NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:S(args[7])] options:0 error:nil])};
      Print(@{@"there" : FilesToList(SameFilesThere(line, std::vector<fs::path>(args.begin() + 8, args.end()), known))});
    } else if (what == "same-of-many") {  // <list of files> <how many others of that size come first> <the phone's files...>
      const std::vector<KeptFile> one = FilesFromList([NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:S(args[7])] options:0 error:nil]);
      std::vector<std::vector<KeptFile>> known(std::stoul(args[8]), one);
      for (std::vector<KeptFile>& other : known) {
        for (KeptFile& file : other) {
          file.hash = std::string(64, '0');
        }
      }
      known.push_back(one);
      uint64_t read = 0, again = 0;
      size_t which = 0;
      const std::vector<fs::path> files(args.begin() + 9, args.end());
      const auto there = SameFilesThere(line, files, known, &which, [&](uint64_t size) { read += size; });
      known.pop_back();
      const auto none = SameFilesThere(line, files, known, nullptr, [&](uint64_t size) { again += size; });
      Print(@{@"there" : FilesToList(there), @"which" : @(which), @"read" : @(read), @"none" : @(none.size()), @"again" : @(again)});
    } else if (what == "shaders") {  // <console> <title> <path of the game on the drive, or a folder> <target for the newest>
      std::vector<SavedVersion> versions;
      DriveResult result = ListShaders(book, line, {args[9]}, args[7], args[8], versions);
      NSMutableArray* all = [NSMutableArray array];
      for (const SavedVersion& one : versions) {
        [all addObject:S(one.path)];
      }
      if (result && !versions.empty()) {
        result = FetchSave(line, versions.front(), args[10]);
      }
      Print(@{@"problem" : @(int(result.problem)), @"text" : S(result.text), @"found" : all});
    } else if (what == "list" || what == "restore") {  // restore: <title> <which, 0 is the newest> <target>
      NSMutableArray* lists = [NSMutableArray array];
      std::vector<SavedGame> games;
      DriveResult result = ReadLists(line, place, staging, lists);
      if (result) {
        result = ListSaves(book, line, place, lists, games);
      }
      NSMutableArray* all = [NSMutableArray array];
      for (const SavedGame& game : games) {
        for (const SavedVersion& one : game.versions) {
          [all addObject:@{@"title" : S(game.title), @"console" : S(game.console), @"path" : S(one.path), @"unit" : S(one.unit), @"hash" : S(one.hash), @"own" : @(one.own), @"when" : @(one.when)}];
        }
        if (result && what == "restore" && game.title == args[7]) {
          result = FetchSave(line, game.versions.at(std::stoul(args[8])), args[9]);
        }
      }
      Print(@{@"problem" : @(int(result.problem)), @"text" : S(result.text), @"saves" : all, @"lists" : @(lists.count)});
    }
  }
}
