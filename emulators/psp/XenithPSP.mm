// Xenith's PSP part: PPSSPP, the PSP emulator, as an emulator part of Xenith (see XenithEmulatorPart.h). PPSSPP's
// in-game screen (its touch controls, its pause menu with Exit), its settings and its game pages are all inside;
// Xenith's library chooses the game, and PPSSPP plays it in a window of its own over Xenith's.
//
// JIT is Xenith's: before the first game of a session the part takes its share of Xenith's room below 8 GB, asks
// Xenith to attach a debugger (emulatorNeedsJIT:), has it prepare the share as code, maps it a second time as writable
// memory and lets the debugger go. PPSSPP's code blocks then live in that region (stage.py). The region stays for the
// session, so later games need no debugger. Without it a game plays on PPSSPP's IR interpreter.
//
// Built with PPSSPP's iOS code (stage.py adds it to its build), with automatic reference counting.

#import <UIKit/UIKit.h>
#import <GameController/GameController.h>

#include <algorithm>
#include <atomic>
#include <csignal>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <dlfcn.h>
#include <map>
#include <mach/mach.h>
#include <mutex>
#include <string>
#include <sys/mman.h>
#include <sys/ucontext.h>
#include <vector>
#include <zlib.h>

#include "XenithJITRoom.h"
#include "XenithPSPPad.h"

#import "XenithEmulatorPart.h"
#import "ViewController.h"
#import "iOSCoreAudio.h"

#include "Common/File/Path.h"
#include "Common/System/NativeApp.h"
#include "Common/System/System.h"
#include "Core/CmdLine.h"
#include "Core/System.h"

extern "C" void XenithPSPStartProcess(void);
extern "C" void XenithPSPOpenScreen(const char* game);  // XenithPSPScreens.cpp
extern "C" void XenithPSPTakePicture(const char* file, void (*done)(void* context, bool written), void* context);
void XenithPSPOutputIn(UIView* place, CGRect frame);  // ExternalDisplaySceneDelegate.mm, added by stage.py

@interface XenithPSP : NSObject <XenithEmulatorPart>
@end

// What the part uses of Xenith's skins (ios-app/pad_skins.h), found by name.
@protocol XenithPadPictures
+ (BOOL)dresses:(NSString*)console;
+ (UIImage*)deck:(CGSize)size console:(NSString*)console controls:(NSArray<NSDictionary*>*)controls;
+ (UIImage*)button:(NSString*)kind label:(NSString*)label color:(NSInteger)color size:(CGSize)size console:(NSString*)console;
+ (NSDictionary<NSString*, NSValue*>*)places:(CGSize)size bottom:(CGFloat)bottom console:(NSString*)console keys:(NSArray<NSString*>*)keys;
+ (UIControl*)skinKey:(NSString*)console;
+ (CGRect)skinPlace:(CGSize)size controls:(NSArray<NSDictionary*>*)controls;
@end

namespace {

NSString* g_documents;  // Documents/Emulators/PSP: PPSSPP's memory stick (saves in PSP/SAVEDATA)
NSString* g_library;    // Library/Emulators/PSP
id<XenithEmulatorHost> g_host;
UIWindow* g_window;     // the part's: PPSSPP's view controller
UIWindow* g_below;      // Xenith's, given back the keyboard afterwards
bool g_started = false;  // PPSSPP's NativeInit has run
bool g_shown = false;    // the window is up and PPSSPP renders
NSString* g_game;        // the game running or starting, or nil
bool g_in_game = false;  // PPSSPP has been in the game (UISTATE_INGAME) since it was started
bool g_covered = false;  // Xenith's starting or closing screen is over PPSSPP's
NSString* g_status;
NSTimer* g_watch;
NSString* g_page_game;   // the game whose page is up, or @"" for the settings, or nil
bool g_page_left_top = false;  // PPSSPP's page is over its main screen
void (^g_page_closed)(void);
NSArray<NSDictionary*>* g_games;  // as last seen; kept in the part's Library between launches
bool g_fetching = false;          // covers are fetched one at a time

NSString* Folder(NSString* parent, NSString* name) {
  NSString* path = name.length ? [parent stringByAppendingPathComponent:name] : parent;
  [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
  return path;
}

NSString* GamesFolder() {
  return Folder(g_documents, @"ISO");
}

NSString* GamesFile() {
  return [g_library stringByAppendingPathComponent:@"Xenith games.plist"];
}

static std::atomic<int> g_picture{0};
static __weak UIView* g_tv_place = nil;
static std::atomic<int> g_tv_picture{-1};  // while the game is on a television: 0 Fit, 1 Fill

static void ReadPicture() {
  NSUserDefaults* defaults = [[NSUserDefaults alloc] initWithSuiteName:@"org.xenith.emulator.psp"];
  g_picture.store(int(std::clamp<NSInteger>([defaults integerForKey:@"XenithPicture"], 0, 2)), std::memory_order_relaxed);
}

// Again whenever defaults change, on the thread that changed them (never queued to the main thread, which a defaults
// write elsewhere would then wait for).
static void WatchPicture() {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    ReadPicture();
    [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:nil queue:nil
                                                usingBlock:^(NSNotification*) { ReadPicture(); }];
  });
}

// ---- the upright skin (XenithPSPPad.cpp draws it) ---

std::mutex g_skin_lock;
std::shared_ptr<const XenithPSPSkin> g_skin;  // the last one made
std::string g_skin_asked;                     // the key of the one being made
int g_skin_choice = 0;                        // counts up whenever the player chooses another skin
std::atomic<int> g_skin_chosen{-1};           // whether there is one; -1: ask
UIControl* g_skin_key;                        // the key that changes it, main thread only
std::atomic<double> g_skin_seen{0};           // when the skin was last drawn

void ForgetSkin() {
  std::lock_guard guard(g_skin_lock);
  ++g_skin_choice;
  g_skin.reset();
  g_skin_asked.clear();
  g_skin_chosen = -1;
}

void WatchSkin() {
  [NSNotificationCenter.defaultCenter addObserverForName:@"XenithPadSkinChanged" object:nil queue:nil
                                              usingBlock:^(NSNotification*) { ForgetSkin(); }];
}

XenithPSPPicture Pixels(UIImage* image) {
  XenithPSPPicture out;
  CGImageRef from = image.CGImage;
  if (!from) {
    return out;
  }
  out.width = int(CGImageGetWidth(from));
  out.height = int(CGImageGetHeight(from));
  out.rgba.resize(size_t(out.width) * out.height * 4);
  CGColorSpaceRef colors = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef to = CGBitmapContextCreate(out.rgba.data(), out.width, out.height, 8, size_t(out.width) * 4, colors,
                                          uint32_t(kCGImageAlphaPremultipliedLast) | uint32_t(kCGBitmapByteOrder32Big));
  CGColorSpaceRelease(colors);
  if (!to) {
    return {};
  }
  CGContextDrawImage(to, CGRectMake(0, 0, out.width, out.height), from);
  CGContextRelease(to);
  return out;
}

std::vector<XenithPSPPlace> g_change_place;  // of the key that changes the skin, main thread only

