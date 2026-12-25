// files_test <new empty folder>: discs, hard disk and settings memory (part/files.cpp) against images made here.
#include "../part/files.h"

#include <cstdlib>
#include <cstring>

#define CHECK(what) ((what) ? (void)++good : (void)(printf("FAIL line %d: %s\n", __LINE__, #what), ++bad))
static int good, bad;
using Bytes = std::vector<uint8_t>;

static void Put(Bytes& to, size_t at, const void* from, size_t length) {
  if (to.size() < at + length) {
    to.resize(at + length);
  }
  memcpy(&to[at], from, length);
}
static void Put32(Bytes& to, size_t at, uint32_t v) { Put(to, at, &v, 4); }
static void Put16(Bytes& to, size_t at, uint16_t v) { Put(to, at, &v, 2); }

static Bytes Xbe(const char16_t* title, uint32_t id, uint32_t regions, bool picture) {
  Bytes x(0x1000);
  memcpy(&x[0], "XBEH", 4);
  const uint32_t base = 0x10000;
  Put32(x, 0x104, base);
  Put32(x, 0x118, base + 0x180);
  Put32(x, 0x188, id);
  for (int i = 0; title[i]; ++i) {
    Put16(x, size_t(0x18C + 2 * i), title[i]);
  }
  Put32(x, 0x180 + 0xA0, regions);
  if (picture) {
    Put32(x, 0x11C, 1);
    Put32(x, 0x120, base + 0x400);
    Put32(x, 0x400 + 0xC, 0x1000);
    Put32(x, 0x400 + 0x10, 0x800 + 32);
    Put32(x, 0x400 + 0x14, base + 0x500);
    Put(x, 0x500, "$$XTIMAGE", 10);
    Put(x, 0x1000, "XPR0", 4);
    Put32(x, 0x1008, 0x800);
    Put32(x, 0x1018, 0x0C << 8 | 3 << 20 | 3 << 24);  // DXT1, 8 by 8
    for (int i = 0; i < 4; ++i) {  // red
      Put16(x, size_t(0x1800 + 8 * i), 0xF800);
      Put32(x, size_t(0x1804 + 8 * i), 0);
    }
    x.resize(0x1820);
  }
  return x;
}

static std::string Image(const std::string& path, uint64_t offset, const std::vector<std::pair<std::string, Bytes>>& files) {
  Bytes d(34 * 2048 + 0);
  Put(d, 32 * 2048, "MICROSOFT*XBOX*MEDIA", 20);
  Put(d, 32 * 2048 + 0x7EC, "MICROSOFT*XBOX*MEDIA", 20);
  Put32(d, 32 * 2048 + 20, 33);
  Put32(d, 32 * 2048 + 24, 2048);
  memset(&d[33 * 2048], 0xFF, 2048);
  uint32_t sector = 34, at = 0;
  for (size_t i = 0; i < files.size(); ++i) {
    const auto& [name, data] = files[i];
    const uint32_t next = (at + 14 + uint32_t(name.size()) + 3) / 4 * 4;
    const size_t e = 33 * 2048 + at;
    Put16(d, e, 0);
    Put16(d, e + 2, i + 1 < files.size() ? uint16_t(next / 4) : 0);
    Put32(d, e + 4, sector);
    Put32(d, e + 8, uint32_t(data.size()));
    d[e + 12] = 0x80;
    d[e + 13] = uint8_t(name.size());
    Put(d, e + 14, name.data(), name.size());
    if (!data.empty()) {
      Put(d, size_t(sector) * 2048, data.data(), data.size());
    }
    sector += uint32_t(data.size() + 2047) / 2048;
    at = next;
  }
  FILE* f = fopen(path.c_str(), "wb");
  fseeko(f, off_t(offset), SEEK_SET);
  fwrite(d.data(), 1, d.size(), f);
  fclose(f);
  return path;
}

