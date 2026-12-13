// One folder outside the app, for example on a USB drive, whose discs the games play from without
// being copied. The app remembers the folder and looks through it again at each start.
#pragma once

#import <Foundation/Foundation.h>

#include <string>
#include <vector>

#include "game_files.h"

namespace xenith {

// Posted on the main thread when a look through the folder has ended, or the folder came or went.
extern NSNotificationName const LinkedFolderChanged;

struct LinkedFolder {
  bool linked = false;
  bool available = false;  // false when its drive is not connected
  bool scanning = false;
  std::string name;
  std::vector<LinkedDisc> discs;
  std::vector<std::string> notes;  // images of Xenith's games that it cannot use, and why
  int other_games = 0;             // images of games Xenith does not have
  int archives = 0;                // .7z, .zip and .rar files
  int not_downloaded = 0;          // images that are still in iCloud only
  ReadSpeed speed;                 // zeros until measured
};

// Main thread only, like everything here.
const LinkedFolder& Linked();

// Uses `folder`, picked by the player, from now on. `done` runs when it has been looked through and its
// speed is known. Returns a problem, or an empty text.
std::string LinkFolder(NSURL* folder, void (^done)(void));

// At app start and when the app becomes active: finds the folder again and looks through it.
void ReopenLinkedFolder();
void ScanLinkedFolder(void (^done)(void));
void UnlinkFolder();

// The image of a disc in the linked folder, or an empty path.
std::filesystem::path LinkedDiscPath(const Game& game, int disc);

}  // namespace xenith
