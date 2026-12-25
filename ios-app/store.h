// The Store: Free Games, whose makers let anyone pass them on (free_games.h), and My Collection, the games in a folder of the
// player's own network drive shown as a shelf with covers, one tap away from this phone.
#pragma once

#import "room.h"

@interface StorePage : RoomPage
- (instancetype)init;
- (instancetype)initWithCollection;  // opens on My Collection
@end
