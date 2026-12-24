// Checks which files of the emulators and Switch games count as saves, and that a restore loses nothing.
//   clang++ -std=c++23 -Iios-app tools/save_sets_test.cpp ios-app/save_sets.cpp ios-app/save_archive.cpp ios-app/game_files.cpp ios-app/importer.cpp -lz -o /tmp/t && /tmp/t <work folder>
#include <algorithm>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <map>

#include "save_sets.h"

using namespace xenith;
namespace fs = std::filesystem;

static int g_failed = 0;
static void Check(bool good, const std::string& what) {
  std::printf("%s  %s\n", good ? "ok    " : "FAILED", what.c_str());
  g_failed += !good;
}
static void Put(const fs::path& file, const std::string& text) {
  fs::create_directories(file.parent_path());
  std::ofstream(file, std::ios::binary) << text;
}
static std::map<std::string, std::string> All(const fs::path& root) {
  std::map<std::string, std::string> all;
  for (const auto& at : fs::recursive_directory_iterator(root)) {
    if (at.is_regular_file()) {
      std::ifstream in(at.path(), std::ios::binary);
      all[at.path().lexically_relative(root).string()] = {std::istreambuf_iterator<char>(in), {}};
    }
  }
  return all;
}

int main(int count, char** words) {
  if (count < 2) return 2;
  const fs::path work = fs::path(words[1]) / "save-sets-test";
  fs::remove_all(work);
  struct Kind { std::string kind; std::vector<std::string> saves, states, others; };
  // Paths as they are on a phone.
  const std::vector<Kind> kinds = {
      {"switch", {"save/0/game_data.sav", "save2/main", "save_device/x"}, {},
       {"save.work/0/game_data.sav", "save-backups/2026-12-02 23.13.43 start/save/a", "save.lock", "save.sync", "save.import-stage-1/save/a",
        "romfs/data.bin", "cheats/1.txt", "pso_archive/p00001.mtl4a", "env.txt"}},
      {"ps2", {"memcards/Mcd001.ps2"}, {"sstates/SLUS-20946 (2C6BE434).01.p2s"},
       {"bios/scph.bin", "iso/Game.iso", "PCSX2-iOS-secrets.ini", "inis/a.ini"}},
      {"retro", {"Saves/gba/Game.srm"}, {"States/gba/Game.1.state"}, {"ROMs/Game.gba"}},
      {"psp", {"SAVEDATA/ULUS10160S92F0/DATA.BIN"}, {"PPSSPP_STATE/ULUS10160_1.03_0.ppst"}, {"ISO/Game.iso", "SYSTEM/ppsspp.ini", "NAND/flash0/font/a.pgf"}},
      {"wii", {"GC/USA/Card A/01-GALE.gci", "Wii/title/00010000/534d4e45/data/wiimj2d.sav"}, {"StateSaves/SMNE01.s01"},
       {"GC/USA/IPL.bin", "Wii/title/00010000/534d4e45/content/title.tmd", "Software/Game.wbfs", "Config/RetroAchievements.ini"}},
      {"wiiu", {"mlc/mlc01/usr/save/00050000/10101d00/user/common/rp_savedata.dat", "mlc/mlc01/usr/save/system/act/80000001/account.dat"}, {},
       {"mlc/keys.txt", "keys/keys.txt", "mlc/mlc01/usr/title/0005000e/x/code/a.rpx", "Roms/Game.wua"}},
      {"xbox360",
       {"content/E030000041123CBF/415607E6/00000001/savegame.svg/savegame.svg", "content/E030000041123CBF/415607E6/Headers/00000001/savegame.svg.header",
        "content/E030000041123CBF/FFFE07D1/00010000/E030000041123CBF/Account"}, {},
       {"content/0000000000000000/415607E6/00000002/dlc/a", "content/0000000000000000/415607E6/000B0000/tu/a", "games/Game.zar", "xenia-edge.config.toml"}},
      {"switch-emulator",
       {"bis/user/save/0000000000000001/0/game_data.sav", "bis/user/saveMeta/0000000000000001/00000001.meta",
        "bis/system/save/8000000000000000/0/imkvdb.arc", "system/Profiles.json"}, {},
       {"system/prod.keys", "system/title.keys", "bis/system/Contents/registered/a.nca/00", "bis/user/save/0000000000000001/.lock"}}};
  for (const Kind& kind : kinds) {
    const fs::path root = work / kind.kind / "root", copy = work / kind.kind / "copy", aside = work / kind.kind / "aside";
    std::vector<std::string> wanted = kind.saves;
    for (const auto* list : {&kind.saves, &kind.states, &kind.others})
      for (const std::string& file : *list) Put(root / file, "first " + file);
    const SaveSet set{"set-" + kind.kind, kind.kind, kind.kind, root};
    const auto names = [&](bool states) {
      std::vector<std::string> found;
      for (const auto& entry : SaveSetEntries(set, states)) found.push_back(entry.name.substr(set.id.size() + 7));
      std::ranges::sort(found);
      return found;
    };
    std::ranges::sort(wanted);
    Check(names(false) == wanted, kind.kind + ": the saves and nothing else");
    wanted.insert(wanted.end(), kind.states.begin(), kind.states.end());
    std::ranges::sort(wanted);
    Check(names(true) == wanted, kind.kind + ": with save states");

    const auto first = All(root);
    const auto entries = SaveSetEntries(set, false);
    const std::string print = SavesFingerprint(entries);
    const fs::path zip = work / kind.kind / "a.zip";
    Check(WriteArchive(zip, entries).empty(), kind.kind + ": written");
    const auto unpack = [&] {
      fs::remove_all(copy);
      return ReadArchive(zip, [&](const std::string& name) { return copy / name; });
    };
    Check(unpack().empty(), kind.kind + ": read");
    for (const std::string& file : kind.saves) Put(root / file, "later");
    const std::string extra = fs::path(kind.saves.front()).replace_filename("later-file").string();
    Put(root / extra, "later");
    Check(SavesFingerprint(SaveSetEntries(set, false)) != print, kind.kind + ": a change is noticed");
    Check(ReplaceSaveSet(set, copy / set.id / "files", aside).empty(), kind.kind + ": put back");
    auto now = All(root), expected = first;
    expected.erase("save.sync");
    Check(now == expected, kind.kind + ": all as it was, other files untouched");
    Check(SavesFingerprint(SaveSetEntries(set, false)) == print, kind.kind + ": same fingerprint");
    Check(All(aside).contains(extra), kind.kind + ": the saves from before are set aside");

    // A restore that fails in the middle: a folder stands where a file has to go.
    unpack();
    const fs::path blocked = root / kind.saves.back();
    fs::remove(blocked);
    Put(blocked / "in the way", "x");
    const auto before = All(root);
    Check(!ReplaceSaveSet(set, copy / set.id / "files", aside).empty(), kind.kind + ": a failure is reported");
    Check(All(root) == before, kind.kind + ": and everything from before is back");
    // Files a backup must not bring.
    fs::remove_all(copy);
    for (const std::string& file : kind.others) Put(copy / file, "bad");
    Check(!ReplaceSaveSet(set, copy, aside).empty() && All(root) == before, kind.kind + ": a backup cannot bring other files");
  }
  std::printf("%d failed\n", g_failed);
  return g_failed != 0;
}
