// Automatic Backup: new games and changed saves go to a folder on a network drive by themselves, while Xenith is open and
// nothing is played. And Check My Backups, which looks whether everything that was sent is still there. The work on the
// drive is in backup_core.h; the games go through the queue of downloads.h.
#pragma once

#import <UIKit/UIKit.h>

#include <map>
#include <set>
#include <string>
#include <vector>

#include "backup_core.h"
#include "importer.h"

namespace xenith {

struct BackupSettings {
  bool on = false, games = true, saves = true, charging = true, wifi = true;
  int keep = 5;  // archives of each game's saves
  BackupPlace place;
  std::set<std::string> off;  // consoles that are left out
};

// Posted on the main thread when anything of the state below has changed.
extern NSNotificationName const BackupsChanged;

// All on the main thread.
BackupSettings AutomaticBackup();
void SetAutomaticBackup(const BackupSettings& settings);
void StartAutomaticBackup();  // once, with the queue
void BackUpNow();             // does not wait for the charger, and tries again what failed or was stopped
bool BackupWasAskedFor();     // Back Up Now, until it is through
void SavesWereWritten();      // a game has ended

struct BackupState {
  enum Kind { Off, Waiting, Working, Problem, Done } kind = Off;
  NSString *title, *line;
  NSString* last;            // of the last run, or nil
  NSArray<NSString*>* left;  // games that could not be sent, and why
};
BackupState StateOfBackup();
// The consoles that have something to back up: id and name.
std::vector<std::pair<std::string, NSString*>> BackupConsoles();

// ---- Check My Backups ---

struct CheckedBackup {
  std::string id;  // for the calls below
  std::string game;  // its ID in the library, empty for saves
  NSString *title, *place;
  Found found = Found::Unknown;
  NSString* detail;
  double when = 0, checked = 0;
  bool saves = false, can_send = false;
};
std::vector<CheckedBackup> CheckedBackups();
struct CheckProgress {
  bool running = false, thorough = false;
  size_t done = 0, all = 0;
  uint64_t read = 0;
  NSString* now;   // the title
  NSString* note;  // why it ended early
};
CheckProgress ProgressOfCheck();
void CheckBackups(bool thorough);
void StopCheck();
// Sends it once more; never over a file that is there. Nil, or why not.
NSString* SendBackupAgain(const std::string& id);
void ForgetBackup(const std::string& id);

// Before files leave this phone: whether each game is on a drive now, whole and the same as here. Asks the drives.
struct Confirmed {
  bool there = false;
  NSString* why;  // when not
};
void ConfirmBackups(const std::vector<std::string>& games, void (^done)(std::map<std::string, Confirmed> all));

// ---- Restore From Backup ---

void ListBackups(const BackupPlace& place, void (^done)(std::vector<SavedGame> games, NSString* problem));
// Whether this phone has a place for these saves.
bool CanRestore(const SavedGame& game, const SavedVersion& version);
// The saves here go into the history first.
void RestoreBackup(const BackupPlace& place, const SavedGame& game, const SavedVersion& version, void (^done)(NSString* problem));

}  // namespace xenith
