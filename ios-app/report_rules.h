// What a problem report may hold. It becomes a public issue on GitHub, and xenith.log names every game on the phone, so
// only the lines of the reported game's last session go in, and none that names another game, a drive, an address or a
// folder. Tested by tools/report_rules_test.cpp.
#pragma once

#include <algorithm>
#include <cctype>
#include <string>
#include <string_view>
#include <vector>

namespace xenith {

inline std::string Encoded(std::string_view text) {
  static const char* const digits = "0123456789ABCDEF";
  std::string out;
  for (const unsigned char c : text) {
    if (std::isalnum(c) || c == '-' || c == '_' || c == '.' || c == '~') {
      out += char(c);
    } else {
      out += {'%', digits[c >> 4], digits[c & 15]};
    }
  }
  return out;
}

// How long it is in the address of GitHub's sign-in page, which holds the whole address encoded once more.
inline size_t LengthInAddress(std::string_view text) {
  size_t length = 0;
  for (const unsigned char c : text) {
    length += std::isalnum(c) || c == '-' || c == '_' || c == '.' || c == '~' ? 1 : 5;
  }
  return length;
}

inline std::string Lower(std::string_view text) {
  std::string out(text);
  std::ranges::transform(out, out.begin(), [](unsigned char c) { return char(std::tolower(c)); });
  return out;
}

// Four numbers with dots between them, as a drive in the player's home has.
inline bool HoldsNetworkAddress(std::string_view line) {
  int dots = 0, digits = 0;
  for (const unsigned char c : line) {
    if (std::isdigit(c)) {
      if (++digits > 3) { dots = 0; }
      if (dots == 3) { return true; }
    } else if (c == '.' && digits > 0 && digits <= 3) {
      ++dots;
      digits = 0;
    } else {
      dots = digits = 0;
    }
  }
  return false;
}

// `own` and `others` in small letters.
inline bool MayBeReported(std::string_view line, const std::vector<std::string>& own, const std::vector<std::string>& others) {
  const std::string low = Lower(line);
  // A game opened or closed that the library does not list: one that was streamed, or taken off since.
  for (const char* word : {" open ", " opened ", " closed ", "picture of ", "saves of ", "cloud-"}) {
    if (low.find(word) != std::string::npos &&
        std::ranges::none_of(own, [&](const std::string& mine) { return !mine.empty() && low.find(mine) != std::string::npos; })) {
      return false;
    }
  }
  for (const char* word : {"/var/", "/private/", "/users/", "://", "@", "backup", "sync", "drive", "cover", "switch game ", "iphone", "ipad"}) {
    if (low.find(word) != std::string::npos) {
      return false;
    }
  }
  return !HoldsNetworkAddress(line) &&
         std::ranges::none_of(others, [&](const std::string& other) { return low.find(other) != std::string::npos; });
}

// The end of the last session of the game `id` (or, with no id, of the log), at most `room` long in the address. `others`
// are the titles, ids and file names of the other games; `own` are the game's own.
inline std::string ReportLog(std::string_view log, const std::string& id, const std::vector<std::string>& own,
                             const std::vector<std::string>& others, size_t room) {
  std::vector<std::string_view> lines;
  for (size_t at = 0; at < log.size();) {
    const size_t end = std::min(log.find('\n', at), log.size());
    lines.push_back(log.substr(at, end - at));
    at = end + 1;
  }
  size_t first = lines.size() > 60 ? lines.size() - 60 : 0, last = lines.size();
  if (!id.empty()) {
    const auto opens = [&](std::string_view line) { return line.find(" open " + id + " ") != std::string_view::npos; };
    first = lines.size();
    while (first > 0 && !opens(lines[first - 1])) { --first; }
    if (first == 0) {
      return {};  // not played since the log began
    }
    --first;
    for (size_t i = first + 1; i < lines.size(); ++i) {
      const bool closed = lines[i].find(" closed " + id + " ") != std::string_view::npos ||
                          lines[i].find(" was still running when the app ended") != std::string_view::npos;
      if (closed || lines[i].find(" part loaded in ") != std::string_view::npos) {  // the next start of Xenith
        last = closed ? i + 1 : i;
        break;
      }
    }
  }
  std::vector<std::string> hidden, mine;
  for (const std::string& name : own) {
    mine.push_back(Lower(name));
  }
  for (const std::string& other : others) {
    const std::string low = Lower(other);
    if (low.size() >= 3 && std::ranges::none_of(mine, [&](const std::string& name) { return name.find(low) != std::string::npos; })) {
      hidden.push_back(low);
    }
  }
  std::vector<std::string_view> kept;
  for (size_t i = last; i > first; --i) {
    if (!MayBeReported(lines[i - 1], mine, hidden)) {
      continue;
    }
    const size_t length = LengthInAddress(lines[i - 1]) + 5;
    if (length > room) {
      break;
    }
    room -= length;
    kept.push_back(lines[i - 1]);
  }
  std::string text;
  for (auto line = kept.rbegin(); line != kept.rend(); ++line) {
    text.append(*line).append("\n");
  }
  return text;
}

}  // namespace xenith
