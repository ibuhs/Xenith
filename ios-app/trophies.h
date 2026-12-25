// The trophy room: the achievements of all games, and those of one game along a trail.
#pragma once

#import <UIKit/UIKit.h>

#include <vector>

#import "importer.h"
#import "page.h"

namespace xenith {

struct Trophy {
  int id = 0;
  NSString *name, *done, *todo;
  int score = 0;
  bool unlocked = false, secret = false;
  NSTimeInterval time = 0;  // 0 when not known
  NSString* picture = nil;  // a file, or an address that starts with http
};

struct TrophySet {
  const Game* game = nullptr;
  std::vector<Trophy> all;
  int got = 0, score = 0, most = 0;
  NSTimeInterval last = 0;  // the newest one
  double Share() const { return all.empty() ? 0 : double(got) / double(all.size()); }
  int Medal() const;  // 0 none, then bronze, silver, gold, platinum at 25, 50, 75 and 100 %
};

TrophySet TrophiesOf(const Game& game);
std::vector<TrophySet> AllTrophies();  // games without a list are left out

}  // namespace xenith

@interface TrophyRoom : UIViewController <ControllerPage>
@end

@interface TrophyTrail : UIViewController <ControllerPage>
- (instancetype)initWithGame:(const xenith::Game&)game;
@end
