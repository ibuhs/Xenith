#import "save_backup.h"

#include <algorithm>
#include <cstring>
#include <format>
#include <map>
#include <system_error>

#import "dialogs.h"
#import "emulators.h"
#import "host.h"
#import "save_history.h"
#import "switch_games.h"

#include <fstream>
#include <set>

namespace xenith {

namespace fs = std::filesystem;

namespace {

constexpr const char* kManifest = "xenith-saves.json";

std::vector<uint8_t> Bytes(NSData* data) {
  const auto* start = static_cast<const uint8_t*>(data.bytes);
  return {start, start + data.length};
}

fs::path Temporary(const char* name) { return fs::path(NSTemporaryDirectory().fileSystemRepresentation) / name; }

std::string Unpack(const fs::path& archive, const fs::path& folder, NSArray<NSDictionary*>** found) {
  std::error_code ec;
  fs::remove_all(folder, ec);
  std::string problem = ReadArchive(archive, [&](const std::string& name) {
    return name == kManifest ? folder / kManifest : fs::path();
  });
  if (!problem.empty()) {
    return problem;
  }
  NSData* data = [NSData dataWithContentsOfFile:Str((folder / kManifest).string())];
  NSDictionary* manifest = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  if (![manifest isKindOfClass:NSDictionary.class] || ![manifest[@"games"] isKindOfClass:NSArray.class]) {
    return "This file is not a backup made by Xenith.";
  }
  if ([manifest[@"format"] intValue] != 1) {
    return "This backup was made by a newer version of Xenith.";
  }
  *found = manifest[@"games"];
  return ReadArchive(archive, [&](const std::string& name) { return folder / name; });
}

fs::path AsideFolder(const SaveUnit& unit) {
  NSString* library = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject;
  return fs::path(library.fileSystemRepresentation) / "SavesBeforeRestore" / unit.id;
}

std::string PutBack(const fs::path& folder, const SaveUnit& unit) {
  if (unit.set) {
    return ReplaceSaveSet(*unit.set, folder / unit.id / "files", AsideFolder(unit));
  }
  const Game& game = *unit.port;
  std::error_code ec;
  const fs::path user = folder / game.id / "user";
  if (fs::is_directory(user, ec)) {
    if (const std::string problem = ReplaceSaves(GamesFolder(), game, user); !problem.empty()) {
      return problem;
    }
  }
  if (NSDictionary* settings = [NSDictionary dictionaryWithContentsOfFile:Str((folder / game.id / "settings.plist").string())]) {
    NSUserDefaults* defaults = GameDefaults(game);
    for (NSString* key in settings) {
      [defaults setObject:settings[key] forKey:key];
    }
  }
  return {};
}

NSString* Today() {
  NSDateFormatter* format = [NSDateFormatter new];
  format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  format.dateFormat = @"yyyy-MM-dd";
  return [format stringFromDate:NSDate.date];
}

void BackUp(UIViewController* from, const std::vector<SaveUnit>& units, NSString* what) {
  NSCharacterSet* bad = [NSCharacterSet characterSetWithCharactersInString:@"/:"];
  what = [[what componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@""];
  const fs::path target = Temporary([NSString stringWithFormat:@"%@ Saves %@.zip", what, Today()].fileSystemRepresentation);
  const bool one = units.size() == 1;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    int count = 0;
    const std::string problem = WriteBackup(target, units, true, count);
    dispatch_async(dispatch_get_main_queue(), ^{
      Log(std::format("backup of {} games: {}", count, problem.empty() ? "done" : problem));
      if (!problem.empty()) {
        ShowText(from, @"No backup was made", Str(problem));
      } else if (count == 0) {
        ShowText(from, @"Nothing to back up", one ? @"This game has not saved anything yet." : @"No game has saved anything yet.");
      } else {
        SaveFile(from, [NSURL fileURLWithPath:Str(target.string())]);
      }
    });
  });
}

}  // namespace

