#pragma once

#import "room.h"

// Setting up JIT, one step after the other, with a test at the end that says what is wrong.
@interface JITPage : RoomPage
- (instancetype)init;
@end

namespace xenith {
// Whether setting it up is left to do, as far as can be told without a test.
bool JITNeedsSetup();
}
