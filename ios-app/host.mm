#import "host.h"

#import <UIKit/UIKit.h>

#include <dlfcn.h>
#include <mach/mach.h>
#include <os/proc.h>
#include <sys/sysctl.h>

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <format>

#import "catalog.h"
#import "dialogs.h"
#import "play_time.h"
#import "switch_games.h"

#if !XENITH_PREVIEW
#include <SDL3/SDL_system.h>
#include <rex/app/app.h>
#endif

namespace {

const xenith::Game* g_game = nullptr;
NSUserDefaults* g_defaults = nil;
NSInteger g_launches = 0;

NSString* Caches() {
  return NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
}

#if !XENITH_PREVIEW
// The runtime unloads its window module when a game ends. The module has set a system preference by
// then, and iOS keeps the name of that preference where the module had it, not a copy: the next
// game's window crashed on the missing name (2026-12-13). So the module stays loaded.
void KeepWindowModule() {
  static void* const module = dlopen([NSBundle.mainBundle.privateFrameworksPath
                                         stringByAppendingPathComponent:@"librexui-sdl3.dylib"]
                                         .fileSystemRepresentation, RTLD_LAZY | RTLD_LOCAL);
  if (!module) {
    xenith::Log(std::string("window module not kept: ") + dlerror());
  }
}
#endif

// <Documents>/running.txt holds the game being played and whether the app is in front. It is still
// there at the next start when the app ended with the game running.
std::filesystem::path RunningNote() { return xenith::DocumentsFolder() / "running.txt"; }

void NoteRunning(const char* state) {
  if (!g_game) {
    return;
  }
  if (FILE* file = std::fopen(RunningNote().c_str(), "w")) {
    std::fprintf(file, "%s %s\n", g_game->id.c_str(), state);
    std::fclose(file);
  }
}

void FollowAppState() {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil
                    usingBlock:^(NSNotification*) { NoteRunning("away"); }];
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                    usingBlock:^(NSNotification*) { NoteRunning("playing"); }];
  });
}

std::chrono::steady_clock::time_point g_started;

}  // namespace

// What the games' libraries ask the app for (game-host/prefix.h).
@interface XenithHost : NSObject
@end

@implementation XenithHost
+ (NSUserDefaults*)gameDefaults {
  return g_defaults ?: NSUserDefaults.standardUserDefaults;
}
+ (NSString*)gameResources {
  NSString* resources = NSBundle.mainBundle.resourcePath;
  return g_game ? [resources stringByAppendingFormat:@"/games/%s", g_game->id.c_str()] : resources;
}
+ (NSString*)gameCaches {
  return g_game ? Str(xenith::GameCaches(*g_game).string()) : Caches();
}
+ (NSInteger)launchNumber {
  return g_launches;
}
+ (BOOL)uprightGames {
  return xenith::UprightGames();
}
+ (NSInteger)uprightPicture {
  return xenith::UprightPicture();
}
+ (void)setUprightPicture:(NSInteger)shape {
  xenith::SetUprightPicture(shape);
}
+ (void)quitGame {
  if (g_game && xenith::IsSwitch(*g_game)) {
    xenith::Log("quit to library");
    xenith::QuitSwitchGame();
    return;
  }
#if !XENITH_PREVIEW
  xenith::Log("quit to library");
  rex::app::RequestShutdown(0);
#endif
}
@end

@implementation NSUserDefaults (XenithGame)
+ (NSUserDefaults*)xenithGameDefaults {
  return [XenithHost gameDefaults];
}
@end

@implementation NSBundle (XenithGame)
- (NSString*)xenithGameResources {
  return [XenithHost gameResources];
}
@end

namespace xenith {

std::filesystem::path DocumentsFolder() {
  NSString* path =
      NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
  return path.fileSystemRepresentation;
}

std::filesystem::path GamesFolder() { return DocumentsFolder() / "Games"; }

bool UprightGames() { return IsDuo() && UprightPlay(); }

NSString* GameDefaultsName(const Game& game) {
  return [NSString stringWithFormat:@"%@.game.%s", NSBundle.mainBundle.bundleIdentifier, game.id.c_str()];
}

NSUserDefaults* GameDefaults(const Game& game) {
  return [[NSUserDefaults alloc] initWithSuiteName:GameDefaultsName(game)];
}

std::filesystem::path GameCaches(const Game& game) {
  return std::filesystem::path(Caches().fileSystemRepresentation) / "games" / game.id;
}

const Game* TakeCrashedGame() {
  char id[128] = {}, state[16] = {};
  if (FILE* file = std::fopen(RunningNote().c_str(), "r")) {
    std::fscanf(file, "%127s %15s", id, state);
    std::fclose(file);
  }
  std::error_code ec;
  std::filesystem::remove(RunningNote(), ec);
  const Game* game = nullptr;
  for (const Game& known : Games()) {
    game = known.id == id ? &known : game;
  }
  for (const Game* known : SwitchGames()) {
    game = known->id == id ? known : game;
  }
  if (!game) {
    return nullptr;
  }
  Log(std::format("{} was still running when the app ended ({})", id, state));
  return std::string(state) == "playing" ? game : nullptr;
}

NSArray<NSURL*>* LogsOf(const Game& game) {
  namespace fs = std::filesystem;
  NSMutableArray<NSURL*>* logs = [NSMutableArray array];
  std::error_code ec;
  fs::path newest;
  for (const auto& file : fs::directory_iterator(GameFolder(GamesFolder(), game) / "logs", ec)) {
    if (file.is_regular_file(ec) && (newest.empty() || file.last_write_time(ec) > fs::last_write_time(newest, ec))) {
      newest = file.path();
    }
  }
  if (IsSwitch(game)) {
    newest = SwitchLog().fileSystemRepresentation;
  }
  for (const fs::path& log : {newest, DocumentsFolder() / "xenith.log"}) {
    if (fs::is_regular_file(log, ec)) {
      [logs addObject:[NSURL fileURLWithPath:Str(log.string())]];
    }
  }
  return logs;
}

bool IsDuo() {
  static const bool duo = [] {
    char model[64] = {};
    size_t size = sizeof(model) - 1;
    sysctlbyname("hw.machine", model, &size, nullptr, 0);
    const char* simulated = std::getenv("SIMULATOR_MODEL_IDENTIFIER");
    return std::string(simulated ? simulated : model) == "iPhone19,4";
  }();
  return duo;
}

static std::vector<Game> FromCatalog(bool apps) {
  std::vector<Game> all = LoadCatalog([NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"games.json"]);
  std::erase_if(all, [&](const Game& game) { return game.app.empty() == apps; });
  return all;
}

const std::vector<Game>& Games() {
  static const std::vector<Game> games = FromCatalog(false);
  return games;
}

const std::vector<Game>& Apps() {
  static const std::vector<Game> apps = FromCatalog(true);
  return apps;
}

void Log(const std::string& line) {
  task_vm_info_data_t info = {};
  mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
  task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&info), &count);
  size_t left = 0;
