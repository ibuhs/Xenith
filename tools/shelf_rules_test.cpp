// The smart collections, "What should I play?" and the storage suggestions, on made-up libraries.
//   clang++ -std=c++23 -O1 -Iios-app tools/shelf_rules_test.cpp ios-app/shelf_rules.cpp -o /tmp/t && /tmp/t
#include <cstdio>
#include <map>
#include <random>

#include "shelf_rules.h"

using namespace xenith;

static int g_failed = 0;
static void Check(bool good, const char* what) {
  if (!good && ++g_failed < 30) std::printf("FAILED  %s\n", what);
}
static const double kNow = 1'800'000'000, kDay = 86400, kHour = 3600;

static Facts Game(const char* id) {
  Facts game;
  game.id = id;
  game.ready = true;
  return game;
}

int main() {
  // Shelves, at their edges.
  Facts game = Game("a");
  Check(OnShelf("never", game, kNow), "a new game was never played");
  game.played = 61;
  Check(!OnShelf("never", game, kNow), "a minute counts");
  game.played = 0;
  game.ready = false;
  Check(!OnShelf("never", game, kNow), "one that cannot start is not offered");
  game = Game("a");
  game.all = 10, game.got = 7;
  Check(OnShelf("almost", game, kNow), "70% is almost");
  game.got = 10;
  Check(!OnShelf("almost", game, kNow), "all is not almost");
  game.got = 0, game.all = 0;
  Check(!OnShelf("almost", game, kNow), "no achievements");
  game.played = 2 * kHour, game.last = kNow - 21 * kDay;
  Check(OnShelf("again", game, kNow), "three weeks ago");
  game.status = Status::Finished;
  Check(!OnShelf("again", game, kNow), "finished games are left in peace");
  game = Game("a");
  game.size = 1'999'999'999;
  Check(OnShelf("small", game, kNow), "just under");
  game.size = 2'000'000'000;
  Check(!OnShelf("small", game, kNow), "2 GB is not under");
  game.size = 0;
  Check(!OnShelf("small", game, kNow), "size not known");
  for (const SmartShelf& shelf : SmartShelves()) {
    Check(SmartShelfNamed(shelf.id) == &shelf, "found by its id");
    Check(ShelfGames(shelf.id, {}, kNow).empty(), "an empty library");
  }
  Check(!SmartShelfNamed("none"), "unknown shelf");

  // The picker, over many made-up libraries: it keeps its promises whatever chance says.
  std::mt19937 random(7);
  const auto chance = [&] { return std::uniform_real_distribution<>(0, 1)(random); };
  const auto up_to = [&](int most) { return int(chance() * (most + 0.999)); };
  const char* genres[] = {"Sports", "Role-playing", "Shooter", "Racing", "Open world", ""};
  for (int round = 0; round < 20000; ++round) {
    std::vector<Facts> games(size_t(up_to(12)));
    int n = 0;
    for (Facts& one : games) {
      one.id = std::to_string(n++);
      one.genre = genres[up_to(5)];
      one.ready = up_to(3) > 0;
      one.sessions = up_to(4);
      one.played = one.sessions * up_to(9000);
      one.last = one.sessions ? kNow - up_to(100) * kDay : 0;
      one.status = Status(up_to(4));
      one.stars = up_to(5);
      one.all = up_to(1) * 50;
      one.got = one.all ? up_to(50) : 0;
      one.cool = up_to(2) - 1;
      one.size = uint64_t(up_to(20)) * 700'000'000;
      one.removable = up_to(1);
      one.since = up_to(1) ? kNow - up_to(200) * kDay : 0;
      one.favourite = up_to(5) == 0;
    }
    const Mood mood = Mood(up_to(2));
    const int minutes[] = {15, 60, 180};
    std::set<std::string> seen;
    bool possible = false;
    for (;;) {
      const Pick pick = PickGame(games, minutes[up_to(2)], mood, seen, up_to(1), kNow, chance);
      if (!pick.game) break;
      possible = true;
      Check(pick.game->ready, "a picked game can start");
      Check(pick.game->status != Status::Finished && pick.game->status != Status::Dropped, "nothing finished or dropped");
      Check(mood != Mood::New || pick.game->played < 600, "something new");
      Check(mood != Mood::Continue || pick.game->played >= 600, "something begun");
      Check(!pick.reason.empty() && pick.reason.back() == '.', "says why");
      Check(seen.insert(pick.game->id).second, "never the same twice");
    }
    if (!possible) {
      for (const Facts& one : games) {
        const bool fits = one.ready && one.status != Status::Finished && one.status != Status::Dropped &&
                          (mood == Mood::Surprise || (mood == Mood::New) == (one.played < 600));
        Check(!fits, "one that fits was not offered");
      }
    }
    uint64_t last = UINT64_MAX;
    for (const Facts* one : IdleGames(games, kNow)) {
      Check(one->removable && !one->favourite && one->status != Status::Playing && one->status != Status::UpNext, "never a game in use");
      Check(std::max(one->last, one->since) > 0 && kNow - std::max(one->last, one->since) >= 14 * kDay, "never a recent one");
      Check(one->size <= last, "the largest first");
      last = one->size;
    }
  }
  // A fitting game wins most of the time.
  std::vector<Facts> two{Game("quick"), Game("long")};
  for (Facts& one : two) one.sessions = 10, one.last = kNow - 3 * kDay;
  two[0].played = 10 * 15 * 60;
  two[1].played = 10 * 3 * kHour;
  std::map<std::string, int> count;
  for (int i = 0; i < 2000; ++i) ++count[PickGame(two, 15, Mood::Surprise, {}, false, kNow, chance).game->id];
  Check(count["quick"] > 1800, "a short break gets the short game");
  count.clear();
  for (int i = 0; i < 2000; ++i) ++count[PickGame(two, 180, Mood::Surprise, {}, false, kNow, chance).game->id];
  Check(count["long"] > 1300, "an evening gets the long one");
  Check(LengthText(60) == "1 minute" && LengthText(20 * 60) == "20 minutes" && LengthText(2 * kHour) == "2 hours" &&
        LengthText(3 * kDay) == "3 days" && LengthText(35 * kDay) == "5 weeks" && LengthText(100 * kDay) == "3 months", "lengths in words");
  std::printf(g_failed ? "%d failed\n" : "ALL GOOD\n", g_failed);
  return g_failed != 0;
}
