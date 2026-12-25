#include "remote_drive.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>

namespace xenith {

#ifdef XENITH_NET_TEST
bool g_trust_any_certificate = false;
#endif

namespace {
struct Descriptor {
  int value;
  ~Descriptor() {
    if (value >= 0) close(value);
  }
};
std::string NameOf(const std::string& path) { return std::filesystem::path(path).filename().string(); }
}  // namespace

std::unique_ptr<RemoteDrive> RemoteFor(const std::string& address) {
  if (address.starts_with("ftp://") || address.starts_with("ftps://")) {
    return MakeFtpDrive();
  }
  if (address.starts_with("http://") || address.starts_with("https://")) {
    return MakeWebDrive();
  }
  return nullptr;
}

bool HiddenOnDrive(const std::string& name) {
  return name.empty() || name.starts_with(".") || name.starts_with("$") || name.starts_with("@") || name == "System Volume Information";
}

void SortFiles(std::vector<RemoteFile>& files) {
  const auto lower = [](std::string text) {
    std::ranges::transform(text, text.begin(), [](unsigned char c) { return char(std::tolower(c)); });
    return text;
  };
  std::ranges::sort(files, {}, [&](const RemoteFile& file) { return std::pair(!file.folder, lower(file.name)); });
}

DriveResult RemoteDrive::Copy(const std::string& path, const RemoteFile& expected, const std::filesystem::path& part,
                              const std::function<bool(uint64_t)>& progress) {
  RemoteFile now;
  if (DriveResult result = Look(path, now); !result) {
    return result;
  }
  if (now.size != expected.size || now.changed != expected.changed) {
    return {DriveProblem::Changed, now.name + " was changed on the drive."};
  }
  const Descriptor out{open(part.c_str(), O_RDWR | O_CREAT, 0644)};
  struct stat info {};
  if (out.value < 0 || fstat(out.value, &info) != 0) {
    return {DriveProblem::Local, "This phone could not make the file."};
  }
  uint64_t here = uint64_t(info.st_size);  // whole from its beginning: written in order
  if (here > now.size) {
    if (ftruncate(out.value, 0) != 0) {
      return {DriveProblem::Local, "This phone could not write the file."};
    }
    here = 0;
  }
  if (!progress(here)) {
    return {DriveProblem::Stopped, ""};
  }
  if (here == now.size) {
    return {};
  }
  DriveResult broke;
  const DriveResult result = Read(path, here, now.size, [&](const void* data, size_t size) {
    if (here + size > now.size) {
      broke = {DriveProblem::Changed, now.name + " became longer on the drive."};
      return false;
    }
    for (size_t written = 0; written < size;) {
      const ssize_t n = pwrite(out.value, static_cast<const char*>(data) + written, size - written, off_t(here + written));
      if (n <= 0) {
        broke = {DriveProblem::Local, errno == ENOSPC ? "This phone is full." : "This phone could not write the file."};
        (void)ftruncate(out.value, off_t(here));
        return false;
      }
      written += size_t(n);
    }
    here += size;
    if (!progress(here)) {
      broke = {DriveProblem::Stopped, ""};
      return false;
    }
    return true;
  }, [&] { return progress(here); });
  if (!broke) {
    return broke;
  }
  if (result.problem == DriveProblem::Changed) {
    (void)ftruncate(out.value, 0);  // a server that cannot begin in the middle: the next try takes the file from its start
    return {DriveProblem::Unreachable, result.text};
  }
  if (!result) {
    return result;
  }
  return here == now.size ? DriveResult{} : DriveResult{DriveProblem::Unreachable, "The connection to the drive was lost."};
}

DriveResult RemoteDrive::ReadOn(const std::string& path, uint64_t from, const RemoteFile& expected,
                                const std::function<bool(const void*, size_t)>& sink, const std::function<bool()>& tick) {
  uint64_t here = from;
  if (here >= expected.size) {
    return {};
  }
  bool longer = false, stopped = false;
  const DriveResult result = Read(path, from, expected.size, [&](const void* data, size_t size) {
    longer = here + size > expected.size;
    stopped = longer || !sink(data, size);
    here += stopped ? 0 : size;
    return !stopped;
  }, tick);
  if (longer) {
    return {DriveProblem::Changed, expected.name + " became longer on the drive."};
  }
  if (stopped) {
    return {DriveProblem::Stopped, ""};
  }
  return !result || here == expected.size ? result : DriveResult{DriveProblem::Unreachable, "The connection to the drive was lost."};
}

DriveResult RemoteDrive::Send(const std::filesystem::path& file, const std::string& path, const std::function<bool(uint64_t)>& progress) {
  const std::string name = NameOf(path);
  struct stat info {};
  if (stat(file.c_str(), &info) != 0) {
    return {DriveProblem::Local, name + " is no longer on this phone."};
  }
  const uint64_t whole = uint64_t(info.st_size);
  RemoteFile there;
  if (DriveResult result = Look(path, there); result) {
    if (there.folder || there.size != whole) {
      return {DriveProblem::Exists, "The drive already has another " + name + " in this folder."};
    }
    progress(whole);
    return {};
  } else if (result.problem != DriveProblem::Missing) {
    return result;
  }
  const std::string part = PartName(file, path);
  uint64_t here = 0;
  if (DriveResult result = Look(part, there); result) {
    if (GoesOn() && there.size <= whole) {
      here = there.size;
    } else if (DriveResult gone = Remove(part); !gone) {
      return gone;
    }
  } else if (result.problem != DriveProblem::Missing) {
    return result;
  }
  if (!progress(here)) {
    return {DriveProblem::Stopped, ""};
  }
  if (here < whole || whole == 0) {
    if (DriveResult result = Write(file, here, whole, part, progress); !result) {
      return result;
    }
  }
  // As long as it should be, before it gets its name.
  if (DriveResult result = Look(part, there); !result) {
    return result;
  }
  if (there.size != whole) {
    Remove(part);
    return {DriveProblem::Changed, name + " did not arrive whole."};
  }
  // Some servers rename over a file that is there. One may have come in the meantime.
  if (DriveResult result = Look(path, there); result) {
    return {DriveProblem::Exists, "The drive already has another " + name + " in this folder."};
  } else if (result.problem != DriveProblem::Missing) {
    return result;
  }
  return Rename(part, path);
}

DriveResult RemoteDrive::MakeFolder(const std::string& path) {
  for (size_t at = 0; at != std::string::npos && !path.empty();) {
    at = path.find('/', at + 1);
    const std::string folder = path.substr(0, at);
    RemoteFile there;
    if (DriveResult result = Look(folder, there); result) {
      if (!there.folder) {
        return {DriveProblem::Exists, "The drive has a file called " + there.name + " where a folder is needed."};
      }
    } else if (result.problem != DriveProblem::Missing) {
      return result;
    } else if (DriveResult made = MakeOne(folder); !made) {
      return made;
    }
  }
  return {};
}

}  // namespace xenith
