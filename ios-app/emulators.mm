#import "emulators.h"

#include <dlfcn.h>
#include <mach/mach.h>
#include <signal.h>
#include <sys/mman.h>

#include <algorithm>
#include <array>
#include <cctype>
#include <format>
#include <map>
#include <mutex>

#import "../emulators/XenithEmulatorPart.h"
#import "app_page.h"
#import "dialogs.h"
#import "host.h"
#import "linked_folder.h"
#import "style.h"

namespace fs = std::filesystem;
using xenith::Emulator;
using xenith::Game;

namespace {

// The emulators Xenith knows. A build has the ones whose framework is in its Frameworks folder.
struct Known {
  Emulator emulator;
  NSString* framework;  // and the class it exports
};
const Known kKnown[] = {
    {{"xbox360", @"Xbox 360", @"XeniOS"}, @"XenithXbox360"},
    {{"ps2", @"PlayStation 2", @"ARMSX2"}, @"XenithPS2"},
    {{"wiiu", @"Wii U", @"EspressU"}, @"XenithWiiU"},
    {{"wii", @"GameCube and Wii", @"DolphiniOS"}, @"XenithWii"},
    {{"psp", @"PSP", @"PPSSPP"}, @"XenithPSP"},
    {{"switch", @"Switch", @"MeloNX"}, @"XenithMeloNX"},
};

// One room below 8 GB for the emulators' JIT (the debugger reaches no higher on iOS 27). Taken when Xenith starts,
// before the parts' libraries and the heap fill that range (taken after them it was 96 to 320 MB on an iPhone Duo),
// from the top of the largest gap, so the bottom stays free for the parts' libraries and for the 320 MB the PlayStation
// 2 part reserves for ARMSX2 when it loads.
// Below 8 GB for the emulators' JIT (StikDebug drops the high bits of an address on iOS 27). Code the debugger has
// prepared stays for the life of the process: it can be neither unmapped nor mapped over (Permission denied). So the
// room is not lent in turn but shared out: each emulator that asks gets a part of its own for the session, and its
// later games use the same code region without the debugger. A part keeps back what the others not yet served need.
struct JITShare {
  const char* who;
  size_t least;      // below this the emulator cannot run with JIT
  size_t unit;       // what it can use comes in steps of this (EspressU's arena: 128, 256, 384 or 512 MB)
  bool kept = true;  // kept back for while others are served; Xenia's 512 MB is not: first come, first served
  uintptr_t start = 0;
  size_t size = 0;
};
struct JITRoom {
  std::mutex lock;
  uintptr_t start = 0;
  size_t size = 0;
  size_t used = 0;
  std::string taken;  // what TakeJITRoom found, for the log once it is open
  std::array<JITShare, 6> shares{{{"GameCube and Wii", size_t(96) << 20, size_t(16) << 20},
                                  {"Wii U", size_t(128) << 20, size_t(128) << 20},
                                  {"PSP", size_t(32) << 20, size_t(16) << 20},
                                  {"Switch", size_t(128) << 20, size_t(64) << 20},  // MeloNX's code cache
                                  {"PlayStation 2", size_t(304) << 20, size_t(16) << 20},  // ARMSX2's code area
                                  {"Xbox 360", size_t(512) << 20, size_t(16) << 20, false}}};  // Xenia's, a fixed size
};
JITRoom g_jit_room;

void TakeJITRoom() {
  if (g_jit_room.start) {
    return;
  }
  constexpr uintptr_t kLow = uintptr_t(1) << 32, kHigh = uintptr_t(1) << 33;
  constexpr size_t kMost = size_t(1024) << 20, kLeast = size_t(96) << 20, kStep = size_t(16) << 20;
  // Every emulator takes a share of the room now, ARMSX2 too since 2026-12-19: the 320 MB it was left below the room
  // to reserve as its part loaded were gone by then on the Duo. A little is left below for anything else.
  constexpr size_t kLeave = size_t(64) << 20;
  uintptr_t best_start = 0;
  size_t best = 0;
  for (uintptr_t cursor = kLow; cursor < kHigh;) {
    vm_address_t address = cursor;
    vm_size_t size = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object = MACH_PORT_NULL;
    const kern_return_t found = vm_region_64(mach_task_self(), &address, &size, VM_REGION_BASIC_INFO_64,
                                             reinterpret_cast<vm_region_info_t>(&info), &count, &object);
    const uintptr_t next = found == KERN_SUCCESS ? std::min<uintptr_t>(address, kHigh) : kHigh;
    if (next > cursor && next - cursor > best) {
      best = next - cursor;
      best_start = cursor;
    }
    if (found != KERN_SUCCESS) {
      break;
    }
    cursor = address + size;
  }
  const size_t size = std::min(best > kLeave * 2 ? best - kLeave : best / 2, kMost) & ~(kStep - 1);
  const uintptr_t start = (best_start + best - size) & ~uintptr_t(kStep - 1);  // the top of the gap
  void* room = size >= kLeast && start >= best_start
                   ? mmap(reinterpret_cast<void*>(start), size, PROT_NONE, MAP_ANON | MAP_PRIVATE, -1, 0)
                   : MAP_FAILED;
  if (room != MAP_FAILED && room != reinterpret_cast<void*>(start)) {  // taken meanwhile: never map over anything
    munmap(room, size);
    room = MAP_FAILED;
  }
  if (room == MAP_FAILED) {
    g_jit_room.taken = std::format("JIT room: none below 8 GB (largest gap {} MB)", best >> 20);
    return;
  }
  g_jit_room.start = start;
  g_jit_room.size = size;
  g_jit_room.taken = std::format("JIT room: {} MB at {:#x}, at the top of a gap of {} MB", size >> 20, start, best >> 20);
}

// As Xenith starts, before main(): only its own program and the system's libraries are there yet.
__attribute__((constructor)) void TakeJITRoomEarly() { TakeJITRoom(); }

}  // namespace

