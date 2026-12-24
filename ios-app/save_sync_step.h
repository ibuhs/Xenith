// What to do with one game's saves when a second device keeps them in the same folder. Each is the fingerprint of
// the saves (save_sets.h), empty when there are none; `agreed` is what this device and the folder last had in common.
#pragma once

#include <string>

namespace xenith {

enum class SyncStep { Nothing, Send, Take, Choose };

inline SyncStep NextSyncStep(const std::string& here, const std::string& folder, const std::string& agreed) {
  if (here == folder) {
    return SyncStep::Nothing;
  }
  if (folder.empty()) {
    return SyncStep::Send;
  }
  if (here.empty()) {
    // Deleted here after the last sync: not brought back, and not deleted for the other device either.
    return folder == agreed ? SyncStep::Nothing : SyncStep::Take;
  }
  if (folder == agreed) {
    return SyncStep::Send;
  }
  return here == agreed ? SyncStep::Take : SyncStep::Choose;
}

}  // namespace xenith