// Main thread, as the skins' drawing is UIKit's.
void MakeSkin(const std::string& key, int width, int height, const std::vector<XenithPSPControl>& controls) {
  auto skin = std::make_shared<XenithPSPSkin>();
  skin->key = key;
  Class<XenithPadPictures> pads = NSClassFromString(@"XenithPads");
  if (pads && [pads dresses:@"psp"]) {
    const CGFloat points = 1 / (g_window.screen ?: UIScreen.mainScreen).nativeScale;
    NSMutableArray* all = [NSMutableArray array];
    for (const XenithPSPControl& control : controls) {
      [all addObject:@{@"kind" : @(control.kind), @"label" : @(control.label), @"color" : @(control.color),
                       @"frame" : [NSValue valueWithCGRect:CGRectMake(control.x * points, control.y * points,
                                                                      control.w * points, control.h * points)]}];
    }
    const CGSize size = CGSizeMake(width * points, height * points);
    CGRect change = CGRectNull;
    for (const XenithPSPPlace& place : g_change_place) {
      change = CGRectMake(place.x * points, place.y * points, place.w * points, place.h * points);
    }
    for (NSDictionary* control in all) {  // the player's own layout may have something there
      if (CGRectIntersectsRect(change, [control[@"frame"] CGRectValue])) {
        change = CGRectNull;
        break;
      }
    }
    if (CGRectIsNull(change)) {
      change = [pads skinPlace:size controls:all];
    }
    if (!CGRectIsNull(change)) {
      [all addObject:@{@"kind" : @"small", @"label" : @"skin", @"color" : @0, @"frame" : [NSValue valueWithCGRect:change]}];
      skin->change[0] = change.origin.x, skin->change[1] = change.origin.y;
      skin->change[2] = change.size.width, skin->change[3] = change.size.height;
    }
    skin->deck = Pixels([pads deck:CGSizeMake(width * points, height * points) console:@"psp" controls:all]);
    for (const XenithPSPControl& control : controls) {
      const CGFloat part = strcmp(control.kind, "stick") ? 1 : kXenithPSPCap;
      skin->looks.push_back(strcmp(control.kind, "other")
                                ? Pixels([pads button:@(control.kind) label:@(control.label) color:control.color
                                                 size:CGSizeMake(control.w * points * part, control.h * points * part)
                                              console:@"psp"])
                                : XenithPSPPicture());
    }
    skin->dressed = !skin->deck.rgba.empty();
  }
  std::lock_guard guard(g_skin_lock);
  if (g_skin_asked == key) {
    g_skin = skin;
  }
}

void Trace(NSString* line) {
  NSString* text = [@"psp: " stringByAppendingString:line];
  if ([NSThread isMainThread]) {
    [g_host emulatorLog:text];
  } else {
    dispatch_async(dispatch_get_main_queue(), ^{
      [g_host emulatorLog:text];
    });
  }
}

UIWindowScene* ActiveScene() {
  UIWindowScene* found = nil;
  for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
    if ([scene isKindOfClass:UIWindowScene.class] && [scene.session.role isEqualToString:UIWindowSceneSessionRoleApplication]) {
      if (!found || scene.activationState == UISceneActivationStateForegroundActive) {
        found = (UIWindowScene*)scene;
      }
    }
  }
  return found;
}

// ---- JIT: the code region ------------------------------------------------------------------------------------------

// The share of Xenith's room: 64 MB if there is room, 32 MB at least. PPSSPP's native JIT can be made twice (one
// made before the other goes, when the core changes), each up to 24 MB (XenithPSPCodeSpaceSize), its vertex decoder
// 256 KB. The room is often tight: GameCube and Wii and Wii U keep back 224 MB of it until they have asked.
constexpr size_t kWant = size_t(64) << 20, kLeast = size_t(32) << 20;
constexpr size_t kPage = size_t(16) << 10;

struct CodeRegion {
  std::mutex lock;
  std::atomic<uint8_t*> rx{nullptr};
  uint8_t* rw = nullptr;
  size_t size = 0;
  std::map<size_t, size_t> free;  // offset -> length, of the parts no code block has
};
CodeRegion g_region;

// The size of each of PPSSPP's native JIT code spaces (Core/MIPS/IR/IRNativeCommon.h): half of the region, less 1 MB
// for the vertex decoder, at most PPSSPP's own 24 MB. Asked only once the region is prepared.
extern "C" int XenithPSPCodeSpaceSize(void) {
  const size_t half = g_region.size > (size_t(1) << 20) ? (g_region.size - (size_t(1) << 20)) / 2 : 0;
  return int(std::min(size_t(24) << 20, half / kPage * kPage));
}

// StikJIT's universal script: x16 = 0 lets the debugger go.
__attribute__((noinline, optnone, naked)) void Detach(void) {
  asm("mov x16, #0\n"
      "brk #0xf00d\n"
      "ret");
}

// With no debugger the brk raises SIGTRAP: the handler steps over it and says so, rather than ending the app.
volatile sig_atomic_t g_unanswered = 0;
void Trap(int, siginfo_t*, void* context) {
  auto* uc = static_cast<ucontext_t*>(context);
  const uint64_t pc = __darwin_arm_thread_state64_get_pc(uc->uc_mcontext->__ss);
  g_unanswered = 1;
  uc->uc_mcontext->__ss.__x[0] = 0;
  __darwin_arm_thread_state64_set_pc_fptr(uc->uc_mcontext->__ss, reinterpret_cast<void*>(pc + 4));
}

struct Trapped {
  struct sigaction before = {};
  Trapped() {
    struct sigaction trap = {};
    trap.sa_sigaction = Trap;
    trap.sa_flags = SA_SIGINFO;
    sigaction(SIGTRAP, &trap, &before);
    g_unanswered = 0;
  }
  ~Trapped() { sigaction(SIGTRAP, &before, nullptr); }
};

// The region, or nil. The same one comes back if it was borrowed before.
void* BorrowRoom(size_t* size) {
  *size = kWant;
  void* start = XenithRoomBorrow(size, "PSP");
  if (!start || *size < kLeast) {
    return nullptr;
  }
  *size = std::min(*size, kWant);
  return start;
}

// With the debugger attached: the share as code, mapped twice. Returns what went wrong, or nil.
NSString* PrepareRegion() {
  size_t size = 0;
  uint8_t* start = static_cast<uint8_t*>(BorrowRoom(&size));
  if (!start) {
    return @"no room below 8 GB for the JIT's code";
  }
  if (!XenithRoomPrepare(start, size)) {
    return @"the debugger did not prepare the code region";
  }
  vm_address_t rw = 0;
  vm_prot_t current = 0, most = 0;
  const kern_return_t mapped = vm_remap(mach_task_self(), &rw, size, 0, VM_FLAGS_ANYWHERE, mach_task_self(),
                                        reinterpret_cast<vm_address_t>(start), false, &current, &most, VM_INHERIT_DEFAULT);
  if (mapped != KERN_SUCCESS || mprotect(reinterpret_cast<void*>(rw), size, PROT_READ | PROT_WRITE) != 0) {
    return [NSString stringWithFormat:@"the code region could not be made writable (%d)", mapped];
  }
  std::lock_guard guard(g_region.lock);
  g_region.rw = reinterpret_cast<uint8_t*>(rw);
  g_region.size = size;
  g_region.free = {{0, size}};
  g_region.rx = start;
  Trace([NSString stringWithFormat:@"JIT: %zu MB of code at %p, writable at %p", size >> 20, start, g_region.rw]);
  return nil;
}

