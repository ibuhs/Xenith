#include "save_sets.h"

#include <CommonCrypto/CommonDigest.h>

#include <algorithm>
#include <format>
#include <system_error>

#include "disc_image.h"

namespace xenith {

namespace fs = std::filesystem;

namespace {

bool IsAll(const std::string& text, size_t length, int (*test)(int)) {
  return text.size() == length && std::ranges::all_of(text, [&](unsigned char c) { return test(c) != 0; });
}

// Every regular file below the set's folder that is a save. Folders that cannot hold one are not entered: a disc
// folder may have thousands of files.
std::vector<fs::path> SaveFiles(const SaveSet& set, bool states) {
  static const std::vector<std::pair<std::string, std::vector<std::string>>> kTops = {
      {"ps2", {"memcards", "sstates", "savestates"}}, {"psp", {"SAVEDATA", "PPSSPP_STATE"}},
      {"wii", {"GC", "Wii", "StateSaves"}},           {"wiiu", {"mlc"}},
      {"xbox360", {"content"}},                       {"switch-emulator", {"bis", "system"}},
      {"retro", {"Saves", "States"}},                 {"xbox", {"Saves"}},
      {"vita", {"vita/ux0/user", "savestates"}}};
  std::vector<fs::path> tops;
  std::error_code ec;
  if (set.kind == "switch") {
    for (auto at = fs::directory_iterator(set.root, ec); !ec && at != fs::directory_iterator(); at.increment(ec)) {
      if (IsSaveFile(set.kind, at->path().filename() / "x", states)) {
        tops.push_back(at->path());
      }
    }
  } else if (const auto known = std::ranges::find(kTops, set.kind, &decltype(kTops)::value_type::first); known != kTops.end()) {
    for (const std::string& top : known->second) {
      tops.push_back(set.root / top);
    }
  }
  std::vector<fs::path> found;
  for (const fs::path& top : tops) {
    std::error_code problem;
    for (auto at = fs::recursive_directory_iterator(top, problem); !problem && at != fs::recursive_directory_iterator();
         at.increment(problem)) {
      std::error_code gone;
      const fs::path inside = at->path().lexically_relative(set.root);
      if (fs::is_regular_file(at->symlink_status(gone)) && IsSaveFile(set.kind, inside, states)) {
        found.push_back(inside);
      }
    }
  }
  std::ranges::sort(found);
  return found;
}

// Moves files, keeping their folders. On a failure, `moved` says which already were.
std::string MoveAll(const fs::path& from, const fs::path& to, const std::vector<fs::path>& files, std::vector<fs::path>& moved) {
  for (const fs::path& file : files) {
    std::error_code ec;
    fs::create_directories((to / file).parent_path(), ec);
    fs::rename(from / file, to / file, ec);
    if (ec) {
      return std::format("{}: {}", file.filename().string(), ec.message());
    }
    moved.push_back(file);
  }
  return {};
}

}  // namespace

bool IsSaveFile(const std::string& kind, const fs::path& inside, bool states) {
  std::vector<std::string> part;
  for (const fs::path& each : inside) {
    part.push_back(each.string());
  }
  if (part.size() < 2 || part.back() == ".DS_Store" || part.back() == ".lock") {
    return false;
  }
  const auto at = [&](size_t i) -> const std::string& {
    static const std::string none;
    return i < part.size() ? part[i] : none;
  };
  const std::string& top = part[0];
  if (kind == "switch") {
    // The players' saves (save, save2, save_device). Beside them are the engine's working copy, NX2Apple's own
    // backups and half-done imports, whose names have a dot or a dash.
    return top == "save_device" ||
        (top.starts_with("save") && std::ranges::all_of(top.substr(4), [](unsigned char c) { return std::isdigit(c) != 0; }));
  }
  if (kind == "ps2") {
    return top == "memcards" || (states && (top == "sstates" || top == "savestates"));
  }
  if (kind == "psp") {
    return top == "SAVEDATA" || (states && top == "PPSSPP_STATE");
  }
  if (kind == "vita") {
    return (at(0) == "vita" && at(1) == "ux0" && at(2) == "user" && at(4) == "savedata") || (states && top == "savestates");
  }
  if (kind == "xbox") {
    return top == "Saves";  // each game's own hard disk, with the saved states inside it
  }
  if (kind == "retro") {
    return top == "Saves" || (states && top == "States");
  }
  if (kind == "wii") {
    // Memory cards; on the Wii's storage only each title's data, as its content is the game or channel itself.
    return (top == "GC" && !part.back().ends_with(".bin")) || (at(0) == "Wii" && at(1) == "title" && at(4) == "data") ||
        (states && top == "StateSaves");
  }
  if (kind == "wiiu") {
    return at(1) == "mlc01" && at(2) == "usr" && at(3) == "save" && part.size() > 5;
  }
  if (kind == "xbox360") {
    // content/<profile>/<title>/<type>/... and its Headers: saved games and the profile, no downloaded content.
    const std::string& type = at(3) == "Headers" ? at(4) : at(3);
    return top == "content" && IsAll(at(1), 16, std::isxdigit) && (type == "00000001" || type == "00010000");
  }
  if (kind == "switch-emulator") {
    // The saves, the index that says which game each belongs to, and the players. The keys are in system/ too.
    return (at(0) == "bis" && at(1) == "user" && (at(2) == "save" || at(2) == "saveMeta")) ||
        (at(0) == "bis" && at(1) == "system" && at(2) == "save") || (part.size() == 2 && top == "system" && at(1) == "Profiles.json");
  }
  return false;
}

std::vector<ArchiveEntry> SaveSetEntries(const SaveSet& set, bool states) {
  std::vector<ArchiveEntry> entries;
  for (const fs::path& file : SaveFiles(set, states)) {
    entries.push_back({.name = set.id + "/files/" + file.generic_string(), .file = set.root / file});
  }
  return entries;
}

std::string ReplaceSaveSet(const SaveSet& set, const fs::path& incoming, const fs::path& aside) {
  std::error_code ec;
  // Only what a set may hold: a backup is a file someone could have made.
  const std::vector<fs::path> arriving = SaveFiles({.id = set.id, .kind = set.kind, .root = incoming}, true);
  if (arriving.empty()) {
    return "The backup has no saves for it.";
  }
  const bool states = std::ranges::any_of(arriving, [&](const fs::path& file) { return !IsSaveFile(set.kind, file, false); });
  fs::remove_all(aside, ec);
  fs::create_directories(aside, ec);
  if (ec) {
    return "The saves from before could not be set aside: " + ec.message() + ".";
  }
  std::vector<fs::path> before, placed;
  std::string problem = MoveAll(set.root, aside, SaveFiles(set, states), before);
  if (problem.empty()) {
    problem = MoveAll(incoming, set.root, arriving, placed);
  }
  if (problem.empty()) {
    if (set.kind == "switch") {
      fs::remove(set.root / "save.sync", ec);  // what NX2Apple's cloud saves last agreed on no longer holds
    }
    return {};
  }
  for (const fs::path& file : placed) {
    fs::remove(set.root / file, ec);
  }
  std::vector<fs::path> back;
  const std::string worse = MoveAll(aside, set.root, before, back);
  return "The saves could not be put in place (" + problem + "). " +
      (worse.empty() ? "The ones from before are back." : "Some from before are still set aside (" + worse + ").");
}

std::string SavesFingerprint(const std::vector<ArchiveEntry>& entries) {
  std::vector<const ArchiveEntry*> sorted;
  for (const ArchiveEntry& entry : entries) {
    sorted.push_back(&entry);
  }
  std::ranges::sort(sorted, {}, [](const ArchiveEntry* entry) { return entry->name; });
  CC_SHA256_CTX all;
  CC_SHA256_Init(&all);
  for (const ArchiveEntry* entry : sorted) {
    std::vector<uint8_t> data = entry->data;
    if (!entry->file.empty()) {
      const File file(entry->file);
      if (!file.IsOpen()) {
        return {};
      }
      data = file.Read(0, size_t(file.Size()));
      if (data.size() != file.Size()) {
        return {};
      }
    }
    const std::string head = std::format("{}\n{}\n", entry->name, data.size());
    CC_SHA256_Update(&all, head.data(), CC_LONG(head.size()));
    CC_SHA256_Update(&all, data.data(), CC_LONG(data.size()));
  }
  uint8_t digest[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256_Final(digest, &all);
  std::string text;
  for (const uint8_t byte : digest) {
    text += std::format("{:02x}", byte);
  }
  return text;
}

}  // namespace xenith
