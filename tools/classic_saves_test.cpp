// Tests of which file of the classic consoles belongs to which game, and of putting one game's files in place.
//   clang++ -std=c++23 -Iios-app tools/classic_saves_test.cpp ios-app/save_sets.cpp -o /tmp/classic_saves_test && /tmp/classic_saves_test
#include <cstdio>
#include <fstream>

#include "save_sets.h"

namespace fs = std::filesystem;
static int g_failed = 0;
static void Is(const std::string& got, const std::string& wanted, const std::string& what) {
  if (got != wanted) { ++g_failed; std::printf("FAILED  %s: \"%s\", not \"%s\"\n", what.c_str(), got.c_str(), wanted.c_str()); }
}
static void Put(const fs::path& file, const std::string& text) { fs::create_directories(file.parent_path()); std::ofstream(file) << text; }
static std::string Get(const fs::path& file) { std::ifstream in(file); return {std::istreambuf_iterator<char>(in), {}}; }

int main() {
  const std::string sd = "Saves/3ds/sdmc/Nintendo 3DS/00000000000000000000000000000000/00000000000000000000000000000000/";
  const std::pair<std::string, std::string> files[] = {
      {"Saves/snes/Super Mario World (USA).srm", "snes/Super Mario World (USA)"}, {"States/snes/Super Mario World (USA).last.state", "snes/Super Mario World (USA)"},
      {"States/snes/Super Mario World (USA)~snes9x.last.png", "snes/Super Mario World (USA)"}, {"States/snes/Super Mario World (USA).before.state", ""},
      {"States/snes/Super Mario World (USA).1.state", ""}, {"States/snes/X.20261225-003654-827.state", ""}, {"Saves/nes/Dr. Mario (USA).srm", "nes/Dr. Mario (USA)"},
      {"States/nes/Dr. Mario (USA).last.state", "nes/Dr. Mario (USA)"}, {"Saves/nes/X.srm.before", ""}, {"Saves/arcade/fbneo/dino.nv", "arcade/dino"},
      {"States/arcade/dino~mame.last.state", "arcade/dino"}, {"Saves/arcade/mame/nvram/alienar/nvram", "arcade/alienar"}, {"Saves/arcade/mame/cfg/default.cfg", ""},
      {"Saves/scummvm/scummvm.ini", ""}, {"Saves/scummvm/queen.s01", "scummvm/queen"}, {"Saves/dos/Plasma Zip.pure.zip", "dos/Plasma Zip"},
      {"Saves/dc/Chroma Circuit.A1.bin", "dc/Chroma Circuit"}, {"Saves/dc/dc_nvmem.bin", ""}, {"Saves/3ds/nand/data/x/y", ""}, {"Saves/3ds/shaders/vulkan/x.bin", ""},
      {sd + "title/00040000/0007AE00/data/00000001/BigRedSave.dat", "3ds/0007ae00"}, {sd + "title/00040000/0007ae00/data/00000001.metadata", "3ds/0007ae00"},
      {sd + "extdata/00000000/000007AE/icon", "3ds/0007ae00"}, {sd + "title/0004000e/0007ae00/content/x.app", ""}, {"Saves/nes/.DS_Store", ""}, {"Saves/x", ""},
      {"States/nes/.last.state", ""}, {"ROMs/nes/x.nes", ""}, {"Saves/../../x.srm", ""}, {"States/a/b/c.last.state", ""}};
  for (const auto& [file, game] : files) {
    Is(xenith::ClassicGameOf(file), game, file);
  }
  // One game is replaced; its neighbour, whose name begins the same, and the player's own states are not touched.
  const fs::path top = fs::temp_directory_path() / "save-sets-test", root = top / "root", in = top / "in", aside = top / "aside";
  fs::remove_all(top);
  Put(root / "Saves/nes/A.srm", "a");       Put(root / "Saves/nes/A 2.srm", "a2");      Put(root / "States/nes/A.last.state", "left here");
  Put(root / "States/nes/A.last.png", "p"); Put(root / "States/nes/A.before.state", "old"); Put(root / "States/nes/A.1.state", "own");
  Put(root / "States/nes/A~bismuth.last.state", "other core");
  Put(in / "Saves/nes/A.srm", "b");         Put(in / "States/nes/A.last.state", "left there"); Put(in / "Saves/nes/A 2.srm", "not asked for");
  const xenith::SaveSet set{.id = "retro-nes-1", .kind = "retro", .root = root, .game = "nes/A"};
  Is(std::to_string(xenith::SaveSetEntries(set, false).size()), "4", "a game's files");
  Is(xenith::ReplaceSaveSet(set, in, aside), "", "replaced");
  Is(Get(root / "Saves/nes/A.srm"), "b", "the save");
  Is(Get(root / "Saves/nes/A 2.srm"), "a2", "the neighbour's");
  Is(Get(root / "States/nes/A.last.state"), "left there", "where it was left there");
  Is(Get(root / "States/nes/A.before.state"), "left here", "where it was left here");
  Is(Get(root / "States/nes/A~bismuth.before.state"), "other core", "the other core's");
  Is(Get(root / "States/nes/A.1.state"), "own", "the player's own state");
  Is(fs::exists(root / "States/nes/A.last.png") ? "there" : "gone", "gone", "the old picture");
  fs::remove_all(top);
  std::printf("%d failed\n", g_failed);
  return g_failed != 0;
}
