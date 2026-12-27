#include "shader_files.h"

#include <sys/stat.h>

#include <algorithm>
#include <format>
#include <fstream>
#include <map>
#include <mutex>
#include <sstream>
#include <unordered_set>

#include "sync_rules.h"

namespace xenith {

namespace fs = std::filesystem;

namespace {

std::string Lower(std::string text) {
  std::ranges::transform(text, text.begin(), [](unsigned char c) { return char(std::tolower(c)); });
  return text;
}

// Where an emulator keeps them. `below` is looked through with its folders; `file` says whose a file is and whether it
// was recorded. Both get lower-case names.
struct Place {
  const char* kind;
  bool library;
  const char* below;  // "*" stands for the game's number
  bool (*file)(const std::string& inside, const std::string& id);  // the path below `below`
};
bool ByName(const std::string& inside, const std::string& id) {
  const std::string name = inside.substr(inside.rfind('/') + 1);
  return name.starts_with(id) && (name.size() == id.size() || !std::isalnum((unsigned char)name[id.size()]));
}
const Place kPlaces[] = {
    {"xbox360", true, "Application Support/xenia/cache/shaders/shareable", ByName},
    {"wiiu", true, "Application Support", [](const std::string& inside, const std::string& id) { return inside.find("shadercache/transferable/") != std::string::npos && ByName(inside, id); }},
    {"wii", false, "Cache", [](const std::string& inside, const std::string& id) { return inside == id + ".uidcache"; }},
    {"psp", true, "Caches", [](const std::string& inside, const std::string& id) { return inside.find('/') == std::string::npos && inside.ends_with("shadercache") && ByName(inside, id); }},
    {"psp", false, "SYSTEM/CACHE", [](const std::string& inside, const std::string& id) { return inside.ends_with("shadercache") && ByName(inside, id); }},
    {"switch", false, "games/*/cache/shader", [](const std::string& inside, const std::string&) { return inside.starts_with("guest.") || inside.starts_with("shared."); }},
    {"vita", false, "cache/shaders/*", [](const std::string&, const std::string&) { return true; }},
    {"retro", false, "Saves/3ds/shaders", ByName},
};

struct Found {
  std::string name;  // in the archive
  fs::path file;
};
struct Root {
  std::string name;
  fs::path folder;
  std::function<bool(const std::string&)> takes;  // a lower-case path below the folder
};

std::vector<Root> RootsOf(const ShaderPlaces& places) {
  if (places.kind == "port") {
    return {{"port", places.documents, [](const std::string& inside) {
      const fs::path path(inside);
      return path.parent_path().filename() == "shareable" && path.extension() != ".sync";
    }}};
  }
  if (places.kind == "native-switch") {
    return {{"switch", places.documents, [](const std::string& inside) { return inside == "pso_user.tsv"; }}};
  }
  std::vector<Root> all;
  const std::string id = Lower(places.id);
  if (id.size() < 4 || id.find_first_of("/.") != std::string::npos) {
    return all;
  }
  for (const Place& place : kPlaces) {
    if (places.kind != place.kind) {
      continue;
    }
    fs::path folder = place.library ? places.library : places.documents;
    std::error_code ec;
    for (const fs::path& part : fs::path(place.below)) {
      if (part != "*") {
        folder /= part;
        continue;
      }
      fs::path own = folder / (place.kind == std::string("switch") ? id : places.id);  // as the emulator writes it
      for (const auto& one : fs::directory_iterator(folder, ec)) {
        own = Lower(one.path().filename().string()) == id ? one.path() : own;
      }
      folder = own;
    }
    all.push_back({std::string(place.kind) + (place.library ? "-library" : ""), folder, [&place, id](const std::string& inside) { return place.file(inside, id); }});
  }
  return all;
}

std::vector<uint8_t> Union(const std::vector<uint8_t>& here, const std::vector<uint8_t>& other) {  // lists with a line for each
  std::unordered_set<std::string> lines;
  std::string line;
  std::istringstream mine(std::string(here.begin(), here.end()));
  while (std::getline(mine, line)) {
    lines.insert(line);
  }
  std::vector<uint8_t> all = here;
  std::istringstream theirs(std::string(other.begin(), other.end()));
  while (std::getline(theirs, line)) {
    if (theirs.eof() || line.empty() || !lines.insert(line).second) {  // the last line has its end, or it was cut
      continue;
    }
    if (!all.empty() && all.back() != '\n') {
      all.push_back('\n');
    }
    all.insert(all.end(), line.begin(), line.end());
    all.push_back('\n');
  }
  return all;
}

uint64_t Mixed(uint64_t print, const void* data, size_t size) {
  const auto* bytes = static_cast<const uint8_t*>(data);
  for (size_t i = 0; i < size; ++i) {
    print = (print ^ bytes[i]) * 1099511628211u;
  }
  return print;
}

uint64_t PrintOf(const fs::path& file, uint64_t size) {
  struct Known {
    uint64_t size;
    timespec changed;
    uint64_t print;
  };
  static std::mutex lock;
  static std::map<std::string, Known> known;
  struct stat info {};
  if (stat(file.c_str(), &info) != 0) {
    return 0;
  }
  {
    std::lock_guard guard(lock);
    if (const auto at = known.find(file.string()); at != known.end() && at->second.size == size && at->second.changed.tv_sec == info.st_mtimespec.tv_sec &&
                                                   at->second.changed.tv_nsec == info.st_mtimespec.tv_nsec) {
      return at->second.print;
    }
  }
  const std::vector<uint8_t> data = ReadWhole(file);
  uint64_t print = StorePrint(data);
  if (!print && file.filename() == "pso_user.tsv") {  // its lines, in any order
    std::istringstream lines(std::string(data.begin(), data.end()));
    for (std::string line; std::getline(lines, line);) {
      print += Mixed(1469598103934665603u, line.data(), line.size());
    }
  }
  print = print ? print : Mixed(1469598103934665603u, data.data(), data.size());
  std::lock_guard guard(lock);
  known[file.string()] = {size, info.st_mtimespec, print};
  return print;
}

}  // namespace

std::string Number3DS(const fs::path& game) {
  std::ifstream in(game, std::ios::binary);
  uint8_t head[0x120] = {};
  if (!in.read(reinterpret_cast<char*>(head), sizeof head)) {
    return {};
  }
  const std::string magic(head + 0x100, head + 0x104);
  const size_t at = magic == "NCSD" ? 0x108 : magic == "NCCH" ? 0x118 : 0;
  uint64_t number = 0;
  for (int i = 7; at && i >= 0; --i) {
    number = number << 8 | head[at + size_t(i)];
  }
  return number ? std::format("{:016X}", number) : "";
}

std::vector<ArchiveEntry> ShaderEntries(const ShaderPlaces& places) {
  std::vector<ArchiveEntry> all;
  for (const Root& root : RootsOf(places)) {
    std::error_code ec;
    if (places.kind == "native-switch") {  // its folder is large: only the one file is asked for
      if (fs::is_regular_file(root.folder / "pso_user.tsv", ec) && fs::file_size(root.folder / "pso_user.tsv", ec) > 0) {
        all.push_back({root.name + "/pso_user.tsv", {}, root.folder / "pso_user.tsv"});
      }
      continue;
    }
    for (auto at = fs::recursive_directory_iterator(root.folder, ec); !ec && at != fs::recursive_directory_iterator(); at.increment(ec)) {
      std::error_code gone;
      const std::string inside = at->path().lexically_relative(root.folder).string();
      if (at->is_regular_file(gone) && at->file_size(gone) > 0 && !gone && root.takes(Lower(inside))) {
        all.push_back({root.name + "/" + inside, {}, at->path()});
      }
    }
  }
  std::ranges::sort(all, {}, &ArchiveEntry::name);
  return all;
}

std::string ShaderPrint(const std::vector<ArchiveEntry>& entries) {
  uint64_t bytes = 0, print = 1469598103934665603u;
  for (const ArchiveEntry& entry : entries) {
    std::error_code ec;
    const uint64_t size = fs::file_size(entry.file, ec);
    if (ec) {
      continue;
    }
    bytes += size;
    const uint64_t one = PrintOf(entry.file, size);
    print = Mixed(Mixed(print, entry.name.data(), entry.name.size()), &one, sizeof one);
  }
  return bytes ? std::format("{} {:016x}", bytes, print) : "";
}

uint64_t ShaderBytes(const std::string& print) { return print.empty() ? 0 : std::strtoull(print.c_str(), nullptr, 10); }

ShadersPut PutShaders(const fs::path& archive, const ShaderPlaces& places, const fs::path& staging, const std::function<bool(const std::function<void()>&)>& idle) {
  ShadersPut result;
  std::error_code ec;
  fs::remove_all(staging, ec);
  fs::create_directories(staging, ec);
  const std::vector<Root> roots = RootsOf(places);
  std::vector<std::pair<fs::path, fs::path>> files;  // unpacked, and where it belongs
  result.problem = ReadArchive(archive, [&](const std::string& name) -> fs::path {
    const size_t slash = name.find('/');
    const fs::path inside = slash == std::string::npos ? fs::path() : fs::path(name.substr(slash + 1));
    const bool plain = !inside.empty() && inside.is_relative() && std::ranges::none_of(inside, [](const fs::path& part) { return part == ".." || part == "." || part.empty(); });
    for (const Root& root : roots) {
      if (plain && name.substr(0, slash) == root.name && root.takes(Lower(inside.string()))) {  // only what would be sent from here
        files.emplace_back(staging / std::to_string(files.size()), root.folder / inside);
        return files.back().first;
      }
    }
    return {};
  });
  for (const auto& [from, to] : files) {
    if (!result.problem.empty() || result.later) {
      break;
    }
    if (!fs::exists(from, ec)) {
      continue;
    }
    const bool list = to.filename() == "pso_user.tsv", exists = fs::exists(to, ec);
    const std::vector<uint8_t> here = exists ? ReadWhole(to) : std::vector<uint8_t>();
    if (exists && !here.empty()) {
      const std::vector<uint8_t> incoming = ReadWhole(from);
      const StoreMerge merge = list ? StoreMerge{} : MergeStore(here, incoming);
      const std::vector<uint8_t> all = list ? Union(here, incoming) : merge.merged;
      if (all.size() <= here.size()) {
        continue;  // nothing new, or a kind that cannot be merged: this phone's stays
      }
      std::ofstream(from, std::ios::binary | std::ios::trunc).write(reinterpret_cast<const char*>(all.data()), std::streamsize(all.size()));
      if (fs::file_size(from, ec) != all.size()) {
        result.problem = "This phone could not write the shaders.";
        break;
      }
    }
    bool put = false;
    const bool ran = idle([&] {
      std::error_code gone;
      const uint64_t size = fs::exists(to, gone) ? fs::file_size(to, gone) : 0;
      if (size == here.size()) {  // nobody has written to it since it was read
        fs::create_directories(to.parent_path(), gone);
        fs::rename(from, to, gone);
        put = !gone;
      }
    });
    result.later = !ran;
    result.files += put;
  }
  fs::remove_all(staging, ec);
  return result;
}

}  // namespace xenith
