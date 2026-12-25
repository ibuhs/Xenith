#include "gallery_store.h"

#include <sys/stat.h>

#include <algorithm>
#include <cctype>
#include <fstream>

namespace fs = std::filesystem;

namespace xenith {

namespace {

constexpr const char* kNote = ".xenith-game";  // the game's id, then its title

std::string Lower(std::string text) {
  std::ranges::transform(text, text.begin(), [](unsigned char c) { return char(std::tolower(c)); });
  return text;
}

bool IsPicture(const fs::path& file) {
  const std::string kind = Lower(file.extension().string());
  return kind == ".png" || kind == ".heic" || kind == ".jpg" || kind == ".jpeg";
}
bool IsClip(const fs::path& file) {
  const std::string kind = Lower(file.extension().string());
  return kind == ".mp4" || kind == ".mov";
}

// A name every file system takes, and Files shows well.
std::string FolderName(const std::string& title) {
  std::string name;
  for (const char c : title) {
    if (c == '/' || c == '\\' || c == ':') {
      name += name.empty() || name.back() != ' ' ? " " : "";
    } else if ((unsigned char)(c) >= 32) {
      if (c != ' ' || name.empty() || name.back() != ' ') {
        name += c;
      }
    }
  }
  while (!name.empty() && (name.back() == ' ' || name.back() == '.')) {
    name.pop_back();
  }
  while (!name.empty() && (name.front() == ' ' || name.front() == '.')) {
    name.erase(name.begin());
  }
  if (name.size() > 120) {  // a name has 255 bytes; never cut a letter in the middle
    size_t end = 120;
    while (end > 0 && ((unsigned char)(name[end]) & 0xC0) == 0x80) {
      --end;
    }
    name.resize(end);
  }
  return name.empty() ? "Game" : name;
}

bool ReadNote(const fs::path& folder, std::string& id, std::string& title) {
  std::ifstream note(folder / kNote);
  return bool(std::getline(note, id)) && !id.empty() && bool(std::getline(note, title));
}

bool Facts(const fs::path& file, Shot& shot) {
  struct stat facts;
  if (stat(file.c_str(), &facts) != 0 || !S_ISREG(facts.st_mode) || facts.st_size == 0) {
    return false;
  }
  shot.file = file;
  shot.size = uint64_t(facts.st_size);
#if __APPLE__
  shot.when = double(facts.st_birthtimespec.tv_sec) + double(facts.st_birthtimespec.tv_nsec) / 1e9;
#else
  shot.when = double(facts.st_mtime);
#endif
  shot.clip = IsClip(file);
  shot.moments = shot.clip && stat(MomentsOf(file).c_str(), &facts) == 0;
  return true;
}

void Order(GameShots& game) {
  std::ranges::sort(game.shots, [](const Shot& a, const Shot& b) { return a.when != b.when ? a.when > b.when : a.file > b.file; });
  game.size = 0;
  for (const Shot& shot : game.shots) {
    game.size += shot.size;
  }
}

void OrderAll(std::vector<GameShots>& all) {
  std::ranges::stable_sort(all, [](const GameShots& a, const GameShots& b) { return a.shots.front().when > b.shots.front().when; });
}

}  // namespace

fs::path MomentsOf(const fs::path& clip) { return clip.parent_path() / ("." + clip.filename().string() + ".moments"); }

fs::path NewShot(const fs::path& gallery, const std::string& id, const std::string& title, const std::string& stamp,
                 const std::string& extension) {
  std::error_code ec;
  const std::string name = FolderName(title);
  for (int number = 1; number < 100; ++number) {  // the same title can be a native port and an emulated game
    const fs::path folder = gallery / (number == 1 ? name : name + " (" + std::to_string(number) + ")");
    std::string known, before;
    const bool noted = ReadNote(folder, known, before);
    if (noted && known != id) {
      continue;
    }
    fs::create_directories(folder, ec);
    if (!noted) {
      std::string line = title;
      std::ranges::replace(line, '\n', ' ');
      std::ofstream(folder / kNote) << id << "\n" << line << "\n";
    }
    if (!fs::is_directory(folder, ec)) {
      return {};
    }
    fs::path file = folder / (stamp + "." + extension);
    for (int again = 2; fs::exists(file, ec) && again < 1000; ++again) {
      file = folder / (stamp + " " + std::to_string(again) + "." + extension);
    }
    return file;
  }
  return {};
}

std::vector<GameShots> ReadGallery(const fs::path& gallery) {
  std::vector<GameShots> all;
  std::error_code ec;
  for (const auto& folder : fs::directory_iterator(gallery, ec)) {
    if (!folder.is_directory(ec)) {
      continue;
    }
    GameShots game;
    if (!ReadNote(folder.path(), game.id, game.title)) {
      game.title = folder.path().filename().string();  // a folder the player made
      game.id = "folder:" + game.title;
    }
    std::error_code inside;
    for (const auto& file : fs::directory_iterator(folder.path(), inside)) {
      Shot shot;
      if (file.path().filename().string().front() != '.' && (IsPicture(file.path()) || IsClip(file.path())) && Facts(file.path(), shot)) {
        game.shots.push_back(std::move(shot));
      }
    }
    if (!game.shots.empty()) {
      Order(game);
      all.push_back(std::move(game));
    }
  }
  OrderAll(all);
  return all;
}

std::vector<Shot> PicturesOfEmulator(const fs::path& folder) {
  std::vector<Shot> found;
  std::error_code ec;
  auto walk = fs::recursive_directory_iterator(folder, fs::directory_options::skip_permission_denied, ec);
  for (; !ec && walk != fs::recursive_directory_iterator(); walk.increment(ec)) {
    std::error_code one;
    if (walk->is_directory(one)) {
      const std::string name = Lower(walk->path().filename().string());
      if (name == "screenshot" || name == "screenshots" || name == "snaps") {
        std::error_code inner;
        for (const auto& file : fs::recursive_directory_iterator(walk->path(), inner)) {
          Shot shot;
          if (IsPicture(file.path()) && Facts(file.path(), shot)) {
            shot.own = false;
            found.push_back(std::move(shot));
          }
        }
        walk.disable_recursion_pending();
      } else if (walk.depth() >= 3) {
        walk.disable_recursion_pending();
      }
    }
  }
  return found;
}

void AddShots(std::vector<GameShots>& all, const std::string& id, const std::string& title, std::vector<Shot> shots) {
  if (shots.empty()) {
    return;
  }
  auto game = std::ranges::find(all, id, &GameShots::id);
  if (game == all.end()) {
    game = all.insert(all.end(), GameShots{id, title, {}, 0});
  }
  std::ranges::move(shots, std::back_inserter(game->shots));
  Order(*game);
  OrderAll(all);
}

bool DeleteShot(const Shot& shot) {
  std::error_code ec;
  if (!shot.own || !fs::remove(shot.file, ec)) {
    return false;
  }
  fs::remove(MomentsOf(shot.file), ec);
  const fs::path folder = shot.file.parent_path();
  bool empty = true;
  for (const auto& left : fs::directory_iterator(folder, ec)) {
    empty = empty && left.path().filename() == kNote;
  }
  if (empty && !ec) {
    fs::remove(folder / kNote, ec);
    fs::remove(folder, ec);  // only when nothing is in it
  }
  return true;
}

}  // namespace xenith
