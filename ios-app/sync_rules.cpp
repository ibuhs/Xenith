#include "sync_rules.h"

#include <cstring>
#include <fstream>
#include <iterator>
#include <unordered_set>

namespace xenith {

namespace {

constexpr size_t kShaderHead = 8;       // 'XESH', version
constexpr size_t kPipelineHead = 12;    // 'XEPS', API, version
constexpr size_t kPipelineRecord = 972;

struct Entry {
  uint64_t key;
  size_t at, size;
};

// The size of a store's header, 0 for another file.
size_t HeadOf(const std::vector<uint8_t>& data) {
  if (data.size() >= kShaderHead && std::memcmp(data.data(), "XESH", 4) == 0) {
    return kShaderHead;
  }
  return data.size() >= kPipelineHead && std::memcmp(data.data(), "XEPS", 4) == 0 ? kPipelineHead : 0;
}

// Whole entries only: a tail that was cut short is left out.
std::vector<Entry> Entries(const std::vector<uint8_t>& data) {
  std::vector<Entry> all;
  const size_t head = HeadOf(data);
  for (size_t at = head; head && at + 12 <= data.size();) {
    uint64_t key;
    uint32_t words;
    std::memcpy(&key, &data[at], 8);
    std::memcpy(&words, &data[at + 8], 4);
    const size_t size = head == kShaderHead ? 12 + size_t(words & 0x7FFFFFFF) * 4 : kPipelineRecord;
    if (size > data.size() - at) {
      break;
    }
    all.push_back({key, at, size});
    at += size;
  }
  return all;
}

}  // namespace

StoreMerge MergeStore(const std::vector<uint8_t>& to, const std::vector<uint8_t>& from) {
  StoreMerge result;
  const size_t head = HeadOf(from);
  const bool fresh = to.empty();
  if (!head || (!fresh && (HeadOf(to) != head || std::memcmp(to.data(), from.data(), head) != 0))) {
    return result;
  }
  result.usable = true;
  const std::vector<Entry> have = Entries(to);
  std::unordered_set<uint64_t> keys;
  for (const Entry& entry : have) {
    keys.insert(entry.key);
  }
  const std::vector<uint8_t>& base = fresh ? from : to;
  result.merged.assign(base.begin(), base.begin() + ptrdiff_t(have.empty() ? head : have.back().at + have.back().size));
  for (const Entry& entry : Entries(from)) {
    if (keys.insert(entry.key).second) {
      result.merged.insert(result.merged.end(), from.begin() + ptrdiff_t(entry.at), from.begin() + ptrdiff_t(entry.at + entry.size));
      ++result.added;
    }
  }
  if (!result.added) {
    result.merged.clear();
  }
  return result;
}

uint64_t StorePrint(const std::vector<uint8_t>& store) {
  const size_t head = HeadOf(store);
  if (!head) {
    return 0;
  }
  uint64_t print = 1469598103934665603u;
  for (size_t i = 0; i < head; ++i) {
    print = (print ^ store[i]) * 1099511628211u;
  }
  std::unordered_set<uint64_t> seen;
  for (const Entry& entry : Entries(store)) {
    if (seen.insert(entry.key).second) {
      uint64_t mixed = entry.key + 0x9E3779B97F4A7C15u;
      mixed = (mixed ^ (mixed >> 30)) * 0xBF58476D1CE4E5B9u;
      mixed = (mixed ^ (mixed >> 27)) * 0x94D049BB133111EBu;
      print += mixed ^ (mixed >> 31);
    }
  }
  return print ? print : 1;
}

std::vector<uint8_t> ReadWhole(const std::filesystem::path& file) {
  std::ifstream in(file, std::ios::binary);
  return {std::istreambuf_iterator<char>(in), {}};
}

}  // namespace xenith