void LetDebuggerGo() {
  Trapped trapped;
  Detach();
  Trace(g_unanswered ? @"JIT: no debugger to let go" : @"JIT: debugger let go");
}

// ---- PPSSPP --------------------------------------------------------------------------------------------------------

// PPSSPP starts once, on the main thread, the first time the part needs it; a game to boot goes with it.
void StartPPSSPP(NSString* boot, const std::string& extra = "") {
  if (g_started) {
    return;
  }
  static bool process_started = false;
  if (!process_started) {
    process_started = true;
    XenithPSPStartProcess();
  }
  const CFTimeInterval start = CACurrentMediaTime();
  std::vector<std::string> args{"ppsspp", "--skip-logo"};
  for (const std::string& arg : SplitCommandLine(extra)) {
    args.push_back(arg);
  }
  if (boot) {
    args.push_back(boot.UTF8String);
  }
  std::vector<const char*> argv;
  for (const std::string& arg : args) {
    argv.push_back(arg.c_str());
  }
  CommandLineOptions options;
  options.Parse(static_cast<int>(argv.size()), argv.data());
  NSString* assets = [[NSBundle bundleForClass:XenithPSP.class].resourcePath stringByAppendingString:@"/assets/"];
  NSString* caches = Folder(g_library, @"Caches");
  NativeInit(static_cast<int>(argv.size()), argv.data(), options, g_documents.fileSystemRepresentation,
             assets.fileSystemRepresentation, caches.fileSystemRepresentation);
  g_started = true;
  Trace([NSString stringWithFormat:@"PPSSPP started in %.0f ms", (CACurrentMediaTime() - start) * 1000]);
}

void ResignActive();
void BecomeActive();

void ObserveScene() {
  static bool observing = false;
  if (observing) {
    return;
  }
  observing = true;
  // Xenith going to the background and back: PPSSPP's scene delegate did this for it.
  [NSNotificationCenter.defaultCenter addObserverForName:UISceneWillDeactivateNotification object:nil
                                                   queue:NSOperationQueue.mainQueue
                                              usingBlock:^(NSNotification* note) {
                                                if (g_shown && note.object == g_window.windowScene) {
                                                  ResignActive();
                                                }
                                              }];
  [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification object:nil
                                                   queue:NSOperationQueue.mainQueue
                                              usingBlock:^(NSNotification* note) {
                                                if (g_shown && note.object == g_window.windowScene) {
                                                  BecomeActive();
                                                }
                                              }];
}

bool SetUpWindow(NSString* boot) {
  if (g_window) {
    return true;
  }
  UIWindowScene* scene = ActiveScene();
  if (!scene) {
    return false;
  }
  StartPPSSPP(boot);
  ObserveScene();
  g_window = [[UIWindow alloc] initWithWindowScene:scene];
  g_window.backgroundColor = UIColor.blackColor;
  g_window.hidden = YES;
  return true;
}

void ResignActive() {
  [sharedViewController willResignActive];
  iOSCoreAudioShutdown();
  System_PostUIMessage(UIMessage::LOST_FOCUS);
}

void BecomeActive() {
  iOSCoreAudioInit();
  System_PostUIMessage(UIMessage::GOT_FOCUS);
  // Another part may have taken the controller's handlers meanwhile.
  for (GCController* controller in GCController.controllers) {
    if (controller.extendedGamepad) {
      [sharedViewController setupController:controller];
      break;
    }
  }
  [sharedViewController didBecomeActive];
}

void ShowWindow(bool show) {
  if (show == g_shown) {
    return;
  }
  g_shown = show;
  if (show) {
    for (UIWindow* window in g_window.windowScene.windows) {
      if (window.isKeyWindow && window != g_window) {
        g_below = window;
      }
    }
    g_window.hidden = NO;
    if (!g_window.rootViewController) {
      g_window.rootViewController = [[PPSSPPViewController alloc] init];  // its graphics start in viewDidLoad
    }
    [g_window makeKeyAndVisible];
    BecomeActive();
  } else {
    ResignActive();
    g_window.hidden = YES;
    [g_below makeKeyWindow];
  }
}

void Status(NSString* text) {
  if (!g_covered || !g_game) {
    return;
  }
  if (!text) {
    g_covered = false;
  } else if ([text isEqualToString:g_status]) {
    return;
  }
  g_status = [text copy];
  if ([g_host respondsToSelector:@selector(emulatorGame:status:)]) {
    [g_host emulatorGame:g_game status:text];
  }
}

void EndGame() {
  [g_watch invalidate];
  g_watch = nil;
  g_covered = false;
  g_in_game = false;
  if (g_game) {
    NSString* game = g_game;
    g_game = nil;
    if (!g_page_game) {
      ShowWindow(false);
    }
    Trace([@"ended: " stringByAppendingString:game.lastPathComponent]);
    [g_host emulatorGameEnded:game];
    ForgetSkin();  // its pictures are a few megabytes
  }
}

// From a start until the game's picture is up; PPSSPP's own error, if it did not start, is left for the player.
void WatchStart() {
  [g_watch invalidate];
  const CFTimeInterval asked = CACurrentMediaTime();
  __block CFTimeInterval playing = 0;
  g_watch = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer* timer) {
    if (g_in_game && !playing) {
      playing = CACurrentMediaTime();
    }
    if ((playing && CACurrentMediaTime() - playing > 0.75) || CACurrentMediaTime() - asked > 20) {
      [timer invalidate];
      g_watch = nil;
      Status(nil);
    }
  }];
}

void Boot(NSString* game) {
  ReadPicture();
  if (![g_game isEqualToString:game]) {
    return;  // quit while JIT was being turned on
  }
  Status(@"Starting…");
  Trace([NSString stringWithFormat:@"boots %@ with %@", game.lastPathComponent,
                                 g_region.rx.load() ? @"JIT" : @"the IR interpreter"]);
  const bool fresh = !g_started;  // then PPSSPP starts right into the game
  if (!SetUpWindow(fresh ? game : nil)) {
    [g_host emulatorGame:game needsAttention:@"The PSP emulator could not be started."];
    EndGame();
    return;
  }
  ShowWindow(true);
  if (!fresh) {
    System_PostUIMessage(UIMessage::REQUEST_GAME_BOOT, game.UTF8String);
  }
  WatchStart();
}

void ClosePage() {
  void (^closed)(void) = g_page_closed;
  g_page_game = nil;
  g_page_closed = nil;
  g_page_left_top = false;
  if (!g_game) {
    ShowWindow(false);
  }
  if (closed) {
    closed();
  }
}

void OpenPage(NSString* game, void (^closed)(void)) {
  if (!SetUpWindow(nil)) {
    if (closed) {
      dispatch_async(dispatch_get_main_queue(), closed);
    }
    return;
  }
  g_page_game = game ? [game copy] : @"";
  g_page_closed = [closed copy];
  g_page_left_top = false;
  ShowWindow(true);
  XenithPSPOpenScreen(game ? game.UTF8String : nullptr);
}

// ---- the games' files ----------------------------------------------------------------------------------------------

