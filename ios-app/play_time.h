// How long each game has been played. Only time with the game on the screen counts.
#pragma once

#import <Foundation/Foundation.h>

#include <map>
#include <string>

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
// Seconds played by day ("2026-12-23"), since Xenith counts days; sessions logged before that are taken from its log.
std::string DayName(NSDate* date);
std::map<std::string, double> PlayDays(const std::string& id);
// How often the game was started. With PlayTime it says how long one sits down for it.
long PlaySessions(const Game& game);

void CountSessionsInLog();

}  // namespace xenith
