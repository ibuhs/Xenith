// "Continue": the games played last, each with a picture of where the player stopped.
#pragma once

#import <UIKit/UIKit.h>

#include <string>
#include <vector>

#include "importer.h"

namespace xenith {

// Library/Continue/<id>.jpg. All on the main thread; reading, writing and shrinking happen away from it.
void KeepLastPicture(const std::string& game, UIImage* picture);
void ForgetLastPicture(const std::string& game);
// The picture when it is at hand. Else nil, and `later` gets it soon, or nil when the game has none. `later` may be nil.
UIImage* LastPictureOf(const std::string& game, void (^later)(UIImage* picture));
// The same as large as it was kept, for the whole screen; read each time. `done` gets nil when the game has none.
void WholeLastPicture(const std::string& game, void (^done)(UIImage* ready));
// Shrinks a picture to what fills that room and unpacks it, both away from the main thread; `done` comes on it.
void FitPicture(UIImage* picture, CGSize room, void (^done)(UIImage* ready));
void ForgetPicturesInMemory();  // the memory is a game's now
extern NSNotificationName const LastPictureChanged;  // object: the game's id

// Takes the picture of the game that runs now, from the view it draws into. Nothing happens without a game, in its
// first seconds, or when the picture came out empty (the one from before stays).
void KeepPictureOfRunningGame(const char* why);
void WatchWindows();  // once a game has begun: also when its window goes before the game says that it ended

// Whether an entry can be in Continue: a game, not a streaming app, an app from the store or an import tile.
bool CanContinue(const Game& game);
// The ones of these that were played, not taken off since, newest first, ten at most.
std::vector<const Game*> GamesToContinue(const std::vector<const Game*>& from);
void RemoveFromContinue(const Game& game);  // until it is played again

// The setting for the Tabs home screen; Rows always have it.
bool ContinueInTabs();
void SetContinueInTabs(bool on);

}  // namespace xenith

// For the emulators' cores, found with dlsym(RTLD_DEFAULT). `image` is a UIImage*, `file` the game as its part names it, or null
// for the game that runs. Any thread.
extern "C" void XenithKeepLastPicture(const char* file, const void* image);

// One of them: the picture, its title, the console and how long ago.
@interface ContinueCard : UICollectionViewCell
// `art` is asked for a picture when the game has none of where it stopped.
- (void)showGame:(const xenith::Game&)game console:(NSString*)console art:(UIImage* (^)(void))art;
- (void)setFocus:(CGFloat)focus;
@end
