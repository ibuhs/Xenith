// A network drive (SMB, or by its address one of remote_drive.h): its shares, its folders, and copying a file from it or to it so that a copy that broke off goes
// on where it stopped. Everything here waits for the network: never on the main thread. Plain C++, tested on a Mac against a
// server that drops its connections (tools/net_drive_test.cpp).
#pragma once

#include <atomic>
#include <cstdint>
#include <filesystem>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace xenith {

struct DriveLogin {
  std::string host;  // "nas.local", "192.168.1.20", also with ":port"; "ftp://…", "ftps://…", "https://…" for the others
  std::string user;  // empty for a guest
  std::string password;
  std::string domain;
};

struct RemoteFile {
  std::string name;
  bool folder = false;
  uint64_t size = 0;
  uint64_t changed = 0;  // seconds since 1970
};

enum class DriveProblem {
  None,
  Unreachable,  // not there, or the network is gone: worth another try
  Refused,      // user name or password
  Missing,      // no such share, folder or file
  Local,        // this phone's storage
  Changed,      // the file is another one than before: begin again
  Exists,       // another file has that name on the drive; it is never replaced
  Full,         // no room left on the drive
  Stopped,
  Other,
};

struct DriveResult {
  DriveProblem problem = DriveProblem::None;
  std::string text;  // for the player
  explicit operator bool() const { return problem == DriveProblem::None; }
};

class NetDrive {
 public:
  NetDrive();
  ~NetDrive();
  NetDrive(const NetDrive&) = delete;
  NetDrive& operator=(const NetDrive&) = delete;

  DriveResult Shares(const DriveLogin& login, std::vector<std::string>& names);
  DriveResult Open(const DriveLogin& login, const std::string& share);
  // Folders first, then files, by name. Hidden ones are left out.
  DriveResult List(const std::string& folder, std::vector<RemoteFile>& files);
  DriveResult Look(const std::string& path, RemoteFile& file);
  // Adds to `part` what is missing of the file. `progress` gets the bytes here in all, and returns false to stop.
  DriveResult Copy(const std::string& path, const RemoteFile& expected, const std::filesystem::path& part,
                   const std::function<bool(uint64_t)>& progress);
  // Gives the file's bytes from `from` on, in their order, without keeping them; `sink` returns false to stop, and so does
  // `tick`, which is asked while nothing comes.
  DriveResult Read(const std::string& path, uint64_t from, const RemoteFile& expected, const std::function<bool(const void*, size_t)>& sink,
                   const std::function<bool()>& tick);
  // The other way: `file` of this phone to `path`. It is written under a name of its own (PartName) and gets its name
  // once it is whole. A file of that name and size that is there already counts as sent.
  DriveResult Send(const std::filesystem::path& file, const std::string& path, const std::function<bool(uint64_t)>& progress);
  DriveResult MakeFolder(const std::string& path);  // with those above it; fine when it is there
  DriveResult Remove(const std::string& path);      // only what Xenith itself wrote
  // On a connection of its own: some drives do not answer this, which ends the connection.
  static DriveResult Free(const DriveLogin& login, const std::string& share, uint64_t& bytes);

 private:
  struct State;
  std::unique_ptr<State> state_;
};

// What Send calls an unfinished file: another file of the phone under the same name gets another one.
std::string PartName(const std::filesystem::path& file, const std::string& path);
// A file name every drive takes.
std::string CleanName(std::string name);

// The names in a .cue, .gdi or .m3u, which belong to the same disc and have to come along.
std::vector<std::string> FilesNamedIn(const std::string& sheet, const std::string& ending);

}  // namespace xenith
