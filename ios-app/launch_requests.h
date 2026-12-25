// What other places ask of Xenith: files opened with it from the Files app or a share sheet, and games started from
// the app's icon, Spotlight, Siri and the Shortcuts app.
#pragma once

#import <UIKit/UIKit.h>

#include <string>
#include <vector>

#include "importer.h"

namespace xenith {

// Posted on the main thread when something arrived. The library takes it when it can act on it.
extern NSNotificationName const LaunchRequested;

NSArray<NSURL*>* TakeOpenedFiles();
std::string TakeRequestedPage();  // "downloads", from the copy on the Lock Screen
std::string TakeRequestedGame();  // an id, or empty

// The games offered on the app's icon and in Spotlight. Call when what is ready to play may have changed.
void OfferGames(const std::vector<const Game*>& ready);
// Tells the system that this game is played now, which offers it to Siri and in the Shortcuts app.
void DonateGame(UIViewController* page, const Game& game);

}  // namespace xenith