// A PSP disc image, plain (.iso) or compressed (.cso), read at any offset.
class Image {
 public:
  explicit Image(NSString* path) {
    file_ = fopen(path.fileSystemRepresentation, "rb");
    if (!file_) {
      return;
    }
    char magic[4] = {};
    if (fread(magic, 1, 4, file_) == 4 && memcmp(magic, "CISO", 4) == 0) {
      uint8_t header[24];
      fseeko(file_, 0, SEEK_SET);
      if (fread(header, 1, sizeof(header), file_) != sizeof(header)) {
        Close();
        return;
      }
      memcpy(&total_, header + 8, 8);
      memcpy(&block_, header + 16, 4);
      align_ = header[21];
      if (block_ == 0 || block_ > (1u << 20) || total_ == 0) {
        Close();
        return;
      }
      const size_t blocks = static_cast<size_t>((total_ + block_ - 1) / block_) + 1;
      index_.resize(blocks);
      if (fread(index_.data(), 4, blocks, file_) != blocks) {
        Close();
        return;
      }
      compressed_ = true;
    } else {
      fseeko(file_, 0, SEEK_END);
      total_ = static_cast<uint64_t>(ftello(file_));
    }
  }
  ~Image() { Close(); }
  bool ok() const { return file_ != nullptr; }

  bool Read(uint64_t offset, void* out, size_t length) {
    if (!file_ || offset + length > total_) {
      return false;
    }
    if (!compressed_) {
      return fseeko(file_, static_cast<off_t>(offset), SEEK_SET) == 0 && fread(out, 1, length, file_) == length;
    }
    auto* to = static_cast<uint8_t*>(out);
    while (length) {
      const uint64_t block = offset / block_;
      const size_t within = static_cast<size_t>(offset % block_);
      if (!Block(static_cast<size_t>(block))) {
        return false;
      }
      const size_t take = std::min(length, static_cast<size_t>(block_) - within);
      memcpy(to, buffer_.data() + within, take);
      to += take;
      offset += take;
      length -= take;
    }
    return true;
  }

  // A file of the disc's ISO 9660 file system, by its path ("PSP_GAME/PARAM.SFO"); empty when it is not there.
  NSData* File(NSString* path) {
    uint8_t descriptor[2048];
    if (!Read(16 * 2048, descriptor, sizeof(descriptor)) || memcmp(descriptor + 1, "CD001", 5) != 0) {
      return nil;
    }
    uint32_t extent = Little32(descriptor + 156 + 2), size = Little32(descriptor + 156 + 10);
    NSArray<NSString*>* parts = [path componentsSeparatedByString:@"/"];
    for (NSUInteger i = 0; i < parts.count; ++i) {
      if (!Find(parts[i], &extent, &size)) {
        return nil;
      }
    }
    if (size > (64u << 20)) {
      return nil;
    }
    NSMutableData* data = [NSMutableData dataWithLength:size];
    return Read(uint64_t(extent) * 2048, data.mutableBytes, size) ? data : nil;
  }

 private:
  static uint32_t Little32(const uint8_t* p) { return p[0] | p[1] << 8 | p[2] << 16 | uint32_t(p[3]) << 24; }

  bool Find(NSString* name, uint32_t* extent, uint32_t* size) {
    if (*size > (4u << 20)) {
      return false;
    }
    std::vector<uint8_t> directory(*size);
    if (!Read(uint64_t(*extent) * 2048, directory.data(), directory.size())) {
      return false;
    }
    const char* wanted = name.uppercaseString.UTF8String;
    const size_t wanted_length = strlen(wanted);
    for (size_t at = 0; at < directory.size();) {
      const uint8_t length = directory[at];
      if (length == 0) {  // records do not cross sectors: on to the next one
        at = (at / 2048 + 1) * 2048;
        continue;
      }
      if (at + length > directory.size() || length < 34) {
        return false;
      }
      const uint8_t* record = directory.data() + at;
      const uint8_t name_length = record[32];
      const char* entry = reinterpret_cast<const char*>(record + 33);
      size_t compare = name_length;
      if (const void* version = memchr(entry, ';', name_length)) {
        compare = static_cast<const char*>(version) - entry;
      }
      if (compare == wanted_length && strncasecmp(entry, wanted, compare) == 0) {
        *extent = Little32(record + 2);
        *size = Little32(record + 10);
        return true;
      }
      at += length;
    }
    return false;
  }

  bool Block(size_t block) {
    if (block == cached_) {
      return true;
    }
    if (block + 1 >= index_.size()) {
      return false;
    }
    const uint32_t entry = index_[block], next = index_[block + 1];
    const uint64_t start = uint64_t(entry & 0x7FFFFFFF) << align_, end = uint64_t(next & 0x7FFFFFFF) << align_;
    if (end < start || end - start > 2 * block_ + 64) {
      return false;
    }
    std::vector<uint8_t> raw(end - start);
    if (fseeko(file_, static_cast<off_t>(start), SEEK_SET) != 0 || fread(raw.data(), 1, raw.size(), file_) != raw.size()) {
      return false;
    }
    buffer_.assign(block_, 0);
    if (entry & 0x80000000) {  // stored
      memcpy(buffer_.data(), raw.data(), std::min<size_t>(raw.size(), block_));
    } else {
      z_stream stream = {};
      if (inflateInit2(&stream, -15) != Z_OK) {
        return false;
      }
      stream.next_in = raw.data();
      stream.avail_in = static_cast<uInt>(raw.size());
      stream.next_out = buffer_.data();
      stream.avail_out = block_;
      const int result = inflate(&stream, Z_FINISH);
      inflateEnd(&stream);
      if (result != Z_STREAM_END && result != Z_OK && result != Z_BUF_ERROR) {
        return false;
      }
    }
    cached_ = block;
    return true;
  }

  void Close() {
    if (file_) {
      fclose(file_);
      file_ = nullptr;
    }
  }

  FILE* file_ = nullptr;
  bool compressed_ = false;
  uint64_t total_ = 0;
  uint32_t block_ = 0;
  uint8_t align_ = 0;
  std::vector<uint32_t> index_;
  std::vector<uint8_t> buffer_;
  size_t cached_ = SIZE_MAX;
};

// A PSP game's PARAM.SFO: its strings by key ("TITLE", "DISC_ID").
NSDictionary<NSString*, NSString*>* ReadSFO(NSData* data) {
  const auto* p = static_cast<const uint8_t*>(data.bytes);
  if (data.length < 20 || memcmp(p, "\0PSF", 4) != 0) {
    return @{};
  }
  uint32_t keys, values, count;
  memcpy(&keys, p + 8, 4);
  memcpy(&values, p + 12, 4);
  memcpy(&count, p + 16, 4);
  NSMutableDictionary* found = [NSMutableDictionary dictionary];
  for (uint32_t i = 0; i < count && 20 + (i + 1) * 16 <= data.length; ++i) {
    const uint8_t* entry = p + 20 + i * 16;
    uint16_t key, format;
    uint32_t length, offset;
    memcpy(&key, entry, 2);
    memcpy(&format, entry + 2, 2);
    memcpy(&length, entry + 4, 4);
    memcpy(&offset, entry + 12, 4);
    if (format != 0x0204 || keys + key >= data.length || values + offset + length > data.length) {
      continue;
    }
    NSString* name = [NSString stringWithUTF8String:reinterpret_cast<const char*>(p + keys + key)];
    NSString* value = [[NSString alloc] initWithBytes:p + values + offset length:strnlen(reinterpret_cast<const char*>(p + values + offset), length)
                                             encoding:NSUTF8StringEncoding];
    if (name && value) {
      found[name] = value;
    }
  }
  return found;
}

