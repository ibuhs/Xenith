#include "game_files.h"

#include <fcntl.h>

#include <algorithm>
#include <chrono>
#include <random>
#include <system_error>

#include "disc_image.h"

namespace xenith {

namespace fs = std::filesystem;

namespace {

// Files only, without following links.
uint64_t SizeOf(const fs::path& path, const std::function<bool(const fs::path&)>& counts = nullptr) {
  std::error_code ec;
  const fs::file_status status = fs::symlink_status(path, ec);
  if (fs::is_regular_file(status)) {
    return fs::file_size(path, ec);
  }
  uint64_t size = 0;
  if (fs::is_directory(status)) {
    for (auto at = fs::recursive_directory_iterator(path, ec); !ec && at != fs::recursive_directory_iterator();
         at.increment(ec)) {
      std::error_code gone;
      if (fs::is_regular_file(at->symlink_status(gone)) && (!counts || counts(at->path()))) {
        size += at->file_size(gone);
      }
    }
  }
  return size;
}

void Link(const fs::path& target, const fs::path& source) {
  std::error_code ec;
  const fs::file_status status = fs::symlink_status(target, ec);
  if (fs::is_regular_file(status)) {
    return;  // imported
  }
  if (fs::is_symlink(status)) {
    if (fs::read_symlink(target, ec) == source) {
      return;
    }
    fs::remove(target, ec);
  }
  fs::create_directories(target.parent_path(), ec);
  fs::create_symlink(source, target, ec);
}

}  // namespace

void UpdateLinks(const std::vector<Game>& games, const fs::path& folder, const std::vector<LinkedDisc>& found,
                 bool complete) {
  for (const Game& game : games) {
    const fs::path home = GameFolder(folder, game);
    const auto update = [&](const std::string& name, int disc) {
      const auto match = std::ranges::find_if(
          found, [&](const LinkedDisc& linked) { return linked.game == &game && linked.disc == disc; });
      std::error_code ec;
      if (match != found.end()) {
        Link(home / name, match->path);
      } else if (complete && fs::is_symlink(home / name, ec)) {
        fs::remove(home / name, ec);
      }
    };
    update(game.image, game.play_disc);
    for (const Package& package : game.packages) {
      if (package.whole) {
        update(package.save_as, package.disc);
      }
    }
  }
}

bool IsInstalledContent(const fs::path& inside_user) {
  // <profile>/<title>/00000002/... and <profile>/<title>/Headers/00000002/...
  return std::ranges::find(inside_user, fs::path("00000002")) != inside_user.end();
}

Usage MeasureGame(const fs::path& games, const Game& game, const fs::path& caches) {
  Usage usage;
  std::error_code ec;
  const fs::path home = GameFolder(games, game), user = home / "user";
  usage.linked = fs::is_symlink(home / game.image, ec);
  usage.discs = SizeOf(home / game.image);
  for (const Package& package : game.packages) {
    usage.discs += SizeOf(home / package.save_as);
  }
  usage.installed = SizeOf(user, [&](const fs::path& file) { return IsInstalledContent(file.lexically_relative(user)); });
  usage.shaders = SizeOf(caches);
  usage.saves = SizeOf(home) - usage.discs - usage.installed;
  return usage;
}

std::vector<fs::path> DiscFiles(const fs::path& games, const Game& game) {
  std::vector<fs::path> found;
  const fs::path home = GameFolder(games, game);
  const auto add = [&](const fs::path& file) {
    std::error_code ec;
    if (!fs::is_symlink(file, ec) && fs::is_regular_file(file, ec)) {
      found.push_back(file);
    }
  };
  if (!game.image.empty()) {
    add(home / game.image);
  }
  for (const Package& package : game.packages) {
    add(home / package.save_as);
  }
  return found;
}

void RemoveDiscs(const fs::path& games, const Game& game) {
  std::error_code ec;
  const fs::path home = GameFolder(games, game);
  fs::remove(home / game.image, ec);
  for (const Package& package : game.packages) {
    fs::remove(home / package.save_as, ec);
    if (!package.installed.empty()) {
      const fs::path installed = home / package.installed;
      fs::remove_all(installed, ec);
      // What the runtime noted about it, next to it.
      const fs::path headers = installed.parent_path().parent_path() / "Headers" / installed.parent_path().filename();
      for (const char* ending : {".header", ".package.toml"}) {
        fs::remove(headers / (installed.filename().string() + ending), ec);
      }
    }
  }
}

ReadSpeed MeasureReading(const fs::path& path) {
  using Clock = std::chrono::steady_clock;
  const auto since = [](Clock::time_point start) {
    return std::chrono::duration<double>(Clock::now() - start).count();
  };
  const File file(path);
  constexpr uint64_t kBlock = 1 << 20, kRow = 96 * kBlock;
  if (!file.IsOpen() || file.Size() < 4 * kRow) {
    return {};
  }
  fcntl(file.Descriptor(), F_NOCACHE, 1);
  ReadSpeed speed;
  std::mt19937_64 random(std::random_device{}());
  const uint64_t start = random() % ((file.Size() - kRow) / kBlock) * kBlock;
  auto time = Clock::now();
  for (uint64_t done = 0; done < kRow; done += kBlock) {
    if (file.Read(start + done, kBlock).empty()) {
      return {};
    }
    if (since(time) > 10) {
      speed.in_a_row = double(done + kBlock) / since(time);
      break;
    }
  }
  if (speed.in_a_row == 0) {
    speed.in_a_row = double(kRow) / since(time);
  }
  constexpr int kJumps = 48;
  time = Clock::now();
  for (int i = 0; i < kJumps; ++i) {
    if (file.Read(random() % (file.Size() / 65536 - 1) * 65536, 65536).empty()) {
      return {};
    }
  }
  speed.jump = since(time) / kJumps;
  return speed;
}

}  // namespace xenith
