#import "achievements.h"
#import "edition.h"

#include <algorithm>
#include <filesystem>

#import "dialogs.h"
#import "emulators.h"
#import "trophies.h"

#if XENITH_NATIVE
#include <rex/filesystem/xdbf.h>
#include <rex/kernel/title_runtime.h>
#include <rex/xam/achievement_manager.h>
#endif

namespace xenith {

namespace {

NSString* const kList = @"XenithAchievements";  // in the game's own settings

NSURL* Folder(const Game& game) {
  NSURL* support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
  return [support URLByAppendingPathComponent:[NSString stringWithFormat:@"Achievements/%s", game.id.c_str()] isDirectory:YES];
}

NSArray<NSDictionary*>* ListOf(const Game& game) { return [GameDefaults(game) arrayForKey:kList]; }

// `list` with what `other` has unlocked too, at the earlier time.
NSArray<NSDictionary*>* Together(NSArray<NSDictionary*>* list, NSArray* other) {
  NSMutableDictionary* unlocked = [NSMutableDictionary dictionary];
  for (NSDictionary* one in other) {
    if ([one isKindOfClass:NSDictionary.class] && one[@"id"] && [one[@"unlocked"] boolValue]) {
      unlocked[one[@"id"]] = one;
    }
  }
  NSMutableArray<NSDictionary*>* all = [NSMutableArray array];
  for (NSDictionary* one in list) {
    NSDictionary* theirs = one[@"id"] ? unlocked[one[@"id"]] : nil;
    const double mine = [one[@"time"] doubleValue], when = [theirs[@"time"] doubleValue];
    const bool open = [one[@"unlocked"] boolValue];
    if (!theirs || (open && (when <= 0 || (mine > 0 && mine <= when)))) {
      [all addObject:one];
      continue;
    }
    NSMutableDictionary* now = [one mutableCopy];
    now[@"unlocked"] = @YES;
    if (theirs[@"time"]) {
      now[@"time"] = theirs[@"time"];
    }
    [all addObject:now];
  }
  return all;
}

}  // namespace

void KeepAchievements(const Game& game) {
#if XENITH_NATIVE
  rex::kernel::TitleRuntime* runtime = rex::kernel::GetProcessRuntime();
  if (!runtime || !runtime->IsRunning()) {
    return;
  }
  rex::xam::IAchievementManager& manager = runtime->GetAchievementManager();
  NSArray<NSDictionary*>* const before = ListOf(game);
  NSMutableArray<NSDictionary*>* list = [NSMutableArray array];
  for (const rex::Achievement& one : manager.ListAchievements()) {
    const auto when = manager.GetUnlockTime(one.id);
    [list addObject:@{
      @"id" : @(one.id), @"image" : @(one.image_id), @"score" : @(one.gamerscore), @"name" : Str(one.label) ?: @"",
      @"done" : Str(one.description) ?: @"", @"todo" : Str(one.unachieved_description) ?: @"", @"unlocked" : @(when.has_value()),
      // Counted in 100 ns since 1601.
      @"time" : @(when && *when ? double(*when) / 1e7 - 11644473600.0 : 0.0),
    }];
  }
  if (!list.count) {
    return;
  }
  NSArray<NSDictionary*>* const now = Together(list, before);  // with what other devices unlocked
  if ([now isEqual:before]) {
    return;
  }
  [GameDefaults(game) setObject:now forKey:kList];
  NSURL* folder = Folder(game);
  if (before.count != list.count || ![folder checkResourceIsReachableAndReturnError:nil]) {
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    const auto data = runtime->GetTitleXDBF();
    for (NSDictionary* one in list) {
      const auto picture = data && data->IsValid()
          ? data->GetEntry(rex::filesystem::XDBFSection::kImage, [one[@"image"] unsignedLongLongValue]) : rex::filesystem::XDBFBlock{};
      if (picture && picture.size) {
        [[NSData dataWithBytes:picture.buffer length:picture.size]
            writeToURL:[folder URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.png", one[@"image"]]] atomically:YES];
      }
    }
  }
#endif
}

NSArray<NSDictionary*>* SavedAchievements(const Game& game) { return ListOf(game); }

bool AddAchievements(const Game& game, NSArray<NSDictionary*>* theirs) {
  NSArray<NSDictionary*>* const before = ListOf(game);
  for (NSDictionary* one in theirs) {
    if (![one isKindOfClass:NSDictionary.class]) {
      return false;
    }
  }
  NSArray<NSDictionary*>* const now = before.count ? Together(before, theirs) : theirs;
  if (!now.count || [now isEqual:before]) {
    return false;
  }
  [GameDefaults(game) setObject:now forKey:kList];
  return true;
}
NSURL* AchievementPictures(const Game& game) { return Folder(game); }

NSString* AchievementLine(const Game& game) {
  const TrophySet set = TrophiesOf(game);
  return set.all.empty() ? nil : [NSString stringWithFormat:@"%d of %zu  ·  %d of %d %@", set.got, set.all.size(), set.score, set.most,
                                                            IsEmulated(game) ? @"points" : @"G"];
}

void FollowEmulatorAchievements() {
  [NSNotificationCenter.defaultCenter addObserverForName:@"XenithAchievementList" object:nil queue:NSOperationQueue.mainQueue
                                              usingBlock:^(NSNotification* note) {
    NSArray* list = note.userInfo[@"list"];
    if (const Game* game = RunningEmulatedGame(); game && [list isKindOfClass:NSArray.class] && list.count) {
      [GameDefaults(*game) setObject:Together(list, ListOf(*game)) forKey:kList];
    }
  }];
}

}  // namespace xenith
