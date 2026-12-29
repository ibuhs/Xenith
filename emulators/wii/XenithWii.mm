// Xenith's GameCube and Wii part: DolphiniOS, the Dolphin emulator for iOS, as an emulator part of Xenith (see
// ../XenithEmulatorPart.h). DolphiniOS's in-game screen (its touch controllers, Wii Remote pointer, pull-down bar with
// Stop), its settings and its game pages are all inside; Xenith's library chooses the game, and DolphiniOS plays it in a
// window of its own over Xenith's.
//
// JIT is Xenith's: before a game starts, the part asks Xenith to attach a debugger (emulatorNeedsJIT:), and Dolphin's
// core then has it prepare its code region in its share of Xenith's room below 8 GB, and lets it go (stage.py). The
// region stays for the session, so later games need no debugger.
//
// Built with automatic reference counting.

#import <UIKit/UIKit.h>

#include <atomic>
#include <csignal>
#include <cstdarg>
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <sys/ucontext.h>

#import "XenithEmulatorPart.h"

// DolphiniOS's side of the bridge (XenithWiiPages.mm, built with its app code).
@interface XenithWiiPages : NSObject
+ (void)setUp;
+ (void)setScene:(UIWindowScene*)scene;
+ (UIViewController*)makeRoot;
+ (NSArray<NSDictionary*>*)games;
+ (void)refresh:(void (^)(void))done;
+ (NSString*)softwareFolder;
+ (BOOL)knows:(NSString*)path;  // whether DolphiniOS has this file in its list
+ (BOOL)play:(NSString*)path from:(UIViewController*)root;
@property(class, readonly) NSInteger phase;
+ (void)quit;
+ (void)showPictureIn:(nullable UIView*)place;
+ (nullable UIView*)pictureView;
+ (UIViewController*)settings:(void (^)(void))closed;
+ (nullable UIViewController*)gamePage:(NSString*)path closed:(void (^)(void))closed;
+ (void)setEnded:(void (^)(NSString*))ended;
@end

// Dolphin's core (stage.py): whether its code region is there.
extern "C" bool XenithWiiJITRegionReady(void);
extern "C" size_t XenithWiiJITRoom(void);  // MB of Xenith's room for the code region, borrowed if it was not

@interface XenithWii : NSObject <XenithEmulatorPart>
@end

