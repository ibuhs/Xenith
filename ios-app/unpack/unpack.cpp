#include "unpack.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstring>
#include <format>
#include <fstream>
#include <map>
#include <set>
#include <sstream>

#include "parts.h"

namespace fs = std::filesystem;

namespace xenith {

namespace unpack {

UnpackResult Damaged(const std::string& what) {
  return {UnpackProblem::Damaged, "The archive is damaged" + (what.empty() ? "" : ": " + what) + "."};
}
UnpackResult Locked() { return {UnpackProblem::Password, "The archive has a password. Unpack it on a computer first."}; }
UnpackResult SourceGone() { return {UnpackProblem::Source, "The archive could not be read."}; }
UnpackResult MissingPart(size_t number) {
  return {UnpackProblem::Parts, std::format("Part {} of the archive is missing. All parts have to be in the same folder.", number)};
}

}  // namespace unpack

namespace {

using namespace unpack;

class LocalFile : public ArchiveSource {
 public:
  explicit LocalFile(const fs::path& path) : file_(open(path.c_str(), O_RDONLY | O_CLOEXEC)) {
    struct stat info {};
    if (file_ >= 0 && fstat(file_, &info) == 0 && S_ISREG(info.st_mode)) {
      size_ = uint64_t(info.st_size);
    } else if (file_ >= 0) {
      close(file_);
      file_ = -1;
    }
  }
  ~LocalFile() override {
    if (file_ >= 0) {
      close(file_);
    }
  }
  bool Good() const { return file_ >= 0; }
  uint64_t Size() const override { return size_; }
  bool Read(uint64_t from, void* to, size_t size) override {
    for (size_t done = 0; done < size;) {
      const ssize_t got = pread(file_, static_cast<char*>(to) + done, size - done, off_t(from + done));
      if (got < 0 && errno == EINTR) {
        continue;
      }
      if (got <= 0) {
        return false;
      }
      done += size_t(got);
    }
    return true;
  }

