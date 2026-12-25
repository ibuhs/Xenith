// Screenshots and clips of the running game, whatever plays it: a native Xbox 360 game, a native Switch game or an
// emulator. They go into the gallery (gallery.h). Clips are recorded with ReplayKit, which records Xenith alone and for
// which iOS asks the player each time it begins.
#pragma once

#import <UIKit/UIKit.h>

#import "host.h"

namespace xenith {

// Around a game, main thread.
void CaptureGameStarts(const Game& game);
void CaptureGameEnded();

void TakeScreenshot();
enum class Clip { None, Starting, Recording, Saving };
Clip ClipNow();
void StartClip();
void StopClip();         // and keeps it
void SaveLastSeconds();  // the last 15, when they are kept
bool LastSecondsReady();
// Called when something of the above has changed; one receiver.
void SetCaptureChanged(void (^changed)(void));

// The picture has gone to a television or come back: the phone's screen, which clips record, does not have it then.
void CapturePictureMoved(bool away);

// The player's choices.
bool CaptureKeys();  // LB, RB and View: a screenshot; held for a second: a clip
void SetCaptureKeys(bool on);
bool CaptureButtonShown();
void SetCaptureButtonShown(bool on);
bool KeepsLastSeconds();
void SetKeepsLastSeconds(bool on);
bool CopiesToPhotos();
void SetCopiesToPhotos(bool on);
NSString* CaptureKeysText();  // "LB, RB and View", as the connected controller calls them

// Keeps a picture a game's part made itself. False when there is no game or no room.
bool KeepPicture(UIImage* picture);

}  // namespace xenith

// For the parts and the games, which find the class by name: what can be done now, to put into a menu of their own.
// Each entry has `name` (NSString), `symbol` (an SF Symbol) and `act`, a block to run once the menu has closed.
@interface XenithHost (Capture)
+ (NSArray<NSDictionary<NSString*, id>*>*)captureItems;
+ (BOOL)keepScreenshot:(UIImage*)picture;
@end