std::optional<SaveUnit> SaveUnitOf(const Game& game) {
  if (!game.app.empty() || !game.setup.empty() || !game.launch.empty() || !game.shortcut.empty()) {
    return std::nullopt;
  }
  if (IsEmulated(game)) {
    const Emulator* emulator = EmulatorOf(game);
    if (!emulator) {
      return std::nullopt;
    }
    const std::string id = "emulator-" + emulator->console;
    const std::string title = [NSString stringWithFormat:@"%@ games (%@)", emulator->name, emulator->maker].UTF8String;
    return SaveUnit{id, title, nullptr,
                    SaveSet{id, title, emulator->console == "switch" ? "switch-emulator" : emulator->console, EmulatorFolder(*emulator)}};
  }
  if (IsSwitch(game)) {
    return SaveUnit{game.id, game.title, nullptr, SaveSet{game.id, game.title, "switch", SwitchFolder(game)}};
  }
  return SaveUnit{game.id, game.title, &game, std::nullopt};
}

std::vector<SaveUnit> SaveUnits() {
  std::vector<SaveUnit> units;
  const auto add = [&](const Game& game) {
    if (auto unit = SaveUnitOf(game)) {
      units.push_back(std::move(*unit));
    }
  };
  for (const Game& game : Games()) {
    add(game);
  }
  for (const Game* game : SwitchGames()) {
    add(*game);
  }
  for (const Emulator& emulator : Emulators()) {  // also when its games are gone: their saves stay
    Game any;
    any.emulator = emulator.console;
    add(any);
  }
  return units;
}

// A number for a game's name, the same on every device.
static std::string NameNumber(const std::string& name) {
  uint64_t number = 1469598103934665603u;
  for (const unsigned char c : name) {
    number = (number ^ c) * 1099511628211u;
  }
  return std::format("{:016x}", number);
}

// 3DS games are known by their number: which file here is which.
static std::map<std::string, std::string> TitlesOf3DS(const fs::path& root) {
  std::map<std::string, std::string> titles;
  std::error_code ec;
  for (auto at = fs::recursive_directory_iterator(root / "ROMs", ec); !ec && at != fs::recursive_directory_iterator(); at.increment(ec)) {
    std::string kind = at->path().extension().string();
    std::ranges::transform(kind, kind.begin(), [](unsigned char c) { return char(std::tolower(c)); });
    if (kind != ".3ds" && kind != ".cci" && kind != ".cxi" && kind != ".app") {
      continue;
    }
    std::ifstream file(at->path(), std::ios::binary);
    char head[0x120] = {};
    file.read(head, sizeof head);
    const std::string magic(head + 0x100, 4);
    const size_t place = magic == "NCSD" ? 0x108 : magic == "NCCH" ? 0x118 : 0;  // the media's or the program's number
    if (!file || !place) {
      continue;
    }
    uint32_t low;
    std::memcpy(&low, head + place, 4);
    titles[std::format("{:08x}", low)] = at->path().stem().string();
  }
  return titles;
}

SaveUnit ClassicUnit(const SaveUnit& classics, const std::string& game, const std::string& title) {
  SaveUnit unit = classics;
  unit.id = "retro-" + game.substr(0, game.find('/')) + "-" + NameNumber(game);
  unit.title = title;
  unit.set->id = unit.id;
  unit.set->title = title;
  unit.set->game = game;
  return unit;
}

std::vector<SaveUnit> ClassicUnits(const SaveUnit& classics) {
  std::set<std::string> games;
  std::error_code ec;
  for (const char* top : {"Saves", "States"}) {
    for (auto at = fs::recursive_directory_iterator(classics.set->root / top, ec); !ec && at != fs::recursive_directory_iterator(); at.increment(ec)) {
      if (at.depth() == 1 && at->path().filename() == "shaders") {
        at.disable_recursion_pending();
      }
      if (std::string game = ClassicGameOf(at->path().lexically_relative(classics.set->root)); !game.empty()) {
        std::error_code gone;
        if (at->is_regular_file(gone)) {
          games.insert(std::move(game));
        }
      }
    }
  }
  std::map<std::string, std::string> titles;
  if (std::ranges::any_of(games, [](const std::string& game) { return game.starts_with("3ds/"); })) {
    titles = TitlesOf3DS(classics.set->root);
  }
  std::vector<SaveUnit> units;
  for (const std::string& game : games) {
    std::string title = game.substr(game.find('/') + 1);
    if (game.starts_with("3ds/")) {
      const auto known = titles.find(title);
      title = known != titles.end() ? known->second : "Nintendo 3DS game " + title;
    }
    units.push_back(ClassicUnit(classics, game, title));
  }
  return units;
}