// For the emulators' cores, found with dlsym(RTLD_DEFAULT): the emulator's share of the room, or null. *size is the
// most it wants (0: no limit) and becomes what it got. The same share comes back to an emulator that asks again. The
// borrower maps over it (MAP_FIXED) and has the debugger prepare it.
extern "C" __attribute__((visibility("default"), used)) void* XenithJITRoomBorrow(size_t* size, const char* who) {
  std::lock_guard guard(g_jit_room.lock);
  constexpr size_t kStep = size_t(16) << 20;
  const std::string name = who ? who : "?";
  JITShare* share = nullptr;
  size_t kept_back = 0;  // for the others that have no share yet
  for (JITShare& each : g_jit_room.shares) {
    if (name == each.who) {
      share = &each;
    } else if (!each.start && each.kept) {
      kept_back += each.least;
    }
  }
  if (share && share->start) {
    *size = share->size;
    return reinterpret_cast<void*>(share->start);
  }
  const size_t left = g_jit_room.size - g_jit_room.used;
  size_t grant = left > kept_back ? left - kept_back : 0;
  if (*size) {
    grant = std::min(grant, *size);
  }
  const size_t unit = share ? share->unit : kStep;
  grant -= grant % unit;
  const size_t least = share ? share->least : kStep;
  if (grant < least && left >= least) {  // what is kept back would stop this one: it is served, a later one may not be
    grant = *size ? std::min(left, *size) : least;
    grant -= grant % unit;
    xenith::Log(std::format("JIT room: {} served before the {} MB kept for the others", name, kept_back >> 20));
  }
  if (!g_jit_room.start || grant < least) {
    xenith::Log(std::format("JIT room: {} asked, {} MB left of {} ({} MB kept for the others)", name, left >> 20,
                            g_jit_room.size >> 20, kept_back >> 20));
    return nullptr;
  }
  const uintptr_t start = g_jit_room.start + g_jit_room.used;
  g_jit_room.used += grant;
  if (share) {
    share->start = start;
    share->size = grant;
  }
  *size = grant;
  xenith::Log(std::format("JIT room: {} MB at {:#x} for {}, {} MB left", grant >> 20, start, name,
                          (g_jit_room.size - g_jit_room.used) >> 20));
  return reinterpret_cast<void*>(start);
}

// No longer used: a share is the emulator's for the session (kept for parts built before the room was shared out).
extern "C" __attribute__((visibility("default"), used)) void XenithJITRoomReturn(void*) {}

