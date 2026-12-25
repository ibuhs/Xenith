// Gathers what shelf_rules.h needs to know of every game in the library.
#pragma once

#import <UIKit/UIKit.h>

#include <string>
#include <vector>

#include "importer.h"
#include "shelf_rules.h"

namespace xenith {

// All games that are games: no streaming apps, other apps or import tiles. The addresses stay valid.
std::vector<const Game*> LibraryGames();
const Game* LibraryGame(const std::string& id);
bool GameIsReady(const Game& game);

// Main thread. Sizes and "runs cool" are as last measured: 0 and unknown before the first MeasureLibrary.
std::vector<Facts> LibraryFacts();
// Reads the sizes of all games away from the main thread, then calls `done` on it.
void MeasureLibrary(void (^done)(void));
bool LibraryMeasured();

// Its files that Xenith could remove and the player bring again: discs or game data, never saves.
std::vector<std::filesystem::path> GameFiles(const Game& game);
// Removes them. An empty text when it worked. Main thread; then refresh the library.
std::string RemoveGameFiles(const Game& game);

bool PhoneIsHot();

// Smart collections kept as tabs of the library.
NSArray<NSString*>* SmartTabs();
void SetSmartTab(const std::string& shelf, bool kept);

}  // namespace xenith
