// Games that come packed: a .zip, .7z or .rar is unpacked into a folder of its own, and what the library or an emulator can take
// is found in it. Small archives that an emulator reads as they are stay as they are. Never on the main thread.
#pragma once

#include <filesystem>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "net_drive.h"
#include "unpack/unpack.h"

namespace xenith {

// Whether this archive has to be unpacked before the import; false for other files, and for what an emulator takes packed.
bool HasToBeUnpacked(const std::filesystem::path& file);
// Known without looking into it, for one that is still on a drive.
bool WillBeUnpacked(const std::string& name, uint64_t size);

// A Switch's firmware, as a .zip or as a folder of .nca files. It stays as it is: MeloNX installs it from there.
bool HoldsFirmware(const std::filesystem::path& file);

struct UnpackedGames {
  UnpackResult result;
  std::vector<std::filesystem::path> files;  // for the importer: files, and whole folders of a game
};
// `parts` in their order. `folder` must not be there yet; it is removed again when this fails.
UnpackedGames UnpackGames(const std::vector<std::filesystem::path>& parts, const std::filesystem::path& folder,
                          const std::function<bool(uint64_t done, uint64_t whole)>& progress);

// An archive that is still on the drive, for ListArchive. It gives up after a while, or when `going` says no: Failed() then.
class DriveArchive {
 public:
  DriveArchive(NetDrive& drive, const DriveLogin& login, const std::string& share, const std::vector<std::string>& paths, const std::vector<RemoteFile>& files, std::function<bool()> going);
  const ArchiveParts& Parts() const { return parts_; }
  bool Lost() const;  // the drive has to be opened again before it is used for anything else
  bool Failed() const;

  struct State;

 private:
  std::shared_ptr<State> state_;
  ArchiveParts parts_;
};

}  // namespace xenith
