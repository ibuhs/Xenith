// Change Cover: pictures for a game looked up by its name (GameTDB, the libretro thumbnail collection, Steam, Wikipedia),
// one from Photos, or the game's own again. Nothing is looked up before the player opens the page.
#pragma once

#import <UIKit/UIKit.h>

#include <string>

#import "importer.h"
#import "page.h"

namespace xenith {

// A cover the player chose, which takes the place of the game's own: Library/Covers/<game id>.jpg. The banner is the wide
// picture behind the library that was found with it; often there is none.
NSString* CustomCoverFile(const std::string& id);
NSString* CustomBannerFile(const std::string& id);
void RemoveCustomCover(const std::string& id);

extern NSNotificationName const CoverChanged;  // its object is the game's id

}  // namespace xenith

@interface CoverPage : UIViewController <ControllerPage>
- (instancetype)initWithGame:(const xenith::Game&)game;
@end
