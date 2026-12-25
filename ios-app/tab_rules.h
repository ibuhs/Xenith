// The order of the library's tabs and rows, as the player put them.
#pragma once

#include <algorithm>
#include <string>
#include <vector>

namespace xenith {

// `now` in the player's order. What the order does not know comes after what it stands behind in `now`, so that a new
// console turns up beside its neighbour and not at the end.
inline std::vector<std::string> Arranged(const std::vector<std::string>& now, const std::vector<std::string>& order) {
  std::vector<std::string> all;
  for (const std::string& id : order) {
    if (std::ranges::find(now, id) != now.end() && std::ranges::find(all, id) == all.end()) {
      all.push_back(id);
    }
  }
  for (size_t i = 0; i < now.size(); ++i) {
    if (std::ranges::find(all, now[i]) == all.end()) {
      const auto before = i ? std::ranges::find(all, now[i - 1]) : all.end();
      all.insert(i ? before + 1 : all.begin(), now[i]);
    }
  }
  return all;
}

// The order to keep after the tabs in view were put into the order `now`: tabs that are away at the moment (a console
// whose games are gone) stay known, behind what they stood behind.
inline std::vector<std::string> Remembered(const std::vector<std::string>& now, const std::vector<std::string>& before) {
  std::vector<std::string> all = now;
  for (size_t i = 0; i < before.size(); ++i) {
    if (std::ranges::find(all, before[i]) == all.end()) {
      const auto place = i ? std::ranges::find(all, before[i - 1]) : all.end();
      all.insert(i ? place + 1 : all.begin(), before[i]);
    }
  }
  return all;
}

}  // namespace xenith
