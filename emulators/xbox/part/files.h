// What the Xbox part reads and makes itself: the console's discs, its hard disk and its settings memory (EEPROM).
// Plain C++, so that it is tested on the Mac (test/files_test.cpp).
#pragma once

#include <cstdint>
#include <cstdio>
#include <memory>
#include <optional>
#include <string>
#include <vector>

namespace xbox {

// A disc's file system (XDVDFS): in an image made for playing it begins at the start, in one of a whole disc after the
// part a DVD player sees.
class Disc {
 public:
  struct Entry {
    std::string name;
    uint32_t sector = 0, size = 0;
    bool folder = false;
  };
  static std::optional<Disc> Open(const std::string& path);

  uint64_t offset() const { return offset_; }  // of the file system in the file
  std::optional<Entry> Find(const char* name);  // in the uppermost folder, whatever its case
  std::vector<uint8_t> Read(const Entry& entry, uint64_t from, size_t length);  // empty: it could not be read

 private:
  bool At(uint64_t offset, void* out, size_t length);
  std::shared_ptr<FILE> file_;
  uint64_t offset_ = 0;
  uint32_t root_ = 0, root_size_ = 0;
};

// What a game's default.xbe says of it.
struct Game {
  std::string title;        // UTF-8
  std::string id;           // as it is printed on the disc: "MS-004"
  uint32_t number = 0;      // the whole title ID
  uint32_t regions = 0;     // kNorthAmerica, kJapan, kElsewhere
  uint32_t disc = 0;        // of a game on several, from 0
  uint64_t offset = 0;      // of the file system in the image
  int width = 0, height = 0;
  std::vector<uint8_t> picture;  // RGBA; the game's own small picture, when it has one
};
enum : uint32_t { kNorthAmerica = 1, kJapan = 2, kElsewhere = 4 };

// An original Xbox game's disc image, and nothing else: an Xbox 360 disc has the same file system, with default.xex.
std::optional<Game> ReadGame(const std::string& path, bool with_picture = true);

// The console's own two files, as the player's console has them. Null, or what is wrong with it.
const char* BootRomProblem(const std::string& path);
const char* FlashProblem(const std::string& path);

// An empty, formatted 8 GB hard disk, as a qcow2 image that grows with what is written to it. False: it could not be
// written.
bool MakeHardDisk(const std::string& path, uint32_t seed);

// The settings memory. The region has to be the game's; its numbers (serial, network address, the key of the hard
// disk) are random and have to stay with the hard disk, as games sign their saves with them.
struct Settings {
  uint32_t region = kNorthAmerica;
  int language = 1;     // 1 English, 2 Japanese, 3 German, 4 French, 5 Spanish, 6 Italian, 7 Korean, 8 Chinese, 9 Portuguese
  bool wide = true;     // 16:9
  bool p480 = true, p720 = true, i1080 = false;
  bool hz60 = true;     // for games made for Europe
};
bool MakeSettings(const std::string& path, const Settings& settings);    // a new one
bool ChangeSettings(const std::string& path, const Settings& settings);  // everything but the region, which is locked in

}  // namespace xbox
