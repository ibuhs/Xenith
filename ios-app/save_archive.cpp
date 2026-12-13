#include "save_archive.h"

#include <zlib.h>

#include <cstdio>
#include <cstring>
#include <format>
#include <memory>
#include <system_error>

#include "disc_image.h"
#include "game_files.h"

namespace xenith {

namespace fs = std::filesystem;

namespace {

constexpr uint64_t kLargest = 0xFFFF0000;  // the plain .zip format ends at 4 GB

void Put(std::vector<uint8_t>& out, uint32_t value, int bytes) {
  for (int i = 0; i < bytes; ++i) {
    out.push_back(uint8_t(value >> 8 * i));
  }
}

uint32_t Get(const uint8_t* at, int bytes) {
  uint32_t value = 0;
  for (int i = 0; i < bytes; ++i) {
    value |= uint32_t(at[i]) << 8 * i;
  }
  return value;
}

struct CloseFile {
  void operator()(FILE* file) const { std::fclose(file); }
};
using OpenFile = std::unique_ptr<FILE, CloseFile>;

// A name from a file someone made: only plain paths below the folder it is for.
bool IsSafe(const std::string& name) {
  const fs::path path(name);
  if (name.empty() || name.find('\\') != std::string::npos || path.is_absolute()) {
    return false;
  }
  return std::ranges::none_of(path, [](const fs::path& part) { return part == ".." || part == "."; });
}

std::vector<uint8_t> Contents(const ArchiveEntry& entry, bool& ok) {
  if (entry.file.empty()) {
    return entry.data;
  }
  const File file(entry.file);
  auto data = file.IsOpen() ? file.Read(0, size_t(file.Size())) : std::vector<uint8_t>{};
  ok = file.IsOpen() && data.size() == file.Size();
  return data;
}

}  // namespace

std::string WriteArchive(const fs::path& target, const std::vector<ArchiveEntry>& entries) {
  OpenFile out(std::fopen(target.c_str(), "wb"));
  if (!out) {
    return "The backup could not be written.";
  }
  std::vector<uint8_t> directory;
  uint64_t offset = 0;
  if (entries.size() > 0xFFF0) {
    return "There are too many files for one backup.";
  }
  for (const ArchiveEntry& entry : entries) {
    bool ok = true;
    const std::vector<uint8_t> data = Contents(entry, ok);
    if (!ok) {
      return std::format("{} could not be read.", entry.name);
    }
    if (offset + data.size() > kLargest) {
      return "The saves are too large for one backup. Back up the games one by one.";
    }
    const uint32_t check = uint32_t(crc32(0, data.data(), uInt(data.size())));
    std::vector<uint8_t> common;
    Put(common, 20, 2);         // version needed
    Put(common, 0x0800, 2);     // names are UTF-8
    Put(common, 0, 2);          // stored
    Put(common, 0x00210000, 4); // 1 January 1980: the runtime keeps a save's own date inside it
    Put(common, check, 4);
    Put(common, uint32_t(data.size()), 4);
    Put(common, uint32_t(data.size()), 4);
    Put(common, uint32_t(entry.name.size()), 2);
    Put(common, 0, 2);
    std::vector<uint8_t> header;
    Put(header, 0x04034B50, 4);
    header.insert(header.end(), common.begin(), common.end());
    header.insert(header.end(), entry.name.begin(), entry.name.end());
    Put(directory, 0x02014B50, 4);
    Put(directory, 20, 2);
    directory.insert(directory.end(), common.begin(), common.end());
    Put(directory, 0, 2);   // comment
    Put(directory, 0, 2);   // part
    Put(directory, 0, 2);
    Put(directory, 0, 4);
    Put(directory, uint32_t(offset), 4);
    directory.insert(directory.end(), entry.name.begin(), entry.name.end());
    if (std::fwrite(header.data(), 1, header.size(), out.get()) != header.size() ||
        std::fwrite(data.data(), 1, data.size(), out.get()) != data.size()) {
      return "The backup could not be written. There may not be enough free space.";
    }
    offset += header.size() + data.size();
  }
  const uint32_t size = uint32_t(directory.size());
  Put(directory, 0x06054B50, 4);
  Put(directory, 0, 4);
  Put(directory, uint32_t(entries.size()), 2);
  Put(directory, uint32_t(entries.size()), 2);
  Put(directory, size, 4);
  Put(directory, uint32_t(offset), 4);
  Put(directory, 0, 2);
  if (std::fwrite(directory.data(), 1, directory.size(), out.get()) != directory.size() ||
      std::fclose(out.release()) != 0) {
    return "The backup could not be written. There may not be enough free space.";
  }
  return {};
}

std::string ReadArchive(const fs::path& archive, const std::function<fs::path(const std::string&)>& place) {
  const std::string damaged = "The backup is damaged or not a .zip file.";
  const File file(archive);
  if (!file.IsOpen()) {
    return "The backup could not be opened.";
  }
  const size_t tail_size = size_t(std::min<uint64_t>(file.Size(), 65536 + 22));
  const auto tail = file.Read(file.Size() - tail_size, tail_size);
  size_t end = tail.size();
  for (size_t at = tail.size() >= 22 ? tail.size() - 22 + 1 : 0; at-- > 0;) {
    if (Get(&tail[at], 4) == 0x06054B50) {
      end = at;
      break;
    }
  }
  if (end == tail.size()) {
    return damaged;
  }
  const uint32_t count = Get(&tail[end + 10], 2);
  const auto directory = file.Read(Get(&tail[end + 16], 4), Get(&tail[end + 12], 4));
  size_t at = 0;
  for (uint32_t i = 0; i < count; ++i) {
    if (at + 46 > directory.size() || Get(&directory[at], 4) != 0x02014B50) {
      return damaged;
    }
    const uint32_t method = Get(&directory[at + 10], 2), check = Get(&directory[at + 16], 4);
    const uint32_t packed = Get(&directory[at + 20], 4), size = Get(&directory[at + 24], 4);
    const uint32_t name_size = Get(&directory[at + 28], 2);
    const uint32_t start = Get(&directory[at + 42], 4);
    if (at + 46 + name_size > directory.size()) {
      return damaged;
    }
    const std::string name(reinterpret_cast<const char*>(&directory[at + 46]), name_size);
    at += 46 + name_size + Get(&directory[at + 30], 2) + Get(&directory[at + 32], 2);
    if (name.ends_with("/") || !IsSafe(name)) {
      continue;
    }
    const fs::path target = place(name);
    if (target.empty()) {
      continue;
    }
    const auto header = file.Read(start, 30);
    if (header.empty() || Get(header.data(), 4) != 0x04034B50 || size > (1u << 30)) {
      return damaged;
    }
    auto data = file.Read(uint64_t(start) + 30 + Get(&header[26], 2) + Get(&header[28], 2), packed);
    if (data.size() != packed) {
      return damaged;
    }
    if (method == 8) {
      std::vector<uint8_t> plain(size);
      z_stream stream{};
      stream.next_in = data.data();
      stream.avail_in = uInt(data.size());
      stream.next_out = plain.data();
      stream.avail_out = uInt(plain.size());
      const bool done = inflateInit2(&stream, -MAX_WBITS) == Z_OK &&
                        (size == 0 || inflate(&stream, Z_FINISH) == Z_STREAM_END) && stream.total_out == size;
      inflateEnd(&stream);
      if (!done) {
        return damaged;
      }
      data = std::move(plain);
    } else if (method != 0) {
      return "The backup was packed in a way Xenith cannot read.";
    }
    if (data.size() != size || uint32_t(crc32(0, data.data(), uInt(data.size()))) != check) {
      return damaged;
    }
    std::error_code ec;
    fs::create_directories(target.parent_path(), ec);
    OpenFile out(std::fopen(target.c_str(), "wb"));
    if (!out || std::fwrite(data.data(), 1, data.size(), out.get()) != data.size() ||
        std::fclose(out.release()) != 0) {
      return "The saves could not be written. There may not be enough free space.";
    }
  }
  return {};
}

std::vector<ArchiveEntry> SaveEntries(const fs::path& games, const Game& game) {
  std::vector<ArchiveEntry> entries;
  const fs::path user = GameFolder(games, game) / "user";
  std::error_code ec;
  for (auto at = fs::recursive_directory_iterator(user, ec); !ec && at != fs::recursive_directory_iterator();
       at.increment(ec)) {
    const fs::path inside = at->path().lexically_relative(user);
    if (IsInstalledContent(inside)) {
      at.disable_recursion_pending();
      continue;
    }
    std::error_code gone;
    if (fs::is_regular_file(at->symlink_status(gone)) && inside.filename() != ".DS_Store") {
      entries.push_back({.name = game.id + "/user/" + inside.generic_string(), .file = at->path()});
    }
  }
  std::ranges::sort(entries, {}, &ArchiveEntry::name);
  return entries;
}

bool HasSaves(const fs::path& games, const Game& game) { return !SaveEntries(games, game).empty(); }

namespace {

// Unpacked install files and what the runtime noted about them, as folders below `user`.
std::vector<fs::path> InstalledFolders(const fs::path& user) {
  std::vector<fs::path> folders;
  std::error_code ec;
  for (auto at = fs::recursive_directory_iterator(user, ec); !ec && at != fs::recursive_directory_iterator();
       at.increment(ec)) {
    std::error_code gone;
    if (at->path().filename() == "00000002" && at->is_directory(gone)) {
      folders.push_back(at->path().lexically_relative(user));
      at.disable_recursion_pending();
    }
  }
  return folders;
}

}  // namespace

std::string ReplaceSaves(const fs::path& games, const Game& game, const fs::path& incoming) {
  const fs::path home = GameFolder(games, game), user = home / "user", before = home / "user-before-restore";
  std::error_code ec;
  fs::create_directories(home, ec);
  const std::vector<fs::path> installed = InstalledFolders(user);
  if (fs::exists(user, ec)) {
    fs::remove_all(before, ec);
    fs::rename(user, before, ec);
    if (ec) {
      return "The saves from before could not be set aside: " + ec.message() + ".";
    }
  }
  fs::rename(incoming, user, ec);
  if (ec) {
    const std::string reason = ec.message();
    fs::remove_all(user, ec);
    fs::rename(before, user, ec);
    return "The saves could not be put in place: " + reason + ".";
  }
  for (const fs::path& folder : installed) {
    fs::create_directories((user / folder).parent_path(), ec);
    fs::rename(before / folder, user / folder, ec);
    if (ec) {
      return "The install files could not be kept: " + ec.message() + ".";
    }
  }
  return {};
}

void DeleteSaves(const fs::path& games, const Game& game) {
  const fs::path home = GameFolder(games, game), user = home / "user";
  std::error_code ec;
  for (const ArchiveEntry& entry : SaveEntries(games, game)) {
    fs::remove(entry.file, ec);
  }
  fs::remove_all(home / "user-before-restore", ec);
}

}  // namespace xenith
