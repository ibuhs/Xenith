// The achievements of the native Xbox 360 games. The runtime knows them only while a game runs, so Xenith keeps a copy
// for the game's page. It draws the pop-up for a new one itself.
#pragma once

#import "host.h"
#import "page.h"

namespace xenith {

// From time to time while a game runs, main thread: copies its list when something is new.
void KeepAchievements(const Game& game);

// "12 of 50  ·  240 of 1000 G", or nil before the game has been played with this version.
NSString* AchievementLine(const Game& game);

}  // namespace xenith

@interface AchievementsPage : RowsPage
- (instancetype)initWithGame:(const xenith::Game&)game;
@end
