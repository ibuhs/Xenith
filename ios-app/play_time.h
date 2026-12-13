// How long each game has been played. Only time with the game on the screen counts.
#pragma once

#import <Foundation/Foundation.h>

#include "importer.h"

namespace xenith {

// The clock runs from a game's start to its end and stands still while the app is in the background. What
// it has counted is saved every few seconds, so a crash loses no more than that.
void StartPlayClock(const Game& game);
void StopPlayClock();

NSTimeInterval PlayTime(const Game& game);

// "2 h 10 min", or nil for less than a minute.
NSString* PlayTimeText(const Game& game);

// Once: the sessions from before this was counted, as far as Documents/xenith.log has them.
void CountSessionsInLog();

}  // namespace xenith