namespace {

// Signals an emulator or a native game may answer in its own way.
constexpr std::array kSignals{SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE, SIGABRT, SIGALRM,
                              SIGTERM, SIGINT,  SIGHUP, SIGPIPE, SIGUSR1, SIGUSR2};
using Signals = std::array<struct sigaction, kSignals.size()>;

struct Part {
  Emulator emulator;
  Class<XenithEmulatorPart> part = nil;
  std::map<std::string, Game> games;  // by path; entries are never removed, so their addresses hold
  std::map<std::string, UIImage*> icons;
  std::map<std::pair<std::string, bool>, UIImage*> pictures;  // by path and wideness; nil while it is asked for
  // What the emulator left in place after its last game, such as handlers it installs once for all its games.
  std::map<int, struct sigaction> kept;
};

std::vector<Emulator> g_emulators;
std::vector<Part> g_parts;
std::vector<const Game*> g_listed;
std::map<std::string, const Game*> g_copies;  // by the title ID of a native port
xenith::EmulatorEvents g_events;
Part* g_running = nullptr;
bool g_signals_saved = false;  // Xenith's handlers are in g_before, the emulator's set
const Game* g_game = nullptr;
const Game* g_asked = nullptr;  // the game Xenith asked the emulator to play
Signals g_before;  // Xenith's, while an emulated game runs

// Before a game of the emulator's: Xenith's signal handlers kept aside, what the emulator left set again.
void SaveSignals(Part* part) {
  if (g_signals_saved) {
    return;
  }
  g_signals_saved = true;
  for (size_t i = 0; i < kSignals.size(); ++i) {
    sigaction(kSignals[i], nullptr, &g_before[i]);
    if (const auto kept = part->kept.find(kSignals[i]); kept != part->kept.end()) {
      sigaction(kSignals[i], &kept->second, nullptr);
    }
  }
}

// After it: what changed is the emulator's, Xenith's are back.
void RestoreSignals(Part* part) {
  if (!g_signals_saved) {
    return;
  }
  g_signals_saved = false;
  for (size_t i = 0; i < kSignals.size(); ++i) {
    struct sigaction now;
    sigaction(kSignals[i], nullptr, &now);
    if (part && (now.sa_sigaction != g_before[i].sa_sigaction || now.sa_flags != g_before[i].sa_flags)) {
      part->kept[kSignals[i]] = now;
    }
    sigaction(kSignals[i], &g_before[i], nullptr);
  }
}

bool g_page_open = false;

std::string Text(id value) { return [value isKindOfClass:NSString.class] ? [value UTF8String] : ""; }

std::string Upper(std::string text) {
  std::ranges::transform(text, text.begin(), [](unsigned char c) { return char(std::toupper(c)); });
  return text;
}

fs::path Root(const Emulator& emulator) {
  return xenith::DocumentsFolder() / "Emulators" / [emulator.name UTF8String];
}

fs::path Library(const Emulator& emulator) {
  NSString* library = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject;
  return fs::path(library.fileSystemRepresentation) / "Emulators" / [emulator.name UTF8String];
}

Part* PartOf(const Game& game) {
  for (Part& part : g_parts) {
    if (part.emulator.console == game.emulator) {
      return &part;
    }
  }
  return nullptr;
}

Part* PartNamed(const std::string& console) {
  for (Part& part : g_parts) {
    if (part.emulator.console == console) {
      return &part;
    }
  }
  return nullptr;
}

const Game* GameAt(Part& part, NSString* path) {
  const auto found = part.games.find(Text(path));
  return found == part.games.end() ? nullptr : &found->second;
}

// A hash of where a game is, the same in every build and after every reinstall: iOS gives the app's data folder a
// new name on each install, so a path inside Documents counts from there.
std::string Short(const std::string& path) {
  // The same folder is /private/var/… or /var/…, depending on who names it.
  const auto plain = [](std::string_view text) { return text.starts_with("/private/") ? text.substr(8) : text; };
  std::string_view where = plain(path);
  NSString* documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
  const std::string base = std::string(documents.fileSystemRepresentation) + "/";
  if (where.starts_with(plain(base))) {
    where.remove_prefix(plain(base).size());
  }
  uint32_t hash = 2166136261u;  // FNV-1a
  for (const char c : where) {
    hash = (hash ^ uint8_t(c)) * 16777619u;
  }
  return std::format("{:08x}", hash);
}

void ReadGames() {
  g_listed.clear();
  g_copies.clear();
  std::map<std::string, bool> natives;
  for (const Game& game : xenith::Games()) {
    if (!game.title_id.empty()) {
      natives[Upper(game.title_id)] = true;
    }
  }
  for (Part& part : g_parts) {
    for (NSDictionary* entry in [part.part games]) {
      const std::string path = Text(entry[XenithEmulatorGamePath]);
      if (path.empty()) {
        continue;
      }
      Game& game = part.games[path];
      game.emulator = game.console = part.emulator.console;
      if (NSString* console = entry[XenithEmulatorGameConsole]; [console isKindOfClass:NSString.class] && console.length) {
        game.console = Text(console);  // a part that plays more than one console (GameCube and Wii)
      }
      if (NSString* name = entry[XenithEmulatorGameConsoleName]; [name isKindOfClass:NSString.class]) {
        game.console_name = Text(name);
      }
      game.file = path;
      game.title = Text(entry[XenithEmulatorGameTitle]);
      game.setup.clear();
      if (NSArray* types = entry[XenithEmulatorGameSetup]; [types isKindOfClass:NSArray.class]) {
        for (NSString* type in types) {
          game.setup.push_back(Text(type));
        }
        if (game.setup.empty()) {
          game.setup.push_back("public.data");
        }
      }
      game.title_id = Upper(Text(entry[XenithEmulatorGameID]));
      game.id = std::format("emu-{}-{}", part.emulator.console,
                            game.title_id.empty() ? Short(path) : game.title_id + "-" + Short(path));
      std::ranges::transform(game.id, game.id.begin(), [](unsigned char c) { return char(std::tolower(c)); });
      game.genre = [NSString stringWithFormat:@"%@ emulator", PartOf(game) ? PartOf(game)->emulator.maker
                                                                              : part.emulator.maker].UTF8String;
      if (NSString* note = entry[XenithEmulatorGameNote]; [note isKindOfClass:NSString.class] && note.length) {
        game.genre = Text(note);
      }
      if (NSData* icon = entry[XenithEmulatorGameIcon]; [icon isKindOfClass:NSData.class]) {
        part.icons[path] = [UIImage imageWithData:icon];
      }
      if (game.setup.empty() && !game.title_id.empty() && natives.count(game.title_id)) {
        g_copies[game.title_id] = &game;  // played natively; the emulator's copy is offered on its page
      } else {
        g_listed.push_back(&game);
      }
    }
  }
}

// Main thread.
void Changed() {
  ReadGames();
  [NSNotificationCenter.defaultCenter postNotificationName:xenith::EmulatorGamesChanged object:nil];
}

}  // namespace

