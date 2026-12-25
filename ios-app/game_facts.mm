#import "game_facts.h"

#include <sys/stat.h>

#include <map>
#include <mutex>

#import "dialogs.h"
#import "emulators.h"
#import "game_files.h"
#import "game_status.h"
#import "host.h"
#import "performance.h"
#import "play_time.h"
#import "switch_games.h"
#import "trophies.h"

namespace fs = std::filesystem;

namespace xenith {

namespace {

struct Measured {
  uint64_t size = 0;
  double since = 0;
  int cool = -1;
};
std::map<std::string, Measured> g_measured;  // main thread
bool g_done = false;

struct Files {
  std::string id;
  std::vector<fs::path> files;
  fs::path logs;  // of a native game
};

uint64_t SizeOf(const fs::path& path) {
  struct stat info {};
  if (lstat(path.c_str(), &info) != 0 || S_ISLNK(info.st_mode)) {
    return 0;  // a link plays from the linked folder
  }
  if (!S_ISDIR(info.st_mode)) {
    return uint64_t(info.st_blocks) * 512;  // what it takes here: a file that is only in the cloud takes nothing
  }
  uint64_t size = 0;
  std::error_code ec;
  for (fs::recursive_directory_iterator it(path, ec), end; !ec && it != end; it.increment(ec)) {
    if (struct stat one {}; lstat(it->path().c_str(), &one) == 0 && S_ISREG(one.st_mode)) {
      size += uint64_t(one.st_blocks) * 512;
    }
  }
  return size;
}

// From the play clock on this phone, else from what the game's renderer wrote into its last logs.
int Cool(const Files& game) {
  if (const int counted = RunsCool(game.id); counted >= 0) {
    return counted;
  }
  if (game.logs.empty()) {
    return -1;
  }
  double seconds = 0, hot = 0;
  int sessions = 0;
  for (const Performance& session : ReadPerformance(game.logs)) {
    seconds += session.seconds;
    hot += session.heat >= 2 ? session.seconds : 0;
    if (++sessions == 5) {
      break;
    }
  }
  return seconds < 600 ? -1 : hot < seconds * 0.2;
}

}  // namespace

std::vector<const Game*> LibraryGames() {
  std::vector<const Game*> all;
  for (const Game& game : Games()) {
    all.push_back(&game);
  }
  all.insert(all.end(), SwitchGames().begin(), SwitchGames().end());
  for (const Game* game : EmulatedGames()) {
    if (game->setup.empty()) {
      all.push_back(game);
    }
  }
  return all;
}

const Game* LibraryGame(const std::string& id) {
  for (const Game* game : LibraryGames()) {
    if (game->id == id) {
      return game;
    }
  }
  return nullptr;
}

bool GameIsReady(const Game& game) {
  return IsEmulated(game) || (IsSwitch(game) ? SwitchReady(game) : MissingParts(GamesFolder(), game).empty());
}

std::vector<fs::path> GameFiles(const Game& game) {
  if (IsEmulated(game)) {
    std::vector<fs::path> files = EmulatedGameFiles(game);
    const std::string own = DocumentsFolder().string() + "/";
    std::erase_if(files, [&](const fs::path& file) { return !file.string().starts_with(own) || file.string().starts_with(GamesFolder().string() + "/"); });
    return files;
  }
  return IsSwitch(game) ? SwitchExportFiles(game) : DiscFiles(GamesFolder(), game);
}

std::string RemoveGameFiles(const Game& game) {
  Log("offload " + game.id);
  if (IsEmulated(game)) {
    const std::string problem = DeleteEmulatedGame(game);
    ReloadEmulatedGames();
    return problem;
  }
  if (IsSwitch(game)) {
    RemoveSwitchData(game);
    ReloadSwitchGames();
  } else {
    RemoveDiscs(GamesFolder(), game);
  }
  return "";
}

std::vector<Facts> LibraryFacts() {
  std::map<std::string, std::pair<int, int>> trophies;
  for (const TrophySet& set : AllTrophies()) {
    trophies[set.game->id] = {set.got, int(set.all.size())};
  }
  NSSet<NSString*>* favourites = [NSSet setWithArray:[NSUserDefaults.standardUserDefaults stringArrayForKey:@"Favourites"] ?: @[]];
  std::vector<Facts> all;
  for (const Game* game : LibraryGames()) {
    const Journal journal = JournalOf(*game);
    Facts facts{.id = game->id, .genre = game->genre, .console = game->console};
    facts.ready = GameIsReady(*game);
    facts.played = PlayTime(*game);
    facts.sessions = PlaySessions(*game);
    facts.last = LastPlayed(*game).timeIntervalSince1970;
    facts.players = journal.players ?: game->players;
    facts.status = journal.status;
    facts.stars = journal.stars;
    facts.favourite = [favourites containsObject:Str(game->id)];
    if (const auto at = trophies.find(game->id); at != trophies.end()) {
      std::tie(facts.got, facts.all) = at->second;
    }
    if (const auto at = g_measured.find(game->id); at != g_measured.end()) {
      facts.size = at->second.size;
      facts.since = at->second.since;
      facts.cool = at->second.cool;
      facts.removable = facts.size > 0;
    }
    all.push_back(std::move(facts));
  }
  return all;
}

bool LibraryMeasured() { return g_done; }

void MeasureLibrary(void (^done)(void)) {
  // The lists come from the emulators, which answer on this thread; the sizes are read on another.
  auto games = std::make_shared<std::vector<Files>>();
  for (const Game* game : LibraryGames()) {
    games->push_back({game->id, GameFiles(*game), IsEmulated(*game) || IsSwitch(*game) ? fs::path() : GameFolder(GamesFolder(), *game) / "logs"});
  }
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    auto measured = std::make_shared<std::map<std::string, Measured>>();
    for (const Files& game : *games) {
      Measured& one = (*measured)[game.id];
      for (const fs::path& file : game.files) {
        one.size += SizeOf(file);
        struct stat info {};
        if (stat(file.c_str(), &info) == 0) {
          one.since = std::max(one.since, double(info.st_birthtimespec.tv_sec));
        }
      }
      one.cool = Cool(game);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      g_measured = *measured;
      g_done = true;
      if (done) {
        done();
      }
    });
  });
}

bool PhoneIsHot() { return NSProcessInfo.processInfo.thermalState >= NSProcessInfoThermalStateSerious; }

NSArray<NSString*>* SmartTabs() { return [NSUserDefaults.standardUserDefaults stringArrayForKey:@"SmartTabs"] ?: @[]; }

void SetSmartTab(const std::string& shelf, bool kept) {
  NSMutableArray<NSString*>* tabs = [SmartTabs() mutableCopy];
  [tabs removeObject:Str(shelf)];
  if (kept) {
    [tabs addObject:Str(shelf)];
  }
  [NSUserDefaults.standardUserDefaults setObject:tabs forKey:@"SmartTabs"];
}

}  // namespace xenith
