#include "net_drive.h"

#include "remote_drive.h"

#include <fcntl.h>
#include <poll.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <deque>
#include <format>
#include <sstream>

#include <smb2/smb2.h>
#include <smb2/libsmb2.h>
#include <smb2/libsmb2-raw.h>
#include <smb2/libsmb2-share-enum.h>

namespace xenith {

namespace {

using Clock = std::chrono::steady_clock;
constexpr int kAnswer = 12;   // seconds a drive has to answer; one that sleeps needs a few to wake
constexpr uint32_t kBlock = 1u << 20;
constexpr size_t kAhead = 6;  // blocks asked for at once: the way there and back costs time once, not for each

std::string Lower(std::string text) {
  std::ranges::transform(text, text.begin(), [](unsigned char c) { return char(std::tolower(c)); });
  return text;
}

DriveResult Problem(int error, const std::string& what) {
  switch (error < 0 ? -error : error) {
    case EACCES:
    case EPERM:
    case ECONNREFUSED * 1000:
      return {DriveProblem::Refused, "The drive did not accept the user name or password."};
    case ENOENT:
    case ENOTDIR:
    case ENODEV:
    case EBADF:
      return {DriveProblem::Missing, what + " is not on the drive."};
    case ECONNREFUSED:
    case ECONNRESET:
    case ECONNABORTED:
    case ENOTCONN:
    case ENETRESET:
    case ENETDOWN:
    case ENETUNREACH:
    case EHOSTUNREACH:
    case EHOSTDOWN:
    case ETIMEDOUT:
    case EPIPE:
    case EIO:
    case EAGAIN:
    case ENOEXEC:
      return {DriveProblem::Unreachable, "The drive does not answer."};
    default:
      return {DriveProblem::Other, what + " could not be read: " + std::strerror(error < 0 ? -error : error) + "."};
  }
}

DriveResult NotWritten(int error, const std::string& what) {
  switch (error < 0 ? -error : error) {
    case EACCES:
    case EPERM:
    case EROFS:
      return {DriveProblem::Refused, "The drive does not let this user write here."};
    case ENOSPC:
      return {DriveProblem::Full, "The drive is full."};
    default:
      return Problem(error, what);
  }
}

struct Answer {
  bool done = false;
  int status = 0;
  void* data = nullptr;
};
void Answered(smb2_context*, int status, void* data, void* to) {
  auto* answer = static_cast<Answer*>(to);
  *answer = {true, status, data};
}

}  // namespace

struct NetDrive::State {
  smb2_context* smb = nullptr;
  bool open = false;
  std::unique_ptr<RemoteDrive> other;  // not SMB

  void Close() {
    if (smb) {
      smb2_destroy_context(smb);  // answers what was still asked for, with an error
      smb = nullptr;
    }
    open = false;
  }
  ~State() { Close(); }

  void Begin(const DriveLogin& login) {
    Close();
    smb = smb2_init_context();
    smb2_set_security_mode(smb, SMB2_NEGOTIATE_SIGNING_ENABLED);
    smb2_set_timeout(smb, kAnswer);
    if (login.user.empty()) {
      smb2_set_user(smb, "Guest");
      smb2_set_password(smb, "");
    } else {
      smb2_set_user(smb, login.user.c_str());
      smb2_set_password(smb, login.password.c_str());
    }
    if (!login.domain.empty()) {
      smb2_set_domain(smb, login.domain.c_str());
    }
  }

  // One turn of waiting for the network, at most `ms`. False when the connection is gone.
  bool Turn(int ms) {
    size_t count = 0;
    int wait = -1;
    const t_socket* sockets = smb2_get_fds(smb, &count, &wait);
    std::vector<pollfd> polled(count);
    for (size_t i = 0; i < count; ++i) {
      polled[i] = {.fd = sockets[i], .events = short(smb2_which_events(smb)), .revents = 0};
    }
    const int ready = poll(polled.data(), nfds_t(count), wait >= 0 ? std::min(wait, ms) : ms);
    if (ready < 0) {
      return errno == EINTR;
    }
    if (ready == 0) {
      return smb2_service_fd(smb, -1, 0) >= 0;  // time for the next address, or for what waits too long
    }
    for (const pollfd& one : polled) {
      if (one.revents && smb2_service_fd(smb, one.fd, one.revents) < 0) {
        return false;
      }
    }
    return true;
  }

