// Files as they should be, cut off, and with the wrong beginning. With arguments: says what it thinks of those files.
//   clang++ -std=c++23 -O1 -Iios-app tools/file_check_test.cpp ios-app/file_check.cpp -o /tmp/t && /tmp/t <empty folder> [file ...]
#include <cstdio>
#include <fstream>

#include "file_check.h"

using namespace xenith;
namespace fs = std::filesystem;

static int g_failed = 0;
static const char* Name(FileState state) {
  static const char* names[] = {"good", "unknown", "missing", "empty", "in the cloud", "short", "broken", "parts missing"};
  return names[int(state)];
}
static void Put(std::string& to, size_t at, uint64_t value, int size, bool big = false) {
  if (to.size() < at + size_t(size)) to.resize(at + size_t(size));
  for (int i = 0; i < size; ++i) to[at + size_t(big ? size - 1 - i : i)] = char(value >> (8 * i));
}
static void Expect(const fs::path& file, const std::string& bytes, FileState wanted) {
  std::ofstream(file, std::ios::binary) << bytes;
  if (const FileReport got = CheckFile(file); got.state != wanted) {
    ++g_failed;
    std::printf("FAILED  %s: %s, not %s (%s)\n", file.filename().c_str(), Name(got.state), Name(wanted), got.detail.c_str());
  }
}

int main(int count, char** arguments) {
  const fs::path folder = arguments[1];
  // Each: the whole file, then the same without its last bytes, then with another beginning.
  std::string iso(20 * 2048, '\0');
  iso.replace(16 * 2048 + 1, 5, "CD001");
  Put(iso, 16 * 2048 + 80, 20, 4), Put(iso, 16 * 2048 + 128, 2048, 2);
  std::string nsp = "PFS0";
  Put(nsp, 4, 1, 4), Put(nsp, 8, 8, 4), Put(nsp, 16, 0, 8), Put(nsp, 24, 1000, 8), nsp.resize(16 + 24 + 8 + 1000);
  std::string xci(0x5000, 'x');
  xci.replace(0x100, 4, "HEAD"), Put(xci, 0x118, 0x5000 / 0x200 - 1, 4);
  std::string chd = "MComprHD";
  Put(chd, 12, 5, 4, true), Put(chd, 40, 3000, 8, true), Put(chd, 48, 2000, 8, true), chd.resize(3016);
  std::string rvz("RVZ\1", 4);
  Put(rvz, 0x2C, 5000, 8, true), rvz.resize(5000);
  std::string cso = "CISO";
  Put(cso, 8, 4096, 8), Put(cso, 16, 2048, 4), Put(cso, 24 + 8, 600, 4), cso.resize(600);
  std::string pbp("\0PBP", 4);
  Put(pbp, 36, 900, 4), pbp.resize(901);
  std::string zip = "PK\3\4 some data here ", end("PK\5\6", 4);
  end.resize(22), zip += end;
  std::string seven = "7z\xBC\xAF\x27\x1C";
  Put(seven, 12, 500, 8), Put(seven, 20, 50, 8), seven.resize(582);
  std::string nds(0x200, 'n');
  Put(nds, 0x80, 0x400, 4), nds.resize(0x400);
  std::string nes = "NES\x1A";
  Put(nes, 4, 1, 1), Put(nes, 5, 1, 1), nes.resize(16 + 16384 + 8192);
  std::string card(0x4000, 'c');
  card.replace(0x100, 4, "NCSD");
  for (size_t i = 0; i < 8; ++i) Put(card, 0x120 + i * 8, i ? 0 : 0x10, 4), Put(card, 0x124 + i * 8, i ? 0 : 0x10, 4);
  const std::pair<const char*, std::string*> all[] = {{"iso", &iso}, {"nsp", &nsp}, {"xci", &xci}, {"chd", &chd}, {"rvz", &rvz}, {"cso", &cso},
                                                       {"pbp", &pbp}, {"zip", &zip}, {"7z", &seven}, {"nds", &nds}, {"nes", &nes}, {"3ds", &card}};
  for (const auto& [ending, bytes] : all) {
    const fs::path file = folder / (std::string("game.") + ending);
    Expect(file, *bytes, FileState::Good);
    Expect(file, *bytes + std::string(100, 'z'), FileState::Good);  // padding does no harm
    Expect(file, bytes->substr(0, bytes->size() - (std::string(ending) == "3ds" ? 0x100 : 5)), FileState::Short);
    if (std::string(ending) != "iso" && std::string(ending) != "nds" && std::string(ending) != "3ds") {
      Expect(file, std::string(bytes->size(), '\1'), FileState::Broken);
    }
    Expect(file, "", FileState::Empty);
    Expect(file, bytes->substr(0, 3), std::string(ending) == "3ds" ? FileState::Unknown
        : std::string(ending) == "zip" || std::string(ending) == "iso" || std::string(ending) == "nds" ? FileState::Short : FileState::Broken);
  }
  Expect(folder / "zeros.iso", std::string(200'000, '\0'), FileState::Broken);
  fs::remove(folder / "disc.bin");  // of an earlier run
  Expect(folder / "disc.cue", "FILE \"disc.bin\" BINARY\r\n  TRACK 01 MODE2/2352\r\n", FileState::Parts);
  std::ofstream(folder / "disc.bin") << "x";
  Expect(folder / "disc.cue", "FILE \"disc.bin\" BINARY\r\n  TRACK 01 MODE2/2352\r\n", FileState::Good);
  Expect(folder / "set.m3u", "# discs\ndisc.cue\nother.cue\n", FileState::Parts);
  if (CheckFile(folder / "none.iso").state != FileState::Missing) ++g_failed;
  for (int i = 2; i < count; ++i) {
    const FileReport report = CheckFile(arguments[i]);
    std::printf("%-14s %s %s\n", Name(report.state), fs::path(arguments[i]).filename().c_str(), report.detail.c_str());
  }
  std::printf(g_failed ? "%d failed\n" : "ALL GOOD\n", g_failed);
  return g_failed != 0;
}