// An EBOOT.PBP's parts: PARAM.SFO (0), ICON0.PNG (1), PIC1.PNG (4).
NSData* PBPPart(NSString* path, int part) {
  NSFileHandle* handle = [NSFileHandle fileHandleForReadingAtPath:path];
  NSData* header = [handle readDataUpToLength:40 error:nil];
  if (header.length < 40 || memcmp(header.bytes, "\0PBP", 4) != 0) {
    return nil;
  }
  uint32_t offsets[8];
  memcpy(offsets, static_cast<const uint8_t*>(header.bytes) + 8, sizeof(offsets));
  if (offsets[part + 1] <= offsets[part] || offsets[part + 1] - offsets[part] > (16u << 20)) {
    return nil;
  }
  [handle seekToOffset:offsets[part] error:nil];
  return [handle readDataUpToLength:offsets[part + 1] - offsets[part] error:nil];
}

// What the library shows of a game: its title and ID from PARAM.SFO, its wide picture (PIC1.PNG) kept in Library.
NSDictionary* Describe(NSString* path) {
  NSMutableDictionary* game = [NSMutableDictionary dictionaryWithObject:path forKey:@"path"];
  NSData* sfo = nil;
  NSData* wide = nil;
  if ([path.pathExtension.lowercaseString isEqualToString:@"pbp"]) {
    sfo = PBPPart(path, 0);
    wide = PBPPart(path, 4);
  } else {
    Image image(path);
    if (image.ok()) {
      sfo = image.File(@"PSP_GAME/PARAM.SFO");
      wide = image.File(@"PSP_GAME/PIC1.PNG");
    }
  }
  NSDictionary* values = sfo ? ReadSFO(sfo) : @{};
  NSString* title = [values[@"TITLE"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  game[@"title"] = title.length ? title : path.lastPathComponent.stringByDeletingPathExtension;
  if (NSString* disc = values[@"DISC_ID"]) {
    game[@"id"] = disc;
  }
  if (wide.length) {
    NSString* file = [Folder(g_library, @"Pictures")
        stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-wide.png", game[@"id"] ?: @(path.hash).stringValue]];
    if ([wide writeToFile:file atomically:YES]) {
      game[@"wide"] = file;
    }
  }
  NSDictionary* attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
  game[@"size"] = @(attributes.fileSize);
  return game;
}

// iOS gives the app's data folder a new name at each install: paths kept in the part's own folders are moved to where
// those folders are now.
NSArray<NSDictionary*>* Rebased(NSArray<NSDictionary*>* games) {
  NSArray* marks = @[ @[ @"/Documents/Emulators/PSP/", g_documents ], @[ @"/Library/Emulators/PSP/", g_library ] ];
  NSMutableArray* rebased = [NSMutableArray arrayWithCapacity:games.count];
  for (NSDictionary* game in games) {
    NSMutableDictionary* moved = [game mutableCopy];
    for (NSString* key in @[ @"path", @"cover", @"wide" ]) {
      NSString* path = game[key];
      for (NSArray* mark in marks) {
        const NSRange at = path ? [path rangeOfString:mark[0]] : NSMakeRange(NSNotFound, 0);
        if (at.location != NSNotFound) {
          moved[key] = [mark[1] stringByAppendingPathComponent:[path substringFromIndex:NSMaxRange(at)]];
        }
      }
    }
    [rebased addObject:moved];
  }
  return rebased;
}

// The names the libretro thumbnail collection may know a game by: its file's name (often already the No-Intro name),
// then its title with the region its disc ID gives.
NSArray<NSString*>* CoverNames(NSDictionary* game) {
  NSMutableArray* names = [NSMutableArray array];
  [names addObject:[game[@"path"] lastPathComponent].stringByDeletingPathExtension];
  NSString* title = [game[@"title"] stringByReplacingOccurrencesOfString:@": " withString:@" - "];
  NSString* disc = [game[@"id"] uppercaseString] ?: @"";
  NSString* region = nil;
  if (disc.length >= 4) {
    const unichar letter = [disc characterAtIndex:2];
    region = letter == 'U' ? @"USA" : letter == 'E' ? @"Europe" : letter == 'J' ? @"Japan" : letter == 'K' ? @"Korea"
           : letter == 'A' ? @"Asia" : nil;
  }
  if (region) {
    [names addObject:[NSString stringWithFormat:@"%@ (%@)", title, region]];
  }
  [names addObject:[NSString stringWithFormat:@"%@ (USA, Europe)", title]];
  [names addObject:[NSString stringWithFormat:@"%@ (Europe)", title]];
  NSMutableArray* safe = [NSMutableArray array];
  NSCharacterSet* bad = [NSCharacterSet characterSetWithCharactersInString:@"&*/:`<>?\\|\""];
  for (NSString* name in names) {
    NSString* fixed = [[name componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"];
    if (![safe containsObject:fixed]) {
      [safe addObject:fixed];
    }
  }
  return safe;
}

void SaveGames() {
  [g_games writeToFile:GamesFile() atomically:YES];
}

// Box art from the libretro thumbnail collection (its GitHub copy), one game at a time; a game whose names are all
// unknown there is not asked again this session.
void FetchCovers() {
  static NSMutableSet<NSString*>* tried = [NSMutableSet set];
  if (g_fetching) {
    return;
  }
  NSDictionary* wanted = nil;
  for (NSDictionary* game in g_games) {
    if (!game[@"cover"] && ![tried containsObject:game[@"path"]]) {
      wanted = game;
      break;
    }
  }
  if (!wanted) {
    return;
  }
  g_fetching = true;
  [tried addObject:wanted[@"path"]];
  NSArray<NSString*>* names = CoverNames(wanted);
  __block NSUInteger next = 0;
  __block void (^ask)(void);
  void (^finish)(NSString*) = ^(NSString* file) {
    g_fetching = false;
    ask = nil;
    if (file) {
      NSMutableArray* games = [g_games mutableCopy];
      for (NSUInteger i = 0; i < games.count; ++i) {
        if ([games[i][@"path"] isEqualToString:wanted[@"path"]]) {
          NSMutableDictionary* game = [games[i] mutableCopy];
          game[@"cover"] = file;
          games[i] = game;
        }
      }
      g_games = games;
      SaveGames();
      Trace([@"cover for " stringByAppendingString:wanted[@"title"]]);
      [g_host emulatorGamesChanged];
    } else {
      Trace([@"no cover found for " stringByAppendingString:wanted[@"title"]]);
    }
    FetchCovers();
  };
  ask = ^{
    if (next >= names.count) {
      finish(nil);
      return;
    }
    NSString* name = names[next++];
    NSString* escaped = [name stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
    NSURL* url = [NSURL URLWithString:[@"https://raw.githubusercontent.com/libretro-thumbnails/Sony_-_PlayStation_Portable/"
                                       @"master/Named_Boxarts/" stringByAppendingFormat:@"%@.png", escaped]];
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData* data, NSURLResponse* response, NSError*) {
      const NSInteger code = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse*)response).statusCode : 0;
      UIImage* picture = code == 200 && data.length ? [UIImage imageWithData:data] : nil;
      dispatch_async(dispatch_get_main_queue(), ^{
        if (!picture) {
          ask();
          return;
        }
        NSString* file = [Folder(g_library, @"Covers")
            stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.png", wanted[@"id"] ?: @([wanted[@"path"] hash]).stringValue]];
        finish([data writeToFile:file atomically:YES] ? file : nil);
      });
    }] resume];
  };
  ask();
}

NSData* Head(NSURL* file, NSUInteger offset, NSUInteger length) {
  NSFileHandle* handle = [NSFileHandle fileHandleForReadingFromURL:file error:nil];
  if (offset) {
    [handle seekToOffset:offset error:nil];
  }
  NSData* data = [handle readDataUpToLength:length error:nil];
  [handle closeFile];
  return data;
}

}  // namespace

@implementation XenithPSP

+ (void)openWithDocuments:(NSURL*)documents library:(NSURL*)library host:(id<XenithEmulatorHost>)host {
  WatchPicture();
  WatchSkin();
  g_documents = Folder(documents.path, @"");
  g_library = Folder(library.path, @"");
  g_host = host;
  g_games = Rebased([NSArray arrayWithContentsOfFile:GamesFile()] ?: @[]);
}

// A PSP game plays without JIT too, on PPSSPP's IR interpreter, only slower.
+ (BOOL)needsJIT {
  return NO;
}

+ (void)play:(NSString*)game {
  if (g_game || g_page_game) {
    return;
  }
  if (![NSFileManager.defaultManager fileExistsAtPath:game]) {
    [g_host emulatorGame:game needsAttention:@"This game's file is not there any more."];
    return;
  }
  if (!ActiveScene()) {
    [g_host emulatorGame:game needsAttention:@"The PSP emulator could not be started."];
    return;
  }
  g_game = [game copy];
  g_in_game = false;
  g_covered = true;
  g_status = nil;
  [g_host emulatorGameStarts:g_game];
  size_t room = 0;
  if (g_region.rx.load() || ![g_host respondsToSelector:@selector(emulatorNeedsJIT:)]) {
    Boot(game);
    return;
  }
  // Only with a share for the code: a debugger attached for nothing would have to be let go again.
  if (!BorrowRoom(&room)) {
    Trace(@"JIT: no room below 8 GB this time; the IR interpreter plays");
    Boot(game);
    return;
  }
  Status(@"Turning on JIT…");
  Trace(@"asks Xenith for JIT");
  [g_host emulatorNeedsJIT:^(BOOL attached, NSString* problem) {
    if (![g_game isEqualToString:game]) {
      if (attached) {
        LetDebuggerGo();
      }
      return;
    }
    if (!attached) {
      Trace([@"JIT: none, so the IR interpreter plays: " stringByAppendingString:problem ?: @"?"]);
      Boot(game);
      return;
    }
    NSString* failed = PrepareRegion();
    LetDebuggerGo();
    if (failed) {
      Trace([@"JIT: " stringByAppendingString:failed]);
    }
    Boot(game);
  }];
}

+ (void)quit {
  if (!g_game) {
    return;
  }
  g_covered = true;
  g_status = nil;
  Status(@"Closing…");
  if (!g_shown) {
    EndGame();  // not started yet (JIT being turned on)
  } else if (!g_in_game) {
    // Still booting, or PPSSPP shows why it could not: its main screen is all there is to go back to.
    System_PostUIMessage(UIMessage::REQUEST_GAME_STOP);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      if (g_game && !g_in_game) {
        EndGame();
      }
    });
  } else {
    System_PostUIMessage(UIMessage::REQUEST_GAME_STOP);  // the game's exit callback runs, then its main screen
  }
}

