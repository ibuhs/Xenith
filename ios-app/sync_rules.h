// Whose saves count when several devices sync: there is one save, the one played last. Every device writes only its own
// folder in the cloud, so none can overwrite another's files. Beside its saves is a note with their fingerprint
// (save_sets.h) and the time they were made by playing, which goes along when another device takes them. What a device
// replaces goes into its history first.
#pragma once

#include <algorithm>
#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

namespace xenith {

constexpr double kNeverSaved = -1;

struct SaveStamp {
  std::string print;          // empty: no saves
  double when = kNeverSaved;  // whole seconds since 1970; 0 for saves from before there were stamps
};

// What a device's saves are now. `last` is what it knew, `touched` whether a game was played or a backup put back since,
// `written` the date of the newest file. An emulator that only started may write too: that is no newer save.
inline SaveStamp StampNow(const SaveStamp& last, const std::string& here, bool touched, double written) {
  if (here == last.print) {
    return last;
  }
  if (here.empty()) {
    return {"", last.when};  // deleted here: comes back only when it is played on elsewhere
  }
  // Later than what it goes on from, also when the devices' clocks differ.
  return {here, touched || last.when == kNeverSaved ? std::max(written, last.when + 1) : last.when};
}

// Whether a device with `here` takes `there`.
inline bool Newer(const SaveStamp& there, const SaveStamp& here) {
  return !there.print.empty() && there.print != here.print && there.when > here.when;
}

// The shader stores a port records: only whole entries this device lacks are added, and nothing is ever removed.
struct StoreMerge {
  bool usable = false;    // `from` is a store of the same format and version as `to`, or `to` is empty
  size_t added = 0;
  std::vector<uint8_t> merged;  // filled when something was added
};
StoreMerge MergeStore(const std::vector<uint8_t>& to, const std::vector<uint8_t>& from);
// The same for the same entries in any order; 0 for what is no store.
uint64_t StorePrint(const std::vector<uint8_t>& store);
std::vector<uint8_t> ReadWhole(const std::filesystem::path& file);

}  // namespace xenith
