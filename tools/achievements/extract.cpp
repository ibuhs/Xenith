// Reads the achievements out of an Xbox 360 executable: extract <out folder> <file.xex>...
// Writes list.json and the pictures from the file that has the most of them. Used by tools/achievements/all.py.
#include <CommonCrypto/CommonCryptor.h>

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <map>
#include <string>
#include <vector>

extern "C" {
#include "lzx.h"
#include "mspack.h"
}

using Bytes = std::vector<uint8_t>;

static uint32_t U32(const uint8_t* p) { return uint32_t(p[0]) << 24 | uint32_t(p[1]) << 16 | uint32_t(p[2]) << 8 | p[3]; }
static uint16_t U16(const uint8_t* p) { return uint16_t(p[0] << 8 | p[1]); }
static uint64_t U64(const uint8_t* p) { return uint64_t(U32(p)) << 32 | U32(p + 4); }

static Bytes Decrypt(const uint8_t* key, const uint8_t* data, size_t size) {
  Bytes out(size);
  size_t moved = 0;
  CCCrypt(kCCDecrypt, kCCAlgorithmAES, 0, key, 16, nullptr, data, size & ~size_t(15), out.data(), size, &moved);
  return out;
}

// libmspack on memory.
struct Memory {
  const uint8_t* from;
  uint8_t* to;
  size_t size, at;
};
static int Read(mspack_file* file, void* buffer, int bytes) {
  auto* m = reinterpret_cast<Memory*>(file);
  const size_t n = std::min(size_t(bytes), m->size - m->at);
  std::memcpy(buffer, m->from + m->at, n);
  m->at += n;
  return int(n);
}
static int Write(mspack_file* file, void* buffer, int bytes) {
  auto* m = reinterpret_cast<Memory*>(file);
  if (m->at + size_t(bytes) > m->size) {
    return -1;
  }
  std::memcpy(m->to + m->at, buffer, size_t(bytes));
  m->at += size_t(bytes);
  return bytes;
}
static void* Take(mspack_system*, size_t n) { return std::calloc(1, n); }
static void Give(void* p) { std::free(p); }
static void Move(void* from, void* to, size_t n) { std::memcpy(to, from, n); }
static void Say(mspack_file*, const char*, ...) {}

static Bytes Unpack(const Bytes& packed, size_t size, uint32_t window) {
  mspack_system system{};
  system.read = Read;
  system.write = Write;
  system.alloc = Take;
  system.free = Give;
  system.copy = Move;
  system.message = Say;
  Bytes out(size);
  Memory in{packed.data(), nullptr, packed.size(), 0}, to{nullptr, out.data(), size, 0};
  int bits = 0;
  while ((1u << bits) < window) {
    ++bits;
  }
  lzxd_stream* stream = lzxd_init(&system, reinterpret_cast<mspack_file*>(&in), reinterpret_cast<mspack_file*>(&to), bits, 0, 0x8000,
                                  off_t(size), 0);
  if (!stream || lzxd_decompress(stream, off_t(size)) != MSPACK_ERR_OK) {
    out.resize(to.at);
  }
  if (stream) {
    lzxd_free(stream);
  }
  return out;
}

// The program as it is in memory, and where it is there.
static Bytes Image(const Bytes& xex, uint32_t& base, std::map<std::string, std::pair<uint32_t, uint32_t>>& resources) {
  if (xex.size() < 0x200 || std::memcmp(xex.data(), "XEX2", 4)) {
    return {};
  }
  const uint32_t start = U32(&xex[8]), security = U32(&xex[0x10]), count = U32(&xex[0x14]);
  const uint32_t size = U32(&xex[security + 4]);
  base = U32(&xex[security + 0x110]);
  uint32_t format = 0;
  for (uint32_t i = 0; i < count; ++i) {
    const uint32_t key = U32(&xex[0x18 + i * 8]), value = U32(&xex[0x1C + i * 8]);
    if (key == 0x3FF) {
      format = value;
    } else if (key == 0x2FF) {
      for (uint32_t at = value + 4; at + 16 <= value + U32(&xex[value]); at += 16) {
        std::string name(reinterpret_cast<const char*>(&xex[at]), 8);
        resources[name.c_str()] = {U32(&xex[at + 8]), U32(&xex[at + 12])};
      }
    }
  }
  if (!format) {
    return {};
  }
  const uint16_t encryption = U16(&xex[format + 4]), compression = U16(&xex[format + 6]);
  static const uint8_t retail[16] = {0x20, 0xB1, 0x85, 0xA5, 0x9D, 0x28, 0xFD, 0xC3, 0x40, 0x58, 0x3F, 0xBB, 0x08, 0x96, 0xBF, 0x91};
  static const uint8_t none[16] = {};
  for (const uint8_t* master : {retail, none}) {
    Bytes data(xex.begin() + start, xex.end());
    if (encryption) {
      data = Decrypt(Decrypt(master, &xex[security + 0x150], 16).data(), data.data(), data.size());
    }
    Bytes image;
    if (compression == 0) {
      image = data;
    } else if (compression == 1) {
      size_t from = 0;
      for (uint32_t at = format + 8; at + 8 <= format + U32(&xex[format]); at += 8) {
        const uint32_t full = U32(&xex[at]), zero = U32(&xex[at + 4]);
        if (from + full > data.size()) {
          break;
        }
        image.insert(image.end(), data.begin() + long(from), data.begin() + long(from + full));
        image.insert(image.end(), zero, 0);
        from += full;
      }
    } else if (compression == 2) {
      Bytes packed;
      size_t at = 0;
      uint32_t block = U32(&xex[format + 12]);
      while (block && at + block <= data.size()) {
        const uint32_t next = U32(&data[at]);
        for (size_t p = at + 24; p + 2 <= at + block;) {
          const uint16_t chunk = U16(&data[p]);
          p += 2;
          if (!chunk || p + chunk > at + block) {
            break;
          }
          packed.insert(packed.end(), data.begin() + long(p), data.begin() + long(p + chunk));
          p += chunk;
        }
        at += block;
        block = next;
      }
      image = Unpack(packed, size, U32(&xex[format + 8]));
    }
    if (image.size() > 2 && image[0] == 'M' && image[1] == 'Z') {
      return image;
    }
  }
  return {};
}

