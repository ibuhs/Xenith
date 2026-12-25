// Finding a game's cover in the open collections: GameTDB by the ID inside a DS or 3DS game or by title, and the libretro
// thumbnail collection by the closest name. Used by the retro part (covers that come by themselves) and by Xenith's
// Change Cover page (ios-app/cover_search.mm), each with a copy of its own.
#pragma once

#import <UIKit/UIKit.h>

#include <vector>

namespace xr {

// "ADME" of a DS game, "AREE" of a 3DS game (.3ds, .cci, .cxi, .app); nil when the file has none.
NSString* GameCode(NSString* console, NSString* file);

// Where GameTDB may have the front cover of that game, best first. Consoles: nds, 3ds, wii, gamecube, wiiu, switch.
NSArray<NSURL*>* GameTDBCovers(NSString* console, NSString* code);

// The libretro collection's folders for a console, empty for one it has not.
NSArray<NSString*>* CoverFolders(NSString* console);

struct CoverHit {
  NSString* name;  // as the collection writes it, without its ending; for GameTDB the title
  NSString* code;  // GameTDB's ID, nil in the libretro collection
  double score;    // 1: the same title
};

// The names in one of the folders, or GameTDB's titles, that are like `title`, closest first and at most `most`. The lists
// are kept in Caches for two weeks. `done` runs on the main thread, with none when there is no connection.
void FindInFolder(NSString* folder, NSString* title, size_t most, void (^done)(std::vector<CoverHit>));
void FindInGameTDB(NSString* console, NSString* title, size_t most, void (^done)(std::vector<CoverHit>));

// How alike two titles are, 0 to 1. Tags in brackets, accents, signs and small words do not count; another number does
// ("Mario Kart 7" is not "Mario Kart 8").
double Alike(NSString* one, NSString* other);
constexpr double kSameGame = 0.86;  // from here on it is taken for the game without asking

// A picture of the libretro collection. `kind`: Named_Boxarts, Named_Titles or Named_Snaps.
NSURL* CoverURL(NSString* folder, NSString* kind, NSString* name);

// The front alone, square: the DS and 3DS scans of the two collections have the case's spine next to it (left on a DS case,
// right on a 3DS one). Any other picture comes back as it is.
UIImage* WithoutSpine(NSString* console, UIImage* picture);

// Gets a picture. A link inside the libretro collection (a small file with another file's name) is followed.
void GetPicture(NSURL* url, void (^done)(NSData* data, UIImage* picture));

}  // namespace xr