#pragma mark - What a part tells Xenith

// Xenith's screen over the emulator's while a game it started gets going or stops: the game's art, its title, what
// is being done, and Cancel.
@interface EmulatorCover : UIViewController
- (instancetype)initWithTitle:(NSString*)title picture:(UIImage*)picture;
@property(nonatomic, readonly) UILabel* status;
@end

@implementation EmulatorCover {
  NSString* _title;
  UIImage* _picture;
}

- (instancetype)initWithTitle:(NSString*)title picture:(UIImage*)picture {
  self = [super initWithNibName:nil bundle:nil];
  _title = title;
  _picture = picture;
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.blackColor;
  UIImageView* art = [[UIImageView alloc] initWithImage:_picture];
  art.contentMode = UIViewContentModeScaleAspectFill;
  art.clipsToBounds = YES;
  art.alpha = 0.4;
  art.frame = self.view.bounds;
  art.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:art];

  UILabel* title = [UILabel new];
  title.text = _title;
  title.font = style::Text(28, UIFontWeightBold);
  title.textColor = UIColor.whiteColor;
  title.textAlignment = NSTextAlignmentCenter;
  title.numberOfLines = 2;
  UIActivityIndicatorView* spinner = [UIActivityIndicatorView new];
  spinner.activityIndicatorViewStyle = UIActivityIndicatorViewStyleLarge;
  spinner.color = UIColor.whiteColor;
  [spinner startAnimating];
  _status = [UILabel new];
  _status.font = style::Text(17, UIFontWeightMedium);
  _status.textColor = [UIColor colorWithWhite:1 alpha:0.75];
  _status.textAlignment = NSTextAlignmentCenter;
  UIButton* cancel = style::Button(@"Cancel", nil, false, ^{ xenith::QuitEmulatedGame(); });
  UIStackView* stack = [[UIStackView alloc] initWithArrangedSubviews:@[ title, spinner, _status, cancel ]];
  stack.axis = UILayoutConstraintAxisVertical;
  stack.alignment = UIStackViewAlignmentCenter;
  stack.spacing = 18;
  [stack setCustomSpacing:32 afterView:_status];
  stack.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:stack];
  [NSLayoutConstraint activateConstraints:@[
    [stack.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [stack.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
    [stack.widthAnchor constraintLessThanOrEqualToAnchor:self.view.readableContentGuide.widthAnchor],
  ]];
}

- (BOOL)prefersStatusBarHidden {
  return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
  return UIInterfaceOrientationMaskAllButUpsideDown;
}
@end

namespace {

UIWindow* g_cover;
EmulatorCover* g_cover_screen;

// Shows what is being done over the emulator's screens, or takes the cover away (nil).
void Cover(const Game* game, NSString* path, NSString* status) {
  if (!status) {
    g_cover.hidden = YES;
    g_cover = nil;
    g_cover_screen = nil;
    return;
  }
  if (!g_cover) {
    UIWindowScene* scene = nil;
    for (UIScene* each in UIApplication.sharedApplication.connectedScenes) {
      if ([each isKindOfClass:UIWindowScene.class] && (!scene || each.activationState == UISceneActivationStateForegroundActive)) {
        scene = (UIWindowScene*)each;
      }
    }
    if (!scene) {
      return;
    }
    NSString* title = game ? [NSString stringWithUTF8String:game->title.c_str()]
                           : path.lastPathComponent.stringByDeletingPathExtension;
    UIImage* picture = game ? (xenith::EmulatedPicture(*game, true) ?: xenith::EmulatedPicture(*game, false)) : nil;
    g_cover_screen = [[EmulatorCover alloc] initWithTitle:title picture:picture];
    g_cover = [[UIWindow alloc] initWithWindowScene:scene];
    g_cover.windowLevel = UIWindowLevelNormal + 1;  // over the emulator's window, under alerts; never key
    g_cover.rootViewController = g_cover_screen;
    g_cover.hidden = NO;
    [g_cover_screen loadViewIfNeeded];
  }
  g_cover_screen.status.text = status;
}

}  // namespace

@interface EmulatorHost : NSObject <XenithEmulatorHost>
@end

@implementation EmulatorHost
// JIT for any emulator, from the part that holds the pairing, the VPN and the helper (the Xbox 360 one).
- (void)emulatorNeedsJIT:(void (^)(BOOL, NSString*))done {
  for (const Part& part : g_parts) {
    if ([part.part respondsToSelector:@selector(providesJIT)] && [part.part providesJIT] &&
        [part.part respondsToSelector:@selector(attachJIT:)]) {
      xenith::Log(std::format("JIT asked of the {} part", part.emulator.console));
      [part.part attachJIT:^(BOOL attached, NSString* problem) {
        xenith::Log(std::format("JIT: {}", attached ? "debugger attached" : (problem ? problem.UTF8String : "not attached")));
        done(attached, problem);
      }];
      return;
    }
  }
  done(NO, @"This build of Xenith has no JIT helper.");
}

- (void)emulatorGameStarts:(NSString*)path {
  if (!g_running) {
    return;
  }
  // The part may start a game of its own, from its pages.
  const Game* game = g_asked && g_asked->file == Text(path) ? g_asked : GameAt(*g_running, path);
  g_asked = nullptr;
  if (!game) {
    Changed();
    game = GameAt(*g_running, path);
  }
  g_game = game;
  SaveSignals(g_running);  // already done for a game Xenith started, not for one started from the emulator's pages
  xenith::Log(std::format("emulator {} starts {}", g_running->emulator.console, Text(path)));
  SetAppOrientations([]() -> unsigned long {
    return (g_running ? [g_running->part orientations] : 0) ?: UIInterfaceOrientationMaskAllButUpsideDown;
  });
  if (game) {
    xenith::BeginSession(*game);
    if (g_events.starts) {
      g_events.starts(*game);
    }
  }
}

- (void)emulatorGame:(NSString*)path status:(NSString*)status {
  Cover(g_game, path, status);
}

- (void)emulatorGameEnded:(NSString*)path {
  Cover(nullptr, nil, nil);
  SetAppOrientations(nullptr);
  Part* part = g_running;
  const Game* game = g_game;
  g_game = nullptr;
  // What the game left changed is the emulator's: set again before its next game, Xenith's back meanwhile.
  RestoreSignals(part);
  if (!g_page_open) {  // the emulator is free again; with its page still open, closing that frees it
    g_running = nullptr;
  }
  xenith::Log(std::format("emulator game ended: {}", Text(path)));
  if (game) {
    xenith::EndSession("");
  }
  Changed();  // it may have been converted, or given a picture
  if (game && g_events.ended) {
    g_events.ended(*game);
  }
}

- (void)emulatorGame:(NSString*)path needsAttention:(NSString*)text {
  Cover(nullptr, nil, nil);
  if (g_events.attention) {
    g_events.attention(g_running && path ? GameAt(*g_running, path) : nullptr, text);
  }
}

- (void)emulatorLog:(NSString*)line {
  xenith::Log(line.UTF8String);
}

// A disc of a native game, in its folder or the linked folder, or a folder that holds one.
- (void)emulatorGamesChanged {
  Changed();
}

- (BOOL)emulatorFileIsNative:(NSString*)path {
  if (!NSThread.isMainThread) {  // the linked folder is read on the main thread only
    __block BOOL native = NO;
    dispatch_sync(dispatch_get_main_queue(), ^{ native = [self emulatorFileIsNative:path]; });
    return native;
  }
  std::error_code ec;
  const fs::path asked = fs::weakly_canonical(path.fileSystemRepresentation, ec);
  if (asked.empty()) {
    return NO;
  }
  // Whether `inner` is `outer` or inside it.
  const auto inside = [](const fs::path& inner, const fs::path& outer) {
    return std::ranges::mismatch(outer, inner).in1 == outer.end();
  };
  const fs::path games = fs::weakly_canonical(xenith::GamesFolder(), ec);
  if (inside(asked, games) || inside(games, asked)) {
    return YES;
  }
  for (const Game& game : xenith::Games()) {
    for (const xenith::Disc& disc : game.discs) {
      const fs::path linked = xenith::LinkedDiscPath(game, disc.number);
      if (!linked.empty() && inside(fs::weakly_canonical(linked, ec), asked)) {
        return YES;
      }
    }
  }
  return NO;
}
@end

namespace xenith {

NSNotificationName const EmulatorGamesChanged = @"XenithEmulatorGamesChanged";

namespace {

// A game in one emulator's folders that it does not take but another does (before Xenith 14 the Xbox 360 part
// took any .iso, PlayStation 2 discs too) is moved to that one: renamed into its Documents, so nothing is copied,
// and added there.
void GiveBackStrayGames() {
  for (const Part& owner : g_parts) {
    int strays = 0;
    const fs::path root = Root(owner.emulator);
    for (NSDictionary* game in [owner.part games]) {
      NSString* path = game[XenithEmulatorGamePath];
      if (!path) {
        continue;
      }
      const fs::path file = path.fileSystemRepresentation;
      std::error_code ec;
      // Both canonical: the parts' paths begin with /private, Xenith's own folders without it.
      const auto inside = fs::relative(fs::weakly_canonical(file, ec), fs::weakly_canonical(root, ec), ec);
      if (ec || inside.empty() || *inside.begin() == ".." || !fs::is_regular_file(file, ec)) {
        continue;  // not the part's own copy, or not a single file
      }
      NSURL* url = [NSURL fileURLWithPath:path];
      if ([owner.part takesFile:url]) {
        continue;
      }
      ++strays;
      for (const Part& other : g_parts) {
        if (&other == &owner || ![other.part takesFile:url]) {
          continue;
        }
        const fs::path target = Root(other.emulator) / file.filename();
        if (fs::exists(target, ec)) {
          break;
        }
        fs::rename(file, target, ec);
        Log(std::format("{} belongs to the {} emulator, not the {} one: {}", file.filename().string(),
                        other.emulator.console, owner.emulator.console, ec ? ec.message() : "moved"));
        if (!ec) {
          Class<XenithEmulatorPart> part = other.part;
          [part addFile:[NSURL fileURLWithPath:Str(target.string())]
               progress:^(double) {}
                   done:^(NSString* problem) {
                     Log(std::format("add {} to the {} emulator: {}", target.filename().string(),
                                     std::string([NSStringFromClass(part) UTF8String]),
                                     problem ? problem.UTF8String : "done"));
                     [part refreshGames:^{ Changed(); }];
                   }];
        }
        break;
      }
    }
    if (strays) {
      Log(std::format("{} files in the {} emulator's folder are not its games", strays, owner.emulator.console));
      [owner.part refreshGames:^{ Changed(); }];  // without the ones moved away
    }
  }
}

}  // namespace

// An Objective-C exception nobody caught: its reason (the object and the message it did not know, for one) goes to
// Xenith's log before the app ends, as the crash report has only the stack. Set after the parts open, which may set
// their own; theirs is called after.
NSUncaughtExceptionHandler* g_uncaught_before = nullptr;
void LogUncaught(NSException* exception) {
  Log(std::format("uncaught exception {}: {}\n{}", exception.name.UTF8String ?: "",
                  exception.reason.UTF8String ?: "",
                  [exception.callStackSymbols componentsJoinedByString:@"\n"].UTF8String ?: ""));
  if (g_uncaught_before) {
    g_uncaught_before(exception);
  }
}

void OpenEmulators() {
  if (@available(iOS 26.0, *)) {
  } else {
    return;  // the emulators are built for iOS 26
  }
  static EmulatorHost* const host = [EmulatorHost new];
  // Manic EMU, a part of builds of 2026-12-15 that was taken out again, left its games and data in folders of this
  // name; no part uses them now.
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    const Emulator retired{"manic", @"Classic Consoles", @"Manic EMU"};
    for (const fs::path& folder : {Root(retired), Library(retired)}) {
      std::error_code ec;
      if (fs::exists(folder, ec)) {
        const auto removed = fs::remove_all(folder, ec);
        Log(std::format("removed Manic EMU's {} ({} files){}", folder.parent_path().parent_path().filename().string(),
                        removed == static_cast<std::uintmax_t>(-1) ? 0 : removed, ec ? ": " + ec.message() : ""));
      }
    }
  });
  const auto load = [](const Known& known) -> bool {
    NSString* path = [NSBundle.mainBundle.privateFrameworksPath
        stringByAppendingFormat:@"/%@.framework/%@", known.framework, known.framework];
    if (![NSFileManager.defaultManager fileExistsAtPath:path]) {
      return false;
    }
    const CFTimeInterval start = CACurrentMediaTime();
    if (!dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL)) {
      Log(std::format("the {} part did not load: {}", known.emulator.console, dlerror() ?: ""));
      return false;
    }
    Class<XenithEmulatorPart> part = NSClassFromString(known.framework);
    if (![part conformsToProtocol:@protocol(XenithEmulatorPart)]) {
      return false;
    }
    std::error_code ec;
    const fs::path documents = Root(known.emulator), library = Library(known.emulator);
    fs::create_directories(documents, ec);
    fs::create_directories(library, ec);
    [part openWithDocuments:[NSURL fileURLWithPath:Str(documents.string()) isDirectory:YES]
                    library:[NSURL fileURLWithPath:Str(library.string()) isDirectory:YES]
                       host:host];
    g_emulators.push_back(known.emulator);
    g_parts.push_back({.emulator = known.emulator, .part = part});
    Log(std::format("{} part loaded in {:.0f} ms", known.emulator.console, (CACurrentMediaTime() - start) * 1000));
    return true;
  };
  for (const Known& known : kKnown) {
    load(known);
  }
  TakeJITRoom();  // taken as Xenith started; again here only if that found no room
  Log(g_jit_room.taken);
  g_uncaught_before = NSGetUncaughtExceptionHandler();
  NSSetUncaughtExceptionHandler(&LogUncaught);
  ReadGames();
  // Then what is on disk now, which may have changed while Xenith was closed (a new install also moves the app's
  // folders, so the paths the parts kept are old until then).
  for (Part& part : g_parts) {
    [part.part refreshGames:^{
      Changed();
      GiveBackStrayGames();
    }];
  }
}

