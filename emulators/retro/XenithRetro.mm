// Xenith's part for the small consoles: NES, SNES, Game Boy, Game Boy Color, Game Boy Advance, Nintendo DS and 3DS,
// PlayStation, Mega Drive, Master System, Game Gear, PC Engine and arcade machines, as an emulator part of Xenith (see XenithEmulatorPart.h). The emulators are libretro cores, each a framework of its own in
// Xenith's Frameworks folder; the files here are all there is around them. Two of the cores, melonDS and Azahar, make code
// while they run (JIT): their memory for it is Xenith's room (core_jit.py), and Xenith attaches the debugger.
//
//   XenithRetro.mm   the consoles, files and covers, the game's window, controllers, what Xenith calls
//   discs.mm         discs, arcade sets and system files: what they are, and their import
//   player.mm        the running game: core, picture, sound, saves, states, rewind
//   hardware.mm      the picture of a core that draws with the graphics chip
//   senses.mm        motion, microphone, and the memory for a core's own code
//   picture.mm       drawing, and shaders
//   controls.mm      touch controls, skins, shortcuts, extra buttons and their editor
//   menu.mm          the menu and all settings; settings.mm keeps them
//   achievements.mm  RetroAchievements; netplay.mm: two players in one network
//
// One game runs at a time. Its core is used only by the game's own thread (RunGame); the main thread leaves it orders
// (Later) and takes the finished pictures. Built with automatic reference counting.

#include <dlfcn.h>

#include <fcntl.h>
#include <sys/clonefile.h>
#include <sys/stat.h>
#include <zlib.h>

#import "controls.h"
#import "cover_index.h"
#import "discs.h"
#import "keyboard.h"
#import "menu.h"
#import "picture.h"

using namespace xr;

namespace xr {

// ---- The consoles --------------------------------------------------------------------------------------------------

namespace {
constexpr CoreKind kNestopia{"nestopia", "Nestopia", CoreKind::kHere}, kBismuth{"bismuth", "Bismuth", CoreKind::kHere}, kBsnes{"bsnes", "bsnes", CoreKind::kAtUnload},
    kSnes9x{"snes9x", "Snes9x", CoreKind::kHere}, kMesenS{"mesen-s", "Mesen-S", CoreKind::kHere},
    // mGBA ended a Game Boy game after a Game Boy Advance one by freeing a sound buffer it had freed before.
    kMgba{"mgba", "mGBA", CoreKind::kHere, false, false, 0, "", true},
    kGambatte{"gambatte", "Gambatte", CoreKind::kHere}, kVbam{"vbam", "VBA-M", CoreKind::kHere}, kGpsp{"gpsp", "gpSP", CoreKind::kHere},
    kMelon{"melondsds", "melonDS", CoreKind::kHere, false, true, 16, "Nintendo DS"},
    kDesmume{"desmume", "DeSmuME", CoreKind::kItself, true},
    kAzahar{"azahar", "Azahar", CoreKind::kItself, true, false, 256, "Nintendo 3DS"},
    kPcsx{"pcsx.rearmed", "PCSX-ReARMed", CoreKind::kHere, true}, kBeetle{"mednafen.psx.hw", "Beetle PSX HW", CoreKind::kHere, true},
    kClown{"clownmdemu", "ClownMDEmu", CoreKind::kHere}, kPico{"picodrive", "PicoDrive", CoreKind::kHere},
    kGear{"gearsystem", "Gearsystem", CoreKind::kHere}, kPce{"mednafen.pce", "Beetle PCE", CoreKind::kHere},
    // FinalBurn Neo frees what it did not make when it is started a second time.
    kFbneo{"fbneo", "FinalBurn Neo", CoreKind::kItself, true, false, 0, "", true}, kMame{"mame", "MAME", CoreKind::kItself, true},
    kMupen{"mupen64plus.next", "Mupen64Plus-Next", CoreKind::kHere, false, false, 64, "Nintendo 64"},
    kFlycast{"flycast", "Flycast", CoreKind::kItself, true, false, 64, "Dreamcast", false, true},
    kSaturn{"mednafen.saturn", "Beetle Saturn", CoreKind::kItself, true}, kYabause{"yabause", "Yabause", CoreKind::kItself, true},
    kSwan{"mednafen.wswan", "Beetle Cygne", CoreKind::kHere}, kNgp{"mednafen.ngp", "Beetle NeoPop", CoreKind::kItself},
    kVirtual{"mednafen.vb", "Beetle VB", CoreKind::kHere}, kHandy{"handy", "Handy", CoreKind::kItself},
    kStella{"stella", "Stella", CoreKind::kHere}, kProSystem{"prosystem", "ProSystem", CoreKind::kHere},
    kDosbox{"dosbox.pure", "DOSBox Pure", CoreKind::kItself, true, false, 16, "DOS"}, kScumm{"scummvm", "ScummVM", CoreKind::kItself, true};
// As the cores put the two screens into their picture: one above the other.
constexpr Twin kDS{{{0, 0, 1, 0.5, 4.0 / 3}, {0, 0.5, 1, 0.5, 4.0 / 3}}}, k3DS{{{0, 0, 1, 0.5, 5.0 / 3}, {0, 0.5, 0.8, 0.5, 4.0 / 3}}};
}  // namespace

static const std::array<Machine, 24> kMachines{{
    {"nes", "NES", {&kNestopia, &kBismuth}, {"nes"}, "Nintendo_-_Nintendo_Entertainment_System", false, false, 2, 7},
    {"snes", "SNES", {&kBsnes, &kSnes9x, &kMesenS}, {"sfc", "smc"}, "Nintendo_-_Super_Nintendo_Entertainment_System", true, true, 2, 3},
    {"gb", "Game Boy", {&kMgba, &kGambatte, &kVbam, &kMesenS}, {"gb"}, "Nintendo_-_Game_Boy", false, false, 1, 4},
    {"gbc", "Game Boy Color", {&kMgba, &kGambatte, &kVbam, &kMesenS}, {"gbc"}, "Nintendo_-_Game_Boy_Color", false, false, 1, 6},
    {"gba", "Game Boy Advance", {&kMgba, &kVbam, &kGpsp}, {"gba"}, "Nintendo_-_Game_Boy_Advance", true, false, 1, 5},
    {"nds", "Nintendo DS", {&kMelon, &kDesmume}, {"nds", "dsi", "ids"}, "Nintendo_-_Nintendo_DS", true, true, 1, 18, &kDS, false, false,
     size_t(1) << 30, true},
    {"3ds", "Nintendo 3DS", {&kAzahar}, {"3ds", "cci", "cxi", "app", "3dsx", "zcci", "zcxi", "z3dsx"}, "Nintendo_-_Nintendo_3DS", true, true,
     1, 62, &k3DS, true, true, size_t(8) << 30, true},
    {"ps1", "PlayStation", {&kPcsx, &kBeetle}, {}, "Sony_-_PlayStation", true, true, 2, 12, nullptr, false, false, size_t(1) << 30, true},
    {"md", "Mega Drive", {&kClown, &kPico}, {"md", "gen"}, "Sega_-_Mega_Drive_-_Genesis", true, true, 2, 1},
    {"ms", "Master System", {&kGear, &kPico}, {"sms", "sg"}, "Sega_-_Master_System_-_Mark_III", false, false, 2, 11},
    {"gg", "Game Gear", {&kGear, &kPico}, {"gg"}, "Sega_-_Game_Gear", false, false, 1, 15},
    {"pce", "PC Engine", {&kPce}, {"pce", "sgx"}, "NEC_-_PC_Engine_-_TurboGrafx_16", true, true, 4, 8, nullptr, false, false, size_t(64) << 20, true},
    {"arcade", "Arcade", {&kFbneo, &kMame}, {}, "FBNeo_-_Arcade_Games", true, true, 4, 27, nullptr, false, false, size_t(1) << 30, true},
    {"n64", "Nintendo 64", {&kMupen}, {"n64", "z64", "v64"}, "Nintendo_-_Nintendo_64", true, true, 4, 2, nullptr, true, false, size_t(64) << 20, false, true},
    {"dc", "Dreamcast", {&kFlycast}, {}, "Sega_-_Dreamcast", true, true, 4, 40, nullptr, true, false, size_t(2) << 30, true, true},
    {"saturn", "Saturn", {&kSaturn, &kYabause}, {}, "Sega_-_Saturn", true, true, 2, 39, nullptr, false, false, size_t(1) << 30, true},
    {"ws", "WonderSwan", {&kSwan}, {"ws", "wsc", "pc2"}, "Bandai_-_WonderSwan", false, false, 1, 53},
    {"ngp", "Neo Geo Pocket", {&kNgp}, {"ngp", "ngc", "ngpc"}, "SNK_-_Neo_Geo_Pocket", false, false, 1, 14},
    {"vb", "Virtual Boy", {&kVirtual}, {"vb", "vboy"}, "Nintendo_-_Virtual_Boy", true, false, 1, 28},
    {"lynx", "Atari Lynx", {&kHandy}, {"lnx"}, "Atari_-_Lynx", false, false, 1, 13},
    {"a26", "Atari 2600", {&kStella}, {"a26"}, "Atari_-_2600", false, false, 2, 25},
    {"a78", "Atari 7800", {&kProSystem}, {"a78"}, "Atari_-_7800", false, false, 2, 51},
    {"dos", "DOS", {&kDosbox}, {}, "DOS", true, true, 2, 0, nullptr, true, false, size_t(4) << 30, true, true, true},
    {"scummvm", "ScummVM", {&kScumm}, {}, "ScummVM", false, false, 1, 0, nullptr, false, false, size_t(8) << 30, true, true, true},
}};

const std::vector<Machine>& Machines() {
  static const std::vector<Machine> there = [] {
    std::vector<Machine> found;
    for (Machine machine : kMachines) {
      machine.first = machine.cores[0];
      const auto end = std::stable_partition(machine.cores.begin(), machine.cores.end(), [](const CoreKind* core) {
        return core && [NSFileManager.defaultManager fileExistsAtPath:CoreFile(core->id)];
      });
      std::fill(end, machine.cores.end(), nullptr);
      if (machine.cores[0]) {
        found.push_back(machine);
      }
    }
    return found;
  }();
  return there;
}

const Machine* MachineFor(NSString* file) {
  // Discs and arcade sets have endings of no one console: their folder says whose they are.
  if (const NSRange roms = [file rangeOfString:@"/Retro Consoles/ROMs/"]; roms.location != NSNotFound) {
    NSArray<NSString*>* rest = [file substringFromIndex:NSMaxRange(roms)].pathComponents;
    if (const Machine* machine = rest.count > 1 ? MachineNamed(rest[0]) : nullptr) {
      return machine;
    }
  }
  const std::string ending = file.pathExtension.lowercaseString.UTF8String ?: "";
  for (const Machine& machine : Machines()) {
    for (const char* each : machine.endings) {
      if (each && ending == each) {
        return &machine;
      }
    }
  }
  return nullptr;
}

const Machine* MachineNamed(NSString* id) {
  for (const Machine& machine : Machines()) {
    if ([id isEqualToString:@(machine.id)]) {
      return &machine;
    }
  }
  return nullptr;
}

NSString* g_documents;
NSString* g_library;
id<XenithEmulatorHost> g_host;

NSBundle* Part() { return [NSBundle bundleForClass:XenithRetro.class]; }

NSString* Folder(NSString* parent, NSString* name) {
  NSString* path = name.length ? [parent stringByAppendingPathComponent:name] : parent;
  [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
  return path;
}

void Trace(NSString* line) {
  NSString* text = [@"retro: " stringByAppendingString:line];
  if (NSThread.isMainThread) {
    [g_host emulatorLog:text];
  } else {
    dispatch_async(dispatch_get_main_queue(), ^{ [g_host emulatorLog:text]; });
  }
}

// ---- The window and the game's start and end (the main thread) -------------------------------------------------------

UIWindow* g_window;
RetroScreen* g_screen;
bool g_menu = false;

namespace {
UIWindow* g_below;
bool g_inactive = false;  // Xenith is not in front
AVAudioSessionCategory g_category;  // Xenith's, given back after the game
bool g_again = false;  // the game is started anew: Xenith need not know
NSArray<NSDictionary*>* g_games = @[];  // path, title, console
NSString* g_pending;    // a game that waits for JIT
void (^g_settings_closed)(void);
}  // namespace

UIWindowScene* ActiveScene() {
  UIWindowScene* found = nil;
  for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
    if ([scene isKindOfClass:UIWindowScene.class] && [scene.session.role isEqualToString:UIWindowSceneSessionRoleApplication] &&
        (!found || scene.activationState == UISceneActivationStateForegroundActive)) {
      found = (UIWindowScene*)scene;
    }
  }
  return found;
}

namespace {

void ShowWindow(UIViewController* root) {
  UIWindowScene* scene = ActiveScene();
  g_below = scene.keyWindow;
  g_window = [[UIWindow alloc] initWithWindowScene:scene];
  g_window.backgroundColor = UIColor.blackColor;
  g_window.rootViewController = root;
  [g_window makeKeyAndVisible];
}

void HideWindow() {
  g_window.hidden = YES;
  g_window.rootViewController = nil;
  g_window = nil;
  [g_below makeKeyWindow];
  g_below = nil;
}

}  // namespace

void KeepForLibrary();

void UsePause() {
  if (!g_run) {
    return;
  }
  const bool pause = g_inactive || g_menu;
  if (g_run->paused.exchange(pause) == pause) {
    return;
  }
  UIApplication.sharedApplication.idleTimerDisabled = !pause;
  if (pause) {
    PauseSound();
    if (g_inactive) {
      KeepForLibrary();
    }
    Later([] {
      KeepSave();
      KeepLast();  // Xenith may be ended while it is in the background
      if (!NetOn() && !KeepOwnSave()) {
        g_run->lost = g_run->quit = true;
      }
    });
  } else {
    StartSound();
    Later([] {});
  }
}

namespace {

void WatchScene() {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    for (NSNotificationName name in @[ UISceneWillDeactivateNotification, UISceneDidActivateNotification ]) {
      [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(NSNotification* note) {
        if (g_run && note.object == g_window.windowScene) {
          g_inactive = [name isEqualToString:UISceneWillDeactivateNotification];
          UsePause();
        }
      }];
    }
    [NSNotificationCenter.defaultCenter addObserverForName:AVAudioSessionInterruptionNotification object:nil
                                                     queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification* note) {
      if (g_run && !g_run->paused &&
          [note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeEnded) {
        [AVAudioSession.sharedInstance setActive:YES error:nil];
        StartSound();
      }
    }];
  });
}

}  // namespace

