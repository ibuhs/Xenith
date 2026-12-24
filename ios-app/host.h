#pragma once

#import <Foundation/Foundation.h>

#include <filesystem>
#include <string>
#include <vector>

#include "importer.h"

namespace xenith {

// <Documents>, and <Documents>/Games where every game has its folder.
std::filesystem::path DocumentsFolder();
std::filesystem::path GamesFolder();

const std::vector<Game>& Games();
// Streaming apps that have a tile next to the games.
const std::vector<Game>& Apps();

// An upright iPhone Duo shows the game in its upper half and the gamepad in the lower one. Other
// phones are too narrow for that, so games keep them lying.
bool UprightGames();
bool UprightPlay();  // the setting for it (settings.mm)
// The shape of the picture there: 0 Fit, 1 Fill, 2 Zoom.
NSInteger UprightPicture();
void SetUprightPicture(NSInteger shape);
bool IsDuo();

// The settings a game keeps for itself.
NSUserDefaults* GameDefaults(const Game& game);
NSString* GameDefaultsName(const Game& game);

// The app's caches of a game: the shaders it has built.
std::filesystem::path GameCaches(const Game& game);

// Adds a line to Documents/xenith.log.
void Log(const std::string& line);
// Writes every thread's stack to the log, after why.
void LogThreads(const std::string& why);

// Runs a game until it is quit; the library is out of the way meanwhile. Main thread, outside any
// other game. Returns an empty text, or why the game could not run.
std::string PlayGame(const Game& game);

// Around a game: its play time, the log, and the note that finds a crash at the next start.
bool GameIsRunning();
void BeginSession(const Game& game);
void EndSession(const std::string& result);

void NotePlayed(const Game& game);
NSDate* LastPlayed(const Game& game);

// The game that was running when the app last ended by itself, or null. A game that was in the
// background then does not count: iOS ends such apps when it needs the memory. Asking forgets it.
const Game* TakeCrashedGame();

// The newest log of a game and the app's own.
NSArray<NSURL*>* LogsOf(const Game& game);

}  // namespace xenith
