// The network drives the player added, the ones found on the network, and the games on them.
#pragma once

#import "downloads.h"
#import "room.h"

@interface DrivesPage : RoomPage
- (instancetype)init;
// To choose a folder instead of games: `chosen` gets it, with the page still there.
- (instancetype)initToChoose:(void (^)(const xenith::Drive& drive, const std::string& share, const std::string& folder))chosen;
- (instancetype)initToChoose:(void (^)(const xenith::Drive& drive, const std::string& share, const std::string& folder))chosen title:(NSString*)title here:(NSString*)here;
@end

// A place on a drive.
@interface DrivePlace : NSObject
- (instancetype)initWithDrive:(const xenith::Drive&)drive share:(const std::string&)share folder:(const std::string&)folder;
@end

// The games on this phone, to pick those that go to a drive; asks for the folder when `place` is nil.
@interface SendPage : RoomPage
- (instancetype)initWithPlace:(DrivePlace*)place;
@end
// The same for one game, without the list.
void SendToDrive(UIViewController* from, const xenith::Game& game);
