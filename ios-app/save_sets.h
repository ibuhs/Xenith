// What counts as saves for everything Xenith plays that is not a native Xbox 360 port: the Nintendo Switch games, one
// set each, and the emulators, one set each, as an emulator keeps the saves of its games together (a memory card, a
// console's storage with an index). Discs, BIOS files, keys, firmware, settings and caches are never part of a set.
//
//   <set id>/files/...   in a backup, below the set's folder
#pragma once

#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

#include "save_archive.h"

namespace xenith {

struct SaveSet {
  std::string id;     // "switch-<title id>" or "emulator-<console>", also its folder in a backup
  std::string title;
  std::string kind;   // "switch", or the emulator's console: which files are saves
  std::filesystem::path root;
};

// Whether a file, by its path below the set's folder, is a save. Save states are large and only fit the emulator
// version they were made with; automatic backups leave them out.
bool IsSaveFile(const std::string& kind, const std::filesystem::path& inside, bool states);

std::vector<ArchiveEntry> SaveSetEntries(const SaveSet& set, bool states);

// Puts the files of `incoming` (the set's "files" folder of a backup) in place of the set's saves. Those are moved to
// `aside`, which is emptied first, and come back if something fails. States already here stay when `incoming` has none.
std::string ReplaceSaveSet(const SaveSet& set, const std::filesystem::path& incoming, const std::filesystem::path& aside);

// The same for equal contents, whatever the files' dates: what tells whether saves changed.
std::string SavesFingerprint(const std::vector<ArchiveEntry>& entries);

}  // namespace xenith