struct Book {  // XDBF: numbered entries in sections
  std::map<std::pair<int, uint64_t>, std::pair<const uint8_t*, uint32_t>> entries;
  Book(const uint8_t* p, size_t size) {
    if (size < 24 || std::memcmp(p, "XDBF", 4)) {
      return;
    }
    const uint32_t capacity = U32(p + 8), used = U32(p + 12), gaps = U32(p + 16);
    const size_t content = 24 + size_t(capacity) * 18 + size_t(gaps) * 8;
    for (uint32_t i = 0; i < used && 24 + (i + 1) * 18 <= size; ++i) {
      const uint8_t* e = p + 24 + i * 18;
      const uint32_t offset = U32(e + 10), length = U32(e + 14);
      if (content + offset + length <= size) {
        entries[{U16(e), U64(e + 2)}] = {p + content + offset, length};
      }
    }
  }
};

static std::string Quoted(const std::string& text) {
  std::string out = "\"";
  for (const char c : text) {
    if (c == '"' || c == '\\') {
      out += '\\';
    }
    if (c == '\n') {
      out += "\\n";
    } else if (uint8_t(c) >= 0x20) {
      out += c;
    }
  }
  return out + "\"";
}

int main(int argc, char** argv) {
  uint16_t most = 0;
  for (int i = 2; i < argc; ++i) {
    std::ifstream file(argv[i], std::ios::binary);
    const Bytes xex((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
    uint32_t base = 0;
    std::map<std::string, std::pair<uint32_t, uint32_t>> resources;
    const Bytes image = Image(xex, base, resources);
    for (const auto& [name, place] : resources) {
      const auto [address, size] = place;
      if (address < base || address - base + size_t(size) > image.size()) {
        continue;
      }
      const Book book(&image[address - base], size);
      const auto list = book.entries.find({1, 0x58414348});  // XACH
      if (list == book.entries.end() || list->second.second < 14 || U16(list->second.first + 12) <= most) {
        continue;
      }
      std::map<uint16_t, std::string> words;
      if (const auto table = book.entries.find({3, 1}); table != book.entries.end()) {  // English
        const uint8_t *p = table->second.first + 14, *end = table->second.first + table->second.second;
        while (p + 4 <= end && p + 4 + U16(p + 2) <= end) {
          words[U16(p)] = std::string(reinterpret_cast<const char*>(p + 4), U16(p + 2));
          p += 4 + U16(p + 2);
        }
      }
      most = U16(list->second.first + 12);
      const std::filesystem::path out = argv[1];
      std::filesystem::create_directories(out);
      std::ofstream json(out / "list.json");
      json << "[";
      for (uint16_t n = 0; n < most && 14 + (n + 1) * 36u <= list->second.second; ++n) {
        const uint8_t* a = list->second.first + 14 + n * 36;
        const uint32_t picture = U32(a + 8);
        json << (n ? ",\n" : "\n") << "{\"id\":" << U16(a) << ",\"image\":" << picture << ",\"score\":" << U16(a + 12)
             << ",\"secret\":" << (U32(a + 16) & 8 ? "false" : "true") << ",\"name\":" << Quoted(words[U16(a + 2)])
             << ",\"done\":" << Quoted(words[U16(a + 4)]) << ",\"todo\":" << Quoted(words[U16(a + 6)]) << "}";
        if (const auto found = book.entries.find({2, picture}); found != book.entries.end()) {
          std::ofstream(out / (std::to_string(picture) + ".png"), std::ios::binary)
              .write(reinterpret_cast<const char*>(found->second.first), found->second.second);
        }
      }
      json << "\n]\n";
    }
  }
  std::printf("%d\n", most);
  return most ? 0 : 1;
}