const std::vector<Emulator>& Emulators() { return g_emulators; }

const std::vector<const Game*>& EmulatedGames() { return g_listed; }

const Game* EmulatedVersion(const Game& native) {
  if (const auto found = g_copies.find(Upper(native.title_id)); found != g_copies.end()) {
    return found->second;
  }
  for (Part& part : g_parts) {
    if (part.emulator.console != native.console || native.image.empty()) {
      continue;
    }
    const std::string path = (GameFolder(GamesFolder(), native) / native.image).string();
    Game& game = part.games[path];  // not listed: it is the native game's
    game = native;
    game.id = "emu-" + native.id;
    game.emulator = part.emulator.console;
    game.file = path;
    return &game;
  }
  return nullptr;
}

UIImage* EmulatedPicture(const Game& game, bool wide) {
  Part* part = PartOf(game);
  if (!part) {
    return nil;
  }
  const auto key = std::pair(game.file, wide);
  if (const auto found = part->pictures.find(key); found != part->pictures.end()) {
    return found->second ?: (wide ? nil : part->icons[game.file]);
  }
  part->pictures[key] = nil;
  NSString* file = Str(game.file);
  // A picture the emulator has at hand comes back before pictureOf returns, while the library may be
  // drawing a cell: then it is only kept and returned. One that comes later is kept on the main
  // thread, and the library is told once, after the work at hand, as reloading it from inside a
  // cell's drawing ends the app.
  __block bool asking = true;
  __block UIImage* at_hand = nil;
  [part->part pictureOf:file wide:wide done:^(UIImage* picture) {
    if (!picture) {
      return;
    }
    if (asking && NSThread.isMainThread) {
      at_hand = picture;
      return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      for (Part& each : g_parts) {
        if (each.games.count(file.UTF8String)) {
          each.pictures[std::pair(std::string(file.UTF8String), wide)] = picture;
        }
      }
      static bool told;
      if (!told) {
        told = true;
        dispatch_async(dispatch_get_main_queue(), ^{
          told = false;
          [NSNotificationCenter.defaultCenter postNotificationName:xenith::EmulatorGamesChanged object:nil];
        });
      }
    });
  }];
  asking = false;
  if (at_hand) {
    part->pictures[key] = at_hand;
    return at_hand;
  }
  return wide ? nil : part->icons[game.file];
}

