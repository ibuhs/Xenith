// Finds out what a file the player picked is, and puts it where its game expects it.
//
// Every game has a folder <Documents>/Games/<id> that it treats as the Documents folder of an app of
// its own: the disc image, packages from an extra disc, and its saves in user/.
#pragma once

#include <cstdint>
#include <filesystem>
#include <functional>
#include <string>
#include <vector>

namespace xenith {

struct Disc {
  int number = 0;
  std::string media;
  std::string sha256;  // of default.xex
  std::string version;  // when it is not the game's
  std::string title;    // likewise (an installer disc can have a title ID of its own)
};

// A file the game needs from a disc other than the one it runs from.
struct Package {
  int disc = 0;
  std::string path;       // on that disc
  std::string save_as;    // in the game's folder
  std::string installed;  // where the game unpacks it, if it does (it then deletes save_as)
  uint64_t size = 0;
  bool whole = false;     // the whole disc image, for a game that asks for its other disc
  bool optional = false;  // the game starts without it
};

struct Game {
  std::string id;
  std::string app;  // not a game: the page libapp_<app>.dylib opens
  std::string launch;    // another app on the phone, by its bundle ID, that the tile opens (the PC and Apps tabs)
  std::string shortcut;  // or the shortcut in the Shortcuts app that opens it (Apps tab)
  bool native = false;    // a tile that opens another app which is itself a native port: shows the Native ribbon
  std::string art;       // where its cover is fetched from (an app added from the App Store)
  std::string console;  // "xbox360", "switch" or "switch2"; empty for an app
  std::string console_name;  // the name on the console's tab, for one of an emulator's that Xenith has no name for
  std::string emulator;  // the console of the emulator that plays it; empty for a native game
  std::string file;      // what that emulator plays
  std::string title;
  std::string genre;
  int year = 0;
  int players = 1;  // at one screen
  double art_focus = 0.5;  // what to keep in view of the wide art on an upright screen, 0 to 1
  std::string second_renderer;  // a newer renderer the game can use, by its driver name; empty for most
  bool original_by_default = false;  // it starts on the original one until the player chooses
  std::string image;  // the disc image's name in the game's folder
  std::string title_id;
  std::string version;
  int play_disc = 1;
  std::vector<Disc> discs;
  std::vector<Package> packages;
  std::vector<std::string> setup;  // an emulator's import tile (keys, firmware), not a game: the file types it picks
};

struct Missing {
  std::string what;  // "Disc 2 (the play disc)"
  int disc = 0;
  bool offline = false;  // in the linked folder, which is not there now
};

std::filesystem::path GameFolder(const std::filesystem::path& games, const Game& game);

// What the player still has to bring before the game can start; empty when it is ready.
std::vector<Missing> MissingParts(const std::filesystem::path& games, const Game& game);

// Whether a disc's files are in the game's folder, as a file or a link, or already unpacked by the game.
bool HasDisc(const std::filesystem::path& games, const Game& game, int disc);
// Whether a disc only adds something, such as extra missions or the second half of the story.
bool IsOptional(const Game& game, int disc);

// What a disc image is. `game` is null when Xenith has no use for it, and `note` says why.
struct DiscMatch {
  const Game* game = nullptr;
  int disc = 0;
  std::string note;
  bool other_game = false;  // a sound disc, only not of a game in the catalog
};
DiscMatch MatchDisc(const std::vector<Game>& games, const std::filesystem::path& file);

struct Step {
  const Game* game = nullptr;
  std::filesystem::path source;
  std::filesystem::path target;
  std::string label;
  uint64_t offset = 0;  // where the part to take starts
  uint64_t size = 0;
  bool whole = true;    // the whole file, rather than a part of a disc image
  bool folder = false;  // a folder of saves
  bool move = false;    // already inside the app: renamed instead of copied
};

struct Plan {
  std::vector<Step> steps;
  std::vector<std::string> notes;  // for the player: what was not taken, and why
  uint64_t Bytes() const;
};

// `picked` is a disc image, a package, or the folder of one of the separate apps (its disc, its
// packages and its saves). `own` is the app's Documents folder: files found there are moved.
Plan PlanImport(const std::vector<Game>& games, const std::filesystem::path& folder,
                const std::filesystem::path& picked, const std::filesystem::path& own);

// Carries out one step. `progress` gets the bytes done and returns false to stop. Returns an empty
// text when it worked, or what went wrong. A target only appears once it is complete.
std::string RunStep(const Step& step, const std::function<bool(uint64_t)>& progress);

inline constexpr const char* kStopped = "stopped";

}  // namespace xenith
