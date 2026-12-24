#include "performance.h"

#include <algorithm>
#include <cstdio>
#include <fstream>
#include <functional>

namespace xenith {

std::vector<Performance> ReadPerformance(const std::filesystem::path& logs) {
  std::vector<Performance> all;
  std::error_code ec;
  for (const auto& file : std::filesystem::directory_iterator(logs, ec)) {
    std::error_code gone;
    if (!file.is_regular_file(gone)) {
      continue;
    }
    std::ifstream in(file.path(), std::ios::binary);
    Performance one;
    double frames = 0;
    for (std::string line; std::getline(in, line);) {
      const size_t at = line.find("Metal: ");
      if (at == std::string::npos || line.find(" guest frames per second", at) == std::string::npos) {
        continue;
      }
      double rate = 0, count = 0;
      int longest = 0, over = 0, gpu = 0;
      if (std::sscanf(line.c_str() + at, "Metal: %lf guest frames per second over the last %lf frames; longest %d ms, %d over 50 ms; GPU busy %d%%",
                      &rate, &count, &longest, &over, &gpu) < 3 || rate <= 0) {
        continue;
      }
      if (one.start.empty()) {
        one.start = line.substr(0, 16);
        one.lowest = rate;
      }
      frames += count;
      one.seconds += count / rate;
      one.lowest = std::min(one.lowest, rate);
      one.longest = std::max(one.longest, longest);
      one.gpu = std::max(one.gpu, gpu);
      if (const size_t heat = line.find("heat ", at); heat != std::string::npos) {
        one.heat = std::max(one.heat, std::atoi(line.c_str() + heat + 5));
      }
    }
    if (one.seconds > 0) {
      one.frame_rate = frames / one.seconds;
      all.push_back(one);
    }
  }
  std::ranges::sort(all, std::greater{}, &Performance::start);
  return all;
}

}  // namespace xenith