NSString* EmulatorName(const Game& game) {
  Part* part = PartOf(game);
  return part ? part->emulator.maker : @"";
}

bool HasEmulator(const std::string& console) { return PartNamed(console) != nullptr; }

std::string PlayingEmulator(const Game& game) {
  Part* part = PartOf(game);
  return part ? part->emulator.console : game.emulator;
}

void SetEmulatorEvents(EmulatorEvents events) { g_events = std::move(events); }


void PlayEmulatedGame(const Game& game) {
  Part* part = PartOf(game);
  if (!part || g_running) {
    return;
  }
  g_running = part;
  SaveSignals(part);
  Log(std::format("play {} with the {} emulator", game.id, part->emulator.console));
  g_asked = &game;
  [part->part play:Str(game.file)];
  if (![part->part isRunning]) {  // it did not start, and said why
    RestoreSignals(nullptr);
    g_running = nullptr;
    g_asked = nullptr;
  }
}

void QuitEmulatedGame() {
  if (g_running) {
    [g_running->part quit];
  }
}

bool EmulatedGameRunning() { return g_game != nullptr; }

bool EmulatorPageIsOpen() { return g_page_open; }

static void OpenPage(Part* part, void (^open)(Class<XenithEmulatorPart>, void (^)(void)), void (^closed)(void)) {
  if (!part || g_page_open || g_running) {
    return;
  }
  g_page_open = true;
  g_running = part;  // a game can be started from the emulator's pages
  open(part->part, ^{
    g_page_open = false;
    if (!g_game) {
      g_running = nullptr;
    }
    Changed();
    if (closed) {
      closed();
    }
  });
}

