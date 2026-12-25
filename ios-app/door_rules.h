// What comes in from another device, read and checked without trusting it: requests of a browser, names of files, codes.
// No Apple code, so tools/door_test.cpp can try it on the Mac.
#pragma once

#include <algorithm>
#include <charconv>
#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace xenith {

inline std::string LowerText(std::string_view text) {
  std::string low(text);
  std::ranges::transform(low, low.begin(), [](char c) { return c >= 'A' && c <= 'Z' ? char(c + 32) : c; });
  return low;
}

// "%20" and the like; empty optional when it is broken.
inline std::optional<std::string> Decoded(std::string_view text) {
  std::string out;
  for (size_t i = 0; i < text.size(); ++i) {
    if (text[i] != '%') {
      out += text[i];
      continue;
    }
    unsigned value = 0;
    if (i + 2 >= text.size()) {
      return std::nullopt;
    }
    const auto read = std::from_chars(text.data() + i + 1, text.data() + i + 3, value, 16);
    if (read.ec != std::errc() || read.ptr != text.data() + i + 3) {
      return std::nullopt;
    }
    out += char(value);
    i += 2;
  }
  return out;
}

struct WebRequest {
  std::string method, path;
  std::map<std::string, std::string> query, headers;  // names of headers in small letters
  uint64_t length = 0;  // of the body
  std::string Header(const std::string& name) const {
    const auto found = headers.find(name);
    return found == headers.end() ? "" : found->second;
  }
  std::string Query(const std::string& name) const {
    const auto found = query.find(name);
    return found == query.end() ? "" : found->second;
  }
};

inline std::optional<uint64_t> WholeNumber(std::string_view text) {
  uint64_t value = 0;
  const auto read = std::from_chars(text.data(), text.data() + text.size(), value);
  if (text.empty() || read.ec != std::errc() || read.ptr != text.data() + text.size()) {
    return std::nullopt;
  }
  return value;
}

constexpr size_t kLongestHead = 16 << 10;

// The head of a request, without the empty line that ends it. Nothing when it is not one Xenith answers.
inline std::optional<WebRequest> ReadHead(std::string_view head) {
  WebRequest request;
  size_t end = head.find("\r\n");
  const std::string_view first = head.substr(0, end);
  const size_t one = first.find(' '), two = first.rfind(' ');
  if (one == std::string_view::npos || two <= one || !first.substr(two + 1).starts_with("HTTP/1.")) {
    return std::nullopt;
  }
  request.method = first.substr(0, one);
  std::string_view target = first.substr(one + 1, two - one - 1);
  if (!target.starts_with('/')) {
    return std::nullopt;
  }
  const size_t mark = target.find('?');
  const auto path = Decoded(target.substr(0, mark));
  if (!path) {
    return std::nullopt;
  }
  request.path = *path;
  for (std::string_view rest = mark == std::string_view::npos ? std::string_view() : target.substr(mark + 1); !rest.empty();) {
    const size_t next = rest.find('&');
    const std::string_view pair = rest.substr(0, next);
    const size_t is = pair.find('=');
    const auto name = Decoded(pair.substr(0, is)), value = Decoded(is == std::string_view::npos ? std::string_view() : pair.substr(is + 1));
    if (!name || !value) {
      return std::nullopt;
    }
    request.query[*name] = *value;
    rest = next == std::string_view::npos ? std::string_view() : rest.substr(next + 1);
  }
  while (end != std::string_view::npos) {
    const size_t from = end + 2;
    end = head.find("\r\n", from);
    const std::string_view line = head.substr(from, end == std::string_view::npos ? end : end - from);
    if (line.empty()) {
      continue;
    }
    const size_t colon = line.find(':');
    if (colon == std::string_view::npos || colon == 0) {
      return std::nullopt;
    }
    std::string_view value = line.substr(colon + 1);
    while (!value.empty() && (value.front() == ' ' || value.front() == '\t')) {
      value.remove_prefix(1);
    }
    while (!value.empty() && (value.back() == ' ' || value.back() == '\t')) {
      value.remove_suffix(1);
    }
    if (!request.headers.emplace(LowerText(line.substr(0, colon)), std::string(value)).second && LowerText(line.substr(0, colon)) == "content-length") {
      return std::nullopt;  // two lengths: no telling where the next request begins
    }
  }
  if (request.headers.contains("transfer-encoding")) {
    return std::nullopt;
  }
  if (const std::string length = request.Header("content-length"); !length.empty()) {
    const auto size = WholeNumber(length);
    if (!size) {
      return std::nullopt;
    }
    request.length = *size;
  }
  return request;
}

// A path below the folder things are put in, or empty when it would lead anywhere else or is no name for a file.
inline std::string SafePath(std::string_view path) {
  if (path.empty() || path.size() > 900 || path.front() == '/') {
    return "";
  }
  std::string safe;
  int deep = 0;
  while (true) {
    const size_t end = path.find('/');
    const std::string_view part = path.substr(0, end);
    if (part.empty() || part.front() == '.' || part.size() > 250 || ++deep > 24 ||
        std::ranges::any_of(part, [](char c) { return uint8_t(c) < 32 || c == 127 || c == '\\'; })) {
      return "";
    }
    safe += (safe.empty() ? "" : "/") + std::string(part);
    if (end == std::string_view::npos) {
      return safe;
    }
    path.remove_prefix(end + 1);
  }
}

// Letters, digits and dashes, as in a UUID: what may name a folder of ours.
inline bool IsBatchName(std::string_view name) {
  return name.size() >= 8 && name.size() <= 64 && std::ranges::all_of(name, [](char c) {
           return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '-';
         });
}

// The digits of a code as typed, with whatever stands between them.
inline std::string CodeDigits(std::string_view typed) {
  std::string digits;
  std::ranges::copy_if(typed, std::back_inserter(digits), [](char c) { return c >= '0' && c <= '9'; });
  return digits;
}

// The same time for a wrong first digit as for a wrong last one.
inline bool SameCode(std::string_view a, std::string_view b) {
  unsigned different = unsigned(a.size() ^ b.size());
  for (size_t i = 0; i < a.size() && i < b.size(); ++i) {
    different |= unsigned(uint8_t(a[i]) ^ uint8_t(b[i]));
  }
  return different == 0;
}

}  // namespace xenith
