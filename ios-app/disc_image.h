// Reads what identifies an Xbox 360 disc image, and where its files are, without unpacking it.
// The same checks as the ports' tools/verify_disc.py.
#pragma once

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <format>
#include <optional>
#include <set>
#include <string>
#include <vector>

#include <CommonCrypto/CommonDigest.h>

namespace xenith {

class File {
 public:
  explicit File(const std::filesystem::path& path) : descriptor_(open(path.c_str(), O_RDONLY)) {
    struct stat info {};
    if (descriptor_ >= 0 && fstat(descriptor_, &info) == 0) {
      size_ = static_cast<uint64_t>(info.st_size);
    }
  }
  ~File() {
    if (descriptor_ >= 0) {
      close(descriptor_);
    }
  }
  File(const File&) = delete;
  File& operator=(const File&) = delete;

  bool IsOpen() const { return descriptor_ >= 0; }
  int Descriptor() const { return descriptor_; }
  uint64_t Size() const { return size_; }

  // All of the bytes asked for, or nothing.
  std::vector<uint8_t> Read(uint64_t offset, size_t length) const {
    if (offset > size_ || length > size_ - offset) {
      return {};
    }
    std::vector<uint8_t> data(length);
    size_t done = 0;
    while (done < length) {
      const ssize_t got = pread(descriptor_, data.data() + done, length - done, off_t(offset + done));
      if (got <= 0) {
        return {};
      }
      done += size_t(got);
    }
    return data;
  }

 private:
  int descriptor_;
  uint64_t size_ = 0;
};

class DiscImage {
 public:
  struct Entry {
    uint64_t offset;
    uint64_t size;
    bool directory;
  };

  struct Identity {
    std::string title;
    std::string media;
    std::string version;
  };

  explicit DiscImage(const File& file) : file_(file) {
    static constexpr uint64_t kPartitions[] = {0, 0xFB20, 0x20600, 0x2080000, 0xFD90000};
    for (const uint64_t partition : kPartitions) {
      const auto header = file.Read(partition + 32 * kSector, 28);
      if (!header.empty() && std::memcmp(header.data(), "MICROSOFT*XBOX*MEDIA", 20) == 0) {
        partition_ = partition;
        root_ = Entry{partition + Little32(header.data() + 20) * kSector, Little32(header.data() + 24),
                      true};
        return;
      }
    }
  }

  bool IsValid() const { return root_.has_value(); }

  // Path with slashes, upper and lower case alike.
  std::optional<Entry> Find(const std::string& path) const {
    std::optional<Entry> entry = root_;
    size_t start = 0;
    while (entry && start <= path.size()) {
      const size_t end = std::min(path.find('/', start), path.size());
      entry = FindIn(*entry, Lower(path.substr(start, end - start)));
      start = end + 1;
    }
    return entry;
  }

  // From the header of default.xex.
  std::optional<Identity> Identify() const {
    const auto program = Find("default.xex");
    if (!program || program->directory) {
      return {};
    }
    const auto header = file_.Read(program->offset, 24);
    if (header.empty() || std::memcmp(header.data(), "XEX2", 4) != 0) {
      return {};
    }
    const uint32_t header_size = Big32(header.data() + 8);
    const uint32_t count = Big32(header.data() + 20);
    if (count > 4096 || header_size > program->size) {
      return {};
    }
    const auto table = file_.Read(program->offset + 24, count * 8);
    for (size_t i = 0; i + 8 <= table.size(); i += 8) {
      if (Big32(&table[i]) != 0x00040006) {  // execution info
        continue;
      }
      const auto info = file_.Read(program->offset + Big32(&table[i + 4]), 24);
      if (info.empty()) {
        return {};
      }
      const uint32_t version = Big32(&info[4]);
      return Identity{std::format("{:08X}", Big32(&info[12])), std::format("{:08X}", Big32(&info[0])),
                      std::format("{}.{}.{}.{}", version >> 28, (version >> 24) & 15,
                                  (version >> 8) & 0xFFFF, version & 0xFF)};
    }
    return {};
  }