void OpenEmulatorSettings(const std::string& console, void (^closed)(void)) {
  for (Part& part : g_parts) {
    if (part.emulator.console == console) {
      OpenPage(&part, ^(Class<XenithEmulatorPart> emulator, void (^done)(void)) { [emulator openSettingsClosed:done]; },
               closed);
    }
  }
}

void OpenEmulatedGamePage(const Game& game, void (^closed)(void)) {
  NSString* file = Str(game.file);
  OpenPage(PartOf(game), ^(Class<XenithEmulatorPart> emulator, void (^done)(void)) {
    [emulator openGame:file closed:done];
  }, closed);
}

std::string DeleteEmulatedGame(const Game& game) {
  const Part* part = PartOf(game);
  if (!part) {
    return "No emulator in Xenith plays this game.";
  }
  if (EmulatedGameRunning()) {
    return "Quit the game that is running first.";
  }
  std::error_code ec;
  const fs::path file = fs::weakly_canonical(game.file, ec), root = fs::weakly_canonical(Root(part->emulator), ec);
  const fs::path inside = file.lexically_relative(root);
  if (game.file.empty() || inside.empty() || *inside.begin() == ".." || *inside.begin() == ".") {
    return "This game's file is not in Xenith's own folder (it may be in your linked folder), so Xenith leaves it. "
           "Delete it in the Files app.";
  }
  std::vector<fs::path> gone{file};
  const std::string stem = file.stem().string();
  std::string ending = file.extension().string();
  std::ranges::transform(ending, ending.begin(), [](unsigned char c) { return char(std::tolower(c)); });
  if (ending == ".cue" || ending == ".bin") {  // a disc image in two files
    for (const char* other : {".cue", ".bin", ".CUE", ".BIN"}) {
      gone.push_back(file.parent_path() / (stem + other));
    }
  }
  for (const auto& art : fs::directory_iterator(file.parent_path() / ".boxart", ec)) {  // EspressU's covers
    if (art.path().filename().string().starts_with(stem + ".")) {
      gone.push_back(art.path());
    }
  }
  uint64_t freed = 0;
  for (const fs::path& each : gone) {
    std::error_code problem;
    if (!fs::exists(each, problem)) {
      continue;
    }
    if (fs::is_directory(each, problem)) {
      for (const auto& inner : fs::recursive_directory_iterator(each, problem)) {
        std::error_code size;
        freed += inner.is_regular_file(size) ? inner.file_size(size) : 0;
      }
    } else {
      freed += fs::file_size(each, problem);
    }
    fs::remove_all(each, problem);
  }
  if (fs::exists(file, ec)) {
    return "The file could not be deleted.";
  }
  xenith::Log(std::format("deleted {} ({}, {} MB)", game.id, file.filename().string(), freed >> 20));
  return "";
}

