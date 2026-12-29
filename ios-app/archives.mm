#import "archives.h"

#include <algorithm>
#include <chrono>
#include <format>
#include <map>

#import "emulators.h"
#import "host.h"
#include "importer.h"
#import "switch_games.h"

namespace fs = std::filesystem;

namespace xenith {

namespace {

// Up to here an archive may be a cartridge's or a small disc's, which its emulator takes packed.
constexpr uint64_t kSmall = 300'000'000;

bool Takes(const fs::path& path, bool xbox) {
  const Emulator* emulator = EmulatorFor(path);
  return emulator && (xbox || emulator->console != "xbox360");
}

bool Has(const fs::path& folder, const char* name) {
  std::error_code ec;
  return fs::exists(folder / name, ec);
}

// A folder that is one game, by what games in folders have.
bool GameInFolder(const fs::path& folder) {
  if (HasSwitchPart() && IsSwitchFolder(folder)) {
    return true;
  }
  if (Has(folder, "default.xex") || (Has(folder, "code") && Has(folder, "content") && Has(folder, "meta"))) {
    return Takes(folder, true);
  }
  if (Has(folder, "sce_sys")) {
    return Takes(folder, false);
  }
  std::error_code ec;
  bool program = false;
  for (const auto& file : fs::directory_iterator(folder, ec)) {
    NSString* const ending = [NSString stringWithUTF8String:file.path().extension().c_str()].lowercaseString;
    program = program || [@[ @".exe", @".com" ] containsObject:ending ?: @""];
    if ([@[ @".iso", @".chd", @".rvz", @".xex" ] containsObject:ending ?: @""]) {
      return false;  // a disc, with some program beside it
    }
  }
  return program && Takes(folder, false);
}

bool GameInFile(const fs::path& file) {
  std::error_code ec;
  if (!fs::file_size(file, ec) || ec) {
    return false;
  }
  return !PlanImport(Games(), GamesFolder(), file, DocumentsFolder()).steps.empty() || Takes(file, true);
}

FoundGames Find(const fs::path& folder) {
  FoundGames found = FindGames(folder, {.file = GameInFile, .folder = GameInFolder});
  std::error_code ec;
  const auto more_than_words = [&] {  // its own emulator would only say that such a folder has no program
    return std::ranges::any_of(fs::recursive_directory_iterator(folder, ec), [&](const auto& file) { return file.is_regular_file(ec) && !Junk(file.path()); });
  };
  if (found.import.empty() && found.archives.empty() && Takes(folder, false) && more_than_words()) {  // one of ScummVM's
    found.import.push_back(folder);
  }
  return found;
}

std::vector<fs::path> PartsBeside(const fs::path& archive) {
  std::vector<std::string> names;
  std::error_code ec;
  for (const auto& file : fs::directory_iterator(archive.parent_path(), ec)) {
    names.push_back(file.path().filename().string());
  }
  std::vector<fs::path> parts;
  for (const std::string& name : PartsOf(archive.filename().string(), names).parts) {
    parts.push_back(archive.parent_path() / name);
  }
  return parts;
}

}  // namespace

bool WillBeUnpacked(const std::string& name, uint64_t size) {
  if (!IsArchiveName(name)) {
    return false;
  }
  std::string ending = fs::path(name).extension().string();
  std::ranges::transform(ending, ending.begin(), [](unsigned char c) { return char(std::tolower(c)); });
  return size > kSmall || (ending != ".zip" && ending != ".7z");
}

bool HoldsFirmware(const fs::path& file) {
  std::error_code ec;
  if (fs::is_directory(file, ec)) {
    return IsFirmwareFolder(file);
  }
  std::string ending = file.extension().string();
  std::ranges::transform(ending, ending.begin(), [](unsigned char c) { return char(std::tolower(c)); });
  PackedList list;
  if (ending != ".zip" || !ListArchive(OpenParts({file}), list)) {
    return false;
  }
  std::vector<std::string> names;
  for (const PackedFile& one : list.files) {
    names.push_back(one.path);
  }
  return IsFirmware(names);
}

bool HasToBeUnpacked(const fs::path& file) {
  std::error_code ec;
  const std::string name = file.filename().string();
  if (!IsArchiveName(name) || !fs::is_regular_file(file, ec) || HoldsFirmware(file)) {
    return false;
  }
  const Emulator* emulator = WillBeUnpacked(name, 0) ? nullptr : EmulatorFor(file);
  return !emulator || (fs::file_size(file, ec) > kSmall && emulator->console != "vita");  // the PS Vita's games are such archives
}

UnpackedGames UnpackGames(const std::vector<fs::path>& parts, const fs::path& folder, const std::function<bool(uint64_t, uint64_t)>& progress) {
  UnpackedGames games;
  std::error_code ec;
  if (parts.empty() || fs::exists(folder, ec) || !fs::create_directories(folder, ec)) {
    games.result = {UnpackProblem::Local, "This phone could not make a folder for it."};
    return games;
  }
  const auto fail = [&](UnpackResult result) {
    fs::remove_all(folder, ec);
    games = {.result = std::move(result), .files = {}};
    return games;
  };
  uint64_t before = 0, last = 0;
  const auto tell = [&](uint64_t done, uint64_t whole) {
    last = whole;
    return progress(before + done, before + whole);
  };
  // In a folder with the archive's name, as a game that is a folder gets its own.
  const std::string title = ArchiveTitle(parts.front().filename().string());
  const fs::path to = folder / (title.empty() || title.starts_with(".") ? "Game" : title);
  Log(std::format("unpack {}: {} parts", parts.front().filename().string(), parts.size()));
  if (games.result = Unpack(OpenParts(parts), to, tell); !games.result) {
    return fail(games.result);
  }
  FoundGames found = Find(to);
  games.files = found.import;
  // An archive in the archive, once.
  int number = 0;
  for (const fs::path& archive : found.archives) {
    before += last;
    last = 0;
    const std::vector<fs::path> inner = PartsBeside(archive);
    const fs::path place = folder / (ArchiveTitle(archive.filename().string()) + (number++ ? " " + std::to_string(number) : "") + ".unpacked");
    const UnpackResult result = Unpack(OpenParts(inner), place, tell);
    if (!result) {
      if (result.problem == UnpackProblem::Kind && !games.files.empty()) {
        continue;  // no archive after all
      }
      return fail({result.problem, result.text.empty() ? "" : archive.filename().string() + " in it: " + result.text});
    }
    for (const fs::path& part : inner) {
      fs::remove(part, ec);
    }
    const FoundGames more = Find(place);
    games.files.insert(games.files.end(), more.import.begin(), more.import.end());
  }
  Log(std::format("unpack {}: {} files for the library", parts.front().filename().string(), games.files.size()));
  if (games.files.empty()) {
    return fail({UnpackProblem::Kind, "There is no game in it that Xenith or one of its emulators plays."});
  }
  return games;
}

// ---- On a drive ---

struct DriveArchive::State {
  NetDrive& drive;
  DriveLogin login;
  std::string share;
  bool smb = true, ftp = false;
  bool lost = false;  // the connection ended with the last read
  std::function<bool()> going;
  std::chrono::steady_clock::time_point until = std::chrono::steady_clock::now() + std::chrono::seconds(20);
  uint64_t left = 48 << 20;  // bytes it may fetch
  bool failed = false;
  bool Going() const { return !failed && std::chrono::steady_clock::now() < until && (!going || going()); }
};

namespace {

class DrivePart : public ArchiveSource {
 public:
  DrivePart(std::shared_ptr<DriveArchive::State> state, std::string path, RemoteFile file) : state_(std::move(state)), path_(std::move(path)), file_(std::move(file)) {}
  uint64_t Size() const override { return file_.size; }
  bool Read(uint64_t from, void* to, size_t size) override {
    auto* out = static_cast<uint8_t*>(to);
    if (from > file_.size || size > file_.size - from) {
      return false;
    }
    while (size) {
      if (from < at_ || from >= at_ + block_.size()) {
        if (!Fetch(from, size)) {
          return false;
        }
      }
      const size_t now = size_t(std::min<uint64_t>(size, at_ + block_.size() - from));
      std::copy_n(block_.begin() + long(from - at_), now, out);
      out += now;
      from += now;
      size -= now;
    }
    return true;
  }

