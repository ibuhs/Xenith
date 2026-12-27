// clang++ -std=c++23 -Iios-app tools/shader_files_test.cpp ios-app/{shader_files,save_archive,sync_rules,game_files,importer,save_sets}.cpp ... -lz
#include <cstdio>
#include <cstring>
#include <fstream>

#include "shader_files.h"
#include "sync_rules.h"
using namespace xenith;
namespace fs = std::filesystem;
static int failed = 0;
static void Check(bool good, const char* what) { failed += !good; std::printf("%s %s\n", good ? "ok     " : "FAILED ", what); }
static void Write(const fs::path& file, const std::string& text) { fs::create_directories(file.parent_path()); std::ofstream(file, std::ios::binary) << text; }
static std::string Read(const fs::path& file) { const auto d = ReadWhole(file); return {d.begin(), d.end()}; }
static std::string Store(std::initializer_list<uint64_t> keys) {
  std::string all("XESH\1\0\0\0", 8);
  for (uint64_t key : keys) { uint32_t words = 2; all.append((char*)&key, 8).append((char*)&words, 4).append("microcod"); }
  return all;
}
static bool Always(const std::function<void()>& act) { act(); return true; }
int main(int, char** argv) {
  const fs::path w = argv[1]; fs::remove_all(w); fs::create_directories(w);
  const auto names = [](const std::vector<ArchiveEntry>& all) { std::string t; for (auto& e : all) t += e.name + "|"; return t; };
  // A port: only what was recorded, never what the phone compiled.
  const ShaderPlaces port{"port", "", w / "a", {}}, other{"port", "", w / "b", {}};
  const char* store = "rexgpu-xenos-metal/shaders/shareable/545408A7.xsh";
  Write(w / "a" / store, Store({1, 2, 3})); Write(w / "a/rexgpu-xenos-metal/shaders/local/545408A7.metalarchive", "compiled");
  auto sent = ShaderEntries(port); Check(names(sent) == "port/" + std::string(store) + "|", "port: only the recorded store");
  Check(WriteArchive(w / "p.zip", sent).empty(), "packed");
  auto put = PutShaders(w / "p.zip", other, w / "t", Always);
  Check(put.files == 1 && Read(w / "b" / store) == Store({1, 2, 3}), "an empty phone gets them");
  Check(ShaderPrint(ShaderEntries(other)) == ShaderPrint(sent), "and has the same print");
  Write(w / "b" / store, Store({3, 9})); put = PutShaders(w / "p.zip", other, w / "t", Always);
  Check(put.files == 1 && Read(w / "b" / store) == Store({3, 9, 1, 2}), "own ones stay, others are added");
  Check(PutShaders(w / "p.zip", other, w / "t", Always).files == 0, "a second time changes nothing");
  Check(ShaderBytes(ShaderPrint(ShaderEntries(other))) > ShaderBytes(ShaderPrint(sent)), "the print tells which is larger");
  Write(w / "b" / store, Store({7})); put = PutShaders(w / "p.zip", other, w / "t", [](auto&) { return false; });
  Check(put.later && Read(w / "b" / store) == Store({7}), "nothing is touched while a game runs");
  put = PutShaders(w / "p.zip", other, w / "t", [&](auto& act) { Write(w / "b" / store, Store({7, 8})); act(); return true; });
  Check(Read(w / "b" / store) == Store({7, 8}), "a store that grew meanwhile is not replaced");
  // A native Switch game's list.
  const ShaderPlaces sw{"native-switch", "", w / "s1", {}}, sw2{"native-switch", "", w / "s2", {}};
  Write(w / "s1/pso_user.tsv", "R\t1\nC\t2\n"); Write(w / "s1/pso_archive/p1.mtl4a", "compiled"); Write(w / "s1/save/x", "save");
  Check(names(ShaderEntries(sw)) == "switch/pso_user.tsv|", "Switch: only the list"); WriteArchive(w / "s.zip", ShaderEntries(sw));
  Write(w / "s2/pso_user.tsv", "C\t2\nR\t5\n"); PutShaders(w / "s.zip", sw2, w / "t", Always);
  Check(Read(w / "s2/pso_user.tsv") == "C\t2\nR\t5\nR\t1\n", "its lines are joined, none twice");
  // The emulators, each with another game's files beside it.
  struct E { const char *kind, *id, *mine, *not_mine; bool library; } es[] = {
      {"xbox360", "415607E6", "Application Support/xenia/cache/shaders/shareable/415607E6.xsh", "Application Support/xenia/cache/shaders/shareable/415608B5.xsh", true},
      {"wiiu", "0005000010101D00", "Application Support/shaderCache/transferable/0005000010101d00_mtlshaders.bin", "Application Support/shaderCache/precompiled/0005000010101d00.bin", true},
      {"wii", "GALE01", "Cache/GALE01.uidcache", "Cache/gamelist.cache", false},
      {"psp", "ULUS10160", "Caches/ULUS10160.mtlshadercache", "Caches/UCUS98653.mtlshadercache", true},
      {"switch", "0100F2C0115B6000", "games/0100f2c0115b6000/cache/shader/guest.data", "games/01007ef00011e000/cache/shader/guest.data", false},
      {"vita", "PCSE00089", "cache/shaders/PCSE00089/eboot.bin/a.msl", "cache/shaders/PCSA00011/eboot.bin/a.msl", false},
      {"retro", "0004000000055D00", "Saves/3ds/shaders/vulkan/pipeline/0004000000055D00-106B.bin", "Saves/3ds/shaders/vulkan/pipeline/0004000000076500-106B.bin", false}};
  for (const E& e : es) {
    const ShaderPlaces from{e.kind, e.id, w / e.kind / "d", w / e.kind / "l"}, to{e.kind, e.id, w / e.kind / "d2", w / e.kind / "l2"};
    Write(w / e.kind / (e.library ? "l" : "d") / e.mine, "mine"); Write(w / e.kind / (e.library ? "l" : "d") / e.not_mine, "not mine");
    const auto all = ShaderEntries(from); WriteArchive(w / "e.zip", all);
    const auto back = PutShaders(w / "e.zip", to, w / "t", Always);
    Check(all.size() == 1 && back.files == 1 && Read(w / e.kind / (e.library ? "l2" : "d2") / e.mine) == "mine", e.kind);
  }
  // Names in an archive that lead elsewhere.
  for (const char* bad : {"port/../../evil/shareable/x", "port//etc/shareable/x", "port/a/b/x", "shareable/x", "switch/pso_user.tsv", ""}) {
    WriteArchive(w / "bad.zip", {{bad, {1, 2, 3}, {}}});
    Check(PutShaders(w / "bad.zip", {"port", "", w / "c/d/e", {}}, w / "t", Always).files == 0 && !fs::exists(w / "c") && !fs::exists(w / "evil"), "a foreign name is not taken");
  }
  Write(w / "damaged.zip", "not an archive"); Check(!PutShaders(w / "damaged.zip", other, w / "t", Always).problem.empty(), "a damaged archive is said");
  std::string three(0x200, '\0'); std::memcpy(&three[0x100], "NCSD", 4); uint64_t n = 0x0004000000055D00; std::memcpy(&three[0x108], &n, 8); Write(w / "g.3ds", three);
  Check(Number3DS(w / "g.3ds") == "0004000000055D00" && Number3DS(w / "damaged.zip").empty(), "a 3DS game's number");
  std::printf(failed ? "FAILED %d\n" : "ALL GOOD\n", failed); return failed != 0;
}