// A core that is in an endless loop never comes back. Its thread cannot be stopped from outside: only a new start helps.
void WatchEnd() {
  Running* const waiting = g_run;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    if (!waiting || g_run != waiting || !g_screen || g_screen.presentedViewController) {
      return;
    }
    Trace(@"the core does not come back");
    UIAlertController* told = [UIAlertController
        alertControllerWithTitle:@"The Emulator Hangs"
                         message:[NSString stringWithFormat:@"%s does not answer any more. Close Xenith in the app switcher and open it again. Saves made in the game are kept.",
                                                            waiting->kind->name]
                  preferredStyle:UIAlertControllerStyleAlert];
    [told addAction:[UIAlertAction actionWithTitle:@"Keep Waiting" style:UIAlertActionStyleCancel handler:^(UIAlertAction*) { WatchEnd(); }]];
    [g_screen presentViewController:told animated:YES completion:nil];
  });
}

// For "Continue" in Xenith's library: where the player stopped.
void KeepForLibrary() {
  using Keep = void (*)(const char* file, const void* picture);
  static const auto keep = reinterpret_cast<Keep>(dlsym(RTLD_DEFAULT, "XenithKeepLastPicture"));
  if (UIImage* picture = keep && g_run && !g_run->broken && !Visiting() ? PictureNow(2) : nil) {
    keep(g_run->path.fileSystemRepresentation, (__bridge const void*)picture);
  }
}

// From the game's thread, as its last act.
void Ended(NSString* problem) {
  dispatch_async(dispatch_get_main_queue(), ^{
    g_run->thread.join();
    StopSound();
    StopSenses();
    NetStop();
    AchievementsStop();
    [AVAudioSession.sharedInstance setCategory:g_category ?: AVAudioSessionCategorySoloAmbient error:nil];
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    [g_screen dismissViewControllerAnimated:NO completion:nil];
    g_screen = nil;
    HideWindow();
    NSString* path = g_run->path;
    const bool again = g_run->again && !problem;
    if (!problem) {
      KeepForLibrary();
    }
    delete g_run;
    g_run = nullptr;
    EndVisit();
    g_menu = g_inactive = false;
    if (problem) {
      [g_host emulatorGame:path needsAttention:problem];
    }
    if (again) {
      g_again = true;
      [XenithRetro play:path];
      g_again = false;
    }
    if (!g_run) {
      [g_host emulatorGameEnded:path];
    }
  });
}

// ---- Controllers ---------------------------------------------------------------------------------------------------

// Buttons by their place, as on Nintendo's own controllers: the right one is A, the lower one B.
uint16_t MenuMask(GCExtendedGamepad* pad) {
  uint16_t mask = 0;
  const auto add = [&](bool on, unsigned id) { mask |= on ? Bit(id) : 0; };
  add(pad.buttonA.pressed, RETRO_DEVICE_ID_JOYPAD_B);
  add(pad.buttonB.pressed, RETRO_DEVICE_ID_JOYPAD_A);
  add(pad.buttonX.pressed, RETRO_DEVICE_ID_JOYPAD_Y);
  add(pad.buttonY.pressed, RETRO_DEVICE_ID_JOYPAD_X);
  add(pad.leftShoulder.pressed || pad.leftTrigger.value > 0.5f, RETRO_DEVICE_ID_JOYPAD_L);
  add(pad.rightShoulder.pressed || pad.rightTrigger.value > 0.5f, RETRO_DEVICE_ID_JOYPAD_R);
  add(pad.buttonMenu.pressed, RETRO_DEVICE_ID_JOYPAD_START);
  add(pad.buttonOptions.pressed, RETRO_DEVICE_ID_JOYPAD_SELECT);
  const float x = pad.leftThumbstick.xAxis.value, y = pad.leftThumbstick.yAxis.value;
  add(pad.dpad.up.pressed || y > 0.5f, RETRO_DEVICE_ID_JOYPAD_UP);
  add(pad.dpad.down.pressed || y < -0.5f, RETRO_DEVICE_ID_JOYPAD_DOWN);
  add(pad.dpad.left.pressed || x < -0.5f, RETRO_DEVICE_ID_JOYPAD_LEFT);
  add(pad.dpad.right.pressed || x > 0.5f, RETRO_DEVICE_ID_JOYPAD_RIGHT);
  return mask;
}

NSArray<GCExtendedGamepad*>* Pads() {
  NSMutableArray* pads = [NSMutableArray array];
#if TARGET_OS_SIMULATOR
  if ([NSProcessInfo.processInfo.arguments containsObject:@"--touch"]) {  // the simulator always has a controller
    return pads;
  }
#endif
  for (GCController* each in GCController.controllers) {
    if (each.extendedGamepad) {
      [pads addObject:each.extendedGamepad];
    }
  }
  return pads;
}

namespace {
// What each button does now, looked up once for each change of the settings.
struct Bound {
  uint16_t mask = 0;
  bool turbo = false;
  NSString* function;
};
constexpr int kPadButtons = 14;
constexpr float kFar = 0.15f;  // a real stick's rest, for a console that has sticks
const std::array<Bound, kPadButtons>& Bindings() {
  static std::array<Bound, kPadButtons> bound;
  static uint64_t changes = ~uint64_t(0);
  if (changes != g_changes) {
    changes = g_changes;
    NSArray* names = @[ @"A", @"B", @"X", @"Y", @"LB", @"RB", @"LT", @"RT", @"Menu", @"Options", @"LS", @"RS", @"RU", @"RD" ];
    for (int i = 0; i < kPadButtons; ++i) {
      NSString* target = TargetOf(names[NSUInteger(i)]);
      const bool turbo = [target hasPrefix:@"turbo "];
      const uint16_t mask = MaskOf(turbo ? [target substringFromIndex:6] : target ?: @"");
      bound[size_t(i)] = {mask, turbo, mask || !target.length ? nil : target};
    }
  }
  return bound;
}
}  // namespace

uint16_t PadMask(GCExtendedGamepad* pad) {
  static std::map<const void*, uint32_t> before;
  const float right = pad.rightThumbstick.yAxis.value;
  const std::array<bool, kPadButtons> down = {
      pad.buttonA.pressed, pad.buttonB.pressed, pad.buttonX.pressed, pad.buttonY.pressed, pad.leftShoulder.pressed, pad.rightShoulder.pressed,
      pad.leftTrigger.value > 0.5f, pad.rightTrigger.value > 0.5f, pad.buttonMenu.pressed, pad.buttonOptions.pressed,
      pad.leftThumbstickButton.pressed, pad.rightThumbstickButton.pressed, right > 0.6f, right < -0.6f};
  uint16_t mask = 0;
  uint32_t now = 0;
  uint32_t& last = before[(__bridge const void*)pad];
  const bool beat = std::fmod(CACurrentMediaTime() * 12, 1) < 0.5;
  const auto bound = Bindings();
  for (size_t i = 0; i < down.size(); ++i) {
    now |= down[i] ? 1u << i : 0;
    mask |= down[i] && (!bound[i].turbo || beat) ? bound[i].mask : 0;
  }
  const uint32_t changed = now ^ last;
  last = now;
  for (size_t i = 0; i < down.size(); ++i) {
    if ((changed >> i & 1) && bound[i].function) {
      if (Holds(bound[i].function)) {
        Hold(bound[i].function, down[i]);
      } else if (down[i] && !g_menu) {
        Perform(bound[i].function);
      }
    }
  }
  float x = pad.leftThumbstick.xAxis.value, y = pad.leftThumbstick.yAxis.value;
  const float dead = float(Number(@"DeadZone")) / 100;
  if (g_run && (g_run->machine->sticks || g_run->analog)) {  // a stick of the console's own, not directions
    x = y = 0;
  }
  mask |= pad.dpad.up.pressed || y > dead ? Bit(RETRO_DEVICE_ID_JOYPAD_UP) : 0;
  mask |= pad.dpad.down.pressed || y < -dead ? Bit(RETRO_DEVICE_ID_JOYPAD_DOWN) : 0;
  mask |= pad.dpad.left.pressed || x < -dead ? Bit(RETRO_DEVICE_ID_JOYPAD_LEFT) : 0;
  mask |= pad.dpad.right.pressed || x > dead ? Bit(RETRO_DEVICE_ID_JOYPAD_RIGHT) : 0;
  return mask;
}

