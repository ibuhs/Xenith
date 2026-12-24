#import "achievements.h"

#include <algorithm>
#include <filesystem>

#import "dialogs.h"

#if !XENITH_PREVIEW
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

}  // namespace

void KeepAchievements(const Game& game) {
#if !XENITH_PREVIEW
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
  if (!list.count || [list isEqual:before]) {
    return;
  }
  [GameDefaults(game) setObject:list forKey:kList];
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

NSString* AchievementLine(const Game& game) {
  int got = 0, score = 0, most = 0;
  NSArray<NSDictionary*>* const list = ListOf(game);
  for (NSDictionary* one in list) {
    const bool unlocked = [one[@"unlocked"] boolValue];
    got += unlocked;
    score += unlocked ? [one[@"score"] intValue] : 0;
    most += [one[@"score"] intValue];
  }
  return list.count ? [NSString stringWithFormat:@"%d of %lu  ·  %d of %d G", got, (unsigned long)list.count, score, most] : nil;
}

}  // namespace xenith

using namespace xenith;

@implementation AchievementsPage {
  const Game* _game;
}

- (instancetype)initWithGame:(const Game&)game {
  self = [super initWithTitle:@"Achievements"];
  _game = &game;
  return self;
}

- (void)build {
  NSArray<NSDictionary*>* const list = ListOf(*_game);
  if (!list.count) {
    [self text:@"The list appears here after the game has been played once."];
    return;
  }
  [self text:[NSString stringWithFormat:@"%@  ·  %@", Str(_game->title), AchievementLine(*_game)]];
  NSArray<NSDictionary*>* const sorted = [list sortedArrayWithOptions:NSSortStable usingComparator:^(NSDictionary* a, NSDictionary* b) {
    return [b[@"time"] compare:a[@"time"]];
  }];
  __weak AchievementsPage* weakSelf = self;
  for (const bool unlocked : {true, false}) {
    bool first = true;
    for (NSDictionary* one in sorted) {
      if ([one[@"unlocked"] boolValue] != unlocked) {
        continue;
      }
      if (std::exchange(first, false)) {
        [self section:unlocked ? @"Unlocked" : @"To Do" note:nil];
      }
      NSURL* picture = [Folder(*_game) URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.png", one[@"image"]]];
      UIImage* image = unlocked ? [UIImage imageWithContentsOfFile:picture.path] : nil;
      NSString* text = one[unlocked ? @"done" : @"todo"];
      NSString* when = [one[@"time"] doubleValue] > 0
          ? [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:[one[@"time"] doubleValue]]
                                           dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle] : nil;
      NSString* name = one[@"name"];
      [self item:name line:text.length ? text : nil value:[NSString stringWithFormat:@"%@ G", one[@"score"]]
           image:image ?: [UIImage systemImageNamed:unlocked ? @"trophy.fill" : @"lock.fill"] action:^{
        ShowText(weakSelf, name, when ? [NSString stringWithFormat:@"%@\n\nUnlocked %@", text, when] : text);
      }];
    }
  }
}
@end
