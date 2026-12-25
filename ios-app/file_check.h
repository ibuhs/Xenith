// Whether a game's file is whole. Formats that say how long they are get compared with the file; reads headers and
// tables, not the whole game, so it takes milliseconds. Plain C++, tested on a Mac (tools/file_check_test.cpp).
#pragma once

#include <filesystem>
#include <string>

namespace xenith {

enum class FileState {
  Good,     // as long as it says it is
  Unknown,  // a format that does not say, or one Xenith does not know: nothing wrong was found
  Missing,
  Empty,
  InCloud,  // only its name is on the phone
  Short,    // the end is missing: a copy that broke off
  Broken,   // its beginning is not what its name says
  Parts,    // a file it names is missing
};

struct FileReport {
  FileState state = FileState::Unknown;
  std::string detail;  // "needs 4.1 GB, has 2.0 GB", or the missing part's name
};

FileReport CheckFile(const std::filesystem::path& file);

}  // namespace xenith
