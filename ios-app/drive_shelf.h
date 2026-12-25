// My Collection in the Store: which of a drive's files are games, for which console, and what they are called. Plain C++,
// tested on a Mac (tools/drive_shelf_test.cpp).
#pragma once

#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace xenith {

struct ShelfItem {
  std::string path;     // on the share
  uint64_t size = 0;    // of all its files
  std::string console;  // as Game::console, empty when neither its ending nor its folders say
  std::string title;    // the file's name without its ending and what stands in brackets
};

struct ShelfFile {
  std::string name;
  uint64_t size = 0;
};

// The games among the files of one folder. The tracks a .cue or .gdi stands for, and the discs of a .m3u, are part of it.
std::vector<ShelfItem> GamesInFolder(const std::string& folder, const std::vector<ShelfFile>& files);

// Whether to look into a folder: not into a console's own files (BIOS, saves) or the inside of an unpacked game.
bool WorthALook(std::string_view folder);
bool InsideOfAGame(const std::vector<std::string>& folders);  // of a folder with these in it

std::string ConsoleOfFolder(std::string_view name);  // "Nintendo - Game Boy Advance" is "gba"; empty when it is none
std::string TitleOfFile(const std::string& name);
// To compare two titles: small letters and digits, "The" and accents' bytes left as they are.
std::string PlainTitle(std::string_view title);

}  // namespace xenith
