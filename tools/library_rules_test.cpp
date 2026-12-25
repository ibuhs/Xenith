// Tests of the order of the tabs and of the year in review.
//   clang++ -std=c++23 -Iios-app tools/library_rules_test.cpp -o /tmp/library_rules_test && /tmp/library_rules_test
#include <cstdio>
#include <set>

#include "tab_rules.h"
#include "year_rules.h"

using namespace xenith;
using Ids = std::vector<std::string>;
static int g_failed = 0;
static void Check(bool ok, const char* what) { if (!ok) { ++g_failed; std::printf("FAILED  %s\n", what); } }

int main() {
  const Ids now{"", "fav", "360", "ps2", "nes"};
  Check(Arranged(now, {}) == now, "no order of the player's: as it is");
  Check(Arranged(now, {"nes", "", "ps2", "360", "fav"}) == Ids{"nes", "", "ps2", "360", "fav"}, "the player's order");
  Check(Arranged(now, {"nes", "360", ""}) == Ids{"nes", "360", "ps2", "", "fav"}, "a new one comes after its neighbour");
  Check(Arranged(now, {"gone", "nes", "nes"}).size() == now.size(), "unknown and doubled ones");
  Check(Remembered({"nes", "360"}, {"360", "ps2", "nes"}) == Ids{"nes", "360", "ps2"}, "one that is away stays known");
  // Whatever the order: every tab once, and an order that names them all is kept.
  Ids mixed = now;
  std::ranges::sort(mixed);
  do {
    Check(Arranged(now, mixed) == mixed, "kept as it is");
    for (size_t left = 0; left <= mixed.size(); ++left) {
      const Ids part(mixed.begin(), mixed.begin() + long(left));
      const Ids got = Arranged(now, part);
      Check(std::set(got.begin(), got.end()).size() == now.size() && got.size() == now.size(), "every tab once");
      const Ids all = Remembered(part, now);
      Check(std::set(all.begin(), all.end()).size() == now.size() && std::equal(part.begin(), part.end(), Arranged(part, all).begin()), "remembered");
    }
  } while (std::ranges::next_permutation(mixed).found);

  Check(DayNumber("1970-01-01") == 0 && DayNumber("2026-12-25") == 20812 && DayNumber("2026-02-30") == -1 && DayNumber("x") == -1, "days");
  const YearOfPlay year = LookBack("2026", {{"a", {{"2025-12-31", 9000}, {"2026-01-01", 600}, {"2026-01-02", 60}, {"2026-01-03", 30}}},
                                            {"b", {{"2026-01-03", 40}, {"2026-12-25", 7200}}}, {"c", {{"2026-05-05", 20}}}, {"d", {{"bad", 500}}}});
  Check(year.seconds == 600 + 60 + 70 + 7200 + 20, "the seconds of the year alone");
  Check(year.days == 4 && year.streak == 3, "days and the longest run");
  Check(year.longest == "2026-12-25" && year.longest_seconds == 7200, "the longest day");
  Check(year.games.size() == 2 && year.games[0].first == "b", "the most played first");
  Check(year.months[0] == 730 && year.months[11] == 7200 && year.weekdays[5] == 7200 + 60, "months and weekdays");  // both were Fridays
  Check(LookBack("2024", {}).days == 0, "an empty year");
  std::printf("%d failed\n", g_failed);
  return g_failed != 0;
}