// TV mode: PPSSPP draws the game to a second output of its own there, at the television's size, and the controls here.
+ (void)showPictureIn:(UIView*)place fill:(BOOL)fill {
  g_tv_picture.store(place ? fill : -1, std::memory_order_relaxed);
  g_tv_place = place;
  XenithPSPOutputIn(place, place.bounds);
}

+ (void)openMenu {
  if (g_game) {
    System_PostUIMessage(UIMessage::REQUEST_GAME_PAUSE);
  }
}

+ (void)takePicture:(void (^)(UIImage*))done {
  if (!g_in_game) {
    done(nil);
    return;
  }
  static NSString* const file = [NSTemporaryDirectory() stringByAppendingPathComponent:@"psp-screenshot.png"];
  XenithPSPTakePicture(file.fileSystemRepresentation, [](void* context, bool written) {
    void (^answer)(UIImage*) = (__bridge_transfer id)context;
    UIImage* picture = written ? [UIImage imageWithData:[NSData dataWithContentsOfFile:file]] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{ answer(picture); });
  }, (__bridge_retained void*)[done copy]);
}

+ (BOOL)isRunning {
  return g_game != nil;
}

+ (UIInterfaceOrientationMask)orientations {
  if (!g_game) {
    return 0;
  }
  return g_window.rootViewController ? g_window.rootViewController.supportedInterfaceOrientations
                                     : UIInterfaceOrientationMaskLandscape;
}

+ (void)openSettingsClosed:(void (^)(void))closed {
  if (g_game || g_page_game) {
    if (closed) {
      dispatch_async(dispatch_get_main_queue(), closed);
    }
    return;
  }
  OpenPage(nil, closed);
}

+ (void)openGame:(NSString*)game closed:(void (^)(void))closed {
  if (g_game || g_page_game) {
    if (closed) {
      dispatch_async(dispatch_get_main_queue(), closed);
    }
    return;
  }
  OpenPage(game, closed);
}

+ (NSArray<NSDictionary<XenithEmulatorGameKey, id>*>*)games {
  NSMutableArray* list = [NSMutableArray array];
  for (NSDictionary* game in g_games) {
    NSMutableDictionary* entry = [NSMutableDictionary dictionary];
    entry[XenithEmulatorGamePath] = game[@"path"];
    entry[XenithEmulatorGameTitle] = game[@"title"];
    if (game[@"id"]) {
      entry[XenithEmulatorGameID] = game[@"id"];
    }
    if (NSString* cover = game[@"cover"]) {
      if (NSData* picture = [NSData dataWithContentsOfFile:cover]) {
        entry[XenithEmulatorGameIcon] = picture;
      }
    }
    entry[XenithEmulatorGameDiscs] = @1;
    entry[XenithEmulatorGameExternal] = @NO;
    [list addObject:entry];
  }
  return list;
}

// The games in the part's ISO folder; a file not seen before (or changed) is read for its title, ID and picture.
+ (void)refreshGames:(void (^)(void))done {
  NSArray* known = g_games;
  NSString* folder = GamesFolder();
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSMutableDictionary* by_path = [NSMutableDictionary dictionary];
    for (NSDictionary* game in known) {
      by_path[game[@"path"]] = game;
    }
    NSMutableArray* games = [NSMutableArray array];
    NSArray* names = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil]
        sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    for (NSString* name in names) {
      if (![@[ @"iso", @"cso", @"pbp" ] containsObject:name.pathExtension.lowercaseString]) {
        continue;
      }
      NSString* path = [folder stringByAppendingPathComponent:name];
      const unsigned long long size = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileSize;
      NSDictionary* game = by_path[path];
      if (!game || [game[@"size"] unsignedLongLongValue] != size) {
        NSMutableDictionary* described = [Describe(path) mutableCopy];
        if (game[@"cover"]) {
          described[@"cover"] = game[@"cover"];
        }
        game = described;
      }
      [games addObject:game];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      g_games = games;
      SaveGames();
      FetchCovers();
      if (done) {
        done();
      }
    });
  });
}

