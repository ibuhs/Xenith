// What Automatic Backup and Check My Backups do on a drive, without the app around it: sending a game's saves as an
// archive with a date, taking the oldest of its own archives away, looking whether what was sent is still there, and the
// lists that say what Xenith wrote. Everything here waits for the network: never on the main thread. Tested on a Mac
// against real servers (tools/backup_test.mm).
//
//   <folder>/Games/<Console>/...
//   <folder>/Saves/<Console>/<Title>/2026-12-24 17.40.12.zip
//   <folder>/Shaders/<Console>/<Title>/2026-12-24 17.40.12.zip
//   <folder>/Xenith Lists/<device> <number>.json
//
// Nothing on a drive is ever written over, and only a file that is in this phone's own list, with the contents it was
// sent with, is ever deleted.
#pragma once

#import <Foundation/Foundation.h>

#include <cstdint>
#include <filesystem>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <vector>

#include "net_drive.h"

namespace xenith {

struct BackupPlace {
  std::string drive, share, folder;
  bool operator==(const BackupPlace&) const = default;
  std::string Below(const std::string& path) const { return folder.empty() ? path : folder + "/" + path; }
};

inline constexpr uint64_t kAnySize = UINT64_MAX;  // it was not noted
struct KeptFile {
  std::string path;  // on the drive
  uint64_t size = kAnySize;
  std::string hash;  // SHA-256, empty when it was not made
};
NSArray* FilesToList(const std::vector<KeptFile>& files);
std::vector<KeptFile> FilesFromList(id list);

// What a look at the drive said of a game or an archive.
enum class Found { Unknown, Fine, Missing, Different, Unreachable };
NSString* FoundName(Found found);  // as it is stored
Found FoundNamed(id name);

using Going = std::function<bool()>;  // false: stop

// Empty when the file cannot be read, changed meanwhile, or `going` said no.
std::string HashOf(const std::filesystem::path& file, const Going& going);
// The same, but a file that has not changed since is not read again while Xenith is open. `read` is told of each piece.
std::string KeptHashOf(const std::filesystem::path& file, const Going& going, const std::function<void(uint64_t)>& read = nullptr);

// A connection that comes back by itself a few times.
class DriveLine {
 public:
  DriveLine(DriveLogin login, std::string share, Going going) : login_(std::move(login)), share_(std::move(share)), going_(std::move(going)) {}
  // Runs `act` with the drive open; again on a new connection when that one broke.
  DriveResult Run(const std::function<DriveResult(NetDrive&)>& act, int tries = 3);
  // Looks at a file. A folder that was listed once answers for its files; what is not in it is asked for by name.
  DriveResult Look(const std::string& path, RemoteFile& file);
  DriveResult HashThere(const std::string& path, const RemoteFile& file, std::string& hash, const std::function<void(uint64_t)>& read = nullptr);
  DriveResult Free(uint64_t& bytes);
  void Forget() { listed_.clear(); }
  bool going() const { return going_(); }

 private:
  DriveResult Open();
  DriveLogin login_;
  std::string share_;
  Going going_;
  std::unique_ptr<NetDrive> drive_;
  std::map<std::string, std::optional<std::map<std::string, RemoteFile>>> listed_;
};

// ---- The archives of saves this phone has sent ---

struct KeptSave {
  BackupPlace place;
  std::string unit, title, path, part, print, hash;
  uint64_t size = 0;
  double when = 0;
  bool there = false;  // it arrived and was read back; before that it is only meant to be there
  Found found = Found::Unknown;  // by the last check
  double checked = 0;
};

// The list on this phone. Any thread; each change is on the disk before it returns.
class SaveBook {
 public:
  explicit SaveBook(std::filesystem::path file);
  std::vector<KeptSave> All() const;
  void Put(const KeptSave& save);  // by place and path
  void Drop(const KeptSave& save);
  void Found(const KeptSave& save, xenith::Found found, double when);  // if it is still in the list
  std::string Device() const;  // eight letters of its own
  int NextList(const BackupPlace& place);
  std::vector<std::string> ListsOf(const BackupPlace& place) const;
  void SetLists(const BackupPlace& place, const std::vector<std::string>& names);

