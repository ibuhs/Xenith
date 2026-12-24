// What Xenith does while a native Xbox 360 game plays: the player's controls, the menu over the game, the frame limit
// and the other options of the renderer, and the achievements.
#pragma once

#include <string>
#include <vector>

#import "host.h"

namespace xenith {

// Around a game, main thread. Adds what the game has to be started with.
void StartPlay(const Game& game, NSString* renderer_library, std::vector<std::string>& arguments);
void EndPlay();

// Over the running game: from its settings, or with LB, RB and Menu held on a controller.
void OpenPlayMenu();

}  // namespace xenith
