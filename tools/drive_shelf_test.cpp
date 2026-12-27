// What My Collection makes of a drive's folders.
//   clang++ -std=c++23 -O1 -Iios-app tools/drive_shelf_test.cpp ios-app/drive_shelf.cpp ios-app/unpack/*.cpp -larchive -lz -o /tmp/t && /tmp/t
#include <cstdio>

#include "drive_shelf.h"

using namespace xenith;

static int g_failed = 0;
static void Same(const std::string& got, const std::string& wanted, const char* what) {
  if (got != wanted) {
    ++g_failed;
    std::printf("FAILED  %s: \"%s\", not \"%s\"\n", what, got.c_str(), wanted.c_str());
  }
}
static std::string Of(const std::string& folder, const std::vector<ShelfFile>& files) {
  std::string all;
  for (const ShelfItem& item : GamesInFolder(folder, files)) {
    all += (all.empty() ? "" : "; ") + item.console + "|" + item.title + "|" + std::to_string(item.size);
  }
  return all;
}

int main() {
  for (const auto& [name, console] : std::vector<std::pair<const char*, const char*>>{
           {"Nintendo - Game Boy Advance", "gba"}, {"Nintendo - Nintendo DS", "nds"}, {"Nintendo - Nintendo Entertainment System", "nes"},
           {"Nintendo - Super Nintendo Entertainment System", "snes"}, {"Sega - Mega Drive - Genesis", "md"}, {"Sony - PlayStation 2", "ps2"},
           {"PSX", "ps1"}, {"PS2 Games", "ps2"}, {"gbc", "gbc"}, {"Xbox 360", "xbox360"}, {"Microsoft - Xbox", "xbox"}, {"N64 ROMs", "n64"},
           {"Nintendo - Nintendo 64", "n64"}, {"Nintendo 3DS", "3ds"}, {"NEC - PC Engine - TurboGrafx 16", "pce"}, {"Photos", ""}, {"Games", ""},
           {"PlayStation", "ps1"}, {"Atari 2600", "a26"}, {"Wii U", "wiiu"}, {"Nintendo", ""}, {"Sega - Master System - Mark III", "ms"},
           {"Bandai - WonderSwan Color", "ws"}, {"PlayStation Vita", "vita"}, {"Xbox 360 (redump)", "xbox360"}, {"", ""}}) {
    Same(ConsoleOfFolder(name), console, name);
  }
  Same(TitleOfFile("Legend of Zelda, The - A Link to the Past (USA).sfc"), "The Legend of Zelda - A Link to the Past", "the article");
  Same(TitleOfFile("Final_Game (Disc 2) (Europe) [!].chd"), "Final Game (Disc 2)", "a disc");
  Same(TitleOfFile("(1942).nes"), "(1942)", "nothing but brackets");
  Same(TitleOfFile("Dr. Mario (World).gb"), "Dr. Mario", "a dot inside");
  Same(PlainTitle("The Purple-Night!"), PlainTitle("Purple Night, "), "the same title");

  Same(Of("ROMs/GBA", {{"A (USA).gba", 8}, {"readme.txt", 1}, {"cover.png", 2}, {".hidden.gba", 3}}), "gba|A|8", "only games");
  Same(Of("Games/PlayStation", {{"R.cue", 1}, {"R (Track 1).bin", 10}, {"R (Track 2).bin", 20}}), "ps1|R|31", "a sheet and its tracks");
  Same(Of("Games/PlayStation", {{"R.cue", 1}, {"R.bin", 10}, {"S.cue", 1}, {"S.bin", 20}}), "ps1|R|11; ps1|S|21", "two sheets");
  Same(Of("PS1/F", {{"F.m3u", 1}, {"F (Disc 1).chd", 10}, {"F (Disc 2).chd", 20}}), "ps1|F|31", "a list of discs");
  Same(Of("Dreamcast/X", {{"disc.gdi", 1}, {"track01.bin", 5}, {"track02.raw", 6}}), "dc|disc|12", "a .gdi and its tracks");
  Same(Of("Games", {{"What.iso", 9}}), "|What|9", "a disc nothing is known of");
  Same(Of("Games", {{"backup.zip", 9}, {"setup.bin", 9}}), "", "archives of anything");
  Same(Of("SNES", {{"a.zip", 9}, {"b.iso", 9}}), "snes|a|9", "a disc is not a cartridge");
  Same(Of("Arcade", {{"pac.zip", 9}}), "arcade|pac|9", "arcade sets");
  Same(Of("PS2", {{"big.7z", 900'000'000}, {"g.iso", 9}, {"h.cso", 8}}), "ps2|big|900000000; ps2|g|9; ps2|h|8", "a packed disc is unpacked on the phone");
  Same(Of("PS2", {{"m.part1.rar", 5}, {"m.part2.rar", 4}, {"n.rar", 3}, {"n.r00", 2}}), "ps2|m|9; ps2|n|5", "archives in parts");
  Same(Of("x", {{"g.rvz", 1'000'000'000}, {"w.rvz", 3'000'000'000}}), "gamecube|g|1000000000; wii|w|3000000000", "by the size of the disc");
  Same(Of("Xbox 360", {{"h.iso", 7}, {"c.zar", 5}}), "xbox360|h|7; xbox360|c|5", "Xbox 360");
  Same(Of("PlayStation 2/Mega Drive", {{"s.bin", 4}}), "md|s|4", "the innermost folder counts");
  Same(Of("", {{"s.nes", 4}}), "nes|s|4", "the top of the share");
  const auto top = GamesInFolder("", {{"s.nes", 4}});
  Same(top.empty() ? "" : top[0].path, "s.nes", "its path");

  Same(WorthALook("BIOS") ? "1" : "0", "0", "BIOS");
  Same(WorthALook("@eaDir") ? "1" : "0", "0", "a NAS's own");
  Same(WorthALook("Xenith Lists") ? "1" : "0", "0", "Xenith's lists");
  Same(WorthALook("Action") ? "1" : "0", "1", "a folder of games");
  Same(InsideOfAGame({"code", "content", "meta"}) ? "1" : "0", "1", "an unpacked Wii U game");
  Same(InsideOfAGame({"A", "B"}) ? "1" : "0", "0", "a folder of folders");
  std::printf("%d failed\n", g_failed);
  return g_failed != 0;
}