// ---- Files ---------------------------------------------------------------------------------------------------------

namespace {
// Whether the bytes are a cartridge of the console the name's ending says.
bool IsGame(NSString* name, NSData* data) {
  const Machine* machine = MachineFor(name);
  const auto* bytes = static_cast<const uint8_t*>(data.bytes);
  const size_t size = data.length;
  if (!machine || size > machine->largest) {
    return false;
  }
  const std::string id = machine->id;
  if (id == "nds") {
    return size > 0x200 && bytes[0x15C] == 0x56 && bytes[0x15D] == 0xCF;  // the checksum of Nintendo's logo
  }
  if (id == "3ds") {
    return size > 0x200 && (memcmp(bytes + 0x100, "NCSD", 4) == 0 || memcmp(bytes + 0x100, "NCCH", 4) == 0 || memcmp(bytes, "3DSX", 4) == 0 ||
                            memcmp(bytes, "Z3DS", 4) == 0);
  }
  if (id == "nes") {
    return size > 16 && memcmp(bytes, "NES\x1A", 4) == 0;
  }
  if (id == "gba") {
    return size > 0xC0 && bytes[0xB2] == 0x96;
  }
  if (id == "snes") {
    return size >= 0x8000 && (size % 1024 == 0 || size % 1024 == 512);  // no mark of its own; 512: a copier's header
  }
  if (id == "md") {
    return size > 0x200 && memmem(bytes + 0x100, 16, "SEGA", 4);
  }
  if (id == "ms" || id == "gg") {  // most have a mark, but not the Japanese ones
    return size >= 0x2000 && size <= size_t(4) << 20;
  }
  if (id == "pce") {
    return size >= 0x2000 && size <= size_t(4) << 20 && (size % 0x2000 == 0 || size % 0x2000 == 512);
  }
  if (id == "n64") {  // the three orders its bytes come in
    static constexpr uint8_t kStarts[3][4] = {{0x80, 0x37, 0x12, 0x40}, {0x37, 0x80, 0x40, 0x12}, {0x40, 0x12, 0x37, 0x80}};
    return size >= 0x1000 && std::any_of(std::begin(kStarts), std::end(kStarts), [&](const auto& start) { return !memcmp(bytes, start, 4); });
  }
  if (id == "ws") {  // the last sixteen bytes begin with a far jump
    return size >= 0x10000 && size <= size_t(16) << 20 && bytes[size - 16] == 0xEA;
  }
  if (id == "ngp") {
    return size > 0x40 && size <= size_t(4) << 20 && (!memcmp(bytes, "COPYRIGHT BY SNK", 16) || !memcmp(bytes, " LICENSED BY SNK", 16));
  }
  if (id == "vb") {  // it is repeated to fill the address space, so its size is a power of two
    return size >= 0x400 && size <= size_t(16) << 20 && (size & (size - 1)) == 0;
  }
  if (id == "lynx") {
    return size > 64 && !memcmp(bytes, "LYNX", 4);
  }
  if (id == "a26") {
    return size >= 0x400 && size <= size_t(1) << 20;
  }
  if (id == "a78") {
    return size > 128 && !memcmp(bytes + 1, "ATARI7800", 9);
  }
  return size >= 0x8000 && bytes[0x104] == 0xCE && bytes[0x105] == 0xED && bytes[0x106] == 0x66;  // Nintendo's logo
}

// Games under endings that say little: a .bin of the Mega Drive or the Ataris, and a .smd, whose bytes a copier put in
// another order. What is to be kept, and under which ending; nil: none of these.
NSData* Plain(NSString* name, NSData* data, NSString** kept) {
  NSString* ending = name.pathExtension.lowercaseString;
  *kept = @"md";
  const auto* bytes = static_cast<const uint8_t*>(data.bytes);
  const size_t size = data.length;
  if ([ending isEqualToString:@"bin"]) {
    if (size > 0x200 && size <= size_t(16) << 20 && memmem(bytes + 0x100, 16, "SEGA", 4)) {
      return data;
    }
    if (size > 128 && size <= size_t(1) << 20 && !memcmp(bytes + 1, "ATARI7800", 9)) {
      *kept = @"a78";
      return data;
    }
    // An Atari 2600 cartridge has no mark: its size, and an address of its own where the processor looks for its start.
    if ((size == 2048 || size == 4096 || size == 8192 || size == 12288 || size == 16384 || size == 32768) && bytes[size - 3] & 0x10 &&
        (bytes[size - 4] || bytes[size - 3] != 0xFF)) {
      *kept = @"a26";
      return data;
    }
    return nil;
  }
  if (![ending isEqualToString:@"smd"] || size < 0x4200 || size > size_t(16) << 20 || size % 0x4000 != 512) {
    return nil;
  }
  NSMutableData* plain = [NSMutableData dataWithLength:size - 512];
  auto* to = static_cast<uint8_t*>(plain.mutableBytes);
  for (size_t block = 0; block + 0x4000 <= size - 512; block += 0x4000) {
    for (size_t i = 0; i < 0x2000; ++i) {
      to[block + i * 2 + 1] = bytes[512 + block + i];
      to[block + i * 2] = bytes[512 + block + 0x2000 + i];
    }
  }
  return memmem(to + 0x100, 16, "SEGA", 4) ? plain : nil;
}
bool MayBePlain(NSString* name) { return [@[ @"bin", @"smd" ] containsObject:name.pathExtension.lowercaseString]; }

}  // namespace

std::vector<Packed> FilesInZip(NSData* zip) {
  std::vector<Packed> found;
  const auto* bytes = static_cast<const uint8_t*>(zip.bytes);
  const size_t size = zip.length;
  const auto u16 = [&](size_t at) { return size_t(bytes[at]) | size_t(bytes[at + 1]) << 8; };
  const auto u32 = [&](size_t at) { return u16(at) | u16(at + 2) << 16; };
  if (size < 22) {
    return found;
  }
  size_t end = size - 22;
  while (u32(end) != 0x06054b50) {
    if (end == 0 || size - end > 65557) {
      return found;
    }
    --end;
  }
  size_t at = u32(end + 16);
  for (size_t left = u16(end + 10); left && at + 46 <= size && u32(at) == 0x02014b50; --left) {
    const size_t length = u16(at + 28), next = at + 46 + length + u16(at + 30) + u16(at + 32);
    if (at + 46 + length > size) {
      break;
    }
    NSString* name = [[NSString alloc] initWithBytes:bytes + at + 46 length:length encoding:NSUTF8StringEncoding]
        ?: [[NSString alloc] initWithBytes:bytes + at + 46 length:length encoding:NSISOLatin1StringEncoding];
    const size_t local = u32(at + 42), packed = u32(at + 20), full = u32(at + 24);
    if (![name hasSuffix:@"/"] && full && local + 30 <= size) {
      const size_t start = local + 30 + u16(local + 26) + u16(local + 28);
      if (start <= size && packed <= size - start) {
        found.push_back({name, start, packed, full, int(u16(at + 10))});
      }
    }
    at = next;
  }
  return found;
}

NSData* Unpack(NSData* zip, const Packed& file) {
  const auto* from = static_cast<const uint8_t*>(zip.bytes) + file.start;
  if (file.method == 0) {
    return file.packed == file.size ? [NSData dataWithBytes:from length:file.size] : nil;
  }
  if (file.method != Z_DEFLATED || file.size > size_t(256) << 20) {
    return nil;
  }
  NSMutableData* out = [NSMutableData dataWithLength:file.size];
  z_stream stream{};
  stream.next_in = const_cast<Bytef*>(from);
  stream.avail_in = uInt(file.packed);
  stream.next_out = static_cast<Bytef*>(out.mutableBytes);
  stream.avail_out = uInt(file.size);
  if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) {
    return nil;
  }
  const int result = inflate(&stream, Z_FINISH);
  inflateEnd(&stream);
  return result == Z_STREAM_END && stream.total_out == file.size ? out : nil;
}

// The same into a file, for games that are larger than what should be held in memory.
bool UnpackTo(NSData* zip, const Packed& file, NSString* path) {
  FILE* out = fopen(path.fileSystemRepresentation, "wb");
  if (!out) {
    return false;
  }
  const auto* from = static_cast<const uint8_t*>(zip.bytes) + file.start;
  bool good = false;
  if (file.method == 0) {
    good = file.packed == file.size && fwrite(from, 1, file.size, out) == file.size;
  } else if (file.method == Z_DEFLATED) {
    z_stream stream{};
    if (inflateInit2(&stream, -MAX_WBITS) == Z_OK) {
      std::vector<uint8_t> piece(size_t(4) << 20);
      size_t read = 0, written = 0;
      int result = Z_OK;
      while (result == Z_OK) {
        if (!stream.avail_in && read < file.packed) {
          stream.next_in = const_cast<Bytef*>(from + read);
          stream.avail_in = uInt(std::min<size_t>(file.packed - read, size_t(64) << 20));
          read += stream.avail_in;
        }
        stream.next_out = piece.data();
        stream.avail_out = uInt(piece.size());
        result = inflate(&stream, Z_NO_FLUSH);
        const size_t made = piece.size() - stream.avail_out;
        written += made;
        if ((result != Z_OK && result != Z_STREAM_END) || written > file.size || fwrite(piece.data(), 1, made, out) != made) {
          result = Z_DATA_ERROR;
        }
      }
      good = result == Z_STREAM_END && written == file.size;
      inflateEnd(&stream);
    }
  }
  return fclose(out) == 0 && good;
}

bool UnpackAll(NSURL* file, NSString* to) {
  NSFileManager* files = NSFileManager.defaultManager;
  BOOL folder = NO;
  [files fileExistsAtPath:file.path isDirectory:&folder];
  if (folder) {
    [files removeItemAtPath:to error:nil];
    return [files copyItemAtPath:file.path toPath:to error:nil];
  }
  NSData* zip = [NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:nil];
  size_t written = 0, all = 0;
  for (const Packed& each : FilesInZip(zip)) {
    @autoreleasepool {
      if ([each.name hasPrefix:@"/"] || [each.name.pathComponents containsObject:@".."] || [each.name hasPrefix:@"__MACOSX"] ||
          (all += each.size) > (size_t(1) << 30)) {
        continue;  // nothing outside the folder, and no bomb
      }
      NSData* data = Unpack(zip, each);
      NSString* path = [to stringByAppendingPathComponent:each.name];
      Folder(path.stringByDeletingLastPathComponent, @"");
      written += data && [data writeToFile:path atomically:NO];
    }
  }
  return written > 0;
}

namespace {

// The games in a .zip, by their names; what is in them is looked at when they are unpacked.
std::vector<Packed> GamesInZip(NSData* zip) {
  std::vector<Packed> games = FilesInZip(zip);
  for (Packed& each : games) {
    each.name = each.name.lastPathComponent;
  }
  std::erase_if(games, [](const Packed& each) {
    const Machine* machine = MachineFor(each.name);
    const bool other = !machine && MayBePlain(each.name) && each.size <= size_t(16) << 20;
    return !(machine || other) || (machine && each.size > machine->largest) || [each.name hasPrefix:@"."];
  });
  std::erase_if(games, [&](const Packed& each) {  // such a one only when it is one
    if (MachineFor(each.name)) {
      return false;
    }
    @autoreleasepool {
      NSString* ending = nil;
      return Plain(each.name, Unpack(zip, each), &ending) == nil;
    }
  });
  return games;
}

}  // namespace

