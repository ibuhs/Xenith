// "Where was I?": a game that was not played for weeks, on one page. The last picture, the player's note, what was achieved
// last, screenshots and clips. It comes by itself before such a game starts, and from the game's own page.
#pragma once

#import "room.h"

namespace xenith {

bool RecapOn();
void SetRecapOn(bool on);
// Whether it should come before this game starts: played for ten minutes or more, and the last time was three weeks ago.
bool NeedsRecap(const Game& game);
bool HasRecap(const Game& game);  // for the button on its page: played for ten minutes

}  // namespace xenith

@interface RecapPage : RoomPage
// `play` runs once the page has closed.
- (instancetype)initWithGame:(const xenith::Game&)game play:(void (^)(void))play;
@end
