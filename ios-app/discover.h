// The Discover page: "What should I play?", the player's statuses, the collections that fill themselves, and the way to
// the drives, the health check and the storage helper.
#pragma once

#import "room.h"
#include "shelf_rules.h"

@interface DiscoverPage : RoomPage
- (instancetype)init;
@end

// One collection that fills itself.
@interface SmartPage : RoomPage
- (instancetype)initWithShelf:(const xenith::SmartShelf&)shelf;
@end
