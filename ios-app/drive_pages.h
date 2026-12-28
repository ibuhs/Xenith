// The network drives the player added, the ones found on the network, and the games on them.
#pragma once

#import "downloads.h"
#import "backups_elsewhere.h"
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

// The games that another device of the player's has on a drive and that are not on this one.
@interface ElsewherePage : RoomPage
- (instancetype)init;
@end
// The card that opens it; nil without a cloud.
RoomCard* ElsewhereCard(UIViewController* page);
// Copies one of them here, and shows Downloads. Asks for the drive's password first when the drive is not in Xenith here.
void GetGameFromDrive(UIViewController* from, const xenith::ElsewhereBackup& backup);

// The games on this phone, to pick those that go to a drive; asks for the folder when `place` is nil.
@interface SendPage : RoomPage
- (instancetype)initWithPlace:(DrivePlace*)place;
@end
// The same for one game, without the list.
void SendToDrive(UIViewController* from, const xenith::Game& game);
