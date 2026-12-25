// Whose data counts when several devices sync. Every device writes only its own folder in the cloud, so none can
// overwrite another's files. One device is the main one: the others follow its saves, and what they saved themselves
// is offered to it, never put in place of its own.
//
// Saves are compared by fingerprint (save_sets.h), empty when there are none.
#pragma once

#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

namespace xenith {

enum class SyncStep { Nothing, Take, Choose };

// On a device that follows: `there` is the main device's, `agreed` what this one last took from it or decided about.
inline SyncStep FollowStep(const std::string& here, const std::string& there, const std::string& agreed) {
  if (there.empty() || here == there || there == agreed) {
    return SyncStep::Nothing;  // also: deleted here after it was taken, which is not undone
  }
  return here.empty() || here == agreed ? SyncStep::Take : SyncStep::Choose;
}

// On the main device: whether another one's saves are worth asking about. Never taken without asking.
inline SyncStep OfferStep(const std::string& here, const std::string& offered, const std::string& declined, bool withdrawn) {
  return withdrawn || offered.empty() || offered == here || offered == declined ? SyncStep::Nothing : SyncStep::Choose;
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
