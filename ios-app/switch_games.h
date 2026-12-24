// Nintendo Switch games: NX2Apple's host, built by switch/build.sh into XenithSwitch.framework, with Xenith's
// library in front of it. Everything of theirs is in <Documents>/Switch.
#pragma once

#import <UIKit/UIKit.h>

#include <filesystem>
#include <functional>
#include <vector>

#include "../switch/XenithSwitchPart.h"
#include "importer.h"

namespace xenith {

// Posted on the main thread when a game's state changes.
extern NSNotificationName const SwitchGamesChanged;

// Loads the part if this build has it. Call before the library opens.
void OpenSwitchPart();
bool HasSwitchPart();

// A native Switch game. An emulated one (MeloNX's) has the same console tab but an emulator, and a port that is an
// app of its own has a tile there that opens it (`app`): neither is this.
inline bool IsSwitch(const Game& game) {
  return game.emulator.empty() && game.app.empty() && (game.console == "switch" || game.console == "switch2");
}
// The addresses stay valid.
const std::vector<const Game*>& SwitchGames();
bool SwitchReady(const Game& game);
NSString* SwitchState(const Game& game);  // "Needs its game data"
UIImage* SwitchPicture(const Game& game, bool wide);
std::filesystem::path SwitchFolder(const Game& game);
NSURL* SwitchLog();

// `starts` is called once the game takes the screen and `ended` when it is over; either may come without Play
// having been pressed in the library, as NX2Apple's pages have a button for it too.
struct SwitchEvents {
  std::function<void(const Game&)> starts;
  std::function<void(const Game&)> ended;
  std::function<void(const Game*, NSString*)> attention;  // no text: show the game's page
};
void SetSwitchEvents(SwitchEvents events);
void PlaySwitchGame(const Game& game);
void QuitSwitchGame();

// NX2Apple's settings, over `from`. `game` may be null for the ones of all games.
void OpenSwitchMenu(UIViewController* from, const Game* game, XenithSwitchMenu menu, void (^closed)(void));
bool SwitchMenuIsOpen();

// Whether a picked folder is NX2Apple's, or one of its games' folders.
bool IsSwitchFolder(const std::filesystem::path& folder);
// Copies the data, saves and cheats of the games Xenith has. What is already here is kept. Not on the main thread.
void ImportSwitchFolder(const std::filesystem::path& folder, NSMutableArray<NSString*>* notes, const std::function<bool()>& stopped);
void ReloadSwitchGames();
// Whether a game's data (its RomFS image, add-on content, compiled shaders) is here, and removing it. Saves, cheats
// and settings stay; the game can be given its data again. Main thread, then ReloadSwitchGames.
bool HasSwitchData(const Game& game);
void RemoveSwitchData(const Game& game);
// What a Switch game needs to play, for Export: its data images, DLC and compiled shaders.
std::vector<std::filesystem::path> SwitchExportFiles(const Game& game);

}  // namespace xenith