  // Waits for one answer. A drive that says nothing for too long is not there.
  int Wait(Answer& answer) {
    const auto until = Clock::now() + std::chrono::seconds(kAnswer);
    while (!answer.done) {
      if (Clock::now() > until || !Turn(500)) {
        const int status = answer.done ? answer.status : -ETIMEDOUT;
        if (!answer.done) {
          Close();  // the answer must not come later, to a place that is gone
        }
        return status;
      }
    }
    return answer.status;
  }

  DriveResult Connect(const DriveLogin& login, const std::string& share) {
    Begin(login);
    Answer answer;
    if (smb2_connect_share_async(smb, login.host.c_str(), share.c_str(), nullptr, Answered, &answer) < 0) {
      Close();
      return {DriveProblem::Unreachable, "No drive was found at " + login.host + "."};
    }
    if (const int status = Wait(answer); status < 0) {
      const std::string text = smb ? Lower(smb2_get_error(smb)) : "";
      const uint32_t code = smb ? uint32_t(smb2_get_nterror(smb)) : 0;
      Close();
      if (code == SMB2_STATUS_LOGON_FAILURE || code == SMB2_STATUS_ACCESS_DENIED || text.find("logon") != std::string::npos ||
          text.find("access_denied") != std::string::npos) {
        return {DriveProblem::Refused, login.user.empty() ? "The drive asks for a user name and password."
                                                          : "The drive did not accept the user name or password."};
      }
      if (code == SMB2_STATUS_BAD_NETWORK_NAME || code == SMB2_STATUS_OBJECT_PATH_NOT_FOUND || text.find("bad_network_name") != std::string::npos) {
        return {DriveProblem::Missing, "The drive has no shared folder called " + share + "."};
      }
      return {DriveProblem::Unreachable, "The drive at " + login.host + " does not answer."};
    }
    open = true;
    return {};
  }
};

NetDrive::NetDrive() : state_(std::make_unique<State>()) {}
NetDrive::~NetDrive() = default;

DriveResult NetDrive::Shares(const DriveLogin& login, std::vector<std::string>& names) {
  names.clear();
  if (const auto other = RemoteFor(login.host)) {
    DriveResult result = other->Open(login);
    if (result) {
      names = {kWholeDrive};
    }
    return result;
  }
  if (DriveResult result = state_->Connect(login, "IPC$"); !result) {
    return result;
  }
  Answer answer;
  if (smb2_share_enum_async(state_->smb, SMB2_SHARE_INFO_1, Answered, &answer) < 0) {
    state_->Close();
    return {DriveProblem::Other, "The drive does not say which folders it shares. Type the folder's name."};
  }
  const int status = state_->Wait(answer);
  if (status < 0 || !answer.data) {
    state_->Close();
    return status == -ETIMEDOUT ? DriveResult{DriveProblem::Unreachable, "The drive does not answer."}
                                : DriveResult{DriveProblem::Other, "The drive does not say which folders it shares. Type the folder's name."};
  }
  auto* reply = static_cast<smb2_share_enum_reply*>(answer.data);
  for (uint32_t i = 0; i < reply->entries_read; ++i) {
    const auto& share = reply->share_info.info_1[i];
    // Folders only, not printers and pipes, and not the hidden ones of the system.
    if (share.netname && (share.type & 3) == 0 && !std::string_view(share.netname).ends_with("$")) {
      names.push_back(share.netname);
    }
  }
  smb2_free_data(state_->smb, reply);
  state_->Close();
  std::ranges::sort(names, {}, Lower);
  return {};
}

DriveResult NetDrive::Open(const DriveLogin& login, const std::string& share) {
  state_->other = RemoteFor(login.host);
  if (state_->other) {
    return share == kWholeDrive ? state_->other->Open(login) : DriveResult{DriveProblem::Missing, "The drive has no folder called " + share + "."};
  }
  return state_->Connect(login, share);
}

DriveResult NetDrive::List(const std::string& folder, std::vector<RemoteFile>& files) {
  if (state_->other) {
    return state_->other->List(folder, files);
  }
  files.clear();
  if (!state_->open) {
    return {DriveProblem::Unreachable, "The drive is not connected."};
  }
  Answer answer;
  if (smb2_opendir_async(state_->smb, folder.c_str(), Answered, &answer) < 0) {
    return {DriveProblem::Other, "The folder could not be opened."};
  }
  if (const int status = state_->Wait(answer); status < 0 || !answer.data) {
    return Problem(status, "This folder");
  }
  auto* directory = static_cast<smb2dir*>(answer.data);
  while (const smb2dirent* entry = smb2_readdir(state_->smb, directory)) {
    const std::string name = entry->name;
    if (name.starts_with(".") || name.starts_with("$") || name.starts_with("@") || name == "System Volume Information") {
      continue;  // also the drives' own folders, "@eaDir" and "$RECYCLE.BIN"
    }
    if (entry->st.smb2_type == SMB2_TYPE_DIRECTORY || entry->st.smb2_type == SMB2_TYPE_FILE) {
      files.push_back({name, entry->st.smb2_type == SMB2_TYPE_DIRECTORY, entry->st.smb2_size, entry->st.smb2_mtime});
    }
  }
  smb2_closedir(state_->smb, directory);
  std::ranges::sort(files, {}, [](const RemoteFile& file) { return std::pair(!file.folder, Lower(file.name)); });
  return {};
}

DriveResult NetDrive::Look(const std::string& path, RemoteFile& file) {
  if (state_->other) {
    return state_->other->Look(path, file);
  }
  if (!state_->open) {
    return {DriveProblem::Unreachable, "The drive is not connected."};
  }
  smb2_stat_64 info{};
  Answer answer;
  if (smb2_stat_async(state_->smb, path.c_str(), &info, Answered, &answer) < 0) {
    return {DriveProblem::Other, "The file could not be looked at."};
  }
  const std::string name = std::filesystem::path(path).filename().string();
  if (const int status = state_->Wait(answer); status < 0) {
    return Problem(status, name);
  }
  file = {name, info.smb2_type == SMB2_TYPE_DIRECTORY, info.smb2_size, info.smb2_mtime};
  return {};
}

DriveResult NetDrive::Copy(const std::string& path, const RemoteFile& expected, const std::filesystem::path& part,
                           const std::function<bool(uint64_t)>& progress) {
  if (state_->other) {
    return state_->other->Copy(path, expected, part, progress);
  }
  RemoteFile now;
  if (DriveResult result = Look(path, now); !result) {
    return result;
  }
  if (now.size != expected.size || now.changed != expected.changed) {
    return {DriveProblem::Changed, now.name + " was changed on the drive."};
  }
  struct Descriptor {
    int value;
    ~Descriptor() { if (value >= 0) close(value); }
  } out{open(part.c_str(), O_RDWR | O_CREAT, 0644)};
  struct stat info {};
  if (out.value < 0 || fstat(out.value, &info) != 0) {
    return {DriveProblem::Local, "This phone could not make the file."};
  }
  // What is here is whole from its beginning: blocks are written in their order.
  uint64_t here = std::min<uint64_t>(uint64_t(info.st_size), now.size);
  if (uint64_t(info.st_size) > now.size && ftruncate(out.value, 0) == 0) {
    here = 0;
  }
  if (!progress(here)) {
    return {DriveProblem::Stopped, ""};
  }
  if (here == now.size) {
    return {};
  }
  DriveResult broke;
  const DriveResult result = Read(path, here, now, [&](const void* data, size_t size) {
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
    return progress(here);
  }, [&] { return progress(here); });
  return broke ? result : broke;
}

DriveResult NetDrive::Read(const std::string& path, uint64_t from, const RemoteFile& now, const std::function<bool(const void*, size_t)>& sink,
                           const std::function<bool()>& tick) {
  if (state_->other) {
    return state_->other->ReadOn(path, from, now, sink, tick);
  }
  if (!state_->open) {
    return {DriveProblem::Unreachable, "The drive is not connected."};
  }
  uint64_t here = from;
  Answer opened;
  if (smb2_open_async(state_->smb, path.c_str(), O_RDONLY, Answered, &opened) < 0) {
    return {DriveProblem::Other, now.name + " could not be opened."};
  }
  if (const int status = state_->Wait(opened); status < 0 || !opened.data) {
    return Problem(status, now.name);
  }
  auto* file = static_cast<smb2fh*>(opened.data);
  const uint32_t most = std::min(kBlock, std::max<uint32_t>(smb2_get_max_read_size(state_->smb), 4096));

  struct Block {
    uint64_t at;
    std::vector<uint8_t> data;
    size_t got = 0;
    Answer answer;
  };
  std::deque<std::unique_ptr<Block>> asked;
  const auto ask = [&](Block& block) {
    block.answer = {};
    return smb2_pread_async(state_->smb, file, block.data.data() + block.got, uint32_t(block.data.size() - block.got), block.at + block.got,
                            Answered, &block.answer) >= 0;
  };
  // Every way out first ends what is still asked for: the answers go to these blocks.
  const auto leave = [&](DriveResult result) {
    state_->Close();
    asked.clear();
    return result;
  };
  uint64_t next = here;
  auto heard = Clock::now();
  while (here < now.size) {
    while (asked.size() < kAhead && next < now.size) {
      auto block = std::make_unique<Block>(next);
      block->data.resize(size_t(std::min<uint64_t>(most, now.size - next)));
      next += block->data.size();
      asked.push_back(std::move(block));
      if (!ask(*asked.back())) {
        return leave({DriveProblem::Unreachable, "The drive does not answer."});
      }
    }
    if (!asked.front()->answer.done) {
      if (!state_->Turn(500) || Clock::now() - heard > std::chrono::seconds(kAnswer)) {
        return leave({DriveProblem::Unreachable, "The connection to the drive was lost."});
      }
      if (!tick()) {
        return leave({DriveProblem::Stopped, ""});
      }
      continue;
    }
    heard = Clock::now();
    Block& block = *asked.front();
    if (block.answer.status <= 0) {
      return leave(block.answer.status == 0 ? DriveResult{DriveProblem::Changed, now.name + " became shorter on the drive."}
                                            : Problem(block.answer.status, now.name));
    }
    block.got += size_t(block.answer.status);
    if (block.got < block.data.size()) {  // it gave less than asked for
      if (!ask(block)) {
        return leave({DriveProblem::Unreachable, "The drive does not answer."});
      }
      continue;
    }
    if (!sink(block.data.data(), block.data.size())) {
      return leave({DriveProblem::Stopped, ""});
    }
    here += block.data.size();
    asked.pop_front();
  }
  Answer closed;
  if (smb2_close_async(state_->smb, file, Answered, &closed) >= 0) {
    state_->Wait(closed);
  }
  return {};
}

DriveResult NetDrive::Free(const DriveLogin& login, const std::string& share, uint64_t& bytes) {
  NetDrive drive;
  if (DriveResult result = drive.Open(login, share); !result) {
    return result;
  }
  if (drive.state_->other) {
    return drive.state_->other->Free(bytes);
  }
  struct smb2_statvfs info{};
  Answer answer;
  if (smb2_statvfs_async(drive.state_->smb, "", &info, Answered, &answer) < 0) {
    return {DriveProblem::Unreachable, "The drive is not connected."};
  }
  if (const int status = drive.state_->Wait(answer); status < 0) {
    return Problem(status, "The free space");
  }
  bytes = uint64_t(info.f_bavail) * info.f_bsize;
  return {};
}

DriveResult NetDrive::MakeFolder(const std::string& path) {
  if (state_->other) {
    return state_->other->MakeFolder(path);
  }
  for (size_t at = 0; at != std::string::npos && !path.empty();) {
    at = path.find('/', at + 1);
    const std::string folder = path.substr(0, at);
    RemoteFile there;
    if (DriveResult result = Look(folder, there); result) {
      if (!there.folder) {
        return {DriveProblem::Exists, "The drive has a file called " + there.name + " where a folder is needed."};
      }
      continue;
    } else if (result.problem != DriveProblem::Missing) {
      return result;
    }
    Answer answer;
    if (smb2_mkdir_async(state_->smb, folder.c_str(), Answered, &answer) < 0) {
      return {DriveProblem::Other, "The folder could not be made."};
    }
    if (const int status = state_->Wait(answer); status < 0 && status != -EEXIST) {
      return NotWritten(status, "The folder");
    }
  }
  return {};
}

DriveResult NetDrive::Remove(const std::string& path) {
  if (state_->other) {
    return state_->other->Remove(path);
  }
  Answer answer;
  if (!state_->open || smb2_unlink_async(state_->smb, path.c_str(), Answered, &answer) < 0) {
    return {DriveProblem::Unreachable, "The drive is not connected."};
  }
  const int status = state_->Wait(answer);
  return status < 0 ? NotWritten(status, "The file") : DriveResult{};
}

std::string PartName(const std::filesystem::path& file, const std::string& path) {
  struct stat info {};
  stat(file.c_str(), &info);
  return path + std::format(".{:x}-{:x}.xenith", uint64_t(info.st_size), uint64_t(info.st_mtimespec.tv_sec));
}

std::string CleanName(std::string name) {
  std::ranges::replace_if(name, [](unsigned char c) { return c < 32 || std::strchr("\\/:*?\"<>|", c); }, ' ');
  while (!name.empty() && (name.back() == '.' || name.back() == ' ')) {
    name.pop_back();
  }
  return name.empty() ? "Game" : name;
}

DriveResult NetDrive::Send(const std::filesystem::path& file, const std::string& path, const std::function<bool(uint64_t)>& progress) {
  if (state_->other) {
    return state_->other->Send(file, path, progress);
  }
  const std::string name = std::filesystem::path(path).filename().string();
  struct Descriptor {
    int value;
    ~Descriptor() { if (value >= 0) close(value); }
  } in{open(file.c_str(), O_RDONLY)};
  struct stat info {};
  if (in.value < 0 || fstat(in.value, &info) != 0) {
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
  const uint32_t most = std::min(kBlock, std::max<uint32_t>(smb2_get_max_write_size(state_->smb), 4096));
  uint64_t here = 0;
  if (DriveResult result = Look(part, there); result) {
    // Several blocks were on their way when it broke off, and a later one may have arrived without an earlier one.
    const uint64_t unsure = uint64_t(kAhead) * kBlock;
    here = std::min(there.size, whole) > unsure ? std::min(there.size, whole) - unsure : 0;
  } else if (result.problem != DriveProblem::Missing) {
    return result;
  }
  if (!progress(here)) {
    return {DriveProblem::Stopped, ""};
  }
  Answer opened;
  if (smb2_open_async(state_->smb, part.c_str(), O_WRONLY | O_CREAT, Answered, &opened) < 0) {
    return {DriveProblem::Other, name + " could not be made on the drive."};
  }
  if (const int status = state_->Wait(opened); status < 0 || !opened.data) {
    return NotWritten(status, name);
  }
  auto* to = static_cast<smb2fh*>(opened.data);
  struct Block {
    uint64_t at;
    std::vector<uint8_t> data;
    size_t gone = 0;
    Answer answer;
  };
  std::deque<std::unique_ptr<Block>> asked;
  const auto ask = [&](Block& block) {
    block.answer = {};
    return smb2_pwrite_async(state_->smb, to, block.data.data() + block.gone, uint32_t(block.data.size() - block.gone), block.at + block.gone,
                             Answered, &block.answer) >= 0;
  };
  const auto leave = [&](DriveResult result) {
    state_->Close();
    asked.clear();
    return result;
  };
  uint64_t next = here;
  auto heard = Clock::now();
  while (here < whole) {
    while (asked.size() < kAhead && next < whole) {
      auto block = std::make_unique<Block>(next);
      block->data.resize(size_t(std::min<uint64_t>(most, whole - next)));
      for (size_t got = 0; got < block->data.size();) {
        const ssize_t n = pread(in.value, block->data.data() + got, block->data.size() - got, off_t(next + got));
        if (n <= 0) {
          return leave({DriveProblem::Local, name + " could not be read on this phone."});
        }
        got += size_t(n);
      }
      next += block->data.size();
      asked.push_back(std::move(block));
      if (!ask(*asked.back())) {
        return leave({DriveProblem::Unreachable, "The drive does not answer."});
      }
    }
    Block& block = *asked.front();
    if (!block.answer.done) {
      if (!state_->Turn(500) || Clock::now() - heard > std::chrono::seconds(kAnswer)) {
        return leave({DriveProblem::Unreachable, "The connection to the drive was lost."});
      }
      if (!progress(here)) {
        return leave({DriveProblem::Stopped, ""});
      }
      continue;
    }
    heard = Clock::now();
    if (block.answer.status <= 0) {
      return leave(NotWritten(block.answer.status < 0 ? block.answer.status : -EIO, name));
    }
    block.gone += size_t(block.answer.status);
    if (block.gone < block.data.size()) {
      if (!ask(block)) {
        return leave({DriveProblem::Unreachable, "The drive does not answer."});
      }
      continue;
    }
    here += block.data.size();
    asked.pop_front();
    if (!progress(here)) {
      return leave({DriveProblem::Stopped, ""});
    }
  }
  // On the drive for certain, and as long as it should be, before it gets its name.
  for (const bool flush : {true, false}) {
    Answer done;
    const int begun = flush ? smb2_fsync_async(state_->smb, to, Answered, &done) : smb2_close_async(state_->smb, to, Answered, &done);
    if (const int status = begun < 0 ? begun : state_->Wait(done); status < 0 && !(flush && state_->open && status != -ENOSPC)) {
      return leave(NotWritten(status, name));  // some drives do not know the first
    }
  }
  if (DriveResult result = Look(part, there); !result) {
    return result;
  }
  if (there.size != whole) {
    Remove(part);
    return {DriveProblem::Changed, name + " did not arrive whole."};
  }
  Answer named;
  if (smb2_rename_async(state_->smb, part.c_str(), path.c_str(), Answered, &named) < 0) {
    return {DriveProblem::Other, name + " could not get its name on the drive."};
  }
  if (const int status = state_->Wait(named); status < 0) {
    return NotWritten(status, name);
  }
  return {};
}

std::vector<std::string> FilesNamedIn(const std::string& sheet, const std::string& ending) {
  std::vector<std::string> names;
  std::istringstream lines(sheet);
  for (std::string line; std::getline(lines, line) && names.size() < 200;) {
    while (!line.empty() && std::isspace(static_cast<unsigned char>(line.back()))) {
      line.pop_back();
    }
    std::string name;
    if (ending == ".m3u") {
      name = line.starts_with("#") ? "" : line;
    } else if (const size_t first = line.find('"'), last = line.rfind('"'); last != std::string::npos && last > first) {
      name = ending == ".gdi" || Lower(line).find("file") != std::string::npos ? line.substr(first + 1, last - first - 1) : "";
    } else if (ending == ".gdi") {  // "3 45000 4 2352 track03.bin 0"
      std::istringstream words(line);
      std::string number, start, kind, size;
      words >> number >> start >> kind >> size >> name;
    }
    // Only names next to the sheet, never a way to somewhere else.
    if (!name.empty() && name.find_first_of("/\\") == std::string::npos && name != ".." && std::ranges::find(names, name) == names.end()) {
      names.push_back(name);
    }
  }
  return names;
}

}  // namespace xenith