#if !TARGET_OS_SIMULATOR
  left = os_proc_available_memory() >> 20;
#endif
  NSDateFormatter* format = [NSDateFormatter new];
  format.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
  const std::string text =
      std::format("{} {} [{} MB used, {} MB left]\n", [format stringFromDate:NSDate.date].UTF8String,
                  line, info.phys_footprint >> 20, left);
  if (FILE* file = std::fopen((DocumentsFolder() / "xenith.log").c_str(), "a")) {
    std::fputs(text.c_str(), file);
    std::fclose(file);
  }
}

NSDate* LastPlayed(const Game& game) {
  return [NSUserDefaults.standardUserDefaults
      objectForKey:[NSString stringWithFormat:@"LastPlayed.%s", game.id.c_str()]];
}

void NotePlayed(const Game& game) {
  [NSUserDefaults.standardUserDefaults
      setObject:NSDate.date
         forKey:[NSString stringWithFormat:@"LastPlayed.%s", game.id.c_str()]];
}

void BeginSession(const Game& game) {
  NotePlayed(game);
  g_game = &game;
  Log("start " + game.id);
  FollowAppState();
  NoteRunning("playing");
  StartPlayClock(game);
  g_started = std::chrono::steady_clock::now();
}

void EndSession(const std::string& result) {
  if (!g_game) {
    return;
  }
  StopPlayClock();
  const auto seconds = std::chrono::duration_cast<std::chrono::seconds>(std::chrono::steady_clock::now() - g_started).count();
  UIApplication.sharedApplication.idleTimerDisabled = NO;
  Log(std::format("end {} after {} s{}", g_game->id, seconds, result));
  g_game = nullptr;
  std::error_code ec;
  std::filesystem::remove(RunningNote(), ec);
}

std::string PlayGame(const Game& game) {
#if XENITH_PREVIEW
  NotePlayed(game);
  return "Games run only on a device.";
#else
  KeepWindowModule();
  NSString* library = [NSBundle.mainBundle.privateFrameworksPath
      stringByAppendingFormat:@"/libgame_%s.dylib", game.id.c_str()];
  void* code = dlopen(library.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
  auto* entry = code ? reinterpret_cast<int (*)(int, char**)>(dlsym(code, "SDL_main")) : nullptr;
  if (!entry) {
    const char* reason = dlerror();
    Log(std::format("{} did not load: {}", game.id, reason ? reason : "no entry point"));
    return "The game's code could not be loaded.";
  }

  g_game = &game;
  g_defaults = GameDefaults(game);
  ++g_launches;
  // The renderer's options are the game's to set, and its shader cache is its own.
  unsetenv("REX_METAL_OPTIONS");
  setenv("REX_METAL_CACHE",
         [[XenithHost gameCaches] stringByAppendingPathComponent:@"rexgpu-xenos-metal"]
             .fileSystemRepresentation, 1);

  // The port names its folder and disc for an app of its own; the later setting counts.
  const std::filesystem::path folder = GameFolder(GamesFolder(), game);
  std::vector<std::string> arguments{game.id, "--app.root=" + folder.string(),
                                     "--title.game_root=" + (folder / game.image).string()};
  std::vector<char*> pointers;
  for (std::string& argument : arguments) {
    pointers.push_back(argument.data());
  }
  pointers.push_back(nullptr);

  BeginSession(game);
  SDL_SetiOSEventPump(true);
  const int code_returned = entry(int(arguments.size()), pointers.data());
  SDL_SetiOSEventPump(false);
  EndSession(std::format(", code {}", code_returned));
  g_defaults = nil;
  return code_returned == 0 ? "" : "The game ended with an error. Details are in its logs folder.";
#endif
}

}  // namespace xenith