// Box art when the thumbnail collection has it; the wide one is the game's own PIC1.PNG, its XMB background.
+ (void)pictureOf:(NSString*)game wide:(BOOL)wide done:(void (^)(UIImage*))done {
  NSString* file = nil;
  for (NSDictionary* entry in g_games) {
    if ([entry[@"path"] isEqualToString:game]) {
      file = entry[wide ? @"wide" : @"cover"];
    }
  }
  UIImage* picture = file ? [UIImage imageWithContentsOfFile:file] : nil;
  dispatch_async(dispatch_get_main_queue(), ^{
    done(picture);
  });
}

// PSP games: a UMD image (ISO 9660 with "PSP GAME" as its system), compressed as CSO, or an EBOOT.PBP.
+ (BOOL)takesFile:(NSURL*)file {
  NSString* extension = file.pathExtension.lowercaseString;
  if (![@[ @"iso", @"cso", @"pbp" ] containsObject:extension]) {
    return NO;
  }
  const BOOL reading = [file startAccessingSecurityScopedResource];
  BOOL takes = NO;
  if ([extension isEqualToString:@"iso"]) {
    NSData* head = Head(file, 0x8000, 0x10);
    takes = head.length == 0x10 && memcmp(static_cast<const uint8_t*>(head.bytes) + 1, "CD001", 5) == 0 &&
            memcmp(static_cast<const uint8_t*>(head.bytes) + 8, "PSP GAME", 8) == 0;
  } else if ([extension isEqualToString:@"cso"]) {
    Image image(file.path);
    uint8_t head[0x10];
    takes = image.ok() && image.Read(0x8000, head, sizeof(head)) && memcmp(head + 1, "CD001", 5) == 0 &&
            memcmp(head + 8, "PSP GAME", 8) == 0;
  } else {
    NSData* head = Head(file, 0, 4);
    takes = head.length == 4 && memcmp(head.bytes, "\0PBP", 4) == 0 && ReadSFO(PBPPart(file.path, 0) ?: [NSData data]).count;
  }
  if (reading) {
    [file stopAccessingSecurityScopedResource];
  }
  return takes;
}

// Into the part's ISO folder. A file in Xenith's own Documents (put there in Files or from a computer) is moved;
// others are copied. A file already there is only looked at again.
+ (void)addFile:(NSURL*)file progress:(void (^)(double))progress done:(void (^)(NSString*))done {
  const auto plain = [](NSString* path) {
    path = path.stringByStandardizingPath;
    return [path hasPrefix:@"/private/"] ? [path substringFromIndex:8] : path;
  };
  NSString* folder = GamesFolder();
  NSString* path = plain(file.path);
  NSString* documents = plain(NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject);
  void (^finish)(NSString*) = ^(NSString* problem) {
    if (progress) {
      progress(1);
    }
    if (problem) {
      if (done) {
        done(problem);
      }
      return;
    }
    [XenithPSP refreshGames:^{
      if (done) {
        done(nil);
      }
    }];
  };
  if ([path hasPrefix:[plain(folder) stringByAppendingString:@"/"]]) {
    finish(nil);
    return;
  }
  const BOOL inside = [path hasPrefix:[documents stringByAppendingString:@"/"]];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSFileManager* files = NSFileManager.defaultManager;
    NSString* target = [folder stringByAppendingPathComponent:path.lastPathComponent];
    const BOOL reading = [file startAccessingSecurityScopedResource];
    NSError* error = nil;
    BOOL worked;
    if ([files fileExistsAtPath:target]) {  // the same game, added before
      const unsigned long long size = [files attributesOfItemAtPath:path error:nil].fileSize;
      worked = size == [files attributesOfItemAtPath:target error:nil].fileSize &&
               (!inside || [files removeItemAtPath:path error:&error]);
      if (!worked && !error) {
        error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteFileExistsError userInfo:nil];
      }
    } else if (inside) {
      worked = [files moveItemAtPath:path toPath:target error:&error];
    } else {
      worked = [files copyItemAtPath:path toPath:target error:&error];
    }
    if (reading) {
      [file stopAccessingSecurityScopedResource];
    }
    NSString* problem = worked ? nil : (error.localizedDescription ?: @"The file could not be added.");
    dispatch_async(dispatch_get_main_queue(), ^{
      finish(problem);
    });
  });
}

@end

// ---- for PPSSPP's own code (declared there by stage.py) ------------------------------------------------------------

// The picture as Xenith's settings have it for PSP games (Settings, PSP Emulator, Picture): 0 Fit, 1 Fill (stretched
// over the screen), 2 Zoom (its shape kept, what does not fit cut off). PPSSPP asks for it with every frame it places
// (GPU/Common/PresentationCommon.cpp), so it is read when a game starts, not then.
extern "C" int XenithPSPPictureMode(void) {
  const int tv = g_tv_picture.load(std::memory_order_relaxed);
  return tv >= 0 ? tv : g_picture.load(std::memory_order_relaxed);
}

std::shared_ptr<const XenithPSPSkin> XenithPSPSkinFor(int width, int height, const std::vector<XenithPSPControl>& controls) {
  std::lock_guard guard(g_skin_lock);
  char text[160];
  snprintf(text, sizeof(text), "%d %d %d", g_skin_choice, width, height);
  std::string key = text;
  for (const XenithPSPControl& control : controls) {
    snprintf(text, sizeof(text), "|%s %s %.0f %.0f %.0f %.0f", control.kind, control.label, control.x, control.y, control.w, control.h);
    key += text;
  }
  if (g_skin && g_skin->key == key) {
    return g_skin;
  }
  if (g_skin_asked != key) {
    g_skin_asked = key;
    const std::vector<XenithPSPControl> all = controls;  // the block would keep only the reference
    dispatch_async(dispatch_get_main_queue(), ^{
      MakeSkin(key, width, height, all);
    });
  }
  return nullptr;
}

bool XenithPSPSkinChosen() {
  int chosen = g_skin_chosen;
  if (chosen < 0) {
    chosen = [(Class<XenithPadPictures>)NSClassFromString(@"XenithPads") dresses:@"psp"];
    g_skin_chosen = chosen;
  }
  return chosen;
}