// A copy that costs nothing where the file system can share it, and tells how far it is where it cannot.
// NSFileManager's own comparison reads in small pieces: minutes for a game of 4 GB on a phone.
bool SameFile(NSString* a, NSString* b, void (^progress)(double)) {
  const int one = open(a.fileSystemRepresentation, O_RDONLY), other = open(b.fileSystemRepresentation, O_RDONLY);
  struct stat first {}, second {};
  bool same = one >= 0 && other >= 0 && fstat(one, &first) == 0 && fstat(other, &second) == 0 && first.st_size == second.st_size;
  if (same && first.st_ino != second.st_ino) {
    constexpr size_t kPiece = size_t(8) << 20;
    std::vector<uint8_t> x(kPiece), y(kPiece);
    for (const int file : {one, other}) {
      fcntl(file, F_NOCACHE, 1);  // read once: not worth pushing other things out of memory
    }
    for (off_t at = 0; same && at < first.st_size;) {
      const size_t want = size_t(std::min<off_t>(off_t(kPiece), first.st_size - at));
      __block bool read = false;
      const dispatch_semaphore_t ready = dispatch_semaphore_create(0);
      uint8_t* const to = y.data();
      dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{  // both at once
        read = pread(other, to, want, at) == ssize_t(want);
        dispatch_semaphore_signal(ready);
      });
      const bool mine = pread(one, x.data(), want, at) == ssize_t(want);
      dispatch_semaphore_wait(ready, DISPATCH_TIME_FOREVER);
      same = mine && read && memcmp(x.data(), y.data(), want) == 0;
      at += off_t(want);
      progress(double(at) / double(first.st_size));
    }
  }
  for (const int file : {one, other}) {
    if (file >= 0) {
      close(file);
    }
  }
  return same;
}

bool Copy(NSString* from, NSString* to, void (^progress)(double)) {
  if (clonefile(from.fileSystemRepresentation, to.fileSystemRepresentation, 0) == 0) {
    return true;
  }
  FILE* in = fopen(from.fileSystemRepresentation, "rb");
  FILE* out = in ? fopen(to.fileSystemRepresentation, "wb") : nullptr;
  bool good = out != nullptr;
  if (good) {
    fseeko(in, 0, SEEK_END);
    const double all = MAX(1.0, double(ftello(in)));
    fseeko(in, 0, SEEK_SET);
    std::vector<uint8_t> piece(size_t(8) << 20);
    double done = 0;
    while (const size_t read = fread(piece.data(), 1, piece.size(), in)) {
      if (fwrite(piece.data(), 1, read, out) != read) {
        good = false;
        break;
      }
      progress((done += double(read)) / all);
    }
    good = good && !ferror(in);
  }
  if (in) {
    fclose(in);
  }
  return out && fclose(out) == 0 && good;
}

namespace {

bool IsZip(NSURL* file) { return [file.pathExtension.lowercaseString isEqualToString:@"zip"]; }

// The file itself, or the ones in a folder, that may be games by their names.
NSArray<NSURL*>* FilesAt(NSURL* file) {
  BOOL folder = NO;
  [NSFileManager.defaultManager fileExistsAtPath:file.path isDirectory:&folder];
  if (!folder) {
    return MayBeOurs(file.lastPathComponent) ? @[ file ] : @[];
  }
  NSMutableArray<NSURL*>* found = [NSMutableArray array];
  NSDirectoryEnumerator<NSURL*>* all = [NSFileManager.defaultManager enumeratorAtURL:file
      includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil];
  for (NSURL* each in all) {
    if (all.level > 4) {
      [all skipDescendants];
    } else if (MayBeOurs(each.lastPathComponent)) {
      [found addObject:each];
    }
  }
  return found;
}

NSString* WithoutTags(NSString* name) {
  name = [name stringByReplacingOccurrencesOfString:@"\\s*[\\(\\[][^\\)\\]]*[\\)\\]]" withString:@""
                                            options:NSRegularExpressionSearch range:NSMakeRange(0, name.length)];
  return [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

}  // namespace

// "Legend of Zelda, The - A Link to the Past (USA)" is "The Legend of Zelda: A Link to the Past".
NSString* TitleOf(NSString* path) {
  if (const Machine* machine = MachineFor(path); machine && strcmp(machine->id, "arcade") == 0) {
    const ArcadeSet* set = ArcadeNamed(path);
    NSString* title = set ? WithoutTags(set->title) : nil;
    return title.length ? title : path.lastPathComponent.stringByDeletingPathExtension;
  }
  NSString* name = WithoutTags([path.lastPathComponent.stringByDeletingPathExtension
      stringByReplacingOccurrencesOfString:@"_" withString:@" "]);
  const NSRange the = [name rangeOfString:@", The"];
  if (the.location != NSNotFound &&
      (NSMaxRange(the) == name.length || [[name substringFromIndex:NSMaxRange(the)] hasPrefix:@" - "])) {
    name = [@"The " stringByAppendingString:[name stringByReplacingCharactersInRange:the withString:@""]];
  }
  name = [name stringByReplacingOccurrencesOfString:@" - " withString:@": "];
  return name.length ? name : path.lastPathComponent;
}

namespace {

NSString* CoverPath(NSDictionary* game) {
  return [[Folder(Folder(g_library, @"Covers"), game[@"console"])
      stringByAppendingPathComponent:[game[@"path"] lastPathComponent].stringByDeletingPathExtension]
      stringByAppendingPathExtension:@"png"];
}

// Box art, one game at a time: from GameTDB by the ID in the file, or from the libretro thumbnail collection (its GitHub
// copy) by name. A game neither knows is not asked for again this session.
void FetchCovers() {
  static NSMutableSet<NSString*>* const tried = [NSMutableSet set];
  static bool fetching = false;
  if (fetching) {
    return;
  }
  NSDictionary* wanted = nil;
  for (NSDictionary* game in g_games) {
    if (![tried containsObject:game[@"path"]] && ![NSFileManager.defaultManager fileExistsAtPath:CoverPath(game)]) {
      wanted = game;
      break;
    }
  }
  if (!wanted) {
    return;
  }
  fetching = true;
  [tried addObject:wanted[@"path"]];
  const Machine* machine = MachineFor(wanted[@"path"]);
  NSString* own = [wanted[@"path"] lastPathComponent].stringByDeletingPathExtension;
  const ArcadeSet* arcade = strcmp(machine->id, "arcade") == 0 ? ArcadeNamed(wanted[@"path"]) : nullptr;
  own = arcade ? arcade->title : own;
  NSMutableOrderedSet<NSString*>* names = [NSMutableOrderedSet orderedSetWithObject:own];
  if (IsDisc(wanted[@"path"]) && ![own containsString:@"(Disc"]) {  // the collection has a cover for each disc
    [names addObject:[own stringByAppendingString:@" (Disc 1)"]];
  }
  for (NSString* region in @[ @" (USA)", @" (USA, Europe)", @" (World)", @" (Europe)", @" (Japan)", @" (Japan, USA)" ]) {
    [names addObject:[WithoutTags(own) stringByAppendingString:region]];
  }
  if (arcade) {
    [names addObject:WithoutTags(own)];
  }
  // Some consoles' games are in two collections.
  NSArray<NSString*>* folders = arcade ? (arcade->fbneo ? @[ @"FBNeo_-_Arcade_Games", @"MAME" ] : @[ @"MAME", @"FBNeo_-_Arcade_Games" ])
                                : IsCDGame(wanted[@"path"]) ? @[ @"NEC_-_PC_Engine_CD_-_TurboGrafx-CD" ]
                                : [[wanted[@"path"] pathExtension].lowercaseString isEqualToString:@"sg"] ? @[ @"Sega_-_SG-1000" ]
                                                                                                          : @[ @(machine->covers) ];
  NSMutableArray<NSArray<NSString*>*>* left = [NSMutableArray array];  // folder, name
  for (NSString* folder in folders) {
    for (NSString* name in names) {
      [left addObject:@[ folder, name ]];
    }
  }
  NSMutableArray<NSURL*>* urls = [NSMutableArray array];
  NSString* console = @(machine->id);
  if (NSString* code = GameCode(console, wanted[@"path"])) {  // a DS or 3DS game says itself which one it is
    [urls addObjectsFromArray:GameTDBCovers(console, code)];
  }
  for (NSArray<NSString*>* each in left) {
    [urls addObject:CoverURL(each[0], @"Named_Boxarts", each[1])];
  }
  // Then the closest name in the collection's list, whose names have more tags than anyone would guess.
  NSString* title = wanted[@"title"];
  NSMutableArray<NSString*>* lists = [folders mutableCopy];
  __block void (^ask)(void);
  void (^finish)(void) = ^{
    fetching = false;
    ask = nil;  // which also frees it: it holds itself until then
    FetchCovers();
  };
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-retain-cycles"
  ask = ^{
    if (urls.count) {
      NSURL* url = urls.firstObject;
      [urls removeObjectAtIndex:0];
      GetPicture(url, ^(NSData* data, UIImage* picture) {
        if (picture && [data writeToFile:CoverPath(wanted) atomically:YES]) {
          Trace([NSString stringWithFormat:@"cover of %@: %@", title, url.host]);
          [g_host emulatorGamesChanged];
          finish();
        } else {
          ask();
        }
      });
    } else if (lists.count) {
      NSString* folder = lists.firstObject;
      [lists removeObjectAtIndex:0];
      FindInFolder(folder, title, 3, ^(std::vector<CoverHit> hits) {
        for (const CoverHit& hit : hits) {
          if (hit.score >= kSameGame) {
            [urls addObject:CoverURL(folder, @"Named_Boxarts", hit.name)];
          }
        }
        ask();
      });
    } else {
      Trace([@"no cover found for " stringByAppendingString:title]);
      finish();
    }
  };
#pragma clang diagnostic pop
  ask();
}

}  // namespace
}  // namespace xr

#pragma mark - The game's screen

// A line at the top that goes away by itself.
@interface RetroToast : UIView
@end
@implementation RetroToast
- (instancetype)initWithText:(NSString*)text picture:(UIImage*)picture {
  self = [super initWithFrame:CGRectZero];
  self.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.92];
  self.layer.cornerRadius = 16;
  self.userInteractionEnabled = NO;
  self.translatesAutoresizingMaskIntoConstraints = NO;
  UILabel* label = [UILabel new];
  label.text = text;
  label.numberOfLines = 3;
  label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
  label.textColor = UIColor.whiteColor;
  UIStackView* row = [[UIStackView alloc] initWithArrangedSubviews:@[ label ]];
  row.spacing = 10;
  row.alignment = UIStackViewAlignmentCenter;
  row.translatesAutoresizingMaskIntoConstraints = NO;
  if (picture) {
    UIImageView* view = [[UIImageView alloc] initWithImage:picture];
    view.contentMode = UIViewContentModeScaleAspectFit;
    [view.widthAnchor constraintEqualToConstant:44].active = YES;
    [view.heightAnchor constraintEqualToConstant:44].active = YES;
    [row insertArrangedSubview:view atIndex:0];
  }
  [self addSubview:row];
  [NSLayoutConstraint activateConstraints:@[
    [row.topAnchor constraintEqualToAnchor:self.topAnchor constant:9], [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-9],
    [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16], [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16],
  ]];
  return self;
}
@end

