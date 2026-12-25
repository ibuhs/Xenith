// The gallery: the screenshots and clips of every game (capture.h takes them, gallery_store.h keeps them).
#pragma once

#import <UIKit/UIKit.h>

#include <filesystem>
#include <string>

#import "room.h"

namespace xenith {

// All games with pictures, or one game's, over `from`.
void OpenGallery(UIViewController* from);
void OpenGameGallery(UIViewController* from, const std::string& id, const std::string& title);
// How many a game has, as last read; 0 until the gallery was read for the first time. Main thread.
size_t GalleryCount(const std::string& id);
// Reads the files again, off the main thread; GalleryRead follows on it.
void GalleryChanged();
extern NSNotificationName const GalleryRead;

// Photos, which Xenith may only add to. `done` on the main thread, may be nil.
bool PhotosAllowed();
void CopyToPhotos(NSArray<NSURL*>* files, void (^done)(NSString* problem));

// The states beside a clip (gallery_store.h) between two of its seconds, for the clip that is cut from it.
bool CutMoments(const std::filesystem::path& from, const std::filesystem::path& to, double start, double end);
NSURL* GalleryFolder();

}  // namespace xenith

@interface GalleryPage : RoomPage
- (instancetype)init;
@end

// How screenshots and clips are taken.
@interface CapturePage : RoomPage
- (instancetype)init;
@end