  std::string Sha256(const Entry& entry) const {
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    for (uint64_t done = 0; done < entry.size;) {
      const auto block = file_.Read(entry.offset + done, std::min<uint64_t>(entry.size - done, 1 << 20));
      if (block.empty()) {
        return {};
      }
      CC_SHA256_Update(&context, block.data(), CC_LONG(block.size()));
      done += block.size();
    }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    std::string text;
    for (const unsigned char byte : digest) {
      text += std::format("{:02x}", byte);
    }
    return text;
  }

  // Where the last file of the image ends, which a whole image reaches. 0 when a table cannot be read.
  uint64_t End() const {
    uint64_t end = 0;
    std::vector<Entry> open{*root_};
    for (size_t seen = 0; !open.empty() && seen < 20'000; ++seen) {
      const Entry directory = open.back();
      open.pop_back();
      end = std::max(end, directory.offset + directory.size);
      if (directory.size == 0 || directory.size > (32u << 20)) {
        continue;
      }
      const auto table = file_.Read(directory.offset, size_t(directory.size));
      std::vector<uint32_t> pending{0};
      std::set<uint32_t> visited;
      while (!pending.empty()) {
        const uint32_t at = pending.back();
        pending.pop_back();
        if (at + 14 > table.size() || !visited.insert(at).second) {
          continue;
        }
        const uint32_t left = Little16(&table[at]), right = Little16(&table[at + 2]);
        if (left == 0xFFFF) {  // filler up to the next sector
          if (at % kSector) {
            pending.push_back(uint32_t((at / kSector + 1) * kSector));
          }
          continue;
        }
        const Entry entry{partition_ + uint64_t(Little32(&table[at + 4])) * kSector, Little32(&table[at + 8]), (table[at + 12] & 0x10) != 0};
        entry.directory ? open.push_back(entry) : void(end = std::max(end, entry.offset + entry.size));
        for (const uint32_t child : {left, right}) {
          if (child) {
            pending.push_back(child * 4);
          }
        }
      }
    }
    return end;
  }

 private:
  static constexpr uint64_t kSector = 2048;

  static uint32_t Little32(const uint8_t* at) {
    return uint32_t(at[0]) | uint32_t(at[1]) << 8 | uint32_t(at[2]) << 16 | uint32_t(at[3]) << 24;
  }
  static uint32_t Little16(const uint8_t* at) { return uint32_t(at[0]) | uint32_t(at[1]) << 8; }
  static uint32_t Big32(const uint8_t* at) {
    return uint32_t(at[0]) << 24 | uint32_t(at[1]) << 16 | uint32_t(at[2]) << 8 | uint32_t(at[3]);
  }
  static std::string Lower(std::string text) {
    std::ranges::transform(text, text.begin(), [](unsigned char c) { return char(std::tolower(c)); });
    return text;
  }

  // A directory is a binary tree of entries in a table, each child given as an offset in words.
  std::optional<Entry> FindIn(const Entry& directory, const std::string& name) const {
    if (!directory.directory || directory.size == 0 || directory.size > (32u << 20)) {
      return {};
    }
    const auto table = file_.Read(directory.offset, directory.size);
    std::vector<size_t> pending{0};
    std::set<size_t> visited;
    while (!pending.empty()) {
      const size_t at = pending.back();
      pending.pop_back();
      if (at + 14 > table.size() || !visited.insert(at).second) {
        continue;
      }
      const uint32_t left = Little16(&table[at]);
      const uint32_t right = Little16(&table[at + 2]);
      if (left == 0xFFFF) {  // filler up to the next sector
        if (at % kSector) {
          pending.push_back((at / kSector + 1) * kSector);
        }
        continue;
      }
      const size_t length = table[at + 13];
      if (at + 14 + length > table.size()) {
        continue;
      }
      if (Lower(std::string(reinterpret_cast<const char*>(&table[at + 14]), length)) == name) {
        const Entry entry{partition_ + uint64_t(Little32(&table[at + 4])) * kSector,
                          Little32(&table[at + 8]), (table[at + 12] & 0x10) != 0};
        if (entry.offset > file_.Size() || entry.size > file_.Size() - entry.offset) {
          return {};  // the image is cut short
        }
        return entry;
      }
      for (const uint32_t child : {left, right}) {
        if (child) {
          pending.push_back(child * 4);
        }
      }
    }
    return {};
  }

  const File& file_;
  uint64_t partition_ = 0;
  std::optional<Entry> root_;
};

}  // namespace xenith
