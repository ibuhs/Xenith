// Free Games in the Store: games whose makers let anyone pass them on. The list is in the app (free_games.json) and, newer,
// in Xenith's repository; the games themselves come from their makers' pages, and only a file that is byte for byte the one
// that was looked at gets in.
#pragma once

#import <UIKit/UIKit.h>

#include <string>
#include <vector>

#include "importer.h"

namespace xenith {

struct FreeGame {
  std::string id, title, console, maker, license, genre, about;
  std::string home, file, sha256;
  std::vector<std::string> pictures;
  uint64_t size = 0;
  int players = 1;
};

// All on the main thread.
const std::vector<FreeGame>& FreeGames();  // those this build can play
const FreeGame* FreeGameNamed(const std::string& id);
void LookForMoreFreeGames();  // once a day; FreeGamesChanged when there are others

enum class FreeState { Offered, Waiting, Getting, Adding, Failed, Here };
struct FreeProgress {
  FreeState state = FreeState::Offered;
  double share = 0;
  NSString* problem = nil;
  const Game* game = nullptr;  // in the library, when Here
};
FreeProgress StateOfFreeGame(const FreeGame& game);
void GetFreeGame(const FreeGame& game);
void StopFreeGame(const std::string& id);

// Posted on the main thread when any of the above changed.
extern NSNotificationName const FreeGamesChanged;

// A picture from the web, kept in Caches. `done` on the main thread, with nil when there is none.
void StorePicture(NSURL* url, CGFloat most, void (^done)(UIImage*));

}  // namespace xenith