@interface RetroSettingsScreen : UIViewController
@end
@implementation RetroSettingsScreen {
  CADisplayLink* _link;
  uint16_t _before;
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  [_link invalidate];
  _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  [_link invalidate];
}
- (void)tick {
  uint16_t any = 0;
  for (GCExtendedGamepad* pad in Pads()) {
    any |= MenuMask(pad);
  }
  const uint16_t pressed = any & ~_before;
  _before = any;
  if (pressed && !self.presentedViewController) {
    [RetroMenu.current press:pressed];
  }
}
@end

@implementation RetroScreen {
  RetroPicture* _picture;
  RetroTouchPad* _pad;
  RetroSkinPad* _skin;
  RetroShortcuts* _shortcuts;
  RetroTriggers* _triggers;
  RetroMenu* _menu;
  RetroEditor* _editor;
  RetroToast* _toast;
  UIButton* _menuButton;
  UIView* _outside;  // on a television, for only the picture; Xenith's TV mode gives it
  UIView* _place;    // the one it is to be in now
  bool _filled;
  RetroPicture* _upper;  // there, of a console with two screens: the upper one; the phone keeps both
  RetroPen* _pen;
  RetroKeyboard* _keyboard;  // of a computer
  CADisplayLink* _link;
  bool _pads;            // a controller is connected
  double _held;          // since when LB, RB and Menu are held together
  uint16_t _menuBefore;  // the controller's buttons at the last look, for the menu
  double _repeat;        // when a direction that stays pressed counts again
  double _rumbled;
  double _shape;  // the picture's, when the pen was last placed: a program may change it
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.blackColor;
  const CGRect all = self.view.bounds;
  _picture = [[RetroPicture alloc] initWithFrame:all];
  _pad = [[RetroTouchPad alloc] initWithFrame:all];
  _skin = [[RetroSkinPad alloc] initWithFrame:all];
  _shortcuts = [[RetroShortcuts alloc] initWithFrame:CGRectZero];
  _triggers = [[RetroTriggers alloc] initWithFrame:all];
  _pen = [[RetroPen alloc] initWithFrame:CGRectZero];
  for (UIView* view in @[ _picture, _pen, _pad, _skin, _shortcuts, _triggers ]) {
    if (view != _shortcuts && view != _pen) {
      view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    [self.view addSubview:view];
  }
  if (g_machine->desk) {
    _keyboard = [[RetroKeyboard alloc] initWithFrame:CGRectZero];
    [self.view addSubview:_keyboard];
  }
  UIButtonConfiguration* look = [UIButtonConfiguration filledButtonConfiguration];
  look.image = [UIImage systemImageNamed:@"line.3.horizontal"];
  look.baseBackgroundColor = [UIColor colorWithWhite:0.2 alpha:0.6];
  look.baseForegroundColor = UIColor.whiteColor;
  look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
  __weak RetroScreen* weakSelf = self;
  _menuButton = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction*) { [weakSelf openMenu]; }]];
  _menuButton.accessibilityLabel = @"Menu";
  _menuButton.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:_menuButton];
  UILayoutGuide* safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [_menuButton.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
    [_menuButton.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14],
    [_menuButton.widthAnchor constraintEqualToConstant:48],
    [_menuButton.heightAnchor constraintEqualToConstant:36],
  ]];
  _pads = Pads().count > 0;
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  [_link invalidate];
  _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  [_keyboard becomeFirstResponder];  // for one that is connected
}

- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  [_link invalidate];
  _link = nil;
}

- (void)toggleKeyboard {
  [_keyboard toggle];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
  [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
  [self endEditing];  // each orientation has its own layout
}

- (void)viewSafeAreaInsetsDidChange {
  [super viewSafeAreaInsetsDidChange];
  [self.view setNeedsLayout];
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  const CGRect all = self.view.bounds, safe = UIEdgeInsetsInsetRect(all, self.view.safeAreaInsets);
  const BOOL upright = all.size.height > all.size.width;
  const bool hidden = On(@"Hide");
  RetroSkin* chosen = hidden || (_pads && On(@"Pad hides skin")) ? nil : RetroSkin.chosen;
  RetroSkinLayout* layout = [chosen layoutFor:all.size];
  const bool skin = layout != nil;
  _skin.hidden = !skin;
  _pad.hidden = skin || hidden || _pads;
  _shortcuts.hidden = !skin;
  _triggers.hidden = hidden || _editor;
  bool menu = false;  // in the skin
  NSMutableArray<NSValue*>* keys = [NSMutableArray array];
  if (skin) {
    _skin.layout = layout;
    [_skin layoutIfNeeded];
    const CGRect frame = _skin.frameOfSkin;
    const CGFloat scale = frame.size.width / layout.size.width;
    for (NSDictionary* item in layout.items) {
      menu |= [item[@"keys"] containsObject:@"menu"];
      const CGRect at = CGRectApplyAffineTransform([item[@"frame"] CGRectValue], CGAffineTransformMakeScale(scale, scale));
      [keys addObject:[NSValue valueWithCGRect:CGRectOffset(at, frame.origin.x, frame.origin.y)]];
    }
    const CGRect lowest = g_machine->twin && CGRectGetMaxY(_skin.lower) > CGRectGetMaxY(_skin.picture) ? _skin.lower : _skin.picture;
    [_shortcuts placeUnder:lowest scale:scale around:keys];
  }
  _menuButton.hidden = menu;
  for (UIView* view in @[ _pad, _skin, _shortcuts, _triggers, _menuButton ]) {
    view.accessibilityElementsHidden = _menu || _editor;  // behind them
  }
  [self placeOutside];
  if (g_machine->twin) {
    [self placeTwin:safe skin:skin];
    return;
  }
  if (_outside) {
    [self placePen];
    return;
  }
  if (skin) {
    _picture.room = _skin.picture;
    _picture.stretched = On(@"Stretch");
    [self placePen];
    return;
  }
  _picture.stretched = On(@"Fill");
  _pad.upright = upright;
  if (upright && !_pad.hidden) {  // the picture in the upper half, the controls in the lower
    const CGFloat half = CGRectGetMidY(all), top = safe.origin.y + 50;  // below the menu button
    _picture.room = CGRectMake(safe.origin.x, top, safe.size.width, half - top);
    _pad.room = CGRectMake(safe.origin.x, half, safe.size.width, CGRectGetMaxY(safe) - half);
  } else {
    _picture.room = upright ? safe : CGRectMake(safe.origin.x, all.origin.y, safe.size.width, all.size.height);
    _pad.room = safe;
  }
  [self placePen];
}

// A computer's picture is touched as with a mouse.
- (void)placePen {
  _shape = g_run ? g_run->aspect.load() : 0;
  CGRect touched = g_machine->desk ? [_picture boxOf:0] : CGRectNull;
  if (!std::isfinite(touched.origin.x + touched.origin.y + touched.size.width + touched.size.height)) {
    touched = CGRectNull;  // no picture yet, so no shape either
  }
  _pen.frame = CGRectIsNull(touched) ? CGRectZero : touched;
  _pen.hidden = CGRectIsNull(touched);
  _skin.open = _pad.open = g_machine->desk ? _pen.frame : CGRectNull;
}

// Two screens: where the skin has them, or arranged in the room there is. The lower one can be touched.
- (void)placeTwin:(CGRect)safe skin:(bool)skin {
  const CGRect all = self.view.bounds;
  CGRect rooms[2] = {CGRectNull, CGRectNull};
  if (skin) {
    const bool swapped = On(@"Swapped");
    rooms[swapped ? 1 : 0] = _skin.picture;
    rooms[swapped ? 0 : 1] = _skin.lower;
    _picture.stretched = On(@"Stretch");
  } else {
    const BOOL upright = all.size.height > all.size.width;
    CGRect room = safe;
    _pad.upright = upright;
    _pad.room = safe;
    if (upright && !_pad.hidden) {
      const CGFloat edge = safe.origin.y + safe.size.height * 0.54, top = safe.origin.y + 50;
      room = CGRectMake(safe.origin.x, top, safe.size.width, edge - top);
      _pad.room = CGRectMake(safe.origin.x, edge, safe.size.width, CGRectGetMaxY(safe) - edge);
    }
    Arrange(room, rooms);
    _picture.stretched = NO;
  }
  _picture.room = rooms[0];
  _picture.lower = rooms[1];
  [_picture again];
  const CGRect touched = [_picture boxOf:1];
  _pen.frame = CGRectIsNull(touched) ? CGRectZero : touched;
  _pen.hidden = CGRectIsNull(touched);
  _skin.open = _pad.open = _pen.frame;
  // Which way is up, for games that are played by turning the console.
  static NSString* const kTurned[] = {@"0", @"0", @"2", @"3", @"1"};  // by UIInterfaceOrientation: the phone's is the other way round
  const NSInteger way = self.view.window.windowScene.effectiveGeometry.interfaceOrientation;
  FixOption("citra_motion_rotation", kTurned[std::clamp<NSInteger>(way, 0, 4)].UTF8String);
}

// The picture goes to Xenith's place on a television, and comes back.
- (void)showPictureIn:(UIView*)place fill:(bool)fill {
  _place = place;
  _filled = fill;
  [self.view setNeedsLayout];
  [self.view layoutIfNeeded];
}

- (void)placeOutside {
  if (_place != _outside) {
    [_upper removeFromSuperview];
    _upper = nil;
    _outside = _place;
    if (_outside && g_machine->twin) {
      _upper = [[RetroPicture alloc] initWithFrame:_outside.bounds];
      [_outside addSubview:_upper];
    } else if (_outside) {
      [_outside addSubview:_picture];
    }
    if (!_outside || _upper) {
      if (_picture.superview != self.view) {
        [self.view insertSubview:_picture atIndex:0];
      }
      _picture.frame = self.view.bounds;
    }
  }
  if (_outside) {
    RetroPicture* there = _upper ?: _picture;
    there.frame = _outside.bounds;
    there.room = _outside.bounds;
    there.stretched = _filled;
  }
}

- (void)lookChanged {
  [_shortcuts reload];
  [_triggers reload];
  [_picture again];
  [self setNeedsUpdateOfSupportedInterfaceOrientations];
  [self.view setNeedsLayout];
  [self.view layoutIfNeeded];
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self lookChanged];
}

- (void)letGo {
  [_pad letGo];
  [_skin letGo];
  [_triggers letGo];
  [_pen letGo];
  [_keyboard letGo];
}

