// Automatic Backup, Check My Backups and Restore From Backup.
#pragma once

#import "room.h"

@interface BackupPage : RoomPage
- (instancetype)init;
@end

@interface CheckPage : RoomPage
- (instancetype)init;
@end

// The saves on the drive, game by game. Asks for the folder when Automatic Backup has none.
@interface RestorePage : RoomPage
- (instancetype)init;
@end