 private:
  bool Fetch(uint64_t from, size_t wanted) {
    const size_t want = size_t(std::min<uint64_t>(std::max<size_t>(wanted, 64 << 10), file_.size - from));
    if (!state_->Going() || state_->left < want) {
      state_->failed = true;
      return false;
    }
    if (state_->lost && !state_->drive.Open(state_->login, state_->share)) {
      state_->failed = true;
      return false;
    }
    state_->lost = false;
    state_->left -= want;
    block_.clear();
    at_ = from;
    // An SMB drive's connection ends when a read is given up, so it is told that the file ends here. The others say how long
    // the file is and have to be stopped, which ends an FTP server's connection.
    RemoteFile some_of_it = file_;
    some_of_it.size = state_->smb ? from + want : file_.size;
    state_->drive.Read(path_, from, some_of_it, [&](const void* bytes, size_t size) {
      const auto* some = static_cast<const uint8_t*>(bytes);
      block_.insert(block_.end(), some, some + std::min(size, want - block_.size()));
      return state_->smb || block_.size() < want || from + want == file_.size;  // at its end it may end by itself
    }, [this] { return state_->Going(); });
    state_->lost = state_->ftp && from + want < file_.size;
    if (block_.size() < want) {
      block_.clear();
      state_->failed = true;
      return false;
    }
    return true;
  }

  std::shared_ptr<DriveArchive::State> state_;
  const std::string path_;
  const RemoteFile file_;
  std::vector<uint8_t> block_;
  uint64_t at_ = 0;
};

}  // namespace

DriveArchive::DriveArchive(NetDrive& drive, const DriveLogin& login, const std::string& share, const std::vector<std::string>& paths, const std::vector<RemoteFile>& files, std::function<bool()> going)
    : state_(std::make_shared<State>(State{.drive = drive, .login = login, .share = share, .smb = login.host.find("://") == std::string::npos, .ftp = login.host.starts_with("ftp"), .going = std::move(going)})) {
  for (size_t i = 0; i < paths.size(); ++i) {
    parts_.push_back(std::make_shared<DrivePart>(state_, paths[i], files[i]));
  }
}
bool DriveArchive::Lost() const { return state_->failed || state_->lost; }
bool DriveArchive::Failed() const { return state_->failed; }

}  // namespace xenith