- (void)tick {
  if (!g_run) {
    return;
  }
  NSArray<GCExtendedGamepad*>* pads = Pads();
  if (g_machine->desk && g_run->aspect != _shape) {
    [self.view setNeedsLayout];
  }
  if (const unsigned now = unsigned(std::clamp<NSUInteger>(pads.count, 1, NSUInteger(g_run->machine->players))); now != g_run->controllers) {
    Later([now] {
      g_run->controllers = now;
      UseControllers();
    });
  }
  if (_pads != (pads.count > 0)) {
    _pads = pads.count > 0;
    [self letGo];
    [self.view setNeedsLayout];
    [_menu reload];  // which marks a row only for a controller
  }
  [_triggers tick];
  // A stick on the screen is directions too, unless the console has sticks of its own.
  uint16_t leaning = 0;
  if (!g_run->machine->sticks && !g_run->analog) {
    constexpr int16_t kLeaning = 13000;
    leaning = (g_pushed[0] > kLeaning ? Bit(RETRO_DEVICE_ID_JOYPAD_RIGHT) : g_pushed[0] < -kLeaning ? Bit(RETRO_DEVICE_ID_JOYPAD_LEFT) : 0) |
              (g_pushed[1] > kLeaning ? Bit(RETRO_DEVICE_ID_JOYPAD_DOWN) : g_pushed[1] < -kLeaning ? Bit(RETRO_DEVICE_ID_JOYPAD_UP) : 0);
  }
  uint16_t any = 0;
  bool combination = false;
  for (NSUInteger i = 0; i < 4; ++i) {
    uint16_t mask = i < pads.count ? PadMask(pads[i]) : 0;
    if (!g_run) {
      return;
    }
    if (i < pads.count) {
      any |= MenuMask(pads[i]);
      combination |= pads[i].leftShoulder.pressed && pads[i].rightShoulder.pressed && pads[i].buttonMenu.pressed;
    }
    if (i == 0) {
      mask |= g_touched | leaning;
    }
    if (const auto* second = i < pads.count && !g_run->machine->sticks ? SecondPad() : nullptr) {  // the right stick
      const float x = pads[i].rightThumbstick.xAxis.value, y = pads[i].rightThumbstick.yAxis.value;
      mask |= (y > 0.5f ? Bit((*second)[0]) : y < -0.5f ? Bit((*second)[1]) : 0) | (x < -0.5f ? Bit((*second)[2]) : x > 0.5f ? Bit((*second)[3]) : 0);
    }
    if (!strcmp(g_run->machine->id, "dc")) {  // its triggers feel how far they are pulled
      const bool own = i < pads.count && !g_menu;
      g_run->triggers[i * 2] = own && [TargetOf(@"LT") isEqualToString:@"l"] ? int16_t(pads[i].leftTrigger.value * 32767) : int16_t(0);
      g_run->triggers[i * 2 + 1] = own && [TargetOf(@"RT") isEqualToString:@"r"] ? int16_t(pads[i].rightTrigger.value * 32767) : int16_t(0);
    }
    g_run->pads[i] = g_menu ? 0 : mask;
  }
  if (g_run->machine->sticks || g_run->analog || !strcmp(g_run->machine->id, "arcade")) {
    std::array<int16_t, 16> sticks{};
    std::copy(g_pushed.begin(), g_pushed.end(), sticks.begin());
    size_t number = 0;
    for (GCExtendedGamepad* pad in pads) {
      const size_t player = g_run->machine->players > 1 ? number++ : 0;
      if (player > 3) {
        break;
      }
      GCControllerDirectionPad* const both[2] = {pad.leftThumbstick, pad.rightThumbstick};
      for (size_t i = 0; i < 2; ++i) {
        const float x = both[i].xAxis.value, y = both[i].yAxis.value;
        if (std::hypot(x, y) > kFar) {
          sticks[player * 4 + i * 2] = int16_t(x * 32767);
          sticks[player * 4 + i * 2 + 1] = int16_t(-y * 32767);
        }
      }
    }
    for (size_t i = 0; i < sticks.size(); ++i) {
      g_run->sticks[i] = g_menu ? int16_t(0) : sticks[i];
    }
  }
  const double now = CACurrentMediaTime();
  if (!combination || g_menu) {
    _held = now;
  } else if (now - _held > 0.7) {  // as in the native games: LB + RB + Menu held
    [self openMenu];
  }
  uint16_t pressed = any & ~_menuBefore;
  constexpr uint16_t kDirections = Bit(RETRO_DEVICE_ID_JOYPAD_UP) | Bit(RETRO_DEVICE_ID_JOYPAD_DOWN) | Bit(RETRO_DEVICE_ID_JOYPAD_LEFT) |
                                   Bit(RETRO_DEVICE_ID_JOYPAD_RIGHT);
  if (pressed || !(any & kDirections)) {
    _repeat = now + 0.45;
  } else if (now > _repeat) {
    _repeat = now + 0.09;
    pressed = any & kDirections;
  }
  _menuBefore = any;
  if (_menu && pressed && !self.presentedViewController) {
    [_menu press:pressed];
  }
  if (g_run && g_run->rumble > 0 && !g_menu && now - _rumbled > 0.08) {
    _rumbled = now;
    Haptic();
  }
  if (_editor && !_skin.hidden && g_machine->twin) {
    _picture.room = On(@"Swapped") ? _skin.lower : _skin.picture;
    _picture.lower = On(@"Swapped") ? _skin.picture : _skin.lower;
  } else if (_editor && !_skin.hidden && !_outside && !CGRectEqualToRect(_picture.room, _skin.picture)) {
    _picture.room = _skin.picture;
  }
  if (g_run) {
    [_picture draw];
    [_upper draw];
  }
}

- (void)openMenu {
  if (_menu || !g_run || g_run->quit) {
    return;
  }
  [self letGo];
  g_menu = true;
  UsePause();
  __weak RetroScreen* weakSelf = self;
  _menu = [[RetroMenu alloc] initWithHost:self page:MainPage() closed:^{ [weakSelf closeMenu]; }];
  _menu.frame = self.view.bounds;
  _menu.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:_menu];
  [self.view setNeedsLayout];
}

- (void)closeMenu {
  [_menu removeFromSuperview];
  _menu = nil;
  g_menu = _editor != nil;
  UsePause();
  [self lookChanged];
}

- (void)editLayout {
  if (_editor || !g_run) {
    return;
  }
  [self letGo];
  g_menu = true;
  UsePause();
  __weak RetroScreen* weakSelf = self;
  _editor = [[RetroEditor alloc] initWithFrame:self.view.bounds pad:_skin.hidden ? nil : _skin done:^{ [weakSelf endEditing]; }];
  _editor.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:_editor];
  [self.view setNeedsLayout];
}

- (void)endEditing {
  if (!_editor) {
    return;
  }
  [_editor removeFromSuperview];
  _editor = nil;
  g_menu = _menu != nil;
  UsePause();
  [self lookChanged];
}

- (void)say:(NSString*)text picture:(UIImage*)picture {
  [_toast removeFromSuperview];
  RetroToast* toast = _toast = [[RetroToast alloc] initWithText:text picture:picture];
  [self.view addSubview:toast];
  UILayoutGuide* safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [toast.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
    [toast.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
    [toast.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-40],
    [toast.widthAnchor constraintLessThanOrEqualToConstant:460],
  ]];
  UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(NSEC_PER_SEC) * 3), dispatch_get_main_queue(), ^{
    [UIView animateWithDuration:0.3 animations:^{ toast.alpha = 0; } completion:^(BOOL) { [toast removeFromSuperview]; }];
  });
}

- (BOOL)prefersStatusBarHidden {
  return YES;
}
- (BOOL)prefersHomeIndicatorAutoHidden {
  return YES;
}
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {
  return UIRectEdgeAll;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
  const NSInteger turn = Number(@"Turn");
  return turn == 1 ? UIInterfaceOrientationMaskPortrait : turn == 2 ? UIInterfaceOrientationMaskLandscape : UIInterfaceOrientationMaskAllButUpsideDown;
}
@end

#pragma mark - The part

@implementation XenithRetro

+ (void)openWithDocuments:(NSURL*)documents library:(NSURL*)library host:(id<XenithEmulatorHost>)host {
  g_documents = Folder(documents.path, @"");
  g_library = Folder(library.path, @"");
  g_host = host;
  Folder(g_documents, @"ROMs");
}

+ (BOOL)playsConsole:(NSString*)console {
  return MachineNamed(console) != nullptr;
}

+ (BOOL)needsJIT {
  return NO;
}

+ (void)play:(NSString*)game {
  if (g_run || g_pending || g_settings_closed) {
    return;
  }
  const Machine* machine = MachineFor(game);
  if (!machine || ![NSFileManager.defaultManager isReadableFileAtPath:game]) {
    [g_host emulatorGame:game needsAttention:@"This game's file is not there any more."];
    return;
  }
  UseSettings(machine, game);
  const CoreKind* kind = &ChosenCore();
  if (kind != machine->cores[0] && SystemFileProblem(*machine, *kind, game)) {
    kind = machine->cores[0];  // its file was deleted since it was chosen
  }
  if (NSString* problem = SystemFileProblem(*machine, *kind, game)) {
    [g_host emulatorGame:game needsAttention:problem];
    return;
  }
  Core* core = ActiveScene() ? LoadCore(kind->id) : nullptr;
  if (!core) {
    [g_host emulatorGame:game needsAttention:Broken(kind->id)
        ? [NSString stringWithFormat:@"%s stopped in an earlier game. Close Xenith in the app switcher and open it again to use it.", kind->name]
        : [NSString stringWithFormat:@"The %s emulator could not be started.", kind->name]];
    return;
  }
  if (kind->needs_code && !On(@"JIT")) {
    [g_host emulatorGame:game needsAttention:[NSString stringWithFormat:@"%s games need JIT: without it they run far too slowly. Turn JIT on in this console's settings.", machine->name]];
    return;
  }
  if (!kind->code_mb || !On(@"JIT") || CodeReady(*kind)) {
    [self start:game jit:kind->code_mb && On(@"JIT") problem:nil];
    return;
  }
  // Only with a region for the code: a debugger attached for nothing would have to be let go again.
  if (!CodeRoom(*kind) || ![g_host respondsToSelector:@selector(emulatorNeedsJIT:)]) {
    if (kind->needs_code) {
      [g_host emulatorGame:game needsAttention:[NSString stringWithFormat:@"%s games need JIT, and there is no memory left for it. Close Xenith completely, open it again, and start this game first.", machine->name]];
      return;
    }
    [self start:game jit:NO problem:@"There is no memory for JIT this time, so this game runs without it."];
    return;
  }
#if TARGET_OS_SIMULATOR
  [self start:game jit:PrepareCode(*kind) problem:nil];
  return;
#endif
  g_pending = [game copy];
  if (!g_again) {
    [g_host emulatorGameStarts:g_pending];
  }
  if ([g_host respondsToSelector:@selector(emulatorGame:status:)]) {
    [g_host emulatorGame:g_pending status:@"Turning on JIT…"];
  }
  [g_host emulatorNeedsJIT:^(BOOL attached, NSString* problem) {
    if (![g_pending isEqualToString:game]) {  // the player did not wait
      if (attached) {
        LetDebuggerGo();
      }
      return;
    }
    bool ready = false;
    if (attached) {
      ready = PrepareCode(*kind);
      LetDebuggerGo();
    }
    Trace(ready ? @"JIT is ready" : [@"no JIT: " stringByAppendingString:problem ?: @"its memory was not prepared"]);
    if ([g_host respondsToSelector:@selector(emulatorGame:status:)]) {
      [g_host emulatorGame:game status:nil];
    }
    if (!ready && kind->needs_code) {  // it would end Xenith, or crawl
      g_pending = nil;
      EndVisit();
      [g_host emulatorGame:game needsAttention:[NSString stringWithFormat:@"%s games need JIT, and it could not be turned on%@", machine->name,
                                                                          problem.length ? [@": " stringByAppendingString:problem] : @"."]];
      [g_host emulatorGameEnded:game];
      return;
    }
    [self start:game jit:ready problem:ready ? nil : @"JIT could not be turned on, so this game runs without it."];
  }];
}

