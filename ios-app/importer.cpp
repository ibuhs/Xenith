#include "importer.h"

#include <copyfile.h>
#include <sys/clonefile.h>

#include <cerrno>
#include <format>
#include <system_error>

#include "disc_image.h"

namespace xenith {

namespace fs = std::filesystem;

namespace {

std::string Lower(std::string text) {
  std::ranges::transform(text, text.begin(), [](unsigned char c) { return char(std::tolower(c)); });
  return text;
}

bool SameFile(const fs::path& a, const fs::path& b) {
  std::error_code ec;
  return fs::equivalent(a, b, ec) && !ec;
}

bool IsInside(const fs::path& file, const fs::path& folder) {
  std::error_code ec;
  const std::string inner = fs::weakly_canonical(file, ec).string();
  const std::string outer = fs::weakly_canonical(folder, ec).string();
  return !outer.empty() && inner.starts_with(outer + "/");
}

// A file inside the folder of a game that has it already is not offered again.
void AddStep(Plan& plan, Step step, const fs::path& own) {
  std::error_code ec;
  if (!fs::is_symlink(step.target, ec) && SameFile(step.source, step.target)) {
    return;
  }
  step.move = step.whole && !step.folder && IsInside(step.source, own);
  plan.steps.push_back(std::move(step));
}

DiscMatch Match(const std::vector<Game>& games, const std::string& name, const DiscImage& image) {
  const auto identity = image.Identify();
  if (!identity) {
    return {.note = name + " is an Xbox disc image, but has no Xbox 360 game Xenith can read."};
  }
  const auto known = [&](const Game& game, const Disc& disc) {
    return disc.media == identity->media &&
           identity->title == (disc.title.empty() ? game.title_id : disc.title) &&
           identity->version == (disc.version.empty() ? game.version : disc.version);
  };
  auto game = std::ranges::find_if(games, [&](const Game& g) {
    return std::ranges::any_of(g.discs, [&](const Disc& disc) { return known(g, disc); });
  });
  if (game == games.end()) {
    game = std::ranges::find(games, identity->title, &Game::title_id);
  }
  if (game == games.end()) {
    return {.note = std::format("{} is not one of Xenith's games (title {}).", name, identity->title), .other_game = true};
  }
  const auto disc = std::ranges::find_if(game->discs, [&](const Disc& d) { return known(*game, d); });
  if (disc == game->discs.end()) {
    return {.note = std::format("{} is another release of {} (version {}, media {}). Xenith runs version {}.",
                                name, game->title, identity->version, identity->media, game->version)};
  }
  if (image.Sha256(*image.Find("default.xex")) != disc->sha256) {
    return {.note = std::format("{} is {}, but its program is modified or damaged. Use an unmodified copy.",
                                name, game->title)};
  }
  return {&*game, disc->number, {}};
}

void PlanDisc(Plan& plan, const std::vector<Game>& games, const fs::path& folder, const fs::path& file,
              const DiscImage& image, const fs::path& own) {
  const std::string name = file.filename().string();
  const DiscMatch match = Match(games, name, image);
  if (!match.game) {
    plan.notes.push_back(match.note);
    return;
  }
  const Game* game = match.game;
  std::error_code ec;
  const fs::path home = GameFolder(folder, *game);
  bool useful = match.disc == game->play_disc;
  if (useful) {
    AddStep(plan, {.game = game, .source = file, .target = home / game->image, .label = "Game disc",
                   .size = fs::file_size(file, ec)}, own);
  }
  for (const Package& package : game->packages) {
    if (package.disc != match.disc) {
      continue;
    }
    useful = true;
    if (package.whole) {
      AddStep(plan, {.game = game, .source = file, .target = home / package.save_as,
                     .label = std::format("Disc {}", package.disc), .size = fs::file_size(file, ec)}, own);
      continue;
    }
    const auto entry = image.Find(package.path);
    if (!entry || entry->size != package.size) {
      plan.notes.push_back(std::format("{} lacks the install files {} needs. The image may be cut short.",
                                       name, game->title));
      return;
    }
    if (!package.installed.empty() && fs::is_directory(home / package.installed, ec)) {
      continue;
    }
    AddStep(plan, {.game = game, .source = file, .target = home / package.save_as,
                   .label = "Install files", .offset = entry->offset, .size = entry->size,
                   .whole = false}, own);
  }
  if (!useful) {
    plan.notes.push_back(std::format("{} is disc {} of {}, which is not needed.", name, match.disc,
                                     game->title));
  }
}

// `quiet` leaves out files that have nothing to do with a game, for a folder with other things in it.
void PlanFile(Plan& plan, const std::vector<Game>& games, const fs::path& folder, const fs::path& path,
              const fs::path& own, bool quiet) {
  const std::string name = path.filename().string();
  const File file(path);
  if (!file.IsOpen()) {
    plan.notes.push_back(name + " could not be opened.");
    return;
  }
  for (const Game& game : games) {
    for (const Package& package : game.packages) {
      if (!package.whole && Lower(name) == Lower(fs::path(package.save_as).filename().string()) && file.Size() == package.size) {
        AddStep(plan, {.game = &game, .source = path, .target = GameFolder(folder, game) / package.save_as,
                       .label = "Install files", .size = file.Size()}, own);
        return;
      }
    }
  }
  if (const DiscImage image(file); image.IsValid()) {
    PlanDisc(plan, games, folder, path, image, own);
    return;
  }
  if (quiet) {
    return;
  }
  const std::string extension = Lower(path.extension().string());
  if (extension == ".7z" || extension == ".zip" || extension == ".rar") {
    plan.notes.push_back(name + " is a compressed archive. Unpack it first, then import the .iso in it.");
  } else {
    plan.notes.push_back(name + " is not an Xbox 360 disc image.");
  }
}

std::string Failure(const std::string& what) {
  if (errno == ENOSPC) {
    return "There is not enough free space.";
  }
  return std::format("{}: {}.", what, std::strerror(errno));
}

std::string CopyBytes(const Step& step, const fs::path& temporary,
                      const std::function<bool(uint64_t)>& progress) {
  const File source(step.source);
  if (!source.IsOpen()) {
    return Failure("The file could not be opened");
  }
  const int target = open(temporary.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (target < 0) {
    return Failure("The copy could not be written");
  }
  // Several gigabytes pass through: keep them out of the file cache.
  fcntl(source.Descriptor(), F_NOCACHE, 1);
  fcntl(target, F_NOCACHE, 1);
  std::vector<uint8_t> block(4 << 20);
  std::string error;
  for (uint64_t done = 0; done < step.size && error.empty();) {
    const size_t wanted = size_t(std::min<uint64_t>(block.size(), step.size - done));
    const ssize_t got = pread(source.Descriptor(), block.data(), wanted, off_t(step.offset + done));
    if (got <= 0) {
      error = got < 0 ? Failure("The file could not be read") : "The file ended early.";
      break;
    }
    for (ssize_t written = 0; written < got;) {
      const ssize_t count = write(target, block.data() + written, size_t(got - written));
      if (count < 0) {
        error = Failure("The copy could not be written");
        break;
      }
      written += count;
    }
    done += uint64_t(got);
    if (error.empty() && !progress(done)) {
      error = kStopped;
    }
  }
  if (close(target) != 0 && error.empty()) {
    error = Failure("The copy could not be written");
  }
  return error;
}

uint64_t FolderSize(const fs::path& folder) {
  uint64_t size = 0;
  std::error_code ec;
  for (const auto& file : fs::recursive_directory_iterator(folder, ec)) {
    if (file.is_regular_file(ec)) {
      size += file.file_size(ec);
    }
  }
  return size;
}

}  // namespace

fs::path GameFolder(const fs::path& games, const Game& game) { return games / game.id; }

namespace {

bool HasPackage(const fs::path& home, const Package& package) {
  std::error_code ec;
  if (!package.installed.empty() && fs::is_directory(home / package.installed, ec)) {
    return true;
  }
  return fs::is_regular_file(home / package.save_as, ec) &&
         (package.whole || fs::file_size(home / package.save_as, ec) == package.size);
}

}  // namespace

bool HasDisc(const fs::path& games, const Game& game, int disc) {
  std::error_code ec;
  const fs::path home = GameFolder(games, game);
  if (disc == game.play_disc && !fs::is_regular_file(home / game.image, ec)) {
    return false;
  }
  return std::ranges::all_of(game.packages, [&](const Package& package) {
    return package.disc != disc || HasPackage(home, package);
  });
}

bool IsOptional(const Game& game, int disc) {
  return disc != game.play_disc && std::ranges::none_of(game.packages, [&](const Package& package) {
    return package.disc == disc && !package.optional;
  });
}

std::vector<Missing> MissingParts(const fs::path& games, const Game& game) {
  std::vector<Missing> missing;
  std::error_code ec;
  const fs::path home = GameFolder(games, game);
  for (const Disc& disc : game.discs) {
    if (IsOptional(game, disc.number) || HasDisc(games, game, disc.number)) {
      continue;
    }
    const bool play = disc.number == game.play_disc;
    missing.push_back({game.discs.size() == 1 ? "Game disc"
                       : play ? std::format("Disc {} (the play disc)", disc.number)
                              : std::format("Disc {} (install files)", disc.number),
                       disc.number, play && fs::is_symlink(home / game.image, ec)});
  }
  return missing;
}

DiscMatch MatchDisc(const std::vector<Game>& games, const fs::path& path) {
  const std::string name = path.filename().string();
  const File file(path);
  if (!file.IsOpen()) {
    return {.note = name + " could not be opened."};
  }
  const DiscImage image(file);
  return image.IsValid() ? Match(games, name, image)
                         : DiscMatch{.note = name + " is not an Xbox 360 disc image."};
}

uint64_t Plan::Bytes() const {
  uint64_t bytes = 0;
  for (const Step& step : steps) {
    bytes += step.size;
  }
  return bytes;
}

Plan PlanImport(const std::vector<Game>& games, const fs::path& folder, const fs::path& picked,
                const fs::path& own) {
  Plan plan;
  std::error_code ec;
  if (!fs::is_directory(picked, ec)) {
    PlanFile(plan, games, folder, picked, own, false);
    return plan;
  }
  std::vector<fs::path> files;
  for (const auto& file : fs::directory_iterator(picked, ec)) {
    if (file.is_regular_file(ec) && file.file_size(ec) > (1u << 20) &&
        !file.path().filename().string().starts_with(".")) {
      files.push_back(file.path());
    }
  }
  std::ranges::sort(files);
  for (const fs::path& file : files) {
    PlanFile(plan, games, folder, file, own, true);
  }
  // The saves of a separate app, next to its disc.
  const bool one_game = !plan.steps.empty() &&
                        std::ranges::all_of(plan.steps, [&](const Step& step) {
                          return step.game == plan.steps.front().game;
                        });
  if (const fs::path saves = picked / "user"; one_game && fs::is_directory(saves, ec)) {
    const Game& game = *plan.steps.front().game;
    const fs::path target = GameFolder(folder, game) / "user";
    if (fs::exists(target, ec)) {
      plan.notes.push_back(std::format("Xenith already has saves for {}, so the ones in this folder were "
                                       "left out.", game.title));
    } else {
      plan.steps.push_back({.game = &game, .source = saves, .target = target, .label = "Saves",
                            .size = FolderSize(saves), .folder = true});
    }
  }
  if (plan.steps.empty() && plan.notes.empty()) {
    plan.notes.push_back(picked.filename().string() + " has no game Xenith can use.");
  }
  return plan;
}

std::string RunStep(const Step& step, const std::function<bool(uint64_t)>& progress) {
  std::error_code ec;
  fs::create_directories(step.target.parent_path(), ec);
  const fs::path temporary = step.target.string() + ".importing";
  fs::remove_all(temporary, ec);

  std::string error;
  if (step.move) {
    fs::rename(step.source, temporary, ec);
    error = ec ? "The file could not be moved: " + ec.message() + "." : "";
  } else if (step.folder) {
    if (copyfile(step.source.c_str(), temporary.c_str(), nullptr,
                 COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE) != 0) {
      error = Failure("The saves could not be copied");
    }
  } else if (!step.whole || clonefile(step.source.c_str(), temporary.c_str(), 0) != 0) {
    // On the same storage a clone is made at once and shares the original's space. A part of an
    // image, or a file from elsewhere, is copied.
    const fs::space_info space = fs::space(step.target.parent_path(), ec);
    if (!ec && space.available < step.size + (512u << 20)) {
      error = "There is not enough free space.";
    } else {
      error = CopyBytes(step, temporary, progress);
    }
  }
  if (error.empty()) {
    fs::remove_all(step.target, ec);
    fs::rename(temporary, step.target, ec);
    if (ec) {
      error = "The copy could not be finished: " + ec.message() + ".";
    }
  }
  if (!error.empty()) {
    fs::remove_all(temporary, ec);
    return error;
  }
  progress(step.size);
  return {};
}

}  // namespace xenith
