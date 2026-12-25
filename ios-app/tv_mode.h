// TV mode: with a television or monitor (AirPlay screen mirroring or a cable) the running game's picture goes there,
// full screen and in the television's own resolution, and the phone becomes the controller. Between games the
// television shows a calm picture of Xenith's. Without it iOS shows the phone's screen there, as for every app.
//
// Since iOS 27 an app gets the television's screen only through a scene accessory, which this file registers. It is on
// only while there is a television to use, so that an iPhone Duo's own second screen, which iOS also offers as an
// external display, is left alone (tv_rules.h).
#pragma once

#import <UIKit/UIKit.h>

#import "host.h"
#import "room.h"

namespace xenith {

enum class TvUse { Ask, Always, Never };
TvUse TvChoice();
void SetTvChoice(TvUse use);
bool TvFill();
void SetTvFill(bool fill);
NSInteger TvEdges();  // what stays black on each side, in percent
void SetTvEdges(NSInteger percent);

// Once, after the library has opened.
void OpenTvMode(UIWindowScene* phone);
// Around a game, main thread.
void TvGameStarts(const Game& game);
void TvGameEnded();

bool TvSupported();   // by this version of iOS
bool TvFound();       // one is connected
bool TvInUse();       // and Xenith shows its own picture there
// The view with the game's picture while Xenith has it on the television, or nil; and for the native games its place.
UIView* TvPictureView();
CGRect TvPicture();
void TvGameFollows();  // a native game asks for the place with every picture; one built before that stays on the phone

extern NSNotificationName const TvChanged;

}  // namespace xenith

@interface TvPage : RoomPage
- (instancetype)init;
@end
