// Runs the app's save archive code on the Mac: save_test <games.json> <folder with a Games folder> <work folder> <game id>
//   clang++ -std=c++23 -fobjc-arc -Iios-app tools/save_test.mm ios-app/{save_archive,game_files,importer}.cpp ios-app/catalog.mm ...
#import <Foundation/Foundation.h>

#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iterator>
#include <map>

#include "catalog.h"
#include "game_files.h"
#include "save_archive.h"

using namespace xenith;
namespace fs = std::filesystem;

static int g_failed = 0;
static void Check(bool good, const std::string& what) {
  std::printf("%s  %s\n", good ? "ok    " : "FAILED", what.c_str());
  g_failed += !good;
}
static std::string Text(const fs::path& file) {
  std::ifstream in(file, std::ios::binary);
  return {std::istreambuf_iterator<char>(in), {}};
}
static std::map<std::string, std::string> Saves(const fs::path& games, const Game& game) {
  std::map<std::string, std::string> all;
  for (const auto& entry : SaveEntries(games, game)) all[entry.name] = Text(entry.file);
  return all;
}

int main(int count, char** words) {
  if (count < 5) return 2;
  const auto catalog = LoadCatalog([NSString stringWithUTF8String:words[1]]);
  const fs::path games = fs::path(words[2]) / "Games", work = words[3];
  const Game* found = nullptr;
  for (const Game& game : catalog) if (game.id == words[4]) found = &game;
  if (!found) return 2;
  const Game& game = *found;
  const fs::path user = GameFolder(games, game) / "user";

  const auto first = Saves(games, game);
  const auto use = MeasureGame(games, game, work / "none");
  std::printf("%s: %zu save files, %.1f MB saves, %.1f MB install files\n", words[4], first.size(), use.saves / 1e6, use.installed / 1e6);
  Check(!first.empty() && HasSaves(games, game), "the game has saves");

  auto entries = SaveEntries(games, game);
  entries.push_back({.name = "xenith-saves.json", .data = {'{', '}'}});
  entries.push_back({.name = "empty", .data = {}});
  const fs::path zip = work / "a.zip", folder = work / "out";
  Check(WriteArchive(zip, entries).empty(), "written");
  Check(std::system(("unzip -tq '" + zip.string() + "' >/dev/null").c_str()) == 0, "the system's unzip accepts it");

  // Once as written, once packed again and compressed by another program.
  const fs::path again = work / "b.zip", plain = work / "plain";
  std::system(("cd '" + work.string() + "' && rm -rf plain b.zip out && mkdir plain && cd plain && unzip -q ../a.zip && zip -qr ../b.zip .").c_str());
  for (const fs::path& archive : {zip, again}) {
    // What is there now has changed since, and has one file more.
    std::ofstream(GameFolder(games, game) / "user" / "new-save", std::ios::binary) << "later";
    std::ofstream(GameFolder(games, *found) / fs::path(first.begin()->first).lexically_relative(game.id), std::ios::binary) << "changed";
    Check(Saves(games, game) != first, "saves changed");
    fs::remove_all(folder);
    Check(ReadArchive(archive, [&](const std::string& name) { return folder / name; }).empty(), archive.filename().string() + " read");
    Check(fs::exists(folder / "empty") && fs::file_size(folder / "empty") == 0, "a file without content");
    Check(ReplaceSaves(games, game, folder / game.id / "user").empty(), "put back");
    Check(Saves(games, game) == first, "every save is what it was");
    Check(MeasureGame(games, game, work / "none").installed == use.installed, "install files kept");
    Check(Text(GameFolder(games, game) / "user-before-restore" / "new-save") == "later", "the saves from before are set aside");
  }

  const auto refuses = [&](const std::string& bytes, const std::string& what) {
    const fs::path file = work / "c.zip";
    std::ofstream(file, std::ios::binary) << bytes;
    fs::remove_all(folder);
    Check(!ReadArchive(file, [&](const std::string& name) { return folder / name; }).empty(), what);
  };
  std::string bytes = Text(zip);
  refuses(bytes.substr(0, bytes.size() / 2), "half a file refused");
  refuses("", "an empty file refused");
  refuses("hello", "some text refused");
  std::string changed = bytes;
  changed[bytes.find(first.begin()->first) + first.begin()->first.size() + 1] ^= 1;
  refuses(changed, "one changed bit refused");

  WriteArchive(work / "d.zip", {{.name = "../escaped", .data = {1}}, {.name = "/tmp/escaped", .data = {1}}, {.name = "a/../../escaped", .data = {1}}, {.name = "good", .data = {1}}});
  std::vector<std::string> asked;
  ReadArchive(work / "d.zip", [&](const std::string& name) { asked.push_back(name); return fs::path(); });
  Check(asked == std::vector<std::string>{"good"}, "names that lead out of the folder are ignored");

  DeleteSaves(games, game);
  Check(!HasSaves(games, game) && MeasureGame(games, game, work / "none").installed == use.installed, "deleted, install files kept");
  RemoveDiscs(games, game);
  const auto rest = MeasureGame(games, game, work / "none");
  Check(rest.discs == 0 && rest.installed == 0, "discs and install files removed");
  std::printf("%d failed\n", g_failed);
  return g_failed != 0;
}
