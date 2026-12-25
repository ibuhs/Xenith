// Backups made without being asked: after a game its saves go into a small history on this phone, and, when the
// player chose a folder for it (iCloud Drive, for example), to their other devices through that folder.
#pragma once

#import <UIKit/UIKit.h>

#include "page.h"
#include "save_backup.h"

namespace xenith {

// Posted on the main thread when the state of the sync has changed.
extern NSNotificationName const SavesSynced;

// Call when a game has ended, or was found to have ended by itself. Main thread; the work is done behind it.
void SavesMayHaveChanged(const Game& game);

// What this unit's saves are now, for telling whether they changed; empty when there are none. Not on the main thread.
std::string SavesPrint(const SaveUnit& unit);
// Puts a backup of the unit in place of its saves, which go into the history first. Main thread; `done` gets nil or what
// went wrong. Not while a game runs.
void RestoreKept(const SaveUnit& unit, const std::filesystem::path& archive, void (^done)(NSString* problem));

// Looks at the sync folder; `found` runs on the main thread when saves there are waiting for the player's decision.
void SyncSaves(void (^found)(void));

#if XENITH_PREVIEW
void SyncWithForTest(NSString* folder);  // a folder of the Mac, as if it had been chosen
#endif

}  // namespace xenith

// Backups, history and sync of all saves.
@interface SavesPage : RowsPage
- (instancetype)initWithChanged:(void (^)(void))changed;
@end