 private:
  int file_;
  uint64_t size_ = 0;
};

std::string Lower(std::string text) {
  std::ranges::transform(text, text.begin(), [](unsigned char c) { return char(std::tolower(c)); });
  return text;
}

UnpackResult OpenReader(const ArchiveParts& parts, std::unique_ptr<Reader>& reader) {
  if (parts.empty()) {
    return SourceGone();
  }
  uint8_t mark[8] = {};
  if (parts.front()->Size() < 22) {
    return Damaged("it is empty");
  }
  if (!parts.front()->Read(0, mark, 8)) {
    return SourceGone();
  }
  if (memcmp(mark, "Rar!\x1a\x07", 6) == 0) {
    reader = RarReader(parts);
    return reader->Open();
  }
  if (memcmp(mark, "7z\xbc\xaf\x27\x1c", 6) == 0) {
    // Its own beginning says where its end is.
    uint8_t head[32];
    uint64_t whole = 0;
    for (const auto& part : parts) {
      whole += part->Size();
    }
    if (parts.front()->Size() < 32 || !parts.front()->Read(0, head, 32)) {
      return Damaged();
    }
    if (const uint64_t at = Le(head + 12, 8), size = Le(head + 20, 8); at > whole || size > whole || 32 + at + size > whole) {
      return parts.size() > 1 ? MissingPart(parts.size() + 1) : Damaged("its end is missing");
    }
    reader = SystemReader(parts);
    return reader->Open();
  }
  UnpackResult problem;
  reader = ZipReader(parts, problem);
  if (!problem) {
    return memcmp(mark, "PK", 2) == 0 || problem.problem != UnpackProblem::Damaged ? problem
                                                                                   : UnpackResult{UnpackProblem::Kind, "It is not an archive Xenith can read."};
  }
  if (!reader) {
    reader = SystemReader(parts);
  }
  return {};
}

// How many bytes the character at `at` has as UTF-8, 0 when it is none.
size_t CharacterAt(const std::string& text, size_t at) {
  const uint8_t first = uint8_t(text[at]);
  const size_t size = first < 0x80 ? 1 : first >> 5 == 6 && first >= 0xc2 ? 2 : first >> 4 == 14 ? 3 : first >> 3 == 30 && first < 0xf5 ? 4 : 0;
  if (!size || at + size > text.size()) {
    return 0;
  }
  for (size_t i = 1; i < size; ++i) {
    if ((uint8_t(text[at + i]) & 0xc0) != 0x80) {
      return 0;
    }
  }
  return size;
}

// A name iOS takes: UTF-8, nothing unprintable, at most 255 bytes with its ending kept.
std::string SafeName(const std::string& name) {
  std::string good;
  for (size_t at = 0; at < name.size();) {
    const size_t size = CharacterAt(name, at);
    if (!size || (size == 1 && (uint8_t(name[at]) < 0x20 || name[at] == 0x7f))) {
      good += '_';
      ++at;
    } else {
      good.append(name, at, size);
      at += size;
    }
  }
  constexpr size_t kMost = 240;  // some room for a " 2"
  if (good.size() > kMost) {
    const std::string ending = fs::path(good).extension().string();
    const std::string kept = ending.size() <= 16 ? ending : "";
    size_t cut = kMost - kept.size();
    while (cut && (uint8_t(good[cut]) & 0xc0) == 0x80) {
      --cut;
    }
    good = good.substr(0, cut) + kept;
  }
  return good;
}

// The parts of an entry's path below the folder. False when it wants out of it.
bool SafePath(const std::string& path, std::vector<std::string>& names) {
  names.clear();
  if (path.empty() || path[0] == '/' || path[0] == '\\' || (path.size() > 1 && path[1] == ':' && std::isalpha(uint8_t(path[0])))) {
    return false;
  }
  for (size_t at = 0; at <= path.size();) {
    const size_t end = std::min(path.find_first_of("/\\", at), path.size());
    const std::string name = path.substr(at, end - at);
    at = end + 1;
    if (name == "..") {
      return false;
    }
    if (!name.empty() && name != ".") {
      names.push_back(SafeName(name));
    }
  }
  return !names.empty() && names.size() <= 40;
}

UnpackResult Unsafe() { return {UnpackProblem::Unsafe, "The archive tries to write outside its folder, so nothing of it was used."}; }

uint64_t Free(const fs::path& folder) {
  std::error_code ec;
  const uint64_t free = fs::space(folder, ec).available;
  return ec ? 0 : free;
}

std::string Bytes(uint64_t size) {
  return size >= 1'000'000'000 ? std::format("{:.1f} GB", double(size) / 1e9) : std::format("{} MB", std::max<uint64_t>(1, size / 1'000'000));
}

UnpackResult NoRoom(uint64_t more) { return {UnpackProblem::Room, "This phone needs " + Bytes(more) + " more free space to unpack it."}; }

bool Numbered(const std::string& text, size_t at) {
  return at < text.size() && std::all_of(text.begin() + long(at), text.end(), [](unsigned char c) { return std::isdigit(c); });
}

// How a name belongs to an archive. `stem` is what all of its parts share, in small letters.
struct Role {
  enum Kind { None, Single, PartRar, OldRar, Joined, SplitZip } kind = None;
  std::string stem;
  int number = 0;  // from 1 on for its place; 0 for .rar beside .r00, and for .zip beside .z01
  size_t digits = 0;
};
Role RoleOf(const std::string& name) {
  const std::string low = Lower(name);
  const size_t dot = low.rfind('.');
  if (dot == std::string::npos || dot == 0) {
    return {};
  }
  const std::string ending = low.substr(dot + 1), front = low.substr(0, dot);
  const auto number = [](const std::string& digits) { return std::atoi(digits.c_str()); };
  if (ending == "rar") {
    if (const size_t part = front.rfind(".part"); part != std::string::npos && part + 5 + 6 > front.size() && Numbered(front, part + 5)) {
      return {Role::PartRar, front.substr(0, part), number(front.substr(part + 5)), front.size() - part - 5};
    }
    return {Role::OldRar, front, 0};
  }
  if (ending == "zip") {
    return {Role::SplitZip, front, 0};
  }
  if (ending == "7z") {
    return {Role::Single, front, 0};
  }
  if (ending.size() == 3 && Numbered(ending, 0) && (front.ends_with(".7z") || front.ends_with(".zip") || front.ends_with(".rar"))) {
    return {Role::Joined, front, number(ending), 3};
  }
  if (ending.size() == 3 && ending[0] >= 'r' && ending[0] <= 'y' && Numbered(ending, 1)) {
    return {Role::OldRar, front, (ending[0] - 'r') * 100 + number(ending.substr(1)) + 1};
  }
  if (ending.size() >= 3 && ending.size() <= 4 && ending[0] == 'z' && Numbered(ending, 1)) {
    return {Role::SplitZip, front, number(ending.substr(1))};  // or a game: .z64, .z80. PartsOf finds out
  }
  return {};
}

std::string ReadText(const fs::path& file) {
  std::error_code ec;
  if (fs::file_size(file, ec) > (1 << 20) || ec) {
    return "";
  }
  std::stringstream text;
  text << std::ifstream(file, std::ios::binary).rdbuf();
  return text.str();
}

}  // namespace

namespace {
bool FirmwareName(const std::string& path) {
  std::string name = Lower(path);
  if (name.ends_with(".nca/00")) {  // a console's own way to keep a file in parts
    name.resize(name.size() - 3);
  }
  name = name.substr(name.find_last_of('/') + 1);
  for (const std::string_view ending : {".nca", ".cnmt"}) {
    if (name.ends_with(ending)) {
      name.resize(name.size() - ending.size());
    } else if (ending == ".nca") {
      return false;
    }
  }
  return name.size() == 32 && name.find_first_not_of("0123456789abcdef") == std::string::npos;
}
constexpr long kFirmwareFiles = 100;
}  // namespace

bool IsFirmware(const std::vector<std::string>& paths) { return std::ranges::count_if(paths, FirmwareName) >= kFirmwareFiles; }

std::vector<fs::path> FirmwareFiles(const fs::path& folder) {
  std::vector<fs::path> files;
  std::error_code ec;
  for (const auto& file : fs::directory_iterator(folder, ec)) {
    if (FirmwareName(file.path().filename().string())) {
      files.push_back(file.path());
    }
  }
  return files;
}

bool IsFirmwareFolder(const fs::path& folder) { return long(FirmwareFiles(folder).size()) >= kFirmwareFiles; }

bool Junk(const fs::path& file) {
  static const std::set<std::string> kEndings = {".nfo", ".txt", ".sfv", ".md5", ".sha1", ".sha256", ".jpg", ".jpeg", ".png", ".gif", ".bmp", ".url", ".html", ".htm",
                                                 ".diz", ".pdf", ".webloc", ".lnk", ".ini", ".db", ".xml", ".par2", ".srr", ".srs", ".doc", ".rtf", ".torrent", ".bat", ".cmd"};
  const std::string name = file.filename().string();
  return name.starts_with(".") || kEndings.contains(Lower(file.extension().string()));
}

ArchiveParts OpenParts(const std::vector<fs::path>& files) {
  ArchiveParts parts;
  for (const fs::path& file : files) {
    auto part = std::make_shared<LocalFile>(file);
    if (!part->Good()) {
      return {};
    }
    parts.push_back(std::move(part));
  }
  return parts;
}

UnpackResult ListArchive(const ArchiveParts& parts, PackedList& list) {
  list = {};
  std::unique_ptr<Reader> reader;
  UnpackResult result = OpenReader(parts, reader);
  if (!result) {
    return result;
  }
  UnpackResult bad;
  std::vector<std::string> names;
  result = reader->List([&](const Entry& entry) {
    if (!SafePath(entry.path, names)) {
      if (entry.folder && (entry.path == "/" || entry.path == "./" || entry.path == ".")) {
        return true;
      }
      bad = Unsafe();
      return false;
    }
    if (entry.folder || entry.link || names.front() == "__MACOSX") {
      return true;
    }
    if (entry.size > uint64_t(1) << 50) {
      bad = Damaged();
      return false;
    }
    std::string path;
    for (const std::string& name : names) {
      path += (path.empty() ? "" : "/") + name;
    }
    list.files.push_back({path, entry.size});
    list.bytes += entry.size;
    list.exact = list.exact && entry.size_known;
    if (list.files.size() > 2'000'000) {
      bad = Damaged();
      return false;
    }
    return true;
  });
  return !bad ? bad : result;
}

UnpackResult Unpack(const ArchiveParts& parts, const fs::path& folder, const std::function<bool(uint64_t, uint64_t)>& progress, const UnpackLimits& limits) {
  PackedList list;
  if (const UnpackResult result = ListArchive(parts, list); !result) {
    return result;
  }
  if (list.files.empty()) {
    return {UnpackProblem::Damaged, "The archive is empty."};
  }
  if (list.files.size() > limits.most_files || list.bytes > limits.most_bytes) {
    return {UnpackProblem::Unsafe, std::format("The archive says it holds {} files with {}. That is more than a game has, so it was not unpacked.", list.files.size(), Bytes(list.bytes))};
  }
  std::error_code ec;
  const fs::path above = folder.has_parent_path() ? folder.parent_path() : fs::path(".");
  fs::create_directories(above, ec);
  if (const uint64_t free = Free(above); free < list.bytes + limits.keep_free) {
    return NoRoom(list.bytes + limits.keep_free - free);
  }
  if (mkdir(folder.c_str(), 0755) != 0) {
    return {UnpackProblem::Local, "This phone could not make a folder for it."};
  }
  std::unique_ptr<Reader> reader;
  if (const UnpackResult result = OpenReader(parts, reader); !result) {
    fs::remove_all(folder, ec);
    return result;
  }

  UnpackResult bad;
  int file = -1;
  uint64_t done = 0, left = 0, looked = 0;
  size_t files = 0;
  bool known = true;
  std::vector<std::string> names;
  const auto local = [&] {
    bad = errno == ENOSPC || errno == EDQUOT ? NoRoom(list.bytes > done ? list.bytes - done + limits.keep_free : limits.keep_free)
                                            : UnpackResult{UnpackProblem::Local, std::string("This phone could not write it: ") + strerror(errno) + "."};
    return false;
  };
  Taker taker;
  taker.begin = [&](const Entry& entry, bool& wanted) {
    wanted = false;
    if (!progress(done, std::max(done, list.bytes))) {
      return false;
    }
    if (!SafePath(entry.path, names)) {
      bad = Unsafe();
      return entry.folder && names.empty() ? (bad = {}, true) : false;
    }
    if (entry.link || names.front() == "__MACOSX") {
      return true;
    }
    fs::path at = folder;
    for (size_t i = 0; i + (entry.folder ? 0 : 1) < names.size(); ++i) {
      at /= names[i];
      struct stat info {};
      if (mkdir(at.c_str(), 0755) != 0 && (errno != EEXIST || lstat(at.c_str(), &info) != 0 || !S_ISDIR(info.st_mode))) {
        return local();
      }
    }
    if (entry.folder) {
      return true;
    }
    if (++files > limits.most_files) {
      bad = {UnpackProblem::Unsafe, "The archive holds more files than it said, so nothing of it was used."};
      return false;
    }
    const fs::path name = names.back();
    for (int copy = 1; copy < 100; ++copy) {  // the same name twice
      const fs::path to = at / (copy == 1 ? name.string() : name.stem().string() + " " + std::to_string(copy) + name.extension().string());
      file = open(to.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0644);
      if (file >= 0 || errno != EEXIST) {
        break;
      }
    }
    if (file < 0) {
      return local();
    }
    known = entry.size_known;
    left = entry.size;
    wanted = true;
    return true;
  };
  taker.write = [&](const uint8_t* bytes, size_t size) {
    if (known && size > left) {
      bad = {UnpackProblem::Unsafe, "The archive holds more than it said, so nothing of it was used."};
      return false;
    }
    left -= known ? size : 0;
    while (size) {
      const size_t now = std::min<size_t>(size, 1 << 20);
      const ssize_t wrote = ::write(file, bytes, now);
      if (wrote < 0 && errno == EINTR) {
        continue;
      }
      if (wrote <= 0) {
        return local();
      }
      bytes += wrote;
      size -= size_t(wrote);
      done += uint64_t(wrote);
      if (done - looked >= 64'000'000) {  // others write to the phone too
        looked = done;
        if (Free(folder) < limits.keep_free / 2) {
          bad = NoRoom(limits.keep_free);
          return false;
        }
        if (done > limits.most_bytes) {
          bad = {UnpackProblem::Unsafe, "The archive holds more than it said, so nothing of it was used."};
          return false;
        }
      }
      if (!progress(done, std::max(done, list.bytes))) {
        return false;
      }
    }
    return true;
  };
  taker.end = [&] {
    const bool closed = file < 0 || close(file) == 0;
    file = -1;
    return closed || local();
  };
  UnpackResult result = reader->Walk(taker);
  if (file >= 0) {
    close(file);
  }
  if (!bad) {
    result = bad;
  }
  if (!result) {
    fs::remove_all(folder, ec);
  }
  return result;
}

bool IsArchiveName(const std::string& name) {
  const Role role = RoleOf(name);
  return role.kind != Role::None && !(role.kind == Role::SplitZip && role.number > 0) && name[0] != '.';
}

ArchiveSet PartsOf(const std::string& name, const std::vector<std::string>& siblings) {
  const Role role = RoleOf(name);
  if (role.kind == Role::None || role.kind == Role::Single) {
    return {{name}, ""};
  }
  std::map<int, std::string> found = {{role.number, name}};
  for (const std::string& other : siblings) {
    if (const Role its = RoleOf(other); its.kind == role.kind && its.stem == role.stem) {
      found.emplace(its.number, other);
    }
  }
  const std::string own = name.substr(0, role.stem.size());
  ArchiveSet set;
  const auto line = [&](int first, const std::function<std::string(int)>& called) {
    for (int i = first; i <= found.rbegin()->first && set.missing.empty(); ++i) {
      found.contains(i) ? set.parts.push_back(found[i]) : void(set.missing = own + called(i));
    }
  };
  switch (role.kind) {
    case Role::PartRar:
      line(1, [&](int i) { return std::format(".part{:0{}}.rar", i, std::max<size_t>(role.digits, 1)); });
      break;
    case Role::Joined:
      line(1, [](int i) { return std::format(".{:03}", i); });
      break;
    case Role::OldRar:
      line(0, [](int i) { return i == 0 ? std::string(".rar") : std::format(".{}{:02}", char('r' + (i - 1) / 100), (i - 1) % 100); });
      break;
    case Role::SplitZip:
      if (!found.contains(1)) {
        return {{name}, ""};  // a whole .zip, or a game whose ending only looks like a part's
      }
      line(1, [](int i) { return std::format(".z{:02}", i); });
      found.contains(0) ? set.parts.push_back(found[0]) : void(set.missing = set.missing.empty() ? own + ".zip" : set.missing);
      break;
    default:
      break;
  }
  if (!set.missing.empty()) {
    set.parts.clear();
    for (const auto& [number, part] : found) {
      set.parts.push_back(part);
    }
  }
  return set;
}

std::string FaceOf(const ArchiveSet& set) {
  for (const std::string& part : set.parts) {
    if (const Role role = RoleOf(part); role.kind == Role::SplitZip && role.number == 0) {
      return part;
    }
  }
  return set.parts.empty() ? "" : set.parts.front();
}

std::string ArchiveTitle(const std::string& name) {
  const Role role = RoleOf(name);
  std::string title = role.stem.empty() ? name : name.substr(0, role.stem.size());
  if (role.kind == Role::Joined) {
    title = fs::path(title).stem().string();  // .7z.001
  }
  return title;
}

FoundGames FindGames(const fs::path& folder, const GameTests& tests) {
  FoundGames found;
  std::set<std::string> taken;  // names, as the importer puts all files of a console into one folder
  const auto add = [&](const fs::path& file, const fs::path& top, bool rename) {
    fs::path to = file;
    if (!taken.insert(Lower(file.filename().string())).second && rename && file.parent_path() != top) {
      to = file.parent_path() / SafeName(file.parent_path().filename().string() + " " + file.filename().string());
      std::error_code ec;
      fs::rename(file, to, ec);
      to = ec ? file : to;
      taken.insert(Lower(to.filename().string()));
    }
    found.import.push_back(to);
  };
  const std::function<void(const fs::path&)> look = [&](const fs::path& at) {
    if (IsFirmwareFolder(at) || tests.folder(at)) {
      found.import.push_back(at);
      return;
    }
    std::error_code ec;
    std::vector<fs::path> files, folders;
    for (const auto& one : fs::directory_iterator(at, ec)) {
      if (one.is_symlink(ec)) {
        continue;
      }
      (one.is_directory(ec) ? folders : files).push_back(one.path());
    }
    std::ranges::sort(files);
    std::ranges::sort(folders);
    // A disc made of several files: the one that names the others, and those.
    std::set<fs::path> used;
    for (const char* kind : {".m3u", ".cue", ".gdi", ".ccd", ".mds"}) {
      for (const fs::path& sheet : files) {
        if (Lower(sheet.extension().string()) != kind || used.contains(sheet)) {
          continue;
        }
        const std::string text = Lower(ReadText(sheet)), stem = Lower(sheet.stem().string());
        used.insert(sheet);
        add(sheet, folder, false);
        for (const fs::path& other : files) {
          const std::string name = Lower(other.filename().string()), ending = Lower(other.extension().string());
          const bool named = text.find(name) != std::string::npos && !Junk(other);
          const bool beside = Lower(other.stem().string()) == stem && (ending == ".img" || ending == ".sub" || ending == ".mdf" || ending == ".sbi");
          if ((named || beside) && used.insert(other).second) {
            add(other, folder, false);
          }
        }
        for (const fs::path& other : std::vector(found.import)) {  // a .m3u brings .cue files, whose tracks come too
          if (std::string(kind) == ".m3u" && other.parent_path() == at && (Lower(other.extension().string()) == ".cue" || Lower(other.extension().string()) == ".ccd")) {
            const std::string its = Lower(ReadText(other)), its_stem = Lower(other.stem().string());
            for (const fs::path& track : files) {
              const std::string ending = Lower(track.extension().string());
              if ((its.find(Lower(track.filename().string())) != std::string::npos || (Lower(track.stem().string()) == its_stem && (ending == ".img" || ending == ".sub"))) &&
                  used.insert(track).second) {
                add(track, folder, false);
              }
            }
          }
        }
      }
    }
    std::vector<std::string> names;
    for (const fs::path& file : files) {
      names.push_back(file.filename().string());
    }
    std::set<std::string> archives;
    for (const fs::path& file : files) {
      if (used.contains(file) || Junk(file)) {
        continue;
      }
      const std::string name = file.filename().string();
      const ArchiveSet set = PartsOf(name, names);
      const bool archive = IsArchiveName(name) || set.parts.size() > 1;
      if (archive && set.parts.size() > 1) {
        if (archives.insert(FaceOf(set)).second) {
          found.archives.push_back(at / FaceOf(set));
        }
      } else if (tests.file(file)) {
        add(file, folder, true);
      } else if (archive) {
        found.archives.push_back(file);
      }
    }
    for (const fs::path& next : folders) {
      if (next.filename() != "__MACOSX") {
        look(next);
      }
    }
  };
  look(folder);
  return found;
}

}  // namespace xenith
