// What the player changed about their gamepad for native Xbox 360 games, for all of them or for one, and the page for it.
#pragma once

#import "host.h"
#import "page.h"

#include "pad_rules.h"

namespace xenith {

struct Controls {
  PadRules rules;
  bool touch_feedback = true;
};

// The game's own when it has some, otherwise those for all games. Without a game, those for all games.
Controls ControlsFor(const Game* game);

}  // namespace xenith

@interface ControlsPage : RowsPage
// Without a game the page is for all games. `changed` runs after every change, so that a running game follows.
- (instancetype)initWithGame:(const xenith::Game*)game changed:(void (^)(void))changed;
@end
