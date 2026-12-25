#include "files.h"

#include <algorithm>
#include <cstring>
#include <strings.h>

#include <CommonCrypto/CommonRandom.h>

namespace xbox {
namespace {

constexpr uint32_t kSector = 2048;
constexpr char kMark[] = "MICROSOFT*XBOX*MEDIA";
constexpr size_t kMarkLength = sizeof kMark - 1;

uint16_t U16(const uint8_t* p) { return uint16_t(p[0] | p[1] << 8); }
uint32_t U32(const uint8_t* p) { return p[0] | p[1] << 8 | p[2] << 16 | uint32_t(p[3]) << 24; }
void Put32(uint8_t* p, uint32_t v) {
  for (int i = 0; i < 4; ++i) {
    p[i] = uint8_t(v >> (8 * i));
  }
}
void Big32(uint8_t* p, uint32_t v) {
  for (int i = 0; i < 4; ++i) {
    p[i] = uint8_t(v >> (24 - 8 * i));
  }
}
void Big64(uint8_t* p, uint64_t v) {
  Big32(p, uint32_t(v >> 32));
  Big32(p + 4, uint32_t(v));
}

}  // namespace

// ---- Discs -------------------------------------------------------------------------------------------------------------

bool Disc::At(uint64_t offset, void* out, size_t length) {
  return fseeko(file_.get(), off_t(offset), SEEK_SET) == 0 && fread(out, 1, length, file_.get()) == length;
}

std::optional<Disc> Disc::Open(const std::string& path) {
  FILE* file = fopen(path.c_str(), "rb");
  if (!file) {
    return std::nullopt;
  }
  Disc disc;
  disc.file_ = {file, fclose};
  // An image for playing; a whole disc of the first Xbox; and those of the Xbox 360 that hold such games too.
  for (const uint64_t offset : {0x0ull, 0x18300000ull, 0x0FD90000ull, 0x02080000ull}) {
    uint8_t head[kSector];
    if (disc.At(offset + 32 * kSector, head, sizeof head) && memcmp(head, kMark, kMarkLength) == 0 &&
        memcmp(head + 0x7EC, kMark, kMarkLength) == 0) {
      disc.offset_ = offset;
      disc.root_ = U32(head + 20);
      disc.root_size_ = U32(head + 24);
      return disc;
    }
  }
  return std::nullopt;
}

std::optional<Disc::Entry> Disc::Find(const char* name) {
  if (root_size_ < 14 || root_size_ > (16u << 20)) {
    return std::nullopt;
  }
  std::vector<uint8_t> all(root_size_);
  if (!At(offset_ + uint64_t(root_) * kSector, all.data(), all.size())) {
    return std::nullopt;
  }
  // A binary tree by name. Some images are not sorted as the console sorts, so all of it is looked at, once.
  std::vector<uint32_t> next{0};
  std::vector<bool> seen(all.size() / 4 + 1);
  while (!next.empty()) {
    const uint32_t at = next.back();
    next.pop_back();
    if (size_t(at) + 14 > all.size() || seen[at / 4]) {
      continue;
    }
    seen[at / 4] = true;
    const uint8_t* entry = all.data() + at;
    const uint16_t left = U16(entry), right = U16(entry + 2);
    if (left == 0xFFFF) {
      continue;  // padding
    }
    for (const uint16_t side : {left, right}) {
      if (side && side != 0xFFFF) {
        next.push_back(uint32_t(side) * 4);
      }
    }
    const size_t length = entry[13];
    if (at + 14 + length <= all.size() && length == strlen(name) &&
        strncasecmp(reinterpret_cast<const char*>(entry + 14), name, length) == 0) {
      return Entry{std::string(reinterpret_cast<const char*>(entry + 14), length), U32(entry + 4), U32(entry + 8),
                   (entry[12] & 0x10) != 0};
    }
  }
  return std::nullopt;
}

std::vector<uint8_t> Disc::Read(const Entry& entry, uint64_t from, size_t length) {
  std::vector<uint8_t> out;
  if (from > entry.size || length > entry.size - from) {
    return out;
  }
  out.resize(length);
  if (!At(offset_ + uint64_t(entry.sector) * kSector + from, out.data(), length)) {
    out.clear();
  }
  return out;
}

// ---- Games -------------------------------------------------------------------------------------------------------------

namespace {

void AddUtf8(std::string& to, uint32_t c) {
  if (c < 0x80) {
    to += char(c);
  } else if (c < 0x800) {
    to += char(0xC0 | c >> 6);
    to += char(0x80 | (c & 63));
  } else if (c < 0x10000) {
    to += char(0xE0 | c >> 12);
    to += char(0x80 | (c >> 6 & 63));
    to += char(0x80 | (c & 63));
  } else {
    to += char(0xF0 | c >> 18);
    to += char(0x80 | (c >> 12 & 63));
    to += char(0x80 | (c >> 6 & 63));
    to += char(0x80 | (c & 63));
  }
}

struct Rgba {
  uint8_t r, g, b, a;
};
Rgba From565(uint16_t c) {
  const int r = c >> 11, g = c >> 5 & 63, b = c & 31;
  return {uint8_t(r << 3 | r >> 2), uint8_t(g << 2 | g >> 4), uint8_t(b << 3 | b >> 2), 255};
}
Rgba Mix(Rgba a, Rgba b, int of_b, int all) {
  const auto mix = [&](int x, int y) { return uint8_t((x * (all - of_b) + y * of_b) / all); };
  return {mix(a.r, b.r), mix(a.g, b.g), mix(a.b, b.b), 255};
}

// DXT1, and DXT3 and DXT5 with `alpha` 3 and 5.
bool Blocks(const uint8_t* in, size_t size, int width, int height, int alpha, std::vector<uint8_t>& out) {
  const size_t each = alpha ? 16 : 8;
  if (size < size_t((width + 3) / 4) * size_t((height + 3) / 4) * each) {
    return false;
  }
  out.assign(size_t(width) * height * 4, 0);
  for (int by = 0; by < height; by += 4) {
    for (int bx = 0; bx < width; bx += 4, in += each) {
      const uint8_t* colors = alpha ? in + 8 : in;
      const uint16_t c0 = U16(colors), c1 = U16(colors + 2);
      const uint32_t which = U32(colors + 4);
      Rgba c[4] = {From565(c0), From565(c1)};
      if (alpha || c0 > c1) {
        c[2] = Mix(c[0], c[1], 1, 3);
        c[3] = Mix(c[0], c[1], 2, 3);
      } else {
        c[2] = Mix(c[0], c[1], 1, 2);
        c[3] = {0, 0, 0, 0};
      }
      uint8_t a[8] = {in[0], in[1]};
      uint64_t a_which = 0;
      if (alpha == 5) {
        for (int i = 0; i < 6; ++i) {
          a_which |= uint64_t(in[2 + i]) << (8 * i);
        }
        for (int i = 2; i < 8; ++i) {
          a[i] = a[0] > a[1] ? uint8_t(((8 - i) * a[0] + (i - 1) * a[1]) / 7)
                             : i < 6 ? uint8_t(((6 - i) * a[0] + (i - 1) * a[1]) / 5) : i == 6 ? 0 : 255;
        }
      }
      for (int i = 0; i < 16; ++i) {
        const int x = bx + i % 4, y = by + i / 4;
        if (x >= width || y >= height) {
          continue;
        }
        Rgba p = c[which >> (2 * i) & 3];
        if (alpha == 3) {
          p.a = uint8_t((in[i / 2] >> (i % 2 * 4) & 15) * 17);
        } else if (alpha == 5) {
          p.a = a[a_which >> (3 * i) & 7];
        }
        memcpy(&out[(size_t(y) * width + x) * 4], &p, 4);
      }
    }
  }
  return true;
}

// The chip's own order of a picture's points: the bits of x and y in turns.
size_t Swizzled(int x, int y, int width, int height) {
  size_t at = 0;
  int bit = 0;
  for (int mask = 1; mask < width || mask < height; mask <<= 1) {
    if (mask < width) {
      at |= size_t((x & mask) != 0) << bit++;
    }
    if (mask < height) {
      at |= size_t((y & mask) != 0) << bit++;
    }
  }
  return at;
}

// The picture in a game's $$XTIMAGE section: a packed resource (XPR0) with one texture.
void ReadPicture(const std::vector<uint8_t>& x, Game& game) {
  if (x.size() < 32 || memcmp(x.data(), "XPR0", 4) != 0) {
    return;
  }
  const uint32_t header = U32(&x[8]);
  // The texture's description: Common, Data, Lock, Format, Size.
  const uint32_t data = U32(&x[16]), format = U32(&x[24]), size = U32(&x[28]);
  if (header > x.size() || data > x.size() - header) {
    return;
  }
  const int kind = format >> 8 & 0xFF;
  int width = 1 << (format >> 20 & 15), height = 1 << (format >> 24 & 15);
  if (size) {  // one that is not a power of two wide
    width = int(size & 0xFFF) + 1;
    height = int(size >> 12 & 0xFFF) + 1;
  }
  if (width < 8 || height < 8 || width > 1024 || height > 1024) {
    return;
  }
  const uint8_t* in = &x[header] + data;
  const size_t left = x.size() - header - data;
  std::vector<uint8_t> out;
  if (kind == 0x0C || kind == 0x0E || kind == 0x0F) {
    if (!Blocks(in, left, width, height, kind == 0x0C ? 0 : kind == 0x0E ? 3 : 5, out)) {
      return;
    }
  } else if (kind == 0x06 || kind == 0x07 || kind == 0x12 || kind == 0x1E) {  // 32 bits, in the chip's order or in lines
    const bool lines = kind == 0x12 || kind == 0x1E, opaque = kind == 0x07 || kind == 0x1E;
    const size_t pitch = lines && size ? ((size >> 24 & 0xFF) + 1) * 64 : size_t(width) * 4;
    if (pitch < size_t(width) * 4 || left < pitch * size_t(height)) {
      return;
    }
    out.resize(size_t(width) * height * 4);
    for (int y = 0; y < height; ++y) {
      for (int x_at = 0; x_at < width; ++x_at) {
        const uint8_t* p = lines ? in + size_t(y) * pitch + size_t(x_at) * 4 : in + Swizzled(x_at, y, width, height) * 4;
        uint8_t* to = &out[(size_t(y) * width + x_at) * 4];
        to[0] = p[2], to[1] = p[1], to[2] = p[0], to[3] = opaque ? 255 : p[3];
      }
    }
  } else {
    return;
  }
  game.width = width;
  game.height = height;
  game.picture = std::move(out);
}

}  // namespace

std::optional<Game> ReadGame(const std::string& path, bool with_picture) {
  std::optional<Disc> disc = Disc::Open(path);
  std::optional<Disc::Entry> xbe = disc ? disc->Find("default.xbe") : std::nullopt;
  if (!xbe || xbe->folder || xbe->size < 0x180 || disc->Find("default.xex")) {
    return std::nullopt;
  }
  // The header may hold up to a megabyte; what is needed of it stands in its first pages.
  const std::vector<uint8_t> x = disc->Read(*xbe, 0, std::min<size_t>(xbe->size, 0x10000));
  if (x.size() < 0x180 || memcmp(x.data(), "XBEH", 4) != 0) {
    return std::nullopt;
  }
  const uint32_t base = U32(&x[0x104]);
  const auto at = [&](uint32_t address, size_t length) -> const uint8_t* {
    return address >= base && address - base <= x.size() && length <= x.size() - (address - base) ? &x[address - base] : nullptr;
  };
  const uint8_t* certificate = at(U32(&x[0x118]), 0xB0);
  if (!certificate) {
    return std::nullopt;
  }
  Game game;
  game.offset = disc->offset();
  game.number = U32(certificate + 8);
  for (int i = 0; i < 40; ++i) {
    uint32_t c = U16(certificate + 12 + 2 * i);
    if (!c) {
      break;
    }
    if (c >= 0xD800 && c < 0xDC00 && i < 39) {
      const uint32_t low = U16(certificate + 14 + 2 * i);
      if (low >= 0xDC00 && low < 0xE000) {
        c = 0x10000 + ((c - 0xD800) << 10 | (low - 0xDC00));
        ++i;
      }
    }
    if (c >= 0x20 && !(c >= 0xD800 && c < 0xE000)) {
      AddUtf8(game.title, c);
    }
  }
  while (!game.title.empty() && game.title.back() == ' ') {
    game.title.pop_back();
  }
  game.regions = U32(certificate + 0xA0) & 7;
  game.disc = U32(certificate + 0xA8);
  const char maker[] = {char(game.number >> 24), char(game.number >> 16 & 0xFF)};
  char id[16];
  if (isalnum((unsigned char)maker[0]) && isalnum((unsigned char)maker[1])) {
    snprintf(id, sizeof id, "%c%c-%03u", maker[0], maker[1], game.number & 0xFFFF);
  } else {
    snprintf(id, sizeof id, "%08X", game.number);
  }
  game.id = id;
  if (with_picture) {
    const uint32_t count = std::min<uint32_t>(U32(&x[0x11C]), 256), headers = U32(&x[0x120]);
    for (uint32_t i = 0; i < count; ++i) {
      const uint8_t* section = at(headers + i * 0x38, 0x38);
      const uint8_t* name = section ? at(U32(section + 0x14), 10) : nullptr;
      if (name && memcmp(name, "$$XTIMAGE", 10) == 0) {
        const uint32_t size = U32(section + 0x10);
        if (size >= 32 && size <= (8u << 20)) {
          ReadPicture(disc->Read(*xbe, U32(section + 0xC), size), game);
        }
        break;
      }
    }
  }
  return game;
}

// ---- The console's own files -------------------------------------------------------------------------------------------

namespace {
std::vector<uint8_t> Whole(const std::string& path, size_t most) {
  std::vector<uint8_t> all;
  if (FILE* file = fopen(path.c_str(), "rb")) {
    all.resize(most + 1);
    all.resize(fread(all.data(), 1, all.size(), file));
    fclose(file);
  }
  return all;
}
}  // namespace

const char* BootRomProblem(const std::string& path) {
  const std::vector<uint8_t> all = Whole(path, 512);
  if (all.size() != 512) {
    return "This is not the console's boot ROM: that file is exactly 512 bytes.";
  }
  // How xemu's own guide tells a good copy: a common bad one is shifted by some bytes.
  if (all[0] != 0x33 || all[1] != 0xC0 || all[510] != 0x02 || all[511] != 0xEE) {
    return "This is not a good copy of the boot ROM (version 1.0): it has to begin with 33 C0 and to end with 02 EE.";
  }
  return nullptr;
}

const char* FlashProblem(const std::string& path) {
  const std::vector<uint8_t> all = Whole(path, 1 << 20);
  if (all.size() != 256 << 10 && all.size() != 512 << 10 && all.size() != 1 << 20) {
    return "This is not the console's BIOS: that file is 256 KB, 512 KB or 1 MB.";
  }
  if (std::all_of(all.begin(), all.end(), [&](uint8_t b) { return b == all[0]; })) {
    return "This BIOS file is empty.";
  }
  return nullptr;
}

// ---- The hard disk ------------------------------------------------------------------------------------------------------

namespace {

constexpr uint64_t kCluster = 65536;  // qcow2's

// Only the parts that were written, by cluster of the disk.
struct Sparse {
  std::vector<std::pair<uint64_t, std::vector<uint8_t>>> clusters;
  void Write(uint64_t offset, const uint8_t* data, size_t length) {
    while (length) {
      const uint64_t which = offset / kCluster;
      const size_t within = size_t(offset % kCluster), take = std::min<size_t>(length, kCluster - within);
      auto found = std::find_if(clusters.begin(), clusters.end(), [&](const auto& c) { return c.first == which; });
      if (found == clusters.end()) {
        clusters.push_back({which, std::vector<uint8_t>(kCluster)});
        found = std::prev(clusters.end());
      }
      memcpy(found->second.data() + within, data, take);
      offset += take, data += take, length -= take;
    }
  }
  void Write(uint64_t offset, const std::vector<uint8_t>& data) { Write(offset, data.data(), data.size()); }
};

// One FATX partition: a header, the table of clusters and an empty uppermost folder, with `folders` in it.
void Format(Sparse& disk, uint64_t offset, uint64_t size, uint32_t volume, const std::vector<const char*>& folders) {
  constexpr uint32_t kUnit = 16384;  // games check for this one
  std::vector<uint8_t> head(4096, 0xFF);
  memcpy(head.data(), "FATX", 4);
  Put32(&head[4], volume);
  Put32(&head[8], kUnit / 512);
  Put32(&head[12], 1);
  head[16] = head[17] = 0;
  disk.Write(offset, head);

  const uint64_t units = size / kUnit + 1;
  const bool small = units < 0xFFF0;  // 16 bits each
  const uint64_t table = (units * (small ? 2 : 4) + 4095) / 4096 * 4096;
  std::vector<uint8_t> first(4096);
  const auto mark = [&](size_t unit, uint32_t value) {
    if (small) {
      first[unit * 2] = uint8_t(value), first[unit * 2 + 1] = uint8_t(value >> 8);
    } else {
      Put32(&first[unit * 4], value);
    }
  };
  mark(0, 0xFFFFFFF8);
  mark(1, 0xFFFFFFFF);
  const uint64_t data = offset + 4096 + table;
  std::vector<uint8_t> root(kUnit, 0xFF);
  const std::vector<uint8_t> empty(kUnit, 0xFF);
  for (size_t i = 0; i < folders.size(); ++i) {
    const uint32_t unit = uint32_t(2 + i);
    mark(unit, 0xFFFFFFFF);
    uint8_t* entry = &root[i * 64];
    entry[0] = uint8_t(strlen(folders[i]));
    entry[1] = 0x10;  // a folder
    memcpy(entry + 2, folders[i], strlen(folders[i]));
    Put32(entry + 44, unit);
    memset(entry + 48, 0, 16);
    for (const int date : {54, 58, 62}) {  // January 1st, 2002
      entry[date - 2 + 0] = entry[date - 2 + 1] = 0;
      entry[date] = 0x21, entry[date + 1] = 0x04;
    }
    disk.Write(data + uint64_t(unit - 1) * kUnit, empty);
  }
  disk.Write(offset + 4096, first);
  disk.Write(data, root);
}

}  // namespace

bool MakeHardDisk(const std::string& path, uint32_t seed) {
  constexpr uint64_t kSize = 8ull << 30;
  Sparse disk;
  uint8_t birth[16] = {'R', 'F', 'R', 'B'};  // the console's note of when it was first switched on: never
  disk.Write(0x600, birth, sizeof birth);
  Format(disk, 0x00080000, 0x2EE00000, seed, {});        // X, Y and Z: games' caches
  Format(disk, 0x2EE80000, 0x2EE00000, seed + 1, {});
  Format(disk, 0x5DC80000, 0x2EE00000, seed + 2, {});
  Format(disk, 0x8CA80000, 0x1F400000, seed + 3, {});    // C: the console's own programs, none here
  Format(disk, 0xABE80000, 0x1312D6000, seed + 4, {"TDATA", "UDATA"});  // E: games' data and saves
  std::sort(disk.clusters.begin(), disk.clusters.end(), [](const auto& a, const auto& b) { return a.first < b.first; });

  // qcow2: header, table of reference counts, its first block, the table of tables, then those with the data.
  constexpr uint64_t kPerTable = kCluster / 8;
  const uint64_t tables = (kSize / kCluster + kPerTable - 1) / kPerTable;
  std::vector<uint8_t> l1(kCluster);
  std::vector<std::pair<uint64_t, std::vector<uint8_t>>> l2;  // which, its content
  uint64_t next = 4;
  std::vector<std::pair<uint64_t, const std::vector<uint8_t>*>> out;
  for (const auto& [which, data] : disk.clusters) {
    if (l2.empty() || l2.back().first != which / kPerTable) {
      l2.push_back({which / kPerTable, std::vector<uint8_t>(kCluster)});
      Big64(&l1[which / kPerTable * 8], 1ull << 63 | next * kCluster);
      ++next;
    }
    Big64(&l2.back().second[which % kPerTable * 8], 1ull << 63 | next * kCluster);
    out.push_back({next++, &data});
  }
  std::vector<uint8_t> head(kCluster), counts(kCluster), block(kCluster);
  Big32(&head[0], 0x514649FB);  // "QFI\xFB"
  Big32(&head[4], 3);
  Big32(&head[20], 16);  // 64 KB clusters
  Big64(&head[24], kSize);
  Big32(&head[36], uint32_t(tables));
  Big64(&head[40], 3 * kCluster);
  Big64(&head[48], 1 * kCluster);
  Big32(&head[56], 1);
  Big32(&head[96], 4);    // 16-bit reference counts
  Big32(&head[100], 104);  // the header's length
  Big64(&counts[0], 2 * kCluster);
  if (next > kCluster / 2) {
    return false;
  }
  for (uint64_t i = 0; i < next; ++i) {
    block[i * 2 + 1] = 1;
  }

  const std::string part = path + ".part";
  FILE* file = fopen(part.c_str(), "wb");
  if (!file) {
    return false;
  }
  bool good = true;
  const auto put = [&](uint64_t cluster, const std::vector<uint8_t>& data) {
    good = good && fseeko(file, off_t(cluster * kCluster), SEEK_SET) == 0 && fwrite(data.data(), 1, data.size(), file) == data.size();
  };
  put(0, head);
  put(1, counts);
  put(2, block);
  put(3, l1);
  for (const auto& [which, table] : l2) {
    uint64_t at = 0;
    for (int i = 1; i < 8; ++i) {
      at = at << 8 | l1[which * 8 + size_t(i)];
    }
    put(at / kCluster, table);
  }
  for (const auto& [cluster, data] : out) {
    put(cluster, *data);
  }
  good = fclose(file) == 0 && good && rename(part.c_str(), path.c_str()) == 0;
  if (!good) {
    remove(part.c_str());
  }
  return good;
}

// ---- The settings memory ------------------------------------------------------------------------------------------------
// As xemu makes it (hw/xbox/eeprom_generation.c, Copyright (c) 2020 Mike Davis, LGPL-2.1-or-later), with the region and the
// player's settings: 48 bytes that are scrambled with a key of the console's first version, then plain ones.

namespace {

struct Sha1 {
  uint32_t h[5];
  uint64_t bits = 512;  // the block that was done before, which made these numbers
  static uint32_t Turn(uint32_t v, int by) { return v << by | v >> (32 - by); }
  void Block(const uint8_t* p) {
    uint32_t w[80];
    for (int i = 0; i < 16; ++i) {
      w[i] = uint32_t(p[i * 4]) << 24 | p[i * 4 + 1] << 16 | p[i * 4 + 2] << 8 | p[i * 4 + 3];
    }
    for (int i = 16; i < 80; ++i) {
      w[i] = Turn(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
    }
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
    for (int i = 0; i < 80; ++i) {
      const uint32_t f = i < 20 ? (b & c) | (~b & d) : i < 40 ? b ^ c ^ d : i < 60 ? (b & c) | (b & d) | (c & d) : b ^ c ^ d;
      const uint32_t k = i < 20 ? 0x5A827999 : i < 40 ? 0x6ED9EBA1 : i < 60 ? 0x8F1BBCDC : 0xCA62C1D6;
      const uint32_t t = Turn(a, 5) + f + e + k + w[i];
      e = d, d = c, c = Turn(b, 30), b = a, a = t;
    }
    h[0] += a, h[1] += b, h[2] += c, h[3] += d, h[4] += e;
  }
  // Of less than 56 bytes.
  void Of(const uint8_t* data, size_t length, uint8_t out[20]) {
    uint8_t block[64] = {};
    memcpy(block, data, length);
    block[length] = 0x80;
    Big64(block + 56, bits + length * 8);
    Block(block);
    for (int i = 0; i < 5; ++i) {
      Big32(out + 4 * i, h[i]);
    }
  }
};

void Hash(const uint8_t* data, size_t length, uint8_t out[20]) {
  uint8_t inner[20];
  Sha1{{0x72127625, 0x336472B9, 0xBE609BEA, 0xF55E226B, 0x99958DAC}}.Of(data, length, inner);
  Sha1{{0x76441D41, 0x4DE82659, 0x2E8EF85E, 0xB256FACA, 0xC4FE2DE8}}.Of(inner, sizeof inner, out);
}

void Scramble(const uint8_t* key, size_t key_length, uint8_t* data, size_t length) {  // RC4
  uint8_t s[256];
  for (int i = 0; i < 256; ++i) {
    s[i] = uint8_t(i);
  }
  for (int i = 0, j = 0; i < 256; ++i) {
    j = (j + s[i] + key[size_t(i) % key_length]) & 255;
    std::swap(s[i], s[j]);
  }
  for (size_t n = 0, i = 0, j = 0; n < length; ++n) {
    i = (i + 1) & 255;
    j = (j + s[i]) & 255;
    std::swap(s[i], s[j]);
    data[n] ^= s[(s[i] + s[j]) & 255];
  }
}

uint32_t Sum(const uint8_t* data, size_t length) {
  uint32_t high = 0, low = 0;
  for (size_t i = 0; i < length; i += 4) {
    const uint32_t value = U32(data + i);
    high = uint32_t(((uint64_t(high) << 32 | low) + value) >> 32);
    low += value;
  }
  return ~(high + low);
}

void PutSettings(uint8_t* e, const Settings& settings) {
  Put32(e + 0x90, uint32_t(settings.language));
  Put32(e + 0x94, (settings.wide ? 0x10000u : 0) | (settings.p720 ? 0x20000u : 0) | (settings.i1080 ? 0x40000u : 0) |
                      (settings.p480 ? 0x80000u : 0) | (settings.hz60 ? 0x400000u : 0));
  Put32(e + 0x98, 0);  // stereo
  Put32(e + 0x60, Sum(e + 0x64, 0x5C));
}

bool Store(const std::string& path, const uint8_t* e) {
  const std::string part = path + ".part";
  FILE* file = fopen(part.c_str(), "wb");
  if (!file) {
    return false;
  }
  bool good = fwrite(e, 1, 256, file) == 256;
  good = fclose(file) == 0 && good && rename(part.c_str(), path.c_str()) == 0;
  if (!good) {
    remove(part.c_str());
  }
  return good;
}

}  // namespace

bool MakeSettings(const std::string& path, const Settings& settings) {
  uint8_t e[256] = {};
  if (CCRandomGenerateBytes(e + 0x14, 24) != kCCSuccess || CCRandomGenerateBytes(e + 0x34, 28) != kCCSuccess) {
    return false;
  }
  Put32(e + 0x2C, settings.region);
  for (int i = 0; i < 12; ++i) {
    e[0x34 + i] = uint8_t('0' + e[0x34 + i] % 10);
  }
  e[0x40] = 0x00, e[0x41] = 0x50, e[0x42] = 0xF2;  // the network address's maker
  CCRandomGenerateBytes(e + 0x48, 16);
  e[0x46] = e[0x47] = 0;
  Put32(e + 0x58, settings.region == kElsewhere ? 0x00800300 : settings.region == kJapan ? 0x00400200 : 0x00400100);
  static const uint8_t zone[44] = {0, 0, 0, 0, 'G', 'M', 'T', 0, 'B', 'S', 'T', 0, 0, 0, 0, 0, 0,    0,    0,    0,    10,   5,
                                   0, 2, 3, 5, 0,   1,   0,   0, 0,   0,   0,   0, 0, 0, 0, 0, 0, 0, 0xC4, 0xFF, 0xFF, 0xFF};
  memcpy(e + 0x64, zone, sizeof zone);
  PutSettings(e, settings);
  Put32(e + 0x30, Sum(e + 0x34, 0x2C));
  uint8_t key[20];
  Hash(e + 0x14, 0x1C, e);
  Hash(e, 20, key);
  Scramble(key, sizeof key, e + 0x14, 0x1C);
  return Store(path, e);
}

bool ChangeSettings(const std::string& path, const Settings& settings) {
  std::vector<uint8_t> e = Whole(path, 256);
  if (e.size() != 256) {
    return false;
  }
  const std::vector<uint8_t> before = e;
  PutSettings(e.data(), settings);
  return e == before || Store(path, e.data());
}

}  // namespace xbox
