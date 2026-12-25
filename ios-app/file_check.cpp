#include "file_check.h"

#include <sys/stat.h>

#include <algorithm>
#include <format>
#include <fstream>
#include <sstream>

#include "disc_image.h"

namespace xenith {

namespace fs = std::filesystem;

namespace {

using Bytes = std::vector<uint8_t>;

uint64_t Little(const Bytes& data, size_t at, int size) {
  uint64_t value = 0;
  for (int i = size; i-- > 0;) {
    value = value << 8 | data[at + size_t(i)];
  }
  return value;
}
uint64_t Big(const Bytes& data, size_t at, int size) {
  uint64_t value = 0;
  for (int i = 0; i < size; ++i) {
    value = value << 8 | data[at + size_t(i)];
  }
  return value;
}
bool Says(const Bytes& data, size_t at, std::string_view text) {
  return data.size() >= at + text.size() && std::equal(text.begin(), text.end(), data.begin() + long(at), [](char a, uint8_t b) { return uint8_t(a) == b; });
}

std::string Size(uint64_t bytes) {
  return bytes >= 1'000'000'000 ? std::format("{:.2f} GB", double(bytes) / 1e9) : std::format("{:.1f} MB", double(bytes) / 1e6);
}

// `needs` as the file's own header has it.
FileReport Whole(const File& file, uint64_t needs) {
  if (needs <= file.Size()) {
    return {FileState::Good, ""};
  }
  return {FileState::Short, std::format("it should be at least {}, but only {} is here", Size(needs), Size(file.Size()))};
}

FileReport Broken(const char* what) { return {FileState::Broken, std::format("it is not a {} file inside", what)}; }

// An Xbox 360 disc: where the last of its files ends.
FileReport CheckXboxDisc(const File& file, const DiscImage& image) {
  if (const FileReport whole = Whole(file, image.End()); whole.state != FileState::Good) {
    return whole;
  }
  return image.Find("default.xex") ? FileReport{FileState::Good, ""} : FileReport{FileState::Broken, "the disc has no game on it"};
}

FileReport CheckIso(const File& file) {
  if (const DiscImage image(file); image.IsValid()) {
    return CheckXboxDisc(file, image);
  }
  const Bytes start = file.Read(0, 32);
  if (start.empty()) {
    return {FileState::Short, "only the first bytes are here"};
  }
  if (Big(start, 0x1C, 4) == 0xC2339F3D) {  // a GameCube disc has one size; copies without the padding are common
    return file.Size() == 1'459'978'240 ? FileReport{FileState::Good, ""} : FileReport{};
  }
  if (Big(start, 0x18, 4) == 0x5D1C9EA3) {
    return {};  // Wii: one or two layers, or trimmed
  }
  const Bytes volume = file.Read(16 * 2048, 2048);  // ISO 9660: PlayStation 2 and PSP
  if (Says(volume, 1, "CD001")) {
    const uint64_t blocks = Little(volume, 80, 4), block = Little(volume, 128, 2);
    return Whole(file, blocks * (block ? block : 2048));
  }
  const auto zeros = [](const Bytes& data) { return !data.empty() && std::ranges::all_of(data, [](uint8_t b) { return b == 0; }); };
  if (zeros(file.Read(0, 4096)) && zeros(file.Read(file.Size() / 2, 4096)) && zeros(volume)) {
    return {FileState::Broken, "it is filled with zeros"};
  }
  return {};
}

FileReport CheckChd(const File& file) {
  const Bytes head = file.Read(0, 124);
  if (!Says(head, 0, "MComprHD")) {
    return Broken("CHD");
  }
  if (Big(head, 12, 4) != 5) {
    return {};
  }
  // Its map and notes lie behind the data.
  return Whole(file, std::max(Big(head, 40, 8) + 16, Big(head, 48, 8) + 16));
}

// A container of files with a table at its start: "PFS0" (.nsp).
FileReport CheckNsp(const File& file) {
  const Bytes head = file.Read(0, 16);
  if (!Says(head, 0, "PFS0")) {
    return Broken("NSP");
  }
  const uint64_t count = Little(head, 4, 4), names = Little(head, 8, 4);
  if (count > 100'000 || names > (64u << 20)) {
    return Broken("NSP");
  }
  const Bytes table = file.Read(16, count * 24);
  if (table.size() != count * 24) {
    return {FileState::Short, "its table of contents is cut off"};
  }
  uint64_t end = 0;
  for (size_t i = 0; i < count; ++i) {
    end = std::max(end, Little(table, i * 24, 8) + Little(table, i * 24 + 8, 8));
  }
  return Whole(file, 16 + count * 24 + names + end);
}

FileReport CheckXci(const File& file) {
  // Some copies have the cartridge's key area in front.
  for (const uint64_t front : {uint64_t(0), uint64_t(0x1000)}) {
    if (const Bytes head = file.Read(front + 0x100, 0x20); Says(head, 0, "HEAD")) {
      return Whole(file, front + (Little(head, 0x18, 4) + 1) * 0x200);
    }
  }
  return Broken("XCI");
}

FileReport CheckCso(const File& file) {
  const Bytes head = file.Read(0, 24);
  if (Says(head, 0, "ZISO") || !Says(head, 0, "CISO")) {
    return Says(head, 0, "ZISO") ? FileReport{} : Broken("CSO");
  }
  const uint64_t whole = Little(head, 8, 8), block = Little(head, 16, 4);
  if (!block || whole / block > (1u << 26)) {
    return Broken("CSO");
  }
  const Bytes last = file.Read(24 + whole / block * 4, 4);
  return last.empty() ? FileReport{FileState::Short, "its table of contents is cut off"}
                      : Whole(file, (Little(last, 0, 4) & 0x7FFFFFFF) << head[21]);
}

FileReport CheckRvz(const File& file) {
  const Bytes head = file.Read(0, 0x48);
  if (!Says(head, 0, std::string_view("RVZ\1", 4)) && !Says(head, 0, std::string_view("WIA\1", 4))) {
    return Broken("RVZ");
  }
  return Whole(file, Big(head, 0x2C, 8));
}

FileReport CheckPbp(const File& file) {
  const Bytes head = file.Read(0, 40);
  if (!Says(head, 0, std::string_view("\0PBP", 4))) {
    return Broken("PBP");
  }
  return Whole(file, Little(head, 36, 4) + 1);
}

FileReport Check3ds(const File& file) {
  const Bytes head = file.Read(0x100, 0x60);
  if (!Says(head, 0, "NCSD")) {
    return {};
  }
  uint64_t end = 0;
  for (size_t i = 0; i < 8; ++i) {
    end = std::max(end, Little(head, 0x20 + i * 8, 4) + Little(head, 0x24 + i * 8, 4));
  }
  return Whole(file, end * 0x200);
}

FileReport CheckZip(const File& file) {
  if (const Bytes head = file.Read(0, 2); !Says(head, 0, "PK")) {
    return Broken("ZIP");
  }
  // The table of contents is at the very end, before a comment of up to 64 KB.
  const uint64_t back = std::min<uint64_t>(file.Size(), 65'557);
  const Bytes tail = file.Read(file.Size() - back, size_t(back));
  for (size_t at = tail.size() < 22 ? 0 : tail.size() - 21; at-- > 0;) {
    if (Says(tail, at, std::string_view("PK\5\6", 4))) {
      return {FileState::Good, ""};
    }
  }
  return {FileState::Short, "its end is missing"};
}

FileReport Check7z(const File& file) {
  const Bytes head = file.Read(0, 32);
  if (!Says(head, 0, "7z\xBC\xAF\x27\x1C")) {
    return Broken("7z");
  }
  return Whole(file, 32 + Little(head, 12, 8) + Little(head, 20, 8));
}

FileReport CheckNds(const File& file) {
  const Bytes head = file.Read(0, 0x200);
  return head.empty() ? FileReport{FileState::Short, "only the first bytes are here"} : Whole(file, Little(head, 0x80, 4));
}

FileReport CheckNes(const File& file) {
  const Bytes head = file.Read(0, 16);
  if (!Says(head, 0, "NES\x1A")) {
    return Broken("NES");
  }
  if ((head[7] & 0x0C) == 0x08) {
    return {};  // NES 2.0 counts in another way
  }
  return Whole(file, 16 + (head[6] & 4 ? 512 : 0) + head[4] * 16384ull + head[5] * 8192ull);
}

// A text that names the disc's other files.
FileReport CheckSheet(const fs::path& path, const std::string& ending) {
  std::ifstream in(path);
  std::vector<std::string> named;
  for (std::string line; std::getline(in, line) && named.size() < 200;) {
    while (!line.empty() && (line.back() == '\r' || line.back() == ' ')) {
      line.pop_back();
    }
    if (ending == ".m3u") {
      if (!line.empty() && line[0] != '#') {
        named.push_back(line);
      }
    } else if (const size_t first = line.find('"'), last = line.rfind('"'); line.find("FILE") != std::string::npos && last > first) {
      named.push_back(line.substr(first + 1, last - first - 1));
    }
  }
  for (const std::string& name : named) {
    std::error_code ec;
    if (!fs::exists(path.parent_path() / name, ec)) {
      return {FileState::Parts, name};
    }
  }
  return named.empty() ? FileReport{FileState::Broken, "it names no files"} : FileReport{FileState::Good, ""};
}

}  // namespace

FileReport CheckFile(const fs::path& path) {
  struct stat info {};
  if (stat(path.c_str(), &info) != 0) {
    return {FileState::Missing, ""};
  }
  if (S_ISDIR(info.st_mode)) {
    std::error_code ec;
    return fs::is_empty(path, ec) ? FileReport{FileState::Empty, ""} : FileReport{};
  }
#ifdef SF_DATALESS
  if (info.st_flags & SF_DATALESS) {
    return {FileState::InCloud, ""};
  }
#endif
  if (info.st_size == 0) {
    return {FileState::Empty, ""};
  }
  const File file(path);
  if (!file.IsOpen()) {
    return {};
  }
  std::string ending = path.extension().string();
  std::ranges::transform(ending, ending.begin(), [](unsigned char c) { return char(std::tolower(c)); });
  if (ending == ".iso") return CheckIso(file);
  if (ending == ".chd") return CheckChd(file);
  if (ending == ".nsp") return CheckNsp(file);
  if (ending == ".xci") return CheckXci(file);
  if (ending == ".cso") return CheckCso(file);
  if (ending == ".rvz" || ending == ".wia") return CheckRvz(file);
  if (ending == ".pbp") return CheckPbp(file);
  if (ending == ".3ds" || ending == ".cci") return Check3ds(file);
  if (ending == ".zip" || ending == ".vpk") return CheckZip(file);
  if (ending == ".7z") return Check7z(file);
  if (ending == ".nds") return CheckNds(file);
  if (ending == ".nes") return CheckNes(file);
  if (ending == ".cue" || ending == ".m3u") return CheckSheet(path, ending);
  return {};
}

}  // namespace xenith
