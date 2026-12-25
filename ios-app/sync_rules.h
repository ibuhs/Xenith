// Whose data counts when several devices sync. Every device writes only its own folder in the cloud, so none can
// overwrite another's files. One device is the main one: the others follow its saves, and what they saved themselves
// is offered to it. It takes that by itself only when they started from the very saves it has now, and asks otherwise.
//
// Saves are compared by fingerprint (save_sets.h), empty when there are none.
#pragma once

#include <cstdint>
#include <algorithm>
#include <filesystem>
#include <optional>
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

// On a device that follows: the main one has what this one sent it, and more was saved here since. What is here goes on
// from the main device's saves then, although they were never taken from it.
inline bool SentWasTaken(const std::string& here, const std::string& there, const std::string& agreed, const std::string& sent) {
  return !there.empty() && there == sent && here != there && here != agreed && !here.empty();
}

// What a device that follows counts as agreed, before FollowStep. `took` is what the main device last took from it: while
// that is still what is here, nothing here is new to the main device, whatever was played there since.
inline std::string AgreedNow(const std::string& here, const std::string& there, const std::string& agreed, const std::string& sent,
                             const std::string& took) {
  return SentWasTaken(here, there, agreed, sent) ? there : !here.empty() && here == took ? here : agreed;
}

// On the main device, about another one's saves. `base` is what the main device had when the other one last had the same
// ("" for none, nullopt from a version that does not say). Taken unasked only when that is what is here now, so that
// nothing saved here is passed over, and only once from each base: `used` has those from which something was taken or
// refused, or a version the player put back here would be replaced again.
inline SyncStep OfferStep(const std::string& here, const std::string& offered, const std::string& declined, bool withdrawn,
                          const std::optional<std::string>& base, const std::vector<std::string>& used) {
  if (withdrawn || offered.empty() || offered == here || offered == declined) {
    return SyncStep::Nothing;
  }
  return base && *base == here && std::ranges::find(used, *base) == used.end() ? SyncStep::Take : SyncStep::Choose;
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
