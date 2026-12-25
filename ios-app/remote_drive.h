// The other kinds of drive behind NetDrive: FTP (ftp_drive.cpp) and WebDAV (web_drive.mm). Each knows how to list, read,
// write and rename; copying and sending with their rules are here once. The kind is in the address: "ftp://nas.local",
// "ftps://…" (encrypted), "https://cloud.example/dav". Without one it is SMB.
#pragma once

#include "net_drive.h"

namespace xenith {

class RemoteDrive {
 public:
  virtual ~RemoteDrive() = default;
  virtual DriveResult Open(const DriveLogin& login) = 0;
  virtual DriveResult List(const std::string& folder, std::vector<RemoteFile>& files) = 0;
  virtual DriveResult Look(const std::string& path, RemoteFile& file) = 0;
  virtual DriveResult MakeOne(const std::string& folder) = 0;  // the one above it is there
  virtual DriveResult Remove(const std::string& path) = 0;
  virtual DriveResult Free(uint64_t& bytes) = 0;

  DriveResult Copy(const std::string& path, const RemoteFile& expected, const std::filesystem::path& part, const std::function<bool(uint64_t)>& progress);
  DriveResult Send(const std::filesystem::path& file, const std::string& path, const std::function<bool(uint64_t)>& progress);
  DriveResult MakeFolder(const std::string& path);
  DriveResult ReadOn(const std::string& path, uint64_t from, const RemoteFile& expected, const std::function<bool(const void*, size_t)>& sink,
                     const std::function<bool()>& tick);

 protected:
  using Sink = std::function<bool(const void*, size_t)>;  // false: stop
  // Gives the file's bytes from `from` on, in their order. `tick` is asked now and then while nothing comes; false stops.
  virtual DriveResult Read(const std::string& path, uint64_t from, uint64_t whole, const Sink& sink, const std::function<bool()>& tick) = 0;
  // Writes the phone's file from `from` on to the end of `path`.
  virtual DriveResult Write(const std::filesystem::path& file, uint64_t from, uint64_t whole, const std::string& path,
                            const std::function<bool(uint64_t)>& progress) = 0;
  virtual DriveResult Rename(const std::string& from, const std::string& to) = 0;
  virtual bool GoesOn() const = 0;  // an unfinished file can be written on
};

// Null for an SMB address.
std::unique_ptr<RemoteDrive> RemoteFor(const std::string& address);
std::unique_ptr<RemoteDrive> MakeFtpDrive();
std::unique_ptr<RemoteDrive> MakeWebDrive();

// The only "share" these have: the folder in the address.
inline constexpr const char* kWholeDrive = "Files";
bool HiddenOnDrive(const std::string& name);
void SortFiles(std::vector<RemoteFile>& files);

#ifdef XENITH_NET_TEST
extern bool g_trust_any_certificate;  // the test server signs its own
#endif

}  // namespace xenith