 private:
  void Write() const;
  mutable std::mutex lock_;
  std::filesystem::path file_;
  std::vector<KeptSave> all_;
  std::string device_;
  int list_ = 0;
  std::map<std::string, std::vector<std::string>> lists_;
};

struct SaveSource {
  std::string unit, title, console;
  std::function<std::string()> print;  // of the saves as they are now, empty when there are none
  std::function<std::string(const std::filesystem::path&)> pack;  // what went wrong, or empty
  std::string top = "Saves";  // the folder: shaders have one of their own
};
// The archives with a game's shaders are kept as those with its saves are. Their unit: "shaders:<game>".
inline constexpr const char* kShadersUnit = "shaders:";
inline bool IsShaders(const KeptSave& save) { return save.unit.starts_with(kShadersUnit); }

// Whether these saves are not on the drive yet, or an archive was left half done or is one too many. Asks no drive.
bool SaveIsDue(const SaveBook& book, const BackupPlace& place, const SaveSource& source, const std::string& print, size_t keep);

struct SaveOutcome {
  DriveResult result;
  bool sent = false;      // a new archive is there
  bool changing = false;  // the game wrote meanwhile: later
  int removed = 0;
};
// `staging` keeps the packed archive until it has arrived, so that one that broke off goes on.
SaveOutcome SendSaves(SaveBook& book, DriveLine& line, const BackupPlace& place, const SaveSource& source, size_t keep,
                      const std::filesystem::path& staging, double now);

// ---- Lists on the drive, for a phone that has lost its own ---

// Writes this phone's list under a new name and then removes the one it wrote before.
DriveResult WriteList(SaveBook& book, DriveLine& line, const BackupPlace& place, NSArray* games, const std::filesystem::path& staging);
// The newest of every device: {device, saves, games}.
DriveResult ReadLists(DriveLine& line, const BackupPlace& place, const std::filesystem::path& staging, NSMutableArray<NSDictionary*>* lists);

// ---- Looking whether everything is there ---

struct Verdict {
  Found found = Found::Unknown;
  std::string detail;
};
// `files` gets the hashes and sizes it did not have. `local` says where this phone has a file of the list, or nothing.
Verdict CheckFiles(DriveLine& line, std::vector<KeptFile>& files, bool thorough, const std::function<std::filesystem::path(const KeptFile&)>& local,
                   const std::function<void(uint64_t)>& read = nullptr);

// A game under another name than before: whether files of the same contents are on the drive already. `known` are the
// lists of files that were sent there. Reads the phone's files only when the sizes fit.
// The files here are read once for all of `known`, and only when one of them has their sizes. `which`: the one that was found.
std::vector<KeptFile> SameFilesThere(DriveLine& line, const std::vector<std::filesystem::path>& files, const std::vector<std::vector<KeptFile>>& known,
                                     size_t* which = nullptr, const std::function<void(uint64_t)>& read = nullptr);

// ---- Putting saves back ---

struct SavedVersion {
  std::string path, unit, hash;
  uint64_t size = 0;
  double when = 0;
  bool own = false;  // this phone sent it
};
struct SavedGame {
  std::string console, title;
  std::vector<SavedVersion> versions;  // newest first
};
DriveResult ListSaves(const SaveBook& book, DriveLine& line, const BackupPlace& place, NSArray<NSDictionary*>* lists, std::vector<SavedGame>& games);
// The newest shaders of a game, looked for in the Shaders folder beside or above each of `near` (paths of the game's own
// files, or folders), as every device sent them, at most three.
DriveResult ListShaders(const SaveBook& book, DriveLine& line, const std::vector<std::string>& near, const std::string& console, const std::string& title,
                        std::vector<SavedVersion>& versions);
// Copies one to `target` and checks it.
DriveResult FetchSave(DriveLine& line, const SavedVersion& version, const std::filesystem::path& target);

std::string FolderName(const std::string& title);
std::string DateName(double when);         // "2026-12-24 17.40.12"
double DateOfName(const std::string& name);  // 0 when it is not one

}  // namespace xenith
