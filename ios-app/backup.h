// Automatic Backup: new games and changed saves go to a folder on a network drive by themselves, while Xenith is open and
// nothing is played. And Check My Backups, which looks whether everything that was sent is still there. The work on the
// drive is in backup_core.h; the games go through the queue of downloads.h.
#pragma once

#import <UIKit/UIKit.h>

#include <map>
#include <optional>
#include <set>
#include <string>
#include <vector>

#include "backup_core.h"
#include "importer.h"

namespace xenith {

struct BackupSettings {
  bool on = false, games = true, saves = true, shaders = true, charging = true, wifi = true;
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

// The games that follow the one it is sending, in that order; it hands them to the queue one at a time.
struct BackupNext {
  std::string game;  // its ID in the library
  std::string title;
  uint64_t size = 0;
};
const std::vector<BackupNext>& NextBackups();
NSString* NextBackupsWait();  // why they do not go now, or nil
void BackUpFirst(const std::string& game);
void LeaveOutOfBackup(const std::string& game);  // until Back Up Now
// The consoles that have something to back up: id and name.
std::vector<std::pair<std::string, NSString*>> BackupConsoles();

// ---- On a game's own page ---

// How one game stands. `kind` chooses the color: in order, under way, not there yet, or something to look at.
struct GameBackup {
  enum Kind { Safe, Busy, Open, Trouble } kind = Open;
  NSString *title, *line;
};
// The game's files. Nothing when it has none here and none were sent. Asks no drive: what is known from the last look.
std::optional<GameBackup> FilesBackup(const Game& game);
// Its saves, compared with the newest archive on the drive. Reads them all, so the answer comes later, on the main
// thread; nothing when there are none anywhere.
void SavesBackup(const Game& game, void (^done)(std::optional<GameBackup> state));

// The shaders it recorded, as SavesBackup.
void ShadersBackup(const Game& game, void (^done)(std::optional<GameBackup> state));

// ---- Shaders ---

// A game the player has sent somewhere: its shaders go to the same place.
void SendShaders(const Game& game, const std::string& drive, const std::string& share, const std::string& folder);
// A game has come to this phone: the shaders that are on a drive with it are fetched and put beside those here. `drive`,
// `share` and `paths` say where it was copied from; without them the places Xenith knows of are asked. `done` hears
// whether any came.
void FetchShaders(const std::string& game, const std::string& drive, const std::string& share, const std::vector<std::string>& paths, void (^done)(bool any));

// ---- Check My Backups ---

struct CheckedBackup {
  std::string id;  // for the calls below
  std::string game;  // its ID in the library, empty for saves
  NSString *title, *place;
  Found found = Found::Unknown;
  NSString* detail;
  double when = 0, checked = 0;
  bool saves = false, shaders = false, can_send = false;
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
