// What Xenith itself shows over a running game of any kind, in the game's own window: the sign while a clip is
// recorded, the Capture button, short notes, and the panel on the phone while the picture is on a television. It lies
// below the game's own menus and lets every other touch through.
#pragma once

#import <UIKit/UIKit.h>

#include "importer.h"

namespace xenith {

// The window of the running game, or nil: the front one that is not the library's.
UIWindow* GameWindow();
// The part that plays a game (its optional methods are in emulators/XenithEmulatorPart.h); nil for a native Xbox 360 game.
Class GamePart(const Game& game);

// Around a game, main thread.
void OverlayGameStarts();
void OverlayGameEnded();

// Adds a view, laid out by `place` with the size of the window and its safe area; takes it away again.
void AddToOverlay(UIView* view, void (^place)(UIView* view, CGRect bounds, UIEdgeInsets safe));
void RemoveFromOverlay(UIView* view);
void LayOutOverlay();
// Out of the way while a screenshot is taken.
void HideOverlay(bool hidden);

// A line at the top for two seconds, with a picture beside it or a symbol. Over the library when no game runs.
void ShowNote(NSString* text, NSString* symbol, UIImage* picture = nil);

}  // namespace xenith