// FinalBurn Neo's and MAME's cheat files come with the part; they are looked for among the system files.
static void BringArcadeFiles(NSString* game) {
  NSFileManager* files = NSFileManager.defaultManager;
  NSString* from = [Part().bundlePath stringByAppendingPathComponent:@"System"];
  NSString* to = SystemFolder(*MachineNamed(@"arcade"));
  NSString* name = [game.lastPathComponent.stringByDeletingPathExtension.lowercaseString stringByAppendingPathExtension:@"ini"];
  NSString* sheet = [Folder(to, @"fbneo/cheats") stringByAppendingPathComponent:name];
  if (![files fileExistsAtPath:sheet]) {
    [files copyItemAtPath:[[from stringByAppendingPathComponent:@"fbneo/cheats"] stringByAppendingPathComponent:name] toPath:sheet error:nil];
  }
  NSString* all = [Folder(to, @"mame/cheat") stringByAppendingPathComponent:@"cheat.7z"];
  if (![files fileExistsAtPath:all]) {
    [files copyItemAtPath:[from stringByAppendingPathComponent:@"mame/cheat/cheat.7z"] toPath:all error:nil];
  }
}

+ (void)start:(NSString*)game jit:(BOOL)jit problem:(NSString*)problem {
  const bool told = g_pending != nil;  // Xenith knows that it starts
  g_pending = nil;
  const Machine* machine = MachineFor(game);
  const CoreKind* kind = &ChosenCore();
  Core* core = LoadCore(kind->id);
  // The largest are opened by the core itself, and DS games only looked at where they are.
  const bool by_core = OpenedByCore(game);
  NSData* rom = by_core ? nil : [NSData dataWithContentsOfFile:game options:machine->twin ? NSDataReadingMappedAlways : 0 error:nil];
  if (!core || !ActiveScene() || (!rom.length && !by_core)) {
    [g_host emulatorGame:game needsAttention:@"This game's file could not be read."];
    EndVisit();
    if (told) {
      [g_host emulatorGameEnded:game];
    }
    return;
  }
  if (!kind->late) {  // it tells them as it loads the game
    LearnOptions();
  }
  FixOption("melonds_jit_enable", jit ? "enabled" : "disabled");
  FixOption("citra_use_cpu_jit", jit ? "enabled" : "disabled");
  FixOption("citra_use_shader_jit", jit ? "enabled" : "disabled");
  FixOption("citra_layout_option", "custom");  // Answer() says where the screens are
  FixOption("citra_swap_screen", "Top");
  FixOption("citra_render_3d", "off");
  FixOption("citra_enable_touch_touchscreen", "enabled");
  FixOption("citra_use_libretro_save_path", "LibRetro Default");
#if TARGET_OS_SIMULATOR
  FixOption("citra_graphics_api", "Software");  // its graphics chip has no arrays of textures, which the core needs
#endif
  // Code made while the game runs needs memory of Xenith's room, which this core cannot use.
  FixOption("beetle_psx_hw_cpu_dynarec", "disabled");
#if TARGET_OS_SIMULATOR
  FixOption("beetle_psx_hw_renderer", "software");
#endif
  FixOption("melonds_number_of_screen_layouts", "1");
  FixOption("melonds_screen_layout1", "top-bottom");
  FixOption("melonds_screen_gap", "0");
  FixOption("melonds_show_cursor", "disabled");
  FixOption("melonds_touch_mode", "touch");
  FixOption("desmume_screens_layout", "top/bottom");
  FixOption("desmume_screens_gap", "0");
  FixOption("desmume_pointer_type", "touch");
  FixOption("mupen64plus-alt-map", "True");  // a button for each of the yellow ones
  FixOption("mupen64plus-rdp-plugin", "parallel");
  FixOption("mupen64plus-cpucore", jit ? "dynamic_recompiler" : "cached_interpreter");
  FixOption("mupen64plus-rsp-plugin", jit ? "parallel" : "cxd4");
#if TARGET_OS_SIMULATOR
  FixOption("mupen64plus-rdp-plugin", "angrylion");  // its driver lacks what ParaLLEl-RDP needs
#endif
  FixOption("reicast_upnp", "disabled");  // nobody asked for the router to be opened
  FixOption("reicast_dcnet", "disabled");
  FixOption("reicast_per_content_vmus", "All VMUs");  // each game its own memory cards
  FixOption("dosbox_pure_cpu_core", jit ? "auto" : "normal");
  FixOption("dosbox_pure_savestate", "on");
  FixOption("scummvm_pointer_device", "pointer");  // the finger on the picture; the pad moves the arrow too
  FixOption("scummvm_resume_autosave", "enabled");  // it has no save states: the next start goes on there
  FixOption("wswan_rotate_keymap", "disabled");  // PollPads turns the buttons
  FixOption("vb_right_analog_to_digital", "disabled");
  PreparePalette();
  g_run = new Running;
  g_run->controllers = unsigned(std::clamp<NSUInteger>(Pads().count, 1, NSUInteger(machine->players)));
  g_run->path = [game copy];
  g_run->machine = machine;
  g_run->kind = kind;
  g_run->core = core;
  g_run->rom = rom;
  g_run->jit = jit;
  g_run->analog = !strcmp(machine->id, "ps1") && On(@"Analog");
  if (!strcmp(machine->id, "arcade")) {
    BringArcadeFiles(game);
  } else if (!strcmp(machine->id, "scummvm")) {
    BringScummFiles();
  }
  g_run->system_folder = CorePath(SystemFolder(*machine), core);
  // A core that saves by itself names the file as SavePath does.
  g_run->core_saves = CorePath(kind->saves != CoreKind::kHere ? Folder(Folder(g_documents, @"Saves"), @(machine->id))
                                                              : Folder(g_library, @"Core Saves"), core);
  ApplyOptions();
  ApplySpeed();
  ApplyCheats();
  if (Visiting()) {
    // Also the cores that write the save themselves leave the player's alone.
    NSString* aside = [NSTemporaryDirectory() stringByAppendingPathComponent:@"Visit"];
    [NSFileManager.defaultManager removeItemAtPath:aside error:nil];
    g_run->core_saves = CorePath(Folder(aside, @""), core);
  } else {
    KeepBefore();
    if (!g_again) {
      OfferToCarryOn();
    }
  }
  g_touched = 0;
  g_menu = g_inactive = false;
  g_category = AVAudioSession.sharedInstance.category;
  WatchScene();
  g_pushed = {};
  if (!g_again && !told) {
    [g_host emulatorGameStarts:g_run->path];
  }
  g_screen = [RetroScreen new];
  ShowWindow(g_screen);
  if (!problem && !strcmp(kind->id, "pcsx.rearmed") && ![Kept() boolForKey:@"Told BIOS"] &&
      ![[NSFileManager.defaultManager contentsOfDirectoryAtPath:SystemFolder(*machine) error:nil] count]) {
    [Kept() setBool:YES forKey:@"Told BIOS"];  // once
    problem = @"Playing without a PlayStation's system file (BIOS). If a game does not work, add one: Menu, System Files";
  }
  if (problem) {
    [g_screen say:problem picture:nil];
  }
  UIApplication.sharedApplication.idleTimerDisabled = YES;
  StartSound();
  g_run->thread = std::thread(RunGame);
}

+ (void)play:(NSString*)game from:(NSString*)moments at:(double)seconds {
  if (g_run || g_pending || g_settings_closed) {
    return;
  }
  NSString* problem = nil;
  if (!BeginVisit(game, moments, seconds, &problem)) {
    [g_host emulatorGame:game needsAttention:problem];
    return;
  }
  [self play:game];
  if (!g_run && !g_pending) {
    EndVisit();
  }
}

+ (void)keepMoments:(double)seconds {
  KeepMoments(seconds);
}

+ (void)writeMomentsFrom:(double)from to:(double)to file:(NSString*)file done:(void (^)(BOOL))done {
  WriteMoments(from, to, file, ^(bool worked) { done(worked); });
}

+ (void)quit {
  if (g_pending) {
    NSString* game = g_pending;
    g_pending = nil;
    EndVisit();
    [g_host emulatorGameEnded:game];
  } else if (g_run) {
    g_run->quit = true;
    Later([] {});
    WatchEnd();
  }
}

+ (BOOL)isRunning {
  return g_run != nullptr || g_pending;
}

+ (void)showPictureIn:(UIView*)place fill:(BOOL)fill {
  [g_screen showPictureIn:place fill:fill];
}

+ (void)openMenu {
  [g_screen openMenu];
}

+ (void)takePicture:(void (^)(UIImage*))done {
  done(g_run ? PictureNow(4) : nil);
}

+ (UIInterfaceOrientationMask)orientations {
  return g_run ? g_screen.supportedInterfaceOrientations : g_pending ? UIInterfaceOrientationMaskAllButUpsideDown : 0;
}

// A page of the menu over an empty screen of the part's own.
+ (void)show:(RetroPage*)page closed:(void (^)(void))closed {
  g_settings_closed = [closed copy];
  UIViewController* root = [RetroSettingsScreen new];
  root.view.backgroundColor = UIColor.blackColor;
  ShowWindow(root);
  RetroMenu* menu = [[RetroMenu alloc] initWithHost:root page:page closed:^{
    void (^done)(void) = g_settings_closed;
    g_settings_closed = nil;
    HideWindow();
    if (done) {
      done();
    }
  }];
  menu.frame = root.view.bounds;
  menu.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [root.view addSubview:menu];
}

+ (void)openSettingsClosed:(void (^)(void))closed {
  if (g_run || g_pending || g_settings_closed || !ActiveScene()) {
    dispatch_async(dispatch_get_main_queue(), closed);
    return;
  }
  RetroPage* page = [RetroPage title:@"Retro Consoles" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    [rows addObject:[RetroMenuRow heading:@"Settings for all games of a console. During play, the menu has the same and more, also for one game only."]];
    for (const Machine& machine : Machines()) {
      const Machine* each = &machine;
      [rows addObject:[RetroMenuRow title:@(machine.name) symbol:@"gamecontroller" value:nil action:^{
        UseSettings(each, nil);
        [RetroMenu.current push:MainPage()];
      }]];
    }
    [rows addObject:[RetroMenuRow heading:@"On a controller, LB + RB + Menu held opens the menu during a game."]];
    return rows;
  }];
  [self show:page closed:closed];
}

+ (void)openGame:(NSString*)game closed:(void (^)(void))closed {
  const Machine* machine = MachineFor(game);
  if (g_run || g_pending || g_settings_closed || !ActiveScene() || !machine) {
    dispatch_async(dispatch_get_main_queue(), closed);
    return;
  }
  UseSettings(machine, game);
  g_only_this = true;
  [self show:MainPage() closed:closed];
}

+ (NSArray<NSDictionary<XenithEmulatorGameKey, id>*>*)games {
  NSMutableArray* list = [NSMutableArray array];
  for (NSDictionary* game in g_games) {
    const Machine* machine = MachineFor(game[@"path"]);
    [list addObject:@{
      XenithEmulatorGamePath : game[@"path"],
      XenithEmulatorGameTitle : game[@"title"],
      XenithEmulatorGameConsole : @(machine->id),
      XenithEmulatorGameConsoleName : @(machine->name),
      XenithEmulatorGameDiscs : game[@"discs"] ?: @1,
      XenithEmulatorGameExternal : @NO,
    }];
  }
  return list;
}

