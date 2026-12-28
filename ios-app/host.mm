#import "edition.h"
#import "host.h"

#import "emulators.h"

#import <UIKit/UIKit.h>

#include <dlfcn.h>
#include <mach/mach.h>
#include <mach/thread_act.h>
#include <pthread.h>
#include <os/proc.h>
#include <sys/sysctl.h>

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <format>

#import "capture.h"
#import "catalog.h"
#import "continue_row.h"
#import "dialogs.h"
#import "play_menu.h"
#import "test_script.h"
#import "play_overlay.h"
#import "play_time.h"
#import "save_history.h"
#import "switch_games.h"
#import "tv_mode.h"

#if XENITH_NATIVE
#include <SDL3/SDL_system.h>
#include <rex/app/app.h>
#include <rex/chrono.h>
#include <sched.h>
#include <time.h>

// The nanosleep and sched_yield of the games' libraries: see game-host/prefix.h, which does the same in new builds, and
// tools/stop_checks.py, which points older libraries here.
void XenithCheckStop() __asm__("__ZN3rex6kernel12KernelThread9CheckStopEv");  // rex::kernel::KernelThread::CheckStop()
extern "C" __attribute__((visibility("default"), used)) int xenithnap(const timespec* time, timespec* left) {
  XenithCheckStop();
  return nanosleep(time, left);
}
extern "C" __attribute__((visibility("default"), used)) int xenithyield() {
  XenithCheckStop();
  return sched_yield();
}
#endif

namespace {

const xenith::Game* g_game = nullptr;
NSUserDefaults* g_defaults = nil;
NSInteger g_launches = 0;
std::string g_renderer = "metal";  // the driver the running game was started with

NSString* const kOriginalRenderer = @"OriginalRenderer";  // in the game's own settings

NSString* RendererLibrary(const std::string& name) {
  return [NSString stringWithFormat:@"librexgpu-xenos-%s.dylib", name.c_str()];
}

// The second renderer when the game has one, it is in the app and the player has not gone back.
bool g_original_by_default = false;  // of the running game

// What the player chose, else the game's own default.
bool PrefersOriginal(NSUserDefaults* defaults, bool by_default) {
  return [defaults objectForKey:kOriginalRenderer] ? [defaults boolForKey:kOriginalRenderer] : by_default;
}

std::string ChosenRenderer(const xenith::Game& game, NSUserDefaults* defaults) {
  if (game.second_renderer.empty() || PrefersOriginal(defaults, game.original_by_default)) {
    return "metal";
  }
  NSString* path = [NSBundle.mainBundle.privateFrameworksPath
      stringByAppendingPathComponent:RendererLibrary(game.second_renderer)];
  return [NSFileManager.defaultManager fileExistsAtPath:path] ? game.second_renderer : "metal";
}

NSString* Caches() {
  return NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
}

#if XENITH_NATIVE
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
  xenith::WatchWindows();
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil
                    usingBlock:^(NSNotification*) {
                      NoteRunning("away");
                      xenith::KeepPictureOfRunningGame("away");
                    }];
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                    usingBlock:^(NSNotification*) { NoteRunning("playing"); }];
  });
}

std::chrono::steady_clock::time_point g_started;

}  // namespace

// What the games' libraries ask the app for (game-host/prefix.h).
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
+ (NSString*)rendererLibrary {
  return RendererLibrary(g_renderer);
}
+ (NSString*)rendererSetting {
  return [NSString stringWithFormat:@"--gpu.driver=%s", g_renderer.c_str()];
}
+ (NSString*)rendererCache {
  return [NSString stringWithFormat:@"rexgpu-xenos-%s", g_renderer.c_str()];
}
+ (BOOL)originalRenderer {
  return PrefersOriginal([self gameDefaults], g_original_by_default);
}
+ (void)setOriginalRenderer:(BOOL)original {
  [[self gameDefaults] setBool:original forKey:kOriginalRenderer];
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
// Where the picture is on a television, in points of its view there; CGRectNull while it is on the phone.
+ (CGRect)televisionPicture {
  xenith::TvGameFollows();
  return xenith::TvPicture();
}
+ (void)openMenu {
  xenith::OpenPlayMenu();
}
+ (void)quitGame {
  xenith::KeepPictureOfRunningGame("quit");
  if (xenith::EmulatedGameRunning()) {
    xenith::Log("quit to library");
    xenith::QuitEmulatedGame();
    return;
  }
  if (g_game && xenith::IsSwitch(*g_game)) {
    xenith::Log("quit to library");
    xenith::QuitSwitchGame();
    return;
  }
#if XENITH_NATIVE
  xenith::Log("quit to library");
  rex::app::RequestShutdown(0);
  // A game that has not ended 12 s later: where its threads are, for the log.
  const auto started = g_started;
  const xenith::Game* game = g_game;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    if (g_game == game && g_started == started && game) {
      xenith::LogThreads(game->id + " has not ended 12 s after Quit to Library");
    }
  });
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

bool UprightGames() { return UprightPlay(); }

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

bool TallPhone() {
  const CGSize size = UIScreen.mainScreen.nativeBounds.size;
  return MAX(size.width, size.height) >= MIN(size.width, size.height) * 1.7;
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
  if (const auto unit = SaveUnitOf(game)) {
    TouchSaves(unit->id);
  }
}

bool GameIsRunning() { return g_game != nullptr; }
std::string RunningGameId() { return g_game ? g_game->id : ""; }
double SessionSeconds() {
  return g_game ? std::chrono::duration<double>(std::chrono::steady_clock::now() - g_started).count() : 0;
}

