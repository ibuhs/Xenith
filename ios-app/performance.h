// How a game ran, read from the lines its renderer writes into the game's log every 300 frames.
#pragma once

#include <filesystem>
#include <string>
#include <vector>

namespace xenith {

struct Performance {
  std::string start;     // "2026-12-13 15:52", as logged
  double seconds = 0;    // covered by the lines
  double frame_rate = 0; // over all counted frames, menus and loading included
  double lowest = 0;     // of the lines
  int longest = 0;       // ms, the longest frame
  int gpu = 0;           // the highest share of time the GPU was busy, %
  int heat = 0;          // the highest, 0 to 3
};

// The sessions of a log folder, newest first. Logs without such a line are left out.
std::vector<Performance> ReadPerformance(const std::filesystem::path& logs);

}  // namespace xenith