+ (void)refreshGames:(void (^)(void))done {
  NSString* folder = Folder(g_documents, @"ROMs");
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSMutableArray* games = [NSMutableArray array];
    for (NSString* name in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil]
             sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
      if (const Machine* machine = [name hasPrefix:@"."] ? nullptr : MachineFor(name)) {
        NSString* path = [folder stringByAppendingPathComponent:name];
        [games addObject:@{@"path" : path, @"title" : TitleOf(path), @"console" : @(machine->id)}];
      }
    }
    for (NSString* console in @[ @"ps1", @"pce", @"dc", @"saturn", @"arcade", @"dos", @"scummvm" ]) {  // discs, sets and programs, each console's in its own folder
      if (!MachineNamed(console)) {
        continue;
      }
      NSString* own = [folder stringByAppendingPathComponent:console];
      const bool arcade = [console isEqualToString:@"arcade"];
      for (NSString* name in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:own error:nil]
               sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        NSString* path = [own stringByAppendingPathComponent:name];
        BOOL inside = NO;
        if ([name hasPrefix:@"."] || ![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&inside]) {
          continue;
        }
        if (arcade) {
          const ArcadeSet* set = ArcadeNamed(name);
          path = inside || (set && set->system) || ![@[ @"zip", @"7z" ] containsObject:name.pathExtension.lowercaseString] ? nil : path;
        } else {
          path = inside ? LaunchFile(path) : IsDisc(path) || IsProgramZip(path) ? path : nil;
        }
        if (path) {
          NSUInteger discs = 1;
          if ([path.pathExtension.lowercaseString isEqualToString:@"m3u"]) {
            NSString* text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
            discs = MAX(1u, [[text componentsSeparatedByString:@"\n"] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]].count);
          }
          [games addObject:@{@"path" : path, @"title" : TitleOf(path), @"console" : console, @"discs" : @(discs)}];
        }
      }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      g_games = games;
      FetchCovers();
      if (done) {
        done();
      }
    });
  });
}

+ (void)pictureOf:(NSString*)game wide:(BOOL)wide done:(void (^)(UIImage*))done {
  UIImage* picture = nil;
  for (NSDictionary* each in g_games) {
    if (!wide && [each[@"path"] isEqualToString:game]) {
      picture = WithoutSpine(each[@"console"], [UIImage imageWithContentsOfFile:CoverPath(each)]);
    }
  }
  dispatch_async(dispatch_get_main_queue(), ^{ done(picture); });
}

+ (BOOL)takesFile:(NSURL*)file {
  const BOOL reading = [file startAccessingSecurityScopedResource];
  BOOL takes = TakesFolder(file);
  NSString* ending = nil;
  for (NSURL* each in takes ? @[] : FilesAt(file)) {
    @autoreleasepool {
      NSData* data = [NSData dataWithContentsOfURL:each options:NSDataReadingMappedAlways error:nil];
      takes = data && (IsZip(each) ? !GamesInZip(data).empty() : IsGame(each.lastPathComponent, data) || Plain(each.lastPathComponent, data, &ending));
      takes = takes || TakesFile(each);
    }
    if (takes) {
      break;
    }
  }
  if (reading) {
    [file stopAccessingSecurityScopedResource];
  }
  return takes;
}

// Into the part's ROMs folder: a file as it is, a .zip's games unpacked, a folder's all of them. What was chosen is left
// where it was, unless it is a file in Xenith's own Documents (put there in Files or from a computer).
+ (void)addFile:(NSURL*)file progress:(void (^)(double))progress done:(void (^)(NSString*))done {
  NSString* folder = Folder(g_documents, @"ROMs");
  NSString* documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    const auto plain = [](NSString* path) {
      path = path.stringByStandardizingPath;
      return [path hasPrefix:@"/private/"] ? [path substringFromIndex:8] : path;
    };
    const BOOL reading = [file startAccessingSecurityScopedResource];
    NSMutableArray<NSString*>* problems = [NSMutableArray array];
    NSUInteger added = 0, looked = 0;
    NSFileManager* manager = NSFileManager.defaultManager;
    NSArray<NSURL*>* files = FilesAt(file);
    files = files.count == 1 ? WholeDisc(files[0]) : files;
    NSArray<NSURL*>* const whole_disc = files;
    void (^tell)(double) = ^(double share) { dispatch_async(dispatch_get_main_queue(), ^{ progress(share); }); };
    Import import;
    if (ImportProgram(file, import, tell)) {  // a folder or .zip that is one game
      files = @[];
    }
    for (NSURL* each in files) {  // discs in a .zip: unpacked, then taken as from a folder
      @autoreleasepool {
        if (!IsZip(each) || IsArcade(each.path) || IsProgramZip(each.path)) {
          continue;
        }
        NSData* zip = [NSData dataWithContentsOfURL:each options:NSDataReadingMappedAlways error:nil];
        if (!IsDiscZip(zip)) {
          continue;
        }
        NSString* unpacked = Folder(folder, [@"." stringByAppendingString:NSUUID.UUID.UUIDString]);
        NSMutableArray<NSURL*>* inside = [NSMutableArray array];
        bool whole = true;
        double all = 0, done = 0;
        for (const Packed& packed : FilesInZip(zip)) {
          all += double(packed.size);
        }
        for (const Packed& packed : FilesInZip(zip)) {
          NSString* name = packed.name.lastPathComponent;
          if ([name hasPrefix:@"."] || [packed.name hasPrefix:@"__MACOSX"] || !(MayBeOurs(name) || [@[ @"sub", @"wav", @"raw", @"ogg", @"mp3", @"flac" ] containsObject:name.pathExtension.lowercaseString])) {
            continue;
          }
          NSString* path = [unpacked stringByAppendingPathComponent:name];
          whole = whole && UnpackTo(zip, packed, path);
          [inside addObject:[NSURL fileURLWithPath:path]];
          tell((done += double(packed.size)) / MAX(1.0, all) * 0.9);
        }
        const NSUInteger before = import.added + import.problems.count;
        if (whole) {
          ImportOthers(inside, import, ^(double share) { tell(0.9 + share * 0.1); });
        }
        if (!whole || import.added + import.problems.count == before) {
          [problems addObject:[NSString stringWithFormat:whole ? @"%@ holds no disc of a console Xenith has." : @"%@ could not be unpacked. It may be damaged, or there is no room for it.",
                                                         each.lastPathComponent]];
        }
        [manager removeItemAtPath:unpacked error:nil];
        files = [files filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSURL* other, NSDictionary*) { return other != each; }]];
      }
    }
    NSSet<NSString*>* others = ImportOthers(files, import, tell);
    files = [files filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSURL* each, NSDictionary*) {
      return ![others containsObject:each.path] && !SameAsKept(each);  // a track whose .cue came first is there already
    }]];
    added += import.added + import.system;
    if (import.added) {
      JoinDiscs();
    }
    [problems addObjectsFromArray:import.problems];
    if (!files.count && !problems.count && !added && SameAsKept(file)) {
      ++added;
    }
    // A game that is whole in a file of its own next to its place takes it.
    const auto keep = [&](NSString* name, NSString* aside) {
      NSString* target = [folder stringByAppendingPathComponent:name];
      NSError* error = nil;
      if ([manager fileExistsAtPath:target]) {
        const bool same = SameFile(aside, target, ^(double share) { tell((double(looked) + share) / double(MAX(files.count, NSUInteger(1)))); });
        [manager removeItemAtPath:aside error:nil];
        if (!same) {
          [problems addObject:[NSString stringWithFormat:@"Another game is already called %@. Rename the file first.", name]];
          return;
        }
      } else if (![manager moveItemAtPath:aside toPath:target error:&error]) {
        [manager removeItemAtPath:aside error:nil];
        [problems addObject:[NSString stringWithFormat:@"%@: %@", name, error.localizedDescription ?: @"could not be written."]];
        return;
      }
      ++added;
    };
    const auto aside = [&] { return [folder stringByAppendingPathComponent:[@"." stringByAppendingString:NSUUID.UUID.UUIDString]]; };
    for (NSURL* each in files) {
      @autoreleasepool {
        NSError* error = nil;
        NSData* data = [NSData dataWithContentsOfURL:each options:NSDataReadingMappedAlways error:&error];
        NSString* ending = nil;
        if (!data) {
          [problems addObject:[NSString stringWithFormat:@"%@: %@", each.lastPathComponent, error.localizedDescription ?: @"could not be read."]];
        } else if (IsZip(each)) {
          for (const Packed& packed : GamesInZip(data)) {
            NSString* path = aside();
            const bool unpacked = UnpackTo(data, packed, path);
            if (!MachineFor(packed.name)) {
              NSString* ending = nil;
              NSData* plain = Plain(packed.name, Unpack(data, packed), &ending);
              if (unpacked && [plain writeToFile:path atomically:YES]) {
                keep([packed.name.stringByDeletingPathExtension stringByAppendingPathExtension:ending], path);
              } else {
                [manager removeItemAtPath:path error:nil];
              }
            } else if (unpacked && IsGame(packed.name, [NSData dataWithContentsOfFile:path options:NSDataReadingMappedAlways error:nil])) {
              keep(packed.name, path);
            } else {
              [manager removeItemAtPath:path error:nil];
              [problems addObject:[NSString stringWithFormat:@"%@ in the .zip is damaged or not a game.", packed.name]];
            }
          }
        } else if (NSData* plain = Plain(each.lastPathComponent, data, &ending)) {
          NSString* path = aside();
          if ([plain writeToFile:path atomically:YES]) {
            keep([each.lastPathComponent.stringByDeletingPathExtension stringByAppendingPathExtension:ending], path);
          } else {
            [problems addObject:[NSString stringWithFormat:@"%@ could not be copied. Is there room for it?", each.lastPathComponent]];
          }
        } else if (IsGame(each.lastPathComponent, data)) {
          NSString* path = aside();
          const double before = double(looked);
          if (Copy(each.path, path, ^(double share) { tell((before + share) / double(files.count)); })) {
            keep(each.lastPathComponent, path);
          } else {
            [manager removeItemAtPath:path error:nil];
            [problems addObject:[NSString stringWithFormat:@"%@ could not be copied. Is there room for it?", each.lastPathComponent]];
          }
        }
        tell(double(++looked) / double(files.count));
      }
    }
    if (!added && !problems.count) {
      [problems addObject:@"There is no game in it for the retro consoles, arcade machines or DOS."];
    }
    BOOL is_folder = NO;
    [NSFileManager.defaultManager fileExistsAtPath:file.path isDirectory:&is_folder];
    if (!problems.count && !is_folder && ![plain(file.path) hasPrefix:[plain(folder) stringByAppendingString:@"/"]] &&
        [plain(file.path) hasPrefix:[plain(documents) stringByAppendingString:@"/"]]) {
      for (NSURL* each in whole_disc) {  // its games are in the ROMs folder now
        if (each == file || SameAsKept(each)) {
          [NSFileManager.defaultManager removeItemAtURL:each error:nil];
        }
      }
      [NSFileManager.defaultManager removeItemAtURL:file error:nil];
    }
    if (reading) {
      [file stopAccessingSecurityScopedResource];
    }
    if (problems.count > 5) {
      const NSUInteger more = problems.count - 5;
      [problems removeObjectsInRange:NSMakeRange(5, more)];
      [problems addObject:[NSString stringWithFormat:@"And %tu more.", more]];
    }
    NSString* problem = problems.count ? [problems componentsJoinedByString:@"\n"] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{ [XenithRetro refreshGames:^{ done(problem); }]; });
  });
}
@end
