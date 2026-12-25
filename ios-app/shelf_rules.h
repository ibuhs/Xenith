// What the library can say about a game, and what follows from it: the smart collections, "What should I play?" and
// which games could leave the phone. Plain C++, tested on a Mac (tools/shelf_rules_test.cpp).
#pragma once

#include <cstdint>
#include <functional>
#include <set>
#include <string>
#include <vector>

namespace xenith {

// What the player says about a game.
enum class Status { None, UpNext, Playing, Finished, Dropped };

struct Facts {
  std::string id;
  std::string genre;
  std::string console;
  bool ready = false;      // can be started now
  double played = 0;       // seconds in all
  long sessions = 0;
  double last = 0;         // when it was last played, seconds since 1970; 0 for never
  double since = 0;        // when its files came to the phone; 0 when not known
  uint64_t size = 0;       // of its files on this phone; 0 when not known
  bool removable = false;  // those files can be removed here
  int got = 0, all = 0;    // achievements
  int players = 1;         // at one screen
  int cool = -1;           // 1 the phone stays cool, 0 it does not, -1 not known
  Status status = Status::None;
  int stars = 0;           // 0 for none, else 1 to 5
  bool favourite = false;
};

struct SmartShelf {
  std::string id;
  std::string name;
  std::string about;   // what gets a game in
  std::string symbol;
  unsigned color;
  bool of_status = false;  // the player's own word, not something Xenith found out
};
const std::vector<SmartShelf>& SmartShelves();
const SmartShelf* SmartShelfNamed(const std::string& id);
bool OnShelf(const std::string& shelf, const Facts& game, double now);
// Its games, the most telling first.
std::vector<const Facts*> ShelfGames(const std::string& shelf, const std::vector<Facts>& games, double now);

enum class Mood { Surprise, New, Continue };
struct Pick {
  const Facts* game = nullptr;  // null when nothing fits
  std::string reason;
};
// `chance` gives a number from 0 to 1. Games in `seen` are left out.
Pick PickGame(const std::vector<Facts>& games, int minutes, Mood mood, const std::set<std::string>& seen, bool phone_is_hot,
              double now, const std::function<double()>& chance);

// Large games nobody has played for a long time, the largest first.
std::vector<const Facts*> IdleGames(const std::vector<Facts>& games, double now);

std::string LengthText(double seconds);  // "18 minutes", "2 hours", "5 weeks"

}  // namespace xenith
