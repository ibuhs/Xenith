// What a year of play comes to, from the seconds played on each day ("2026-12-23").
#pragma once

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdlib>
#include <map>
#include <string>
#include <utility>
#include <vector>

namespace xenith {

struct YearOfPlay {
  double seconds = 0;
  int days = 0;                                      // with at least a minute
  int streak = 0;                                    // the longest run of such days inside the year
  std::string longest;                               // the day with the most
  double longest_seconds = 0;
  std::array<double, 12> months{};
  std::array<double, 7> weekdays{};                  // Sunday first
  std::vector<std::pair<std::string, double>> games;  // the most played first, each with at least a minute
};

// Days since 1970, or -1 for a text that is no date.
inline long DayNumber(const std::string& date) {
  if (date.size() != 10 || date[4] != '-' || date[7] != '-') {
    return -1;
  }
  const std::chrono::year_month_day day{std::chrono::year(std::atoi(date.c_str())), std::chrono::month(unsigned(std::atoi(date.c_str() + 5))),
                                        std::chrono::day(unsigned(std::atoi(date.c_str() + 8)))};
  return day.ok() ? std::chrono::sys_days(day).time_since_epoch().count() : -1;
}

inline YearOfPlay LookBack(const std::string& year, const std::map<std::string, std::map<std::string, double>>& played) {
  YearOfPlay all;
  std::map<std::string, double> days;
  for (const auto& [game, own] : played) {
    double sum = 0;
    for (const auto& [date, seconds] : own) {
      if (date.starts_with(year + "-") && DayNumber(date) >= 0 && seconds > 0) {
        days[date] += seconds;
        sum += seconds;
      }
    }
    if (sum >= 60) {
      all.games.emplace_back(game, sum);
    }
  }
  std::ranges::stable_sort(all.games, std::greater{}, &std::pair<std::string, double>::second);
  long before = -2;
  int run = 0;
  for (const auto& [date, seconds] : days) {
    const long number = DayNumber(date);
    all.seconds += seconds;
    all.months[size_t(std::atoi(date.c_str() + 5) - 1)] += seconds;
    all.weekdays[size_t((number + 4) % 7)] += seconds;  // 1970 began on a Thursday
    if (seconds < 60) {
      continue;
    }
    ++all.days;
    run = number == before + 1 ? run + 1 : 1;
    before = number;
    all.streak = std::max(all.streak, run);
    if (seconds > all.longest_seconds) {
      all.longest = date;
      all.longest_seconds = seconds;
    }
  }
  return all;
}

}  // namespace xenith
