#import "switch_games.h"

#import <QuartzCore/QuartzCore.h>

#include <copyfile.h>
#include <dlfcn.h>
#include <signal.h>
#include <objc/runtime.h>

#include <algorithm>
#include <array>
#include <cctype>
#include <format>
#include <map>

#import "app_page.h"
#import "continue_row.h"
#import "dialogs.h"
#import "host.h"
#import "switch_pad.h"

namespace fs = std::filesystem;
using xenith::Game;

namespace {

struct State {
  bool ready = false;
  std::string text, icon, banner;
};

Class<XenithSwitchPart> g_part = nil;
std::map<std::string, Game> g_known;  // by title ID; entries are never removed, so their addresses hold
std::vector<const Game*> g_games;
std::map<std::string, State> g_states;
xenith::SwitchEvents g_events;
bool g_menu_open = false;
bool g_running = false;

// Both kinds of games answer these signals in their own way, and a Switch game leaves its answers behind.
constexpr std::array kSignals{SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE, SIGABRT, SIGALRM, SIGTERM, SIGINT, SIGHUP, SIGUSR2};
std::array<struct sigaction, kSignals.size()> g_signals;

// Read when the app starts, before anything uses Metal.
NSString* const kMetalFigures = @"SwitchMetalFigures";

fs::path Root() { return xenith::DocumentsFolder() / "Switch"; }

std::string Text(id value) { return [value isKindOfClass:NSString.class] ? [value UTF8String] : ""; }

const Game* Named(NSString* title_id) {
  const auto found = g_known.find(Text(title_id));
  return found == g_known.end() ? nullptr : &found->second;
}

void ReadGames() {
  g_games.clear();
  for (NSDictionary* entry in [g_part games]) {
    const std::string title_id = Text(entry[@"id"]);
    Game& game = g_known[title_id];
    game.id = "switch-" + title_id;
    std::ranges::transform(game.id, game.id.begin(), [](unsigned char c) { return char(std::tolower(c)); });
    game.console = Text(entry[@"console"]);
    game.title = Text(entry[@"title"]);
    game.title_id = title_id;
    game.genre = game.console == "switch2" ? "Nintendo Switch 2" : "Nintendo Switch";
    g_states[title_id] = {bool([entry[@"ready"] boolValue]), Text(entry[@"state"]), Text(entry[@"icon"]), Text(entry[@"banner"])};
    g_games.push_back(&game);
  }
}

// What the library shows of a game, and its pictures with the time they were written.
struct Shown {
  std::string game, pictures;
  bool operator==(const Shown&) const = default;
};
std::map<std::string, Shown> WhatIsShown() {
  const auto written = [](const std::string& path) {
    std::error_code ec;
    const auto time = fs::last_write_time(path, ec);
    return path + (ec ? "" : std::to_string(std::chrono::duration_cast<std::chrono::microseconds>(time.time_since_epoch()).count()));
  };
  std::map<std::string, Shown> all;
  for (const Game* game : g_games) {
    const State& state = g_states[game->title_id];
    all[game->id] = {game->title + "|" + game->console + (state.ready ? "|ready|" : "|") + state.text, written(state.icon) + "|" + written(state.banner)};
  }
  return all;
}
std::map<std::string, Shown> g_shown;  // when the library was last told

void NoteMetalFigures() {
  [NSUserDefaults.standardUserDefaults setBool:[g_part wantsMetalFigures] forKey:kMetalFigures];
}

bool IsTitleId(const std::string& name) {
  return name.size() == 16 && (name.starts_with("01") || name.starts_with("04")) &&
      std::ranges::all_of(name, [](unsigned char c) { return std::isxdigit(c); });
}

bool HasFiles(const fs::path& path) {
  std::error_code ec;
  if (!fs::is_directory(path, ec)) {
    return fs::exists(path, ec);
  }
  for (const auto& entry : fs::recursive_directory_iterator(path, ec)) {
    if (!entry.is_directory(ec)) {
      return true;
    }
  }
  return false;
}

// The title folders in a picked folder: the folder itself, NX2Apple's own folder, or its games folder.
std::vector<fs::path> TitleFolders(const fs::path& folder) {
  std::vector<fs::path> found;
  std::error_code ec;
  if (IsTitleId(folder.filename().string())) {
    return {folder};
  }
  for (const fs::path& place : {folder / "games", folder}) {
    for (const auto& entry : fs::directory_iterator(place, ec)) {
      if (entry.is_directory(ec) && IsTitleId(entry.path().filename().string())) {
        found.push_back(entry.path());
      }
    }
    if (!found.empty()) {
      break;
    }
  }
  return found;
}

}  // namespace

#pragma mark - Metal's figures

// NX2Apple's "Performance HUD" needs Metal's figures asked for before Metal starts, and then every layer shows
// them that does not say otherwise. The Switch games say so themselves; the Xbox 360 games' layers are told here.
@implementation CAMetalLayer (XenithFigures)
- (void)xenith_setDevice:(id<MTLDevice>)device {
  [self xenith_setDevice:device];
  if (@available(iOS 16.0, *)) {
    if (!g_running) {
      self.developerHUDProperties = @{@"mode" : @"disabled"};
    }
  }
}
@end

