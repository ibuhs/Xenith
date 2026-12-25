// The pictures and clips of the games, as files the player also sees in the Files app:
//   <Documents>/Gallery/<game's title>/2026-12-24 18.30.05.png
// Each folder has a small hidden file with the game's id, so a folder can be renamed. Not on the main thread, apart
// from NewShot.
#pragma once

#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

namespace xenith {

struct Shot {
  std::filesystem::path file;
  uint64_t size = 0;
  double when = 0;  // seconds since 1970
  bool clip = false;
  bool moments = false;  // playing can begin inside the clip: the states are in MomentsOf(file)
  bool own = true;  // false for a picture an emulator keeps itself: shown, but never deleted here
};

struct GameShots {
  std::string id;  // the game's; may be of a game that is no longer in the library
  std::string title;
  std::vector<Shot> shots;  // the newest first
  uint64_t size = 0;
};

// Where the next picture or clip of a game goes. Makes the folder; empty when that failed. `stamp` names the file.
std::filesystem::path NewShot(const std::filesystem::path& gallery, const std::string& id, const std::string& title,
                              const std::string& stamp, const std::string& extension);

// The hidden file beside a clip with the states of the game while it was recorded (emulators/XenithEmulatorPart.h).
std::filesystem::path MomentsOf(const std::filesystem::path& clip);

// Every game with pictures, the one with the newest first.
std::vector<GameShots> ReadGallery(const std::filesystem::path& gallery);

// The pictures an emulator has put in folders of its own ("SCREENSHOT", "ScreenShots", "snaps"), up to three folders deep.
std::vector<Shot> PicturesOfEmulator(const std::filesystem::path& folder);

// Adds pictures to a game's, or a new entry, and puts all in order.
void AddShots(std::vector<GameShots>& all, const std::string& id, const std::string& title, std::vector<Shot> shots);

// Removes a file, and its folder when it was the last one in it.
bool DeleteShot(const Shot& shot);

}  // namespace xenith
