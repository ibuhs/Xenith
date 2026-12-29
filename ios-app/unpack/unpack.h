// Unpacks a .zip, .7z or .rar that came from outside, also one in several parts, into a new folder of its own. Nothing of it is
// trusted: no path leaves the folder, no links, and not a byte more than the archive announced and the phone has room for.
// Reads and writes as it goes, so an archive can be larger than the memory. Never on the main thread. Plain C++, tested on a
// Mac (tools/unpack_test.py).
//
// .zip: read here, also its 64-bit form, Deflate64 and .z01 parts; other methods, and .7z, by the system's libarchive.
// .rar: 2.9 to 5, also solid ones and parts (rar_decoder.h).
#pragma once

#include <cstdint>
#include <filesystem>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace xenith {

enum class UnpackProblem {
  None,
  Stopped,
  Password,
  Parts,    // one is missing
  Kind,     // not an archive, or packed in a way Xenith does not know
  Damaged,
  Unsafe,   // it wants to write outside its folder, or more than it said
  Room,
  Local,    // this phone's storage
  Source,   // the archive could not be read, for example as the drive is gone
};
struct UnpackResult {
  UnpackProblem problem = UnpackProblem::None;
  std::string text;  // for the player
  explicit operator bool() const { return problem == UnpackProblem::None; }
};

// Where an archive's bytes are: a file here, or one on a drive that is looked into before it is copied.
class ArchiveSource {
 public:
  virtual ~ArchiveSource() = default;
  virtual uint64_t Size() const = 0;
  virtual bool Read(uint64_t from, void* to, size_t size) = 0;  // all of it or false
};
using ArchiveParts = std::vector<std::shared_ptr<ArchiveSource>>;  // in their order
ArchiveParts OpenParts(const std::vector<std::filesystem::path>& files);  // empty when one cannot be opened

struct PackedFile {
  std::string path;
  uint64_t size = 0;
};
struct PackedList {
  std::vector<PackedFile> files;  // without folders and links
  uint64_t bytes = 0;             // of all of them
  bool exact = true;              // false when the archive does not say how large one is
};
// Reads only the archive's own list. An archive that cannot be unpacked here is refused already.
UnpackResult ListArchive(const ArchiveParts& parts, PackedList& list);

// What stays free on the phone.
inline constexpr uint64_t kRoomToKeep = 1'000'000'000;

struct UnpackLimits {
  uint64_t keep_free = kRoomToKeep;
  uint64_t most_bytes = 400'000'000'000;
  size_t most_files = 200'000;
};
// `folder` must not be there yet; it is removed again when this fails. `progress` gets the bytes written, and returns false to
// stop; it may also wait.
UnpackResult Unpack(const ArchiveParts& parts, const std::filesystem::path& folder, const std::function<bool(uint64_t done, uint64_t whole)>& progress,
                    const UnpackLimits& limits = {});

// ---- Names ---

// By its ending: .zip, .7z, .rar, and a part of one (.part2.rar, .r00, .z01, .7z.001).
bool IsArchiveName(const std::string& name);
struct ArchiveSet {
  std::vector<std::string> parts;  // their names in order; one for an ordinary archive
  std::string missing;             // the name of one that should be there
};
// The archive that `name` is or belongs to, from the names next to it.
ArchiveSet PartsOf(const std::string& name, const std::vector<std::string>& siblings);
// Which name stands for the archive: of .part1.rar, .part2.rar the first; of .zip and .z01 the .zip.
std::string FaceOf(const ArchiveSet& set);
std::string ArchiveTitle(const std::string& name);  // without its endings

// ---- What came out ---

// Whether these are the names of a Switch's firmware: hundreds of .nca files named by 32 hex digits. A game that was taken
// apart has a few dozen at most.
bool IsFirmware(const std::vector<std::string>& paths);
// The same for a folder's own files.
bool IsFirmwareFolder(const std::filesystem::path& folder);
std::vector<std::filesystem::path> FirmwareFiles(const std::filesystem::path& folder);

// What release groups and sites put beside a game: .nfo, .txt, .sfv, pictures.
bool Junk(const std::filesystem::path& file);

struct FoundGames {
  std::vector<std::filesystem::path> import;  // files and folders for the importer, all of one disc together
  std::vector<std::filesystem::path> archives;  // inside it, to be unpacked too: the first part of each
};
struct GameTests {
  std::function<bool(const std::filesystem::path&)> file;    // something in Xenith takes this file
  std::function<bool(const std::filesystem::path&)> folder;  // this whole folder is a game
};
FoundGames FindGames(const std::filesystem::path& folder, const GameTests& tests);

}  // namespace xenith