__attribute__((constructor)) static void AskForMetalFigures() {
  if ([NSUserDefaults.standardUserDefaults boolForKey:kMetalFigures] && !getenv("MTL_HUD_ENABLED")) {
    setenv("MTL_HUD_ENABLED", "1", 1);
    setenv("DM_HUD_PER_LAYER", "1", 1);
    method_exchangeImplementations(class_getInstanceMethod(CAMetalLayer.class, @selector(setDevice:)),
                                   class_getInstanceMethod(CAMetalLayer.class, @selector(xenith_setDevice:)));
  }
}

#pragma mark - What the part tells Xenith

@interface SwitchHost : NSObject <XenithSwitchHost>
@end

@implementation SwitchHost
- (void)switchGamesChanged {
  ReadGames();
  if (g_running) {
    return;  // the library looks again when the game has ended
  }
  // The part says this at the end of every game too: the library is not made again when it would look the same.
  auto now = WhatIsShown();
  if (now == g_shown) {
    return;
  }
  NSMutableSet<NSString*>* pictures = [NSMutableSet set];
  for (const auto& [game, shown] : now) {
    if (const auto before = g_shown.find(game); before == g_shown.end() || before->second.pictures != shown.pictures) {
      [pictures addObject:Str(game)];
    }
  }
  g_shown = std::move(now);
  xenith::Log("switch games changed, " + std::to_string(pictures.count) + " with another picture");
  [NSNotificationCenter.defaultCenter postNotificationName:xenith::SwitchGamesChanged object:pictures];
}
- (void)switchGameStarts:(NSString*)titleID {
  if (const Game* game = Named(titleID)) {
    g_running = true;
    for (size_t i = 0; i < kSignals.size(); ++i) {
      sigaction(kSignals[i], nullptr, &g_signals[i]);
    }
    SetAppOrientations([]() -> unsigned long { return [g_part orientations] ?: UIInterfaceOrientationMaskAllButUpsideDown; });
    xenith::BeginSession(*game);
    xenith::SkinSwitchPad(true);
    if (g_events.starts) {
      g_events.starts(*game);
    }
  }
}
- (void)switchGameEnded:(NSString*)titleID {
  xenith::KeepPictureOfRunningGame("ended");
  xenith::SkinSwitchPad(false);
  SetAppOrientations(nullptr);
  g_running = false;
  for (size_t i = 0; i < kSignals.size(); ++i) {
    sigaction(kSignals[i], &g_signals[i], nullptr);
  }
  if (const Game* game = Named(titleID)) {
    xenith::EndSession("");
    if (g_events.ended) {
      g_events.ended(*game);
    }
  }
  // Its settings can be changed during the game too.
  NoteMetalFigures();
}
- (void)switchGame:(NSString*)titleID needsAttention:(NSString*)text {
  if (g_events.attention) {
    g_events.attention(Named(titleID), text);
  }
}
- (void)switchLog:(NSString*)line {
  xenith::Log(line.UTF8String);
}
@end

namespace xenith {

NSNotificationName const SwitchGamesChanged = @"XenithSwitchGamesChanged";

void OpenSwitchPart() {
  if (@available(iOS 26.0, *)) {
    NSString* path = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"XenithSwitch.framework/XenithSwitch"];
    if (![NSFileManager.defaultManager fileExistsAtPath:path]) {
      return;
    }
    // Global: a game looks up dm_shell_return_to_library among the app's symbols when it is quit.
    if (!dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL)) {
      Log(std::string("the Switch part did not load: ") + (dlerror() ?: ""));
      return;
    }
    Log("switch part loaded");
    g_part = NSClassFromString(@"XenithSwitch");
    static SwitchHost* const host = [SwitchHost new];
    [g_part openWithRoot:[NSURL fileURLWithPath:Str(Root().string()) isDirectory:YES] host:host];
    ReadGames();
  }
}

bool HasSwitchPart() { return g_part != nil; }

const std::vector<const Game*>& SwitchGames() { return g_games; }

bool SwitchReady(const Game& game) { return g_states[game.title_id].ready; }

NSString* SwitchState(const Game& game) { return Str(g_states[game.title_id].text); }

UIImage* SwitchPicture(const Game& game, bool wide) {
  const State& state = g_states[game.title_id];
  const std::string& path = wide ? state.banner : state.icon;
  return path.empty() ? nil : [UIImage imageWithContentsOfFile:Str(path)];
}

fs::path SwitchFolder(const Game& game) { return Root() / "games" / game.title_id; }

namespace {
// What NX2Apple counts as a game's data, not its saves (its BackupExclusion): romfs*, aoc, msl, temp.
std::vector<fs::path> SwitchData(const Game& game) {
  std::vector<fs::path> found;
  std::error_code ec;
  for (const auto& entry : fs::directory_iterator(SwitchFolder(game), ec)) {
    std::string name = entry.path().filename().string();
    std::ranges::transform(name, name.begin(), [](unsigned char c) { return char(std::tolower(c)); });
    if (name.starts_with("romfs") || name == "aoc" || name == "msl" || name == "temp") {
      found.push_back(entry.path());
    }
  }
  return found;
}
}  // namespace

