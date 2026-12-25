#pragma once
// Apps the player adds to the App Store tab: found in the App Store by name, or opened by a shortcut of their own. iOS does
// not let an app see which others are installed, so they are added by hand and kept in Xenith's defaults.
#import <UIKit/UIKit.h>

#include <vector>

#import "importer.h"

namespace xenith {

// The Add App tile, then the apps added, in the order they were added.
const std::vector<const Game*>& AddedApps();
bool IsAddedApp(const Game& game);  // one the player added, not the Add App tile
bool IsAddAppTile(const Game& game);

// Asks for a name, searches the App Store and adds the app chosen; or takes a title and a shortcut's name.
void AddApp(UIViewController* from, void (^added)(void));
// Asks, then takes the app off the tab (the app itself stays on the phone).
void AskToRemoveAddedApp(UIViewController* from, const Game& game, void (^removed)(void));

// Tiles built into this copy that open another app (PC and Switch ports, listed at build time). The player can take
// one off the library; it is hidden, not deleted, and Settings lists the removed ones to bring any of them back.
bool IsAppTile(const Game& game);
bool IsHiddenAppTile(const Game& game);
std::vector<const Game*> HiddenAppTiles();  // by title
void RestoreAppTile(const Game& game);
void RestoreAppTiles();  // all of them
// Either kind: an app tile or an app the player added.
bool IsRemovableApp(const Game& game);
void AskToRemoveApp(UIViewController* from, const Game& game, void (^removed)(void));

// Its icon from the App Store, saved after the first time; nil until it has come (the library is then told).
UIImage* AddedAppCover(const Game& game);

}  // namespace xenith
