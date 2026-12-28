// What the player's other devices have on a network drive. With each sync (cloud_sync.h) a device tells the others which
// of its games are on a drive and where, and what the drive is called there, but never its password. A device that has not got
// a game can then copy it from that drive. Nothing is copied by itself.
#pragma once

#import <Foundation/Foundation.h>

#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "downloads.h"

namespace xenith {

struct ElsewhereBackup {
  std::string game;     // its ID in the library, the same on each device
  std::string title, console;
  Drive drive;          // as the other device knows it
  Source from;          // `drive` in it is that one's ID
  uint64_t size = 0;    // 0 when it was not noted
  double when = 0;      // seconds since 1970
  std::string device;   // "iPhone Duo"
};

// For the sync. The first on the main thread, the second on any; `with_user`: the cloud is the player's own.
struct OwnMarks;
std::shared_ptr<OwnMarks> OwnBackupMarks(bool with_user);
NSDictionary* BackupsForOthers(const OwnMarks& marks);
// Main thread. {device: {name, backups}}; what is known of devices that are not in `devices` any more goes.
void KeepBackupsOfOthers(NSDictionary<NSString*, NSDictionary*>* fresh, NSSet<NSString*>* devices);

// Asks the cloud for the others' lists, on its own: a sync of the saves can take minutes before it comes to them.
extern NSNotificationName const ElsewhereChanged;
enum class ElsewhereLook { NoCloud, Looking, Done, Failed };
void LookForBackups();
ElsewhereLook LookOfBackups();
int DevicesWithBackups();  // whose list is known here

// All on the main thread.
std::optional<ElsewhereBackup> BackupElsewhere(const std::string& game);
std::vector<ElsewhereBackup> GamesElsewhere();  // that are not on this device and can be played on it, by title
std::vector<Drive> DrivesElsewhere();           // that are not in Xenith here
std::optional<Drive> DriveHere(const Drive& elsewhere);  // the same one, as it is known here
bool GetFromDrive(const ElsewhereBackup& backup);  // false when its drive is not in Xenith here, or it is on its way

}  // namespace xenith
