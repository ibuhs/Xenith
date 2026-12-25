#pragma once

#import <UIKit/UIKit.h>

#include <functional>
#include <optional>
#include <string>
#include <vector>

#include "importer.h"
#include "save_sets.h"

namespace xenith {

// Saves that are kept, restored and synced together: a native Xbox 360 port's, a Switch game's, or an emulator's.
struct SaveUnit {
  std::string id;
  std::string title;
  const Game* port = nullptr;
  std::optional<SaveSet> set;  // when it is not a port
};

// Main thread. The unit a game's saves are in, and every one there can be.
std::vector<SaveUnit> SaveUnits();
std::optional<SaveUnit> SaveUnitOf(const Game& game);

// The classic consoles' unit, one game at a time (sync does that). `classics` is the unit of them all. Any thread.
SaveUnit ClassicUnit(const SaveUnit& classics, const std::string& game, const std::string& title);
// The games with saves here.
std::vector<SaveUnit> ClassicUnits(const SaveUnit& classics);
constexpr const char* kClassics = "emulator-retro";

// These three may run on any thread.
std::vector<ArchiveEntry> UnitEntries(const SaveUnit& unit, bool states);
// One .zip with the saves of the units that have any. `count` gets how many had. Returns what went wrong.
std::string WriteBackup(const std::filesystem::path& target, const std::vector<SaveUnit>& units, bool states, int& count);
// Puts one unit's saves back from such a file.
std::string RestoreUnit(const std::filesystem::path& archive, const SaveUnit& unit);

// Packs the saves and settings of the games into one .zip and asks where to keep it.
void BackUpSaves(UIViewController* from, const std::vector<const Game*>& games);
// The same for everything Xenith plays: Xbox 360 ports, Switch games and all emulators.
void BackUpAllSaves(UIViewController* from);

// Asks for a backup, says what is in it and puts it back. `done` runs after a restore.
void RestoreSaves(UIViewController* from, void (^done)(void));
void RestoreSavesFrom(UIViewController* from, NSURL* backup, void (^done)(void));
bool IsSavesBackup(NSURL* file);

// The shaders every native port has recorded on this phone, in one .zip. They are made from the games' own code: for
// the player's own builds, never to be given to others.
void ExportRecordedShaders(UIViewController* from);

}  // namespace xenith