const Emulator* EmulatorOf(const Game& game) {
  const Part* part = PartOf(game);
  return part ? &part->emulator : nullptr;
}

const Emulator* EmulatorFor(const fs::path& file) {
  NSURL* url = [NSURL fileURLWithPath:Str(file.string())];
  // The later parts first: their checks are narrower (the Xbox 360 part takes any folder, the Wii U part only one
  // of a Wii U game's).
  for (auto part = g_parts.rbegin(); part != g_parts.rend(); ++part) {
    if ([part->part takesFile:url]) {
      return &part->emulator;
    }
  }
  return nullptr;
}

std::string AddToEmulator(const Emulator& emulator, const fs::path& file, const std::function<void(double)>& progress,
                          const std::string& setup) {
  __block Class<XenithEmulatorPart> part = nil;
  dispatch_sync(dispatch_get_main_queue(), ^{
    for (const Part& each : g_parts) {
      if (each.emulator.console == emulator.console) {
        part = each.part;
      }
    }
  });
  if (!part) {
    return "no emulator for it";
  }
  if (!setup.empty() && ![(id)part respondsToSelector:@selector(addFile:forSetup:progress:done:)]) {
    return "the emulator takes no such file";
  }
  dispatch_semaphore_t finished = dispatch_semaphore_create(0);
  __block NSString* problem = nil;
  const auto report = progress;
  NSURL* url = [NSURL fileURLWithPath:Str(file.string())];
  NSString* item = setup.empty() ? nil : Str(setup);
  dispatch_async(dispatch_get_main_queue(), ^{
    void (^finish)(NSString*) = ^(NSString* text) {
      problem = text;
      dispatch_semaphore_signal(finished);
    };
    if (item) {
      [part addFile:url forSetup:item progress:^(double share) { report(share); } done:finish];
    } else {
      [part addFile:url progress:^(double share) { report(share); } done:finish];
    }
  });
  dispatch_semaphore_wait(finished, DISPATCH_TIME_FOREVER);
  Log(std::format("add {} to the {} emulator: {}", file.filename().string(), emulator.console,
                  problem ? problem.UTF8String : "done"));
  return problem ? problem.UTF8String : "";
}

void ReloadEmulatedGames() {
  for (Part& part : g_parts) {
    [part.part refreshGames:^{ Changed(); }];
  }
}

}  // namespace xenith
