#import "save_backup.h"

#include <algorithm>
#include <format>
#include <system_error>

#import "dialogs.h"
#import "host.h"
#include "save_archive.h"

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

std::string PutBack(const fs::path& folder, const Game& game) {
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

}  // namespace

void BackUpSaves(UIViewController* from, const std::vector<const Game*>& games) {
  std::vector<ArchiveEntry> entries;
  NSMutableArray* list = [NSMutableArray array];
  for (const Game* game : games) {
    const auto saves = SaveEntries(GamesFolder(), *game);
    if (saves.empty()) {
      continue;
    }
    entries.insert(entries.end(), saves.begin(), saves.end());
    NSDictionary* settings = [NSUserDefaults.standardUserDefaults persistentDomainForName:GameDefaultsName(*game)];
    if (settings.count) {
      NSData* data = [NSPropertyListSerialization dataWithPropertyList:settings format:NSPropertyListXMLFormat_v1_0
                                                               options:0 error:nil];
      entries.push_back({.name = game->id + "/settings.plist", .data = Bytes(data)});
    }
    [list addObject:@{@"id" : Str(game->id), @"title" : Str(game->title), @"files" : @(saves.size())}];
  }
  if (list.count == 0) {
    ShowText(from, @"Nothing to back up", games.size() == 1 ? @"This game has not saved anything yet."
                                                            : @"No game has saved anything yet.");
    return;
  }
  NSDateFormatter* format = [NSDateFormatter new];
  format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  format.dateFormat = @"yyyy-MM-dd";
  NSString* date = [format stringFromDate:NSDate.date];
  NSData* manifest = [NSJSONSerialization dataWithJSONObject:@{@"format" : @1, @"date" : date, @"games" : list}
                                                     options:NSJSONWritingPrettyPrinted error:nil];
  entries.insert(entries.begin(), {.name = kManifest, .data = Bytes(manifest)});
  NSString* what = list.count == 1 ? list[0][@"title"] : @"Xenith";
  NSCharacterSet* bad = [NSCharacterSet characterSetWithCharactersInString:@"/:"];
  what = [[what componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@""];
  const fs::path target = Temporary([NSString stringWithFormat:@"%@ Saves %@.zip", what, date].fileSystemRepresentation);
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    const std::string problem = WriteArchive(target, entries);
    dispatch_async(dispatch_get_main_queue(), ^{
      Log(std::format("backup of {} games, {} files: {}", list.count, entries.size(), problem.empty() ? "done" : problem));
      if (problem.empty()) {
        SaveFile(from, [NSURL fileURLWithPath:Str(target.string())]);
      } else {
        ShowText(from, @"No backup was made", Str(problem));
      }
    });
  });
}

void RestoreSaves(UIViewController* from, void (^done)(void)) {
  PickFiles(from, @[ UTTypeZIP ], false, ^(NSArray<NSURL*>* urls) {
    NSURL* url = urls.firstObject;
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
        std::vector<const Game*> games;
        NSMutableArray<NSString*>* titles = [NSMutableArray array];
        for (NSDictionary* entry in found) {
          NSString* name = [entry isKindOfClass:NSDictionary.class] ? entry[@"id"] : nil;
          const auto game = std::ranges::find(Games(), std::string(name.UTF8String ?: ""), &Game::id);
          if (game != Games().end()) {
            games.push_back(&*game);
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
          for (const Game* game : games) {
            const std::string failed = PutBack(folder, *game);
            Log(std::format("restore {}: {}", game->id, failed.empty() ? "done" : failed));
            if (!failed.empty()) {
              [notes addObject:[NSString stringWithFormat:@"%@: %@", Str(game->title), Str(failed)]];
            }
          }
          std::error_code ec;
          fs::remove_all(folder, ec);
          if (done) {
            done();
          }
          ShowText(from, notes.count ? @"Some saves were not restored" : @"Saves restored",
                   notes.count ? [notes componentsJoinedByString:@"\n\n"] : @"The games use them from their next start.");
        });
      });
    });
  });
}

}  // namespace xenith