bool HasSwitchData(const Game& game) {
  return std::ranges::any_of(SwitchData(game), [](const fs::path& path) {
    std::string name = path.filename().string();
    std::ranges::transform(name, name.begin(), [](unsigned char c) { return char(std::tolower(c)); });
    return name.starts_with("romfs");
  });
}

void RemoveSwitchData(const Game& game) {
  for (const fs::path& path : SwitchData(game)) {
    std::error_code ec;
    fs::remove_all(path, ec);
  }
}

std::vector<fs::path> SwitchExportFiles(const Game& game) {
  std::vector<fs::path> files = SwitchData(game);
  std::erase_if(files, [](const fs::path& path) {
    std::string name = path.filename().string();
    std::ranges::transform(name, name.begin(), [](unsigned char c) { return char(std::tolower(c)); });
    return name == "temp";
  });
  return files;
}

NSURL* SwitchLog() { return [NSURL fileURLWithPath:Str((Root() / "log.txt").string())]; }

void SetSwitchEvents(SwitchEvents events) { g_events = std::move(events); }

void PlaySwitchGame(const Game& game) { [g_part play:Str(game.title_id)]; }

void QuitSwitchGame() { [g_part quit]; }

bool SwitchMenuIsOpen() { return g_menu_open; }

void OpenSwitchMenu(UIViewController* from, const Game* game, XenithSwitchMenu menu, void (^closed)(void)) {
  if (!g_part || g_menu_open) {
    return;
  }
  g_menu_open = true;
  __weak UIViewController* below = from;
  UIViewController* page = [g_part pageFor:game ? Str(game->title_id) : nil menu:menu closed:^{
    NoteMetalFigures();
    const auto done = ^{
      g_menu_open = false;
      if (closed) {
        closed();
      }
    };
    below.presentedViewController ? [below dismissViewControllerAnimated:NO completion:done] : done();
  }];
  [from presentViewController:page animated:NO completion:nil];
}

bool IsSwitchFolder(const fs::path& folder) { return !TitleFolders(folder).empty(); }

void ImportSwitchFolder(const fs::path& folder, NSMutableArray<NSString*>* notes, const std::function<bool()>& stopped) {
  int others = 0;
  for (const fs::path& source : TitleFolders(folder)) {
    std::string title_id = source.filename().string();
    std::ranges::transform(title_id, title_id.begin(), [](unsigned char c) { return char(std::toupper(c)); });
    __block const Game* game = nullptr;
    dispatch_sync(dispatch_get_main_queue(), ^{ game = Named(Str(title_id)); });
    if (!game) {
      ++others;
      continue;
    }
    const fs::path target = SwitchFolder(*game);
    std::error_code ec;
    fs::create_directories(target, ec);
    NSMutableArray<NSString*>* kept = [NSMutableArray array];
    std::string problem;
    int taken = 0;
    for (const auto& entry : fs::directory_iterator(source, ec)) {
      const std::string name = entry.path().filename().string();
      if (name == "temp" || name.ends_with(".part") || name.ends_with(".nxpart")) {
        continue;
      }
      if (stopped()) {
        problem = kStopped;
        break;
      }
      if (HasFiles(target / name)) {
        [kept addObject:Str(name)];
        continue;
      }
      fs::remove_all(target / name, ec);  // folders with nothing in them
      // A copy on the same storage shares its space with the original. It gets its name once it is complete.
      const fs::path part = target / (name + ".part");
      fs::remove_all(part, ec);
      copyfile_state_t state = copyfile_state_alloc();
      if (copyfile(entry.path().c_str(), part.c_str(), state, COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE) != 0) {
        problem = std::format("{}: {}", name, strerror(errno));
        fs::remove_all(part, ec);
      } else {
        fs::rename(part, target / name, ec);
        ++taken;
      }
      copyfile_state_free(state);
      if (!problem.empty()) {
        break;
      }
    }
    Log(std::format("bring over {}: {} taken, {} already here{}", game->id, taken, int(kept.count), problem.empty() ? "" : ", " + problem));
    if (problem == kStopped) {
      return;
    }
    if (!problem.empty()) {
      [notes addObject:[NSString stringWithFormat:@"%@ could not be brought over: %@", Str(game->title), Str(problem)]];
    } else if (taken) {
      [notes addObject:[NSString stringWithFormat:@"%@ was brought over%@.", Str(game->title),
                                                  [kept containsObject:@"save"] ? @". The saves already in Xenith were kept" : @""]];
    } else {
      [notes addObject:[NSString stringWithFormat:@"%@ is already here.", Str(game->title)]];
    }
  }
  if (others) {
    [notes addObject:[NSString stringWithFormat:@"%d other Switch game%s there %s not in this version of Xenith.", others,
                                                others == 1 ? "" : "s", others == 1 ? "is" : "are"]];
  }
}

void ReloadSwitchGames() {
  [g_part reload];
  ReadGames();
}

}  // namespace xenith
