#pragma once

#import <UIKit/UIKit.h>

#include "importer.h"
#import "page.h"
#import "room.h"

UIImage* Cover(const xenith::Game& game);

// What the games take on the phone, which of them have not been touched in months, and a way to take those off it.
@interface StoragePage : RoomPage
- (instancetype)initWithOpenGame:(void (^)(const xenith::Game&))openGame;
@end

// Links, looks through and unlinks the folder the games can play from.
@interface LinkedFolderPage : RowsPage
@end

// One line about the linked folder as it is now.
NSString* LinkedText();

// Asks for a folder and says what was found in it. `copy` gets the images whose install files have to be
// copied to the phone, when the player wants that.
extern NSNotificationName const CopyInstallFilesRequested;  // its object is an array of file URLs
void ChooseLinkedFolder(UIViewController* from);
#if XENITH_PREVIEW
void LinkForTest(UIViewController* from, NSString* folder);
#endif

// The images in the linked folder that games still need install files from.
NSArray<NSURL*>* InstallDiscsToCopy(uint64_t* size);
