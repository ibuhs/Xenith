// The achievements of the native Xbox 360 games, and the lists other games send (trophies.h shows them). The runtime
// knows them only while a game runs, so Xenith keeps a copy. The runtime draws the pop-up for a new one itself.
#pragma once

#import "host.h"
#import "page.h"

namespace xenith {

// From time to time while a game runs, main thread: copies its list when something is new.
void KeepAchievements(const Game& game);

// "12 of 50  ·  240 of 1000 G", or nil when the game's list is not known.
NSString* AchievementLine(const Game& game);

// The kept list, as KeepAchievements wrote it, and the folder with its pictures.
NSArray<NSDictionary*>* SavedAchievements(const Game& game);
NSURL* AchievementPictures(const Game& game);

// Adds what another device unlocked; an achievement is never locked again. Whether something was new.
bool AddAchievements(const Game& game, NSArray<NSDictionary*>* theirs);

// Keeps the lists the emulator parts send (the notification XenithAchievementList) with the game that is running.
void FollowEmulatorAchievements();

}  // namespace xenith