std::vector<XenithPSPPlace> XenithPSPPlaces(int width, int height, float bottom, const std::vector<std::string>& keys) {
  const CGFloat pixels = UIScreen.mainScreen.nativeScale;
  NSMutableArray<NSString*>* names = [NSMutableArray array];
  for (const std::string& key : keys) {
    [names addObject:@(key.c_str())];
  }
  std::vector<XenithPSPPlace> places, change;
  NSDictionary<NSString*, NSValue*>* found = [(Class<XenithPadPictures>)NSClassFromString(@"XenithPads")
       places:CGSizeMake(width / pixels, height / pixels) bottom:bottom / pixels console:@"psp" keys:names];
  for (NSString* name in found) {
    const CGRect at = found[name].CGRectValue;
    (([name isEqualToString:@"skin"]) ? change : places)
        .push_back({name.UTF8String, float(at.origin.x * pixels), float(at.origin.y * pixels), float(at.size.width * pixels),
                    float(at.size.height * pixels)});
  }
  dispatch_async(dispatch_get_main_queue(), ^{ g_change_place = change; });
  return places;
}

// The key is over PPSSPP's picture for as long as the skin is drawn in it: not in menus, nor on a lying screen.
static void WatchSkinKey() {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{
    if (!g_skin_key) {
      return;
    }
    if (CACurrentMediaTime() - g_skin_seen > 0.4) {
      [g_skin_key removeFromSuperview];
      g_skin_key = nil;
    } else {
      WatchSkinKey();
    }
  });
}

void XenithPSPSkinShown(const std::shared_ptr<const XenithPSPSkin>& skin, int top) {
  const double now = CACurrentMediaTime();
  static std::shared_ptr<const XenithPSPSkin> shown;  // PPSSPP's drawing thread only
  const bool gone = now - g_skin_seen > 0.3;
  g_skin_seen = now;
  if (shown == skin && !gone) {
    return;
  }
  shown = skin;
  const std::shared_ptr<const XenithPSPSkin> of = skin;
  dispatch_async(dispatch_get_main_queue(), ^{
    UIView* view = g_window.rootViewController.view;
    if (!view || of->change[2] <= 0) {
      [g_skin_key removeFromSuperview];
      g_skin_key = nil;
      return;
    }
    if (!g_skin_key) {
      g_skin_key = [(Class<XenithPadPictures>)NSClassFromString(@"XenithPads") skinKey:@"psp"];
      WatchSkinKey();
    }
    const CGFloat pixels = (g_window.screen ?: UIScreen.mainScreen).nativeScale;
    g_skin_key.frame = CGRectMake(of->change[0], top / pixels + of->change[1], of->change[2], of->change[3]);
    if (g_skin_key.superview != view) {
      [view addSubview:g_skin_key];
    }
  });
}

extern "C" bool XenithPSPJITReady(void) {
  return g_region.rx.load() != nullptr;
}

extern "C" void* XenithPSPCodeAlloc(size_t size) {
  uint8_t* const rx = g_region.rx.load();
  if (!rx) {
    return nullptr;
  }
  size = (size + kPage - 1) & ~(kPage - 1);
  std::lock_guard guard(g_region.lock);
  for (auto it = g_region.free.begin(); it != g_region.free.end(); ++it) {
    if (it->second >= size) {
      const size_t offset = it->first, left = it->second - size;
      g_region.free.erase(it);
      if (left) {
        g_region.free[offset + size] = left;
      }
      return rx + offset;
    }
  }
  Trace([NSString stringWithFormat:@"JIT: no room in the code region for %zu KB more", size >> 10]);
  return nullptr;
}

extern "C" bool XenithPSPInCodeRegion(const void* ptr) {
  const uint8_t* rx = g_region.rx.load();
  return rx && ptr >= rx && static_cast<const uint8_t*>(ptr) < rx + g_region.size;
}

extern "C" bool XenithPSPCodeFree(void* ptr, size_t size) {
  if (!XenithPSPInCodeRegion(ptr)) {
    return false;
  }
  size = (size + kPage - 1) & ~(kPage - 1);
  std::lock_guard guard(g_region.lock);
  size_t offset = static_cast<uint8_t*>(ptr) - g_region.rx.load();
  auto next = g_region.free.lower_bound(offset);
  if (next != g_region.free.end() && offset + size == next->first) {  // joins the free part after it
    size += next->second;
    next = g_region.free.erase(next);
  }
  if (next != g_region.free.begin()) {
    auto before = std::prev(next);
    if (before->first + before->second == offset) {  // and the one before it
      before->second += size;
      return true;
    }
  }
  g_region.free[offset] = size;
  return true;
}

extern "C" void* XenithPSPWritableFor(const void* code) {
  if (!XenithPSPInCodeRegion(code)) {
    return const_cast<void*>(code);
  }
  return g_region.rw + (static_cast<const uint8_t*>(code) - g_region.rx.load());
}

extern "C" const char* XenithPSPMemoryStick(void) {
  return Folder(g_documents ?: NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject, @"")
      .fileSystemRepresentation;
}

// On the main thread, after PPSSPP's UI state changed: a game started (perhaps from its game page) or ended.
extern "C" void XenithPSPUIStateChanged(void) {
  const GlobalUIState state = GetUIState();
  if (state == UISTATE_INGAME || state == UISTATE_PAUSEMENU) {
    if (!g_game && g_page_game.length) {
      ReadPicture();
      // Started from PPSSPP's game page: Xenith learns of it as of a game it started.
      g_game = g_page_game;
      void (^closed)(void) = g_page_closed;
      g_page_game = nil;
      g_page_closed = nil;
      g_page_left_top = false;
      [g_host emulatorGameStarts:g_game];
      if (closed) {
        closed();
      }
    }
    if (g_game && !g_in_game) {
      Trace([@"in game: " stringByAppendingString:g_game.lastPathComponent]);
    }
    g_in_game = g_game != nil;
  } else if (state == UISTATE_EXCEPTION) {
    Status(nil);  // PPSSPP's own screen says what happened
  }
}

// On the main thread, when PPSSPP's top screen is or stops being its main screen: a page Xenith opened was closed.
// A game has ended when PPSSPP's main menu is its top screen again (EmuScreen is not a top-level screen). Its "menu"
// UI state says less: PPSSPP sets it on every frame the emulated CPU is not running, as while a save state loads or
// its settings are open over a game, and the game goes on after that.
extern "C" void XenithPSPTopLevelChanged(void) {
  if (!g_page_game) {
    if (g_game && NativeIsAtTopLevel() && (g_in_game || !g_watch)) {
      EndGame();  // left, or a boot that failed (after its message)
    }
    return;
  }
  if (!NativeIsAtTopLevel()) {
    g_page_left_top = true;
  } else if (g_page_left_top) {
    ClosePage();
  }
}

extern "C" void XenithPSPExitRequested(void) {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (g_page_game) {
      ClosePage();
    }
  });
}

// PPSSPP asks for a restart (a new memory stick folder, some settings): as its scene delegate did it, in the window.
extern "C" void XenithPSPRestart(const char* args) {
  const std::string extra = args ? args : "";
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!g_started) {
      return;
    }
    Trace(@"PPSSPP restarts");
    XenithPSPOutputIn(nil, CGRectZero);  // its output goes with the old PPSSPP
    [sharedViewController willResignActive];
    [sharedViewController shutdown];
    g_window.rootViewController = nil;
    NativeShutdown();
    g_started = false;
    StartPPSSPP(nil, extra);
    if (g_shown) {
      g_window.rootViewController = [[PPSSPPViewController alloc] init];
      [sharedViewController didBecomeActive];
    }
    if (UIView* place = g_tv_place) {
      XenithPSPOutputIn(place, place.bounds);
    }
  });
}
