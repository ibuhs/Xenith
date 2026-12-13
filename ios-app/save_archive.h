// Saves of one or more games in one .zip file that the player can keep anywhere.
//
//   xenith-saves.json          what is inside
//   <game id>/user/...         the game's saves, without the install files it has unpacked
//   <game id>/settings.plist   the settings made in the game's panel
#pragma once

#include <cstdint>
#include <filesystem>
#include <functional>
#include <string>
#include <vector>

#include "importer.h"

namespace xenith {

struct ArchiveEntry {
  std::string name;
  std::vector<uint8_t> data;      // used when `file` is empty
  std::filesystem::path file;
};

// Returns an empty text, or what went wrong.
std::string WriteArchive(const std::filesystem::path& target, const std::vector<ArchiveEntry>& entries);

// The files of the archive. `open` gets a name and says where that file goes, or an empty path to leave
// it out. Archives packed again by another program are read as well.
std::string ReadArchive(const std::filesystem::path& archive,
                        const std::function<std::filesystem::path(const std::string&)>& place);

bool HasSaves(const std::filesystem::path& games, const Game& game);

// The save files of a game as entries below "<id>/user/".
std::vector<ArchiveEntry> SaveEntries(const std::filesystem::path& games, const Game& game);

// Puts `incoming` in place of the game's saves. Unpacked install files stay. The saves from before are
// kept in user-before-restore.
std::string ReplaceSaves(const std::filesystem::path& games, const Game& game, const std::filesystem::path& incoming);

// Deletes the saves and keeps unpacked install files.
void DeleteSaves(const std::filesystem::path& games, const Game& game);

}  // namespace xenith