std::vector<ArchiveEntry> UnitEntries(const SaveUnit& unit, bool states) {
  return unit.set ? SaveSetEntries(*unit.set, states) : SaveEntries(GamesFolder(), *unit.port);
}

std::string WriteBackup(const fs::path& target, const std::vector<SaveUnit>& units, bool states, int& count) {
  std::vector<ArchiveEntry> entries;
  NSMutableArray* list = [NSMutableArray array];
  for (const SaveUnit& unit : units) {
    const auto saves = UnitEntries(unit, states);
    if (saves.empty()) {
      continue;
    }
    entries.insert(entries.end(), saves.begin(), saves.end());
    if (unit.port) {
      NSDictionary* settings = [NSUserDefaults.standardUserDefaults persistentDomainForName:GameDefaultsName(*unit.port)];
      if (settings.count) {
        NSData* data = [NSPropertyListSerialization dataWithPropertyList:settings format:NSPropertyListXMLFormat_v1_0
                                                                 options:0 error:nil];
        entries.push_back({.name = unit.id + "/settings.plist", .data = Bytes(data)});
      }
    }
    [list addObject:@{@"id" : Str(unit.id), @"title" : Str(unit.title), @"files" : @(saves.size())}];
  }
  count = int(list.count);
  if (count == 0) {
    return {};
  }
  NSData* manifest = [NSJSONSerialization dataWithJSONObject:@{@"format" : @1, @"date" : Today(), @"games" : list}
                                                     options:NSJSONWritingPrettyPrinted error:nil];
  entries.insert(entries.begin(), {.name = kManifest, .data = Bytes(manifest)});
  return WriteArchive(target, entries);
}

std::string RestoreUnit(const fs::path& archive, const SaveUnit& unit) {
  const fs::path folder = Temporary(("restore-" + unit.id).c_str());
  NSArray<NSDictionary*>* found = nil;
  std::string problem = Unpack(archive, folder, &found);
  if (problem.empty()) {
    problem = PutBack(folder, unit);
  }
  std::error_code ec;
  fs::remove_all(folder, ec);
  return problem;
}

void BackUpSaves(UIViewController* from, const std::vector<const Game*>& games) {
  std::vector<SaveUnit> units;
  for (const Game* game : games) {
    if (auto unit = SaveUnitOf(*game)) {
      units.push_back(std::move(*unit));
    }
  }
  BackUp(from, units, units.size() == 1 ? Str(units.front().title) : @"Xenith");
}

void BackUpAllSaves(UIViewController* from) { BackUp(from, SaveUnits(), @"Xenith"); }

bool IsSavesBackup(NSURL* file) {
  // The list is the first thing in a backup, and nothing in it is compressed.
  NSFileHandle* open = [NSFileHandle fileHandleForReadingFromURL:file error:nil];
  NSData* head = [open readDataUpToLength:64 error:nil];
  [open closeFile];
  return head && [head rangeOfData:[Str(kManifest) dataUsingEncoding:NSUTF8StringEncoding] options:0
                             range:NSMakeRange(0, head.length)].location != NSNotFound;
}

