// The files of the games in the app's folder: links to discs elsewhere, how much space they take, and
// what can be removed.
#pragma once

#include <cstdint>
#include <filesystem>
#include <functional>
#include <string>
#include <vector>

#include "importer.h"

namespace xenith {

// A disc image in the linked folder.
struct LinkedDisc {
  const Game* game = nullptr;
  int disc = 0;
  std::filesystem::path path;
};

// Gives every game its link to the discs found: a game opens <its folder>/<image name> and does not
// know that the file is elsewhere. Discs imported into the app stay in use. With `complete`, links to
// discs that are no longer there are removed; without it, when the folder could not be read, they stay
// and show the game as offline.
void UpdateLinks(const std::vector<Game>& games, const std::filesystem::path& folder,
                 const std::vector<LinkedDisc>& found, bool complete);

struct Usage {
  uint64_t discs = 0;     // images and install files in the app
  uint64_t installed = 0; // install files the game has unpacked
  uint64_t saves = 0;     // saves and settings of the console's kind, and everything else it wrote
  uint64_t shaders = 0;
  bool linked = false;    // plays from the linked folder
  uint64_t Total() const { return discs + installed + saves + shaders; }
};

// `caches` is the game's folder in the app's caches.
Usage MeasureGame(const std::filesystem::path& games, const Game& game, const std::filesystem::path& caches);

// The disc images and install packages of a port that are in its own folder (not links to the
// linked folder), for Export.
std::vector<std::filesystem::path> DiscFiles(const std::filesystem::path& games, const Game& game);

// Removes the discs, the install files and the links. Saves stay.
void RemoveDiscs(const std::filesystem::path& games, const Game& game);

// Whether a file below a game's user folder is part of unpacked install files rather than a save.
bool IsInstalledContent(const std::filesystem::path& inside_user);

// How fast the storage behind a file is: bytes per second in a row, and seconds for one read of 64 KB
// somewhere else in it. Reads about 100 MB. Zeros when it cannot be read.
struct ReadSpeed {
  double in_a_row = 0;
  double jump = 0;
};
ReadSpeed MeasureReading(const std::filesystem::path& file);

}  // namespace xenith