int main(int argc, char** argv) {
  using namespace xbox;
  const std::string to = std::string(argv[1]) + "/";
  // Discs.
  auto game = ReadGame(Image(to + "a.iso", 0, {{"media.bin", Bytes(5000, 1)}, {"Default.XBE", Xbe(u"Caf\u00e9 \u30c6\u30b9\u30c8", 0x5A580007, 5, true)}}));
  CHECK(game && game->title == "Café テスト" && game->id == "ZX-007" && game->regions == 5 && game->offset == 0);
  CHECK(game && game->width == 8 && game->height == 8 && game->picture.size() == 256 && game->picture[0] == 255 && game->picture[1] == 0 && game->picture[3] == 255);
  game = ReadGame(Image(to + "whole.iso", 0x18300000, {{"default.xbe", Xbe(u"Whole", 7, 1, false)}}));
  CHECK(game && game->title == "Whole" && game->id == "00000007" && game->offset == 0x18300000);
  CHECK(!ReadGame(Image(to + "360.iso", 0, {{"default.xex", Bytes(100, 2)}})));
  CHECK(!ReadGame(Image(to + "both.iso", 0, {{"default.xbe", Xbe(u"Old", 7, 1, false)}, {"default.xex", Bytes(100, 2)}})));
  CHECK(!ReadGame(Image(to + "none.iso", 0, {{"readme.txt", Bytes(100, 2)}})));
  {
    Bytes iso(40 * 2048);  // as PS2's and PSP's
    Put(iso, 16 * 2048, "\1CD001\1", 7);
    FILE* f = fopen((to + "ps2.iso").c_str(), "wb");
    fwrite(iso.data(), 1, iso.size(), f);
    fclose(f);
    CHECK(!ReadGame(to + "ps2.iso"));
    CHECK(!ReadGame(to + "not there.iso"));
  }
  // Damaged ones: any answer, but no crash.
  srand(1);
  for (int round = 0; round < 3000; ++round) {
    static Bytes whole;
    if (whole.empty()) {
      FILE* f = fopen((to + "a.iso").c_str(), "rb");
      whole.resize(200000);
      whole.resize(fread(whole.data(), 1, whole.size(), f));
      fclose(f);
    }
    Bytes d = whole;
    for (int i = 0; i < 12; ++i) {
      d[size_t(32 * 2048 + rand() % (int(d.size()) - 32 * 2048))] = uint8_t(rand());
    }
    d.resize(size_t(rand() % 4 ? d.size() : 32 * 2048 + size_t(rand()) % (d.size() - 32 * 2048)));
    FILE* f = fopen((to + "bad.iso").c_str(), "wb");
    fwrite(d.data(), 1, d.size(), f);
    fclose(f);
    (void)ReadGame(to + "bad.iso");
  }
  // The console's files.
  Bytes rom(512);
  rom[0] = 0x33, rom[1] = 0xC0, rom[510] = 0x02, rom[511] = 0xEE;
  const auto store = [&](const char* name, const Bytes& data) {
    FILE* f = fopen((to + name).c_str(), "wb");
    fwrite(data.data(), 1, data.size(), f);
    fclose(f);
    return to + name;
  };
  CHECK(!BootRomProblem(store("rom", rom)));
  CHECK(BootRomProblem(store("short", Bytes(511))) && BootRomProblem(store("empty", Bytes(512))));
  CHECK(FlashProblem(store("blank", Bytes(256 << 10))) && FlashProblem(store("small", Bytes(1000, 3))));
  Bytes bios(256 << 10);
  bios[5] = 1;
  CHECK(!FlashProblem(store("bios", bios)));
  // Written for run.sh to look at with other programs.
  CHECK(MakeHardDisk(to + "disk.qcow2", 12345));
  Settings settings;
  settings.region = kElsewhere;
  CHECK(MakeSettings(to + "eeprom.bin", settings));
  settings.language = 3;
  CHECK(ChangeSettings(to + "eeprom.bin", settings));
  printf("%d right, %d wrong\n", good, bad);
  return bad != 0;
}