void ExportRecordedShaders(UIViewController* from) {
  std::vector<std::pair<std::string, fs::path>> games;
  for (const Game& game : Games()) {
    games.emplace_back(game.id, GameCaches(game));
  }
  const fs::path target = Temporary([NSString stringWithFormat:@"Xenith Shaders %@.zip", Today()].fileSystemRepresentation);
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    std::vector<ArchiveEntry> entries;
    int count = 0;
    for (const auto& [id, caches] : games) {
      const size_t before = entries.size();
      std::error_code ec;
      for (auto at = fs::recursive_directory_iterator(caches, ec); !ec && at != fs::recursive_directory_iterator(); at.increment(ec)) {
        std::error_code gone;
        if (at->is_regular_file(gone) && at->path().parent_path().filename() == "shareable") {
          entries.push_back({.name = id + "/" + at->path().filename().string(), .file = at->path()});
        }
      }
      count += entries.size() > before;
    }
    const std::string problem = entries.empty() ? "" : WriteArchive(target, entries);
    dispatch_async(dispatch_get_main_queue(), ^{
      Log(std::format("recorded shaders of {} games: {}", count, problem.empty() ? "packed" : problem));
      if (!problem.empty()) {
        ShowText(from, @"Not exported", Str(problem));
      } else if (count == 0) {
        ShowText(from, @"No recorded shaders", @"Play an Xbox 360 game first.");
      } else {
        SaveFile(from, [NSURL fileURLWithPath:Str(target.string())]);
      }
    });
  });
}

void RestoreSaves(UIViewController* from, void (^done)(void)) {
  PickFiles(from, @[ UTTypeZIP ], false, ^(NSArray<NSURL*>* urls) { RestoreSavesFrom(from, urls.firstObject, done); });
}

void RestoreSavesFrom(UIViewController* from, NSURL* url, void (^done)(void)) {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    const fs::path folder = Temporary("restore");
    __block std::string problem;
    __block NSArray<NSDictionary*>* found = nil;
    const BOOL scoped = [url startAccessingSecurityScopedResource];
    NSError* error = nil;
    [[NSFileCoordinator new] coordinateReadingItemAtURL:url options:0 error:&error byAccessor:^(NSURL* ready) {
      NSArray<NSDictionary*>* games = nil;
      problem = Unpack(ready.fileSystemRepresentation, folder, &games);
      found = games;
    }];
    if (scoped) {
      [url stopAccessingSecurityScopedResource];
    }
    if (error) {
      problem = error.localizedDescription.UTF8String;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      std::vector<SaveUnit> games;
      const std::vector<SaveUnit> units = SaveUnits();
      NSMutableArray<NSString*>* titles = [NSMutableArray array];
      for (NSDictionary* entry in found) {
        NSString* name = [entry isKindOfClass:NSDictionary.class] ? entry[@"id"] : nil;
        const auto game = std::ranges::find(units, std::string(name.UTF8String ?: ""), &SaveUnit::id);
        if (game != units.end()) {
          games.push_back(*game);
          [titles addObject:Str(game->title)];
        }
      }
      if (problem.empty() && games.empty()) {
        problem = "The backup has no saves for the games in this version of Xenith.";
      }
      if (!problem.empty()) {
        ShowText(from, @"Nothing was restored", Str(problem));
        return;
      }
      NSString* text = [NSString stringWithFormat:@"%@\n\nThis replaces what %@ saved in Xenith now. Those saves "
                                                  @"are set aside on this phone until the next restore.",
                                                  [titles componentsJoinedByString:@"\n"],
                                                  games.size() == 1 ? @"the game has" : @"these games have"];
      Ask(from, games.size() == 1 ? @"Restore this game's saves?" : [NSString stringWithFormat:@"Restore the saves of %zu games?", games.size()],
          WithControllerHint(text, @"Restore", @"Cancel"), @"Restore", @"Cancel", true, ^{
        NSMutableArray<NSString*>* notes = [NSMutableArray array];
        bool emulators = false;
        for (const SaveUnit& game : games) {
          ChoseSaves(game);
          const std::string failed = PutBack(folder, game);
          emulators |= game.id.starts_with("emulator-");
          Log(std::format("restore {}: {}", game.id, failed.empty() ? "done" : failed));
          if (!failed.empty()) {
            [notes addObject:[NSString stringWithFormat:@"%@: %@", Str(game.title), Str(failed)]];
          }
        }
        std::error_code ec;
        fs::remove_all(folder, ec);
        if (done) {
          done();
        }
        ShowText(from, notes.count ? @"Some saves were not restored" : @"Saves restored",
                 notes.count ? [notes componentsJoinedByString:@"\n\n"]
                     : emulators ? @"Close Xenith and open it again before you play an emulated game, so that its emulator reads them."
                                 : @"The games use them from their next start.");
      });
    });
  });
}

}  // namespace xenith