namespace {

NSString* g_documents;  // Documents/Emulators/GameCube and Wii: DolphiniOS's user folder
NSString* g_library;    // Library/Emulators/GameCube and Wii
id<XenithEmulatorHost> g_host;
UIWindow* g_window;     // the part's: DolphiniOS's in-game screen, and its pages over Xenith
UIWindow* g_below;      // Xenith's, given back the keyboard and controllers afterwards
UIViewController* g_page;  // DolphiniOS's settings or game page, while shown
void (^g_page_closed)(void);
NSString* g_game;       // the game running or starting, or nil
bool g_covered = false;  // Xenith's starting or closing screen is over DolphiniOS's
NSString* g_status;
NSTimer* g_watch;
NSArray<NSDictionary*>* g_games;  // as last seen; kept in the part's Library between launches
bool g_set_up = false;
std::atomic<bool> g_attached{false};  // Xenith's debugger is attached for this game

NSString* Folder(NSString* parent, NSString* name) {
  NSString* path = name.length ? [parent stringByAppendingPathComponent:name] : parent;
  [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
  return path;
}

NSString* GamesFile() {
  return [g_library stringByAppendingPathComponent:@"Xenith games.plist"];
}

void Log(NSString* line) {
  if ([NSThread isMainThread]) {
    [g_host emulatorLog:[@"wii: " stringByAppendingString:line]];
  } else {
    dispatch_async(dispatch_get_main_queue(), ^{
      [g_host emulatorLog:[@"wii: " stringByAppendingString:line]];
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

void EndGame();

// DolphiniOS's services start once, on the main thread, the first time the part needs them.
void SetUpDolphin() {
  if (g_set_up) {
    return;
  }
  g_set_up = true;
  const CFTimeInterval start = CACurrentMediaTime();
  [XenithWiiPages setUp];
  [XenithWiiPages setEnded:^(NSString* path) {
    Log([@"ended: " stringByAppendingString:path.lastPathComponent]);
    EndGame();
  }];
  Log([NSString stringWithFormat:@"DolphiniOS set up in %.0f ms", (CACurrentMediaTime() - start) * 1000]);
}

bool SetUpWindow() {
  if (g_window) {
    return true;
  }
  UIWindowScene* scene = ActiveScene();
  if (!scene) {
    return false;
  }
  SetUpDolphin();
  [XenithWiiPages setScene:scene];
  g_window = [[UIWindow alloc] initWithWindowScene:scene];
  g_window.backgroundColor = UIColor.clearColor;
  g_window.rootViewController = [XenithWiiPages makeRoot];
  g_window.hidden = YES;
  return true;
}

void ShowWindow(bool show) {
  if (show) {
    for (UIWindow* window in g_window.windowScene.windows) {
      if (window.isKeyWindow && window != g_window) {
        g_below = window;
      }
    }
    g_window.hidden = NO;
    [g_window makeKeyAndVisible];
  } else {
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
  g_attached = false;
  if (g_game) {
    NSString* game = g_game;
    g_game = nil;
    if (!g_page) {
      ShowWindow(false);
    }
    [g_host emulatorGameEnded:game];
  }
}

// From a start until the game's picture is up: what is being done, and whether the start was given up.
void WatchStart() {
  [g_watch invalidate];
  __block CFTimeInterval running = 0;
  __block int idle = 0;
  __block bool shown = false;  // its screen has been up
  g_watch = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer* timer) {
    const NSInteger phase = XenithWiiPages.phase;
    shown = shown || phase != 0;
    switch (phase) {
      case 2:  // running: the cover goes once the first frames are up
        if (!running) {
          running = CACurrentMediaTime();
        } else if (CACurrentMediaTime() - running > 1) {
          [timer invalidate];
          g_watch = nil;
          Status(nil);
        }
        break;
      case 4:  // DolphiniOS asks the player something
        Status(nil);
        idle = 0;
        break;
      case 1:
      case 3:
        idle = 0;
        break;
      default:
        if (++idle >= 6) {
          Log(@"the game was not started");
          if (!shown) {
            [g_host emulatorGame:g_game needsAttention:@"The game's screen did not open. Try again."];
          }
          EndGame();
        }
    }
  }];
}

bool InLibrary(NSString* path) {
  for (NSDictionary* game in g_games) {
    if ([game[@"path"] isEqualToString:path]) {
      return true;
    }
  }
  return false;
}

void Start(NSString* game) {
  if (![g_game isEqualToString:game]) {
    return;  // quit while JIT was being turned on
  }
  Status(@"Starting…");
  if ([XenithWiiPages play:game from:g_window.rootViewController]) {
    WatchStart();
    return;
  }
  // DolphiniOS may not have looked at its folder since the game was added: once more after it has.
  [XenithWiiPages refresh:^{
    if (![g_game isEqualToString:game]) {
      return;  // quit meanwhile
    }
    if (![XenithWiiPages play:game from:g_window.rootViewController]) {
      const BOOL known = [XenithWiiPages knows:game];
      Log(known ? @"the last game's screen is still there" : @"DolphiniOS does not know this file");
      [g_host emulatorGame:game
            needsAttention:known ? @"The last game has not closed completely. Close Xenith fully (swipe it away), open it "
                                   @"again and start this game."
                                 : @"This game is not in the GameCube and Wii emulator's library."];
      EndGame();
      return;
    }
    WatchStart();
  }];
}

void PresentPage(UIViewController* page, void (^closed)(void)) {
  g_page = page;
  g_page_closed = [closed copy];
  ShowWindow(true);
  [g_window.rootViewController presentViewController:page animated:YES completion:nil];
}

void PageClosed() {
  void (^closed)(void) = g_page_closed;
  g_page = nil;
  g_page_closed = nil;
  if (!g_game) {
    ShowWindow(false);
  }
  if (closed) {
    closed();
  }
}

// iOS gives the app's data folder a new name at each install: games kept in the part's own folder are moved to
// where that folder is now.
NSArray<NSDictionary*>* Rebased(NSArray<NSDictionary*>* games) {
  NSString* const mark = @"/Documents/Emulators/GameCube and Wii/";
  NSMutableArray* rebased = [NSMutableArray arrayWithCapacity:games.count];
  for (NSDictionary* game in games) {
    NSMutableDictionary* moved = [game mutableCopy];
    for (NSString* key in @[ @"path", @"cover" ]) {
      NSString* path = game[key];
      const NSRange at = path ? [path rangeOfString:mark] : NSMakeRange(NSNotFound, 0);
      if (at.location != NSNotFound) {
        moved[key] = [g_documents stringByAppendingPathComponent:[path substringFromIndex:NSMaxRange(at)]];
      }
    }
    [rebased addObject:moved];
  }
  return rebased;
}

// The first bytes of a file.
NSData* Head(NSURL* file, NSUInteger length) {
  NSFileHandle* handle = [NSFileHandle fileHandleForReadingFromURL:file error:nil];
  NSData* data = [handle readDataUpToLength:length error:nil];
  [handle closeFile];
  return data;
}

uint32_t Big32(const uint8_t* p) {
  return uint32_t(p[0]) << 24 | uint32_t(p[1]) << 16 | uint32_t(p[2]) << 8 | p[3];
}

}  // namespace

static std::atomic<int> g_picture{0};
static std::atomic<int> g_tv_picture{-1};  // while the game is on a television: 0 Fit, 1 Fill

// Asked by Dolphin's presenter for every frame it places (Source/Core/VideoCommon/Present.cpp).
extern "C" int XenithWiiPictureMode(void) {
  const int tv = g_tv_picture.load(std::memory_order_relaxed);
  return tv >= 0 ? tv : g_picture.load(std::memory_order_relaxed);
}

// Xenith's Picture setting for this console's games (Settings, the emulator's section, Picture): 0 Fit, 1 Fill, 2 Zoom.
// Read when the part opens and again whenever defaults change, on the thread that changed them: never queued to the
// main thread, which a defaults write elsewhere would then wait for.
static void ReadPicture() {
  NSUserDefaults* defaults = [[NSUserDefaults alloc] initWithSuiteName:@"org.xenith.emulator.wii"];
  g_picture.store(int(std::clamp<NSInteger>([defaults integerForKey:@"XenithPicture"], 0, 2)), std::memory_order_relaxed);
}

static void WatchPicture() {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    ReadPicture();
    [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:nil queue:nil
                                                usingBlock:^(NSNotification*) { ReadPicture(); }];
  });
}

@implementation XenithWii

+ (void)openWithDocuments:(NSURL*)documents library:(NSURL*)library host:(id<XenithEmulatorHost>)host {
  WatchPicture();
  g_documents = Folder(documents.path, @"");
  g_library = Folder(library.path, @"");
  g_host = host;
  g_games = Rebased([NSArray arrayWithContentsOfFile:GamesFile()] ?: @[]);
}

+ (BOOL)needsJIT {
  return YES;
}

+ (void)play:(NSString*)game {
  if (g_game) {
    return;
  }
  if (!SetUpWindow()) {
    [g_host emulatorGame:game needsAttention:@"The GameCube and Wii emulator could not be started."];
    return;
  }
  if (!InLibrary(game)) {
    [g_host emulatorGame:game needsAttention:@"This game is not in the GameCube and Wii emulator's library."];
    return;
  }
  // Without room below 8 GB the JIT has nowhere to put its code (the debugger cannot reach higher addresses on iOS 27),
  // and a game started anyway ends the app.
  if (!XenithWiiJITRegionReady() && XenithWiiJITRoom() == 0) {
    Log(@"no room below 8 GB for the JIT's code");
    [g_host emulatorGame:game
          needsAttention:@"There is no room for the GameCube and Wii emulator's JIT this time. Close Xenith fully "
                         @"(swipe it away) and open it again, then start this game."];
    return;
  }
  Log([NSString stringWithFormat:@"JIT room %zu MB", XenithWiiJITRoom()]);
  g_game = [game copy];
  g_covered = true;
  g_status = nil;
  [g_host emulatorGameStarts:g_game];
  ShowWindow(true);
  if (!XenithWiiJITRegionReady() && [g_host respondsToSelector:@selector(emulatorNeedsJIT:)]) {
    Status(@"Turning on JIT…");
    Log(@"asks Xenith for JIT");
    [g_host emulatorNeedsJIT:^(BOOL attached, NSString* problem) {
      if (![g_game isEqualToString:game]) {
        return;
      }
      if (!attached) {
        Log([@"no JIT: " stringByAppendingString:problem ?: @"?"]);
        [g_host emulatorGame:game
              needsAttention:[NSString stringWithFormat:@"JIT could not be turned on for the GameCube and Wii emulator: %@",
                                                        problem ?: @""]];
        EndGame();
        return;
      }
      Log(@"debugger attached");
      g_attached = true;
      Start(game);
    }];
  } else {
    Start(game);
  }
}

+ (void)quit {
  if (!g_game) {
    return;
  }
  g_covered = true;
  g_status = nil;
  Status(@"Closing…");
  if (XenithWiiPages.phase == 0) {
    EndGame();  // not started yet (JIT being turned on)
  } else {
    [XenithWiiPages quit];  // ended follows
  }
}

// The gallery and TV mode.
+ (UIView*)pictureView {
  return g_game ? [XenithWiiPages pictureView] : nil;
}

+ (void)showPictureIn:(UIView*)place fill:(BOOL)fill {
  g_tv_picture.store(place ? fill : -1, std::memory_order_relaxed);
  [XenithWiiPages showPictureIn:place];
}

+ (BOOL)isRunning {
  return g_game != nil;
}

+ (UIInterfaceOrientationMask)orientations {
  return g_game ? UIInterfaceOrientationMaskAllButUpsideDown : 0;
}

+ (void)openSettingsClosed:(void (^)(void))closed {
  if (g_game || g_page || !SetUpWindow()) {
    if (closed) {
      dispatch_async(dispatch_get_main_queue(), closed);
    }
    return;
  }
  PresentPage([XenithWiiPages settings:^{
                PageClosed();
              }],
              closed);
}

+ (void)openGame:(NSString*)game closed:(void (^)(void))closed {
  if (g_game || g_page || !SetUpWindow()) {
    if (closed) {
      dispatch_async(dispatch_get_main_queue(), closed);
    }
    return;
  }
  UIViewController* page = [XenithWiiPages gamePage:game closed:^{
    PageClosed();
  }];
  if (!page) {
    [g_host emulatorGame:game needsAttention:@"This game is not in the GameCube and Wii emulator's library."];
    if (closed) {
      dispatch_async(dispatch_get_main_queue(), closed);
    }
    return;
  }
  PresentPage(page, closed);
}

+ (NSArray<NSDictionary<XenithEmulatorGameKey, id>*>*)games {
  NSMutableArray* list = [NSMutableArray array];
  for (NSDictionary* game in g_games) {
    NSMutableDictionary* entry = [NSMutableDictionary dictionary];
    entry[XenithEmulatorGamePath] = game[@"path"];
    entry[XenithEmulatorGameTitle] = game[@"title"] ?: [[game[@"path"] lastPathComponent] stringByDeletingPathExtension];
    if (game[@"id"]) {
      entry[XenithEmulatorGameID] = game[@"id"];
    }
    if (game[@"console"]) {
      entry[XenithEmulatorGameConsole] = game[@"console"];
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

// DolphiniOS looks at its Software folder (titles, game IDs) and fetches the covers it lacks from GameTDB.
+ (void)refreshGames:(void (^)(void))done {
  dispatch_async(dispatch_get_main_queue(), ^{
    SetUpDolphin();
    [XenithWiiPages refresh:^{
      NSArray* games = [XenithWiiPages games];
      g_games = games;
      [games writeToFile:GamesFile() atomically:YES];
      if (done) {
        done();
      }
    }];
  });
}

// The cover DolphiniOS fetched from GameTDB. A GameCube or Wii game has no wide art of its own: Xenith shows the
// cover out of focus behind it.
+ (void)pictureOf:(NSString*)game wide:(BOOL)wide done:(void (^)(UIImage*))done {
  NSString* cover = nil;
  for (NSDictionary* entry in g_games) {
    if ([entry[@"path"] isEqualToString:game]) {
      cover = entry[@"cover"];
    }
  }
  UIImage* picture = !wide && cover ? [UIImage imageWithContentsOfFile:cover] : nil;
  dispatch_async(dispatch_get_main_queue(), ^{
    done(picture);
  });
}

// GameCube and Wii games in the formats Dolphin reads, known by their contents where other consoles use the same
// extension (.iso, .bin, .elf): a GameCube or Wii disc's magic word, Dolphin's compressed formats, a WAD's header, a
// PowerPC ELF that is not a Wii U program.
+ (BOOL)takesFile:(NSURL*)file {
  NSString* extension = file.pathExtension.lowercaseString;
  if (![@[ @"iso", @"gcm", @"bin", @"tgc", @"ciso", @"gcz", @"wbfs", @"wia", @"rvz", @"nfs", @"wad", @"dol", @"elf" ]
          containsObject:extension]) {
    return NO;
  }
  if ([extension isEqualToString:@"dol"]) {
    return YES;
  }
  const BOOL reading = [file startAccessingSecurityScopedResource];
  NSData* head = Head(file, 0x20);
  if (reading) {
    [file stopAccessingSecurityScopedResource];
  }
  if (head.length < 0x20) {
    return NO;
  }
  const uint8_t* p = static_cast<const uint8_t*>(head.bytes);
  if ([@[ @"iso", @"gcm", @"bin" ] containsObject:extension]) {
    return Big32(p + 0x1C) == 0xC2339F3D || Big32(p + 0x18) == 0x5D1C9EA3;  // GameCube, Wii
  }
  if ([extension isEqualToString:@"elf"]) {
    // ELF, 32-bit, big-endian, machine PowerPC (20), and not the Wii U's ABI (0xCA).
    return memcmp(p, "\x7F" "ELF", 4) == 0 && p[4] == 1 && p[5] == 2 && p[7] != 0xCA && p[18] == 0 && p[19] == 20;
  }
  const uint32_t magic = Big32(p);
  if ([extension isEqualToString:@"wbfs"]) {
    return memcmp(p, "WBFS", 4) == 0;
  }
  if ([extension isEqualToString:@"rvz"]) {
    return memcmp(p, "RVZ\x01", 4) == 0;
  }
  if ([extension isEqualToString:@"wia"]) {
    return memcmp(p, "WIA\x01", 4) == 0;
  }
  if ([extension isEqualToString:@"gcz"]) {
    return magic == 0x01C00BB1;  // 0xB10BC001, little-endian
  }
  if ([extension isEqualToString:@"ciso"]) {
    return memcmp(p, "CISO", 4) == 0;
  }
  if ([extension isEqualToString:@"nfs"]) {
    return memcmp(p, "EGGS", 4) == 0;
  }
  if ([extension isEqualToString:@"tgc"]) {
    return magic == 0xAE0F38A2;
  }
  if ([extension isEqualToString:@"wad"]) {
    return magic == 0x20 && (p[4] == 'I' || p[4] == 'i' || p[4] == 'o');  // header size, then "Is", "ib" or "o\0"
  }
  return NO;
}

// Into DolphiniOS's Software folder. A file in Xenith's own Documents (put there in Files or from a computer) is moved,
// as a Wii game is up to 8 GB; others are copied. A file already there is only looked at again.
+ (void)addFile:(NSURL*)file progress:(void (^)(double))progress done:(void (^)(NSString*))done {
  const auto plain = [](NSString* path) {
    path = path.stringByStandardizingPath;
    return [path hasPrefix:@"/private/"] ? [path substringFromIndex:8] : path;
  };
  SetUpDolphin();
  NSString* software = Folder([XenithWiiPages softwareFolder], @"");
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
    [XenithWii refreshGames:^{
      if (done) {
        done(nil);
      }
    }];
  };
  if ([path hasPrefix:[plain(software) stringByAppendingString:@"/"]]) {
    finish(nil);
    return;
  }
  const BOOL inside = [path hasPrefix:[documents stringByAppendingString:@"/"]];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSFileManager* files = NSFileManager.defaultManager;
    NSString* target = [software stringByAppendingPathComponent:path.lastPathComponent];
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

// For DolphiniOS's own code (declared there by stage.py).

extern "C" const char* XenithWiiUserFolder(void) {
  if (!g_documents) {
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject.fileSystemRepresentation;
  }
  return g_documents.fileSystemRepresentation;
}

// JIT: once Xenith's debugger is attached for this game, or the code region is there from an earlier one.
extern "C" bool XenithWiiJITAvailable(void) {
  return g_attached.load() || XenithWiiJITRegionReady();
}

// A line in Xenith's log (Documents/xenith.log), from Dolphin's core.
extern "C" void XenithWiiTrace(const char* format, ...) {
  char line[256];
  va_list args;
  va_start(args, format);
  vsnprintf(line, sizeof(line), format, args);
  va_end(args);
  Log(@(line));
}

namespace {
// StikJIT's universal script: x16 = 0 lets the debugger go.
__attribute__((noinline, optnone, naked)) void Detach(void) {
  asm("mov x16, #0\n"
      "brk #0xf00d\n"
      "ret");
}

volatile sig_atomic_t g_detach_unanswered = 0;
void DetachTrap(int, siginfo_t*, void* context) {
  auto* uc = static_cast<ucontext_t*>(context);
  const uint64_t pc = __darwin_arm_thread_state64_get_pc(uc->uc_mcontext->__ss);
  g_detach_unanswered = 1;
  __darwin_arm_thread_state64_set_pc_fptr(uc->uc_mcontext->__ss, reinterpret_cast<void*>(pc + 4));
}
}  // namespace

// After Dolphin's core has its code region: the debugger attached for it goes.
extern "C" void XenithWiiJITDone(void) {
  if (!g_attached.exchange(false)) {
    return;
  }
  struct sigaction trap = {}, before = {};
  trap.sa_sigaction = DetachTrap;
  trap.sa_flags = SA_SIGINFO;
  sigaction(SIGTRAP, &trap, &before);
  g_detach_unanswered = 0;
  Detach();
  sigaction(SIGTRAP, &before, nullptr);
  Log(g_detach_unanswered ? @"JIT: no debugger to let go" : @"JIT: debugger let go");
}
