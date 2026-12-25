// The pages for games that come from a computer's browser (web_door.h) and go from phone to phone (phone_link.h).
#pragma once

#import "importer.h"
#import "room.h"

@interface ComputerPage : RoomPage
- (instancetype)init;
@end

@interface ReceivePage : RoomPage  // from another iPhone
- (instancetype)init;
@end

@interface SendToPhonePage : RoomPage
- (instancetype)initWithGame:(const xenith::Game&)game;
@end