void BeginSession(const Game& game) {
  NotePlayed(game);
  g_game = &game;
  Log("start " + game.id);
#if XENITH_NATIVE
  rex::Clock::SetGuestTimeScalar(1.0);  // Game Speed (Cheat) of the game before
#endif
  FollowAppState();
  NoteRunning("playing");
  StartPlayClock(game);
  OverlayGameStarts();
  CaptureGameStarts(game);
  TvGameStarts(game);
  g_started = std::chrono::steady_clock::now();
}

void EndSession(const std::string& result) {
  if (!g_game) {
    return;
  }
  StopPlayClock();
  TvGameEnded();  // first: the picture comes back to the phone
  CaptureGameEnded();
  OverlayGameEnded();
  const auto seconds = std::chrono::duration_cast<std::chrono::seconds>(std::chrono::steady_clock::now() - g_started).count();
  UIApplication.sharedApplication.idleTimerDisabled = NO;
  Log(std::format("end {} after {} s{}", g_game->id, seconds, result));
  g_game = nullptr;
  std::error_code ec;
  std::filesystem::remove(RunningNote(), ec);
}

// Writes where every thread of the app is: for a game that does not end after Quit to Library.
// Each thread is held while its frame pointers are followed.
void LogThreads(const std::string& why) {
  thread_act_array_t threads = nullptr;
  mach_msg_type_number_t count = 0;
  if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS) {
    return;
  }
  const thread_act_t self = mach_thread_self();
  std::string text = why + ", " + std::to_string(count) + " threads";
  for (mach_msg_type_number_t i = 0; i < count; ++i) {
    if (threads[i] == self) {
      continue;
    }
    char name[64] = {};
    if (pthread_t thread = pthread_from_mach_thread_np(threads[i])) {
      pthread_getname_np(thread, name, sizeof(name));
    }
    std::vector<uintptr_t> frames;
    if (thread_suspend(threads[i]) == KERN_SUCCESS) {
      arm_thread_state64_t state;
      mach_msg_type_number_t size = ARM_THREAD_STATE64_COUNT;
      if (thread_get_state(threads[i], ARM_THREAD_STATE64, thread_state_t(&state), &size) == KERN_SUCCESS) {
        frames.push_back(arm_thread_state64_get_pc(state));
        frames.push_back(arm_thread_state64_get_lr(state));
        uintptr_t fp = arm_thread_state64_get_fp(state);
        for (int depth = 0; fp && !(fp & 7) && depth < 40; ++depth) {
          vm_size_t read = 0;
          uintptr_t pair[2] = {};
          if (vm_read_overwrite(mach_task_self(), fp, sizeof(pair), vm_address_t(pair), &read) != KERN_SUCCESS) {
            break;
          }
          if (pair[1]) {
            frames.push_back(pair[1] & 0x0000000FFFFFFFFFull);  // without the pointer signature
          }
          if (pair[0] <= fp) {
            break;
          }
          fp = pair[0];
        }
      }
      thread_resume(threads[i]);
    }
    text += std::format("\n  thread {} '{}':", i, name);
    for (const uintptr_t pc : frames) {
      Dl_info info{};
      if (dladdr(reinterpret_cast<void*>(pc), &info) && info.dli_fname) {
        const char* file = std::strrchr(info.dli_fname, '/');
        text += std::format("\n    {} {}+{:#x}", file ? file + 1 : info.dli_fname, info.dli_sname ? info.dli_sname : "?",
                            pc - uintptr_t(info.dli_saddr ? info.dli_saddr : info.dli_fbase));
      } else {
        text += std::format("\n    {:#x}", pc);
      }
    }
  }
  for (mach_msg_type_number_t i = 0; i < count; ++i) {
    mach_port_deallocate(mach_task_self(), threads[i]);
  }
  mach_port_deallocate(mach_task_self(), self);
  vm_deallocate(mach_task_self(), vm_address_t(threads), count * sizeof(thread_act_t));
  Log(text);
}

std::string PlayGame(const Game& game) {
#if !XENITH_NATIVE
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
  g_original_by_default = game.original_by_default;
  g_renderer = ChosenRenderer(game, g_defaults);
  ++g_launches;
  // The renderer's options are the game's to set, and its shader cache is its own.
  unsetenv("REX_METAL_OPTIONS");
  setenv("REX_METAL_CACHE",
         [[XenithHost gameCaches] stringByAppendingPathComponent:[XenithHost rendererCache]]
             .fileSystemRepresentation, 1);

  // The port names its folder and disc for an app of its own; the later setting counts.
  const std::filesystem::path folder = GameFolder(GamesFolder(), game);
  std::vector<std::string> arguments{game.id, "--app.root=" + folder.string(),
                                     "--title.game_root=" + (folder / game.image).string()};
  PrepareTest(folder, arguments);
  StartPlay(game, [XenithHost rendererLibrary], arguments);
  std::vector<char*> pointers;
  for (std::string& argument : arguments) {
    pointers.push_back(argument.data());
  }
  pointers.push_back(nullptr);

  BeginSession(game);
  if (!game.second_renderer.empty()) {
    Log(game.id + ": renderer " + g_renderer);
  }
  SDL_SetiOSEventPump(true);
  const int code_returned = entry(int(arguments.size()), pointers.data());
  SDL_SetiOSEventPump(false);
  EndPlay();
  EndSession(std::format(", code {}", code_returned));
  g_defaults = nil;
  return code_returned == 0 ? "" : "The game ended with an error. Details are in its logs folder.";
#endif
}

}  // namespace xenith
