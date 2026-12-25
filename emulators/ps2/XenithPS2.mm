// Xenith's PlayStation 2 part: ARMSX2, the PCSX2-based emulator for iOS, as an emulator part of Xenith (see
// ../XenithEmulatorPart.h). The whole of ARMSX2 is inside, with its menus, settings, BIOS page, per-game settings,
// in-game menu and touch controls; Xenith's library chooses the game, and ARMSX2 plays it in its own window over
// Xenith's.
//
// JIT is Xenith's: ARMSX2's own pairing, tunnel and helper are not built (stage.py). When ARMSX2 needs a debugger
// to prepare its code region, it asks Xenith (XenithPS2AttachJIT), which asks the emulator part that holds the
// pairing and the helper to attach one.
//
// Built with automatic reference counting, without stage.py's names in place of the app's defaults and bundle:
// here they mean the real ones.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#include <sys/sysctl.h>
#include <unistd.h>

#include <atomic>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <initializer_list>

#import "XenithEmulatorPart.h"

// ARMSX2's own classes, as far as the part uses them.
@interface PCSX2AppDelegate : UIResponder <UIApplicationDelegate>
@end
@interface PCSX2SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(strong, nonatomic) UIWindow* window;
@end
@interface ARMSX2Bridge : NSObject
+ (BOOL)isVMRunning;
@end
// Added by stage.py (Swift/Xenith/XenithPS2Pages.swift).
@interface XenithPS2Pages : NSObject
+ (BOOL)play:(NSString*)bootName;
+ (void)stop;
@property(class, readonly, nullable) NSString* runningGame;
@property(class, readonly) BOOL waitsForJIT;
@property(class, readonly) NSString* jitStatus;
+ (void)suppressAutomaticGameStartup;
+ (void)showMenuTab:(NSInteger)tab;
+ (void)showPictureIn:(nullable UIView*)place;
+ (void)openGameMenu;
+ (NSArray<NSDictionary*>*)games;
+ (nullable UIViewController*)gameSettings:(NSString*)path done:(void (^)(void))done;
+ (void)refreshLibrary;
+ (void)cover:(NSString*)path done:(void (^)(NSString* _Nullable file))done;
+ (BOOL)handlePresses:(UIPressesEvent*)event;
@end

@interface XenithPS2 : NSObject <XenithEmulatorPart>
+ (void)closeMenu;
@end

namespace {

NSString* g_documents;  // Documents/Emulators/PlayStation 2
NSString* g_library;    // Library/Emulators/PlayStation 2
id<XenithEmulatorHost> g_host;
bool g_core = false;     // ARMSX2's app delegate has run (folders, log, resources)
PCSX2AppDelegate* g_app_delegate;
PCSX2SceneDelegate* g_scene_delegate;
UIWindow* g_window;      // ARMSX2's window (SDL's, with its SwiftUI menu inside)
UIWindow* g_below;       // Xenith's, given back the keyboard and controllers afterwards
UIButton* g_done;        // closes ARMSX2's menu when Xenith opened it for its settings
NSString* g_game;        // the game running or starting, or nil
bool g_covered = false;  // Xenith's starting or closing screen is over ARMSX2's
bool g_quit_asked = false;
NSString* g_status;
void (^g_menu_closed)(void);
NSTimer* g_watch;
NSArray<NSDictionary*>* g_games;  // as last seen; kept in the part's Library between launches
std::atomic<bool> g_attaching{false};  // Xenith's helper attaches a debugger for ARMSX2

NSString* Folder(NSString* parent, NSString* name) {
  NSString* path = name.length ? [parent stringByAppendingPathComponent:name] : parent;
  [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
  return path;
}

NSString* GamesFile() {
  return [g_library stringByAppendingPathComponent:@"Xenith games.plist"];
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

bool Traced() {
  struct kinfo_proc info = {};
  size_t size = sizeof(info);
  int name[] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()};
  return sysctl(name, 4, &info, &size, nullptr, 0) == 0 && (info.kp_proc.p_flag & P_TRACED) != 0;
}

// What ARMSX2 does as its app finishes launching: its folders (in the part's Documents), resources (the part's
// framework), log (Documents/.../pcsx2_log.txt, which then takes the app's standard error) and fonts.
void SetUpCore() {
  if (g_core) {
    return;
  }
  g_core = true;
  g_app_delegate = [PCSX2AppDelegate new];
  [g_app_delegate application:UIApplication.sharedApplication didFinishLaunchingWithOptions:@{}];
  [g_host emulatorLog:@"ps2: ARMSX2 set up"];
}

// Gives a controller's presses to ARMSX2's menus while its window is in front, as its own UIApplication does.
void RoutePresses() {
  Class app = object_getClass(UIApplication.sharedApplication);
  Method method = class_getInstanceMethod(app, @selector(sendEvent:));
  using Send = void (*)(id, SEL, UIEvent*);
  static Send original = nullptr;
  original = (Send)method_getImplementation(method);
  IMP routed = imp_implementationWithBlock(^(id self, UIEvent* event) {
    if (g_window && !g_window.hidden && g_window.isKeyWindow && [event isKindOfClass:UIPressesEvent.class] &&
        [XenithPS2Pages handlePresses:(UIPressesEvent*)event]) {
      return;
    }
    original(self, @selector(sendEvent:), event);
  });
  if (!class_addMethod(app, @selector(sendEvent:), routed, method_getTypeEncoding(method))) {
    method_setImplementation(method, routed);  // the app's own class has it
  }
}

// ARMSX2's window: its scene delegate sets it up in Xenith's scene, the first time. Hidden unless a game runs or
// Xenith shows ARMSX2's menu.
bool SetUpWindow() {
  if (g_window) {
    return true;
  }
  UIWindowScene* scene = ActiveScene();
  if (!scene) {
    return false;
  }
  SetUpCore();
  for (UIWindow* window in scene.windows) {
    if (window.isKeyWindow) {
      g_below = window;
    }
  }
  [XenithPS2Pages suppressAutomaticGameStartup];
  g_scene_delegate = [PCSX2SceneDelegate new];
  id none = nil;  // no session or options: Xenith's scene is already connected
  [g_scene_delegate scene:scene willConnectToSession:none options:none];
  g_window = g_scene_delegate.window;
  if (!g_window) {
    [g_host emulatorLog:@"ps2: ARMSX2's window could not be made"];
    return false;
  }
  g_window.hidden = YES;
  [g_below makeKeyWindow];
  // ARMSX2 hears what happens to the scene, as its own app's scene delegate would.
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center addObserverForName:UISceneDidActivateNotification object:scene queue:nil usingBlock:^(NSNotification* note) {
    // Its idle preparation asks for JIT only when Xenith's helper is attached for it (stage.py).
    [g_scene_delegate sceneDidBecomeActive:scene];
  }];
  [center addObserverForName:UISceneWillDeactivateNotification object:scene queue:nil usingBlock:^(NSNotification* note) {
    [g_scene_delegate sceneWillResignActive:scene];
  }];
  [center addObserverForName:UISceneWillEnterForegroundNotification object:scene queue:nil usingBlock:^(NSNotification* note) {
    [g_scene_delegate sceneWillEnterForeground:scene];
  }];
  [center addObserverForName:UISceneDidEnterBackgroundNotification object:scene queue:nil usingBlock:^(NSNotification* note) {
    [g_scene_delegate sceneDidEnterBackground:scene];
  }];
  RoutePresses();
  [g_host emulatorLog:@"ps2: ARMSX2's window set up"];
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

// Xenith's Done button over ARMSX2's menu, while Xenith shows it for the emulator's settings.
void ShowDone(bool show) {
  if (show && !g_done) {
    UIButtonConfiguration* look = [UIButtonConfiguration filledButtonConfiguration];
    look.title = @"Done";
    look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    g_done = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction*) {
      [XenithPS2 closeMenu];
    }]];
    g_done.translatesAutoresizingMaskIntoConstraints = NO;
  }
  if (show) {
    [g_window addSubview:g_done];
    [NSLayoutConstraint activateConstraints:@[
      [g_done.trailingAnchor constraintEqualToAnchor:g_window.safeAreaLayoutGuide.trailingAnchor constant:-16],
      [g_done.bottomAnchor constraintEqualToAnchor:g_window.safeAreaLayoutGuide.bottomAnchor constant:-12],
    ]];
  } else {
    [g_done removeFromSuperview];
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
  g_quit_asked = false;
  if (g_game) {
    NSString* game = g_game;
    g_game = nil;
    ShowWindow(false);
    [g_host emulatorGameEnded:game];
  }
}

// From a start until the game's picture is up: what is being done, and whether the start was given up (an alert
// about the BIOS or JIT that the player closed, or nothing happening).
void WatchStart() {
  [g_watch invalidate];
  const CFTimeInterval began = CACurrentMediaTime();
  __block int idle = 0;
  g_watch = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer* timer) {
    UIViewController* root = g_window.rootViewController;
    const bool asking = root.presentedViewController != nil;
    if (XenithPS2Pages.runningGame && [ARMSX2Bridge isVMRunning]) {
      if (g_quit_asked) {
        [XenithPS2Pages stop];
        return;
      }
      if (CACurrentMediaTime() - began > 1) {  // the first frames
        [timer invalidate];
        g_watch = nil;
        Status(nil);
      }
      return;
    }
    if (asking && !g_quit_asked) {
      Status(nil);  // ARMSX2 asks or tells the player something
    } else if (!g_quit_asked) {
      Status(XenithPS2Pages.waitsForJIT ? @"Turning on JIT…" : @"Starting…");
    }
    const bool busy = XenithPS2Pages.runningGame || XenithPS2Pages.waitsForJIT || asking;
    idle = busy ? 0 : idle + 1;
    if (idle >= 4) {
      [g_host emulatorLog:@"ps2: the game was not started"];
      EndGame();
    }
  }];
}

void Watch() {
  static bool watching = false;
  if (watching) {
    return;
  }
  watching = true;
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  // ARMSX2's in-game menu: Back to Menu and Stop both end the game in Xenith (its menu is not Xenith's library).
  [center addObserverForName:@"ARMSX2iOSReturnToMenu" object:nil queue:NSOperationQueue.mainQueue
                  usingBlock:^(NSNotification*) {
                    if (!g_game) {
                      return;
                    }
                    g_covered = true;
                    g_status = nil;
                    Status(@"Closing…");
                    dispatch_async(dispatch_get_main_queue(), ^{
                      if (XenithPS2Pages.runningGame) {
                        [XenithPS2Pages stop];
                      }
                    });
                  }];
  [center addObserverForName:@"ARMSX2iOSVMDidShutdown" object:nil queue:NSOperationQueue.mainQueue
                  usingBlock:^(NSNotification*) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                      if (g_game && !XenithPS2Pages.runningGame) {
                        EndGame();
                      }
                    });
                  }];
}

// A PlayStation 2 BIOS, dumped from the player's console: a ROM image of up to 16 MB (4 MB as a rule) whose ROM
// directory starts with its RESET entry near the start.
bool IsBIOS(NSURL* file) {
  NSNumber* size = nil;
  [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
  if (!size || size.unsignedLongLongValue < (1 << 20) || size.unsignedLongLongValue > (16 << 20)) {
    return false;
  }
  bool found = false;
  if (FILE* rom = std::fopen(file.fileSystemRepresentation, "rb")) {
    char start[0x10000];
    const size_t read = std::fread(start, 1, sizeof(start), rom);
    std::fclose(rom);
    static const char kReset[10] = {'R', 'E', 'S', 'E', 'T', 0, 0, 0, 0, 0};
    for (size_t at = 0; at + sizeof(kReset) <= read && !found; at += 16) {
      found = std::memcmp(start + at, kReset, sizeof(kReset)) == 0;
    }
  }
  return found;
}

bool HasBIOS() {
  for (NSString* name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:[g_documents stringByAppendingPathComponent:@"bios"]
                                                                           error:nil]) {
    if (![name hasPrefix:@"."]) {
      return true;
    }
  }
  return false;
}

NSString* BootName(NSString* path) {
  for (NSDictionary* game in [XenithPS2Pages games]) {
    if ([game[@"path"] isEqualToString:path]) {
      return game[@"boot"];
    }
  }
  return nil;
}

}  // namespace

@implementation XenithPS2

+ (void)openWithDocuments:(NSURL*)documents library:(NSURL*)library host:(id<XenithEmulatorHost>)host {
  g_documents = Folder(documents.path, @"");
  g_library = Folder(library.path, @"");
  g_host = host;
  g_games = [NSArray arrayWithContentsOfFile:GamesFile()] ?: @[];
}

+ (BOOL)needsJIT {
  return YES;
}

+ (void)play:(NSString*)game {
  if (g_game) {
    return;
  }
  if (!SetUpWindow()) {
    [g_host emulatorGame:game needsAttention:@"The PlayStation 2 emulator could not be started."];
    return;
  }
  Watch();
  if (!HasBIOS()) {
    [g_host emulatorGame:game
          needsAttention:@"The PlayStation 2 emulator needs a BIOS dumped from your own PlayStation 2. Add the file "
                         @"with Import in Xenith's library, or put it in Files: Xenith, Emulators, PlayStation 2, "
                         @"bios."];
    return;
  }
  NSString* boot = BootName(game);
  if (!boot) {
    [g_host emulatorGame:game needsAttention:@"This game is not in the PlayStation 2 emulator's library."];
    return;
  }
  ShowDone(false);
  g_game = [game copy];
  g_covered = true;
  g_quit_asked = false;
  g_status = nil;
  [g_host emulatorGameStarts:g_game];
  ShowWindow(true);
  Status(@"Starting…");
  [XenithPS2Pages play:boot];  // false while it turns JIT on first, or after an alert (no BIOS); WatchStart sees
  WatchStart();
}

+ (void)quit {
  if (!g_game) {
    return;
  }
  if (XenithPS2Pages.runningGame) {
    g_covered = true;
    g_status = nil;
    Status(@"Closing…");
    if ([ARMSX2Bridge isVMRunning]) {
      [XenithPS2Pages stop];  // ARMSX2iOSVMDidShutdown follows
    } else {
      g_quit_asked = true;  // being started: stopped as soon as it runs
    }
  } else {
    [XenithPS2Pages stop];
    [g_window.rootViewController dismissViewControllerAnimated:NO completion:nil];
    EndGame();
  }
}

// TV mode. The shape is ARMSX2's own Aspect Ratio setting, so `fill` changes nothing here.
+ (void)showPictureIn:(UIView*)place fill:(BOOL)fill {
  [XenithPS2Pages showPictureIn:place];
}

+ (void)openMenu {
  [XenithPS2Pages openGameMenu];
}

+ (BOOL)isRunning {
  return g_game != nil;
}

+ (UIInterfaceOrientationMask)orientations {
  return g_game ? g_window.rootViewController.supportedInterfaceOrientations : 0;
}

// ARMSX2's menu on its Settings tab (with its BIOS tab next to it), and Xenith's Done button over it.
+ (void)openSettingsClosed:(void (^)(void))closed {
  if (g_game || g_menu_closed || !SetUpWindow()) {
    if (closed) {
      dispatch_async(dispatch_get_main_queue(), closed);
    }
    return;
  }
  Watch();
  g_menu_closed = [closed copy];
  [XenithPS2Pages showMenuTab:2];
  ShowWindow(true);
  ShowDone(true);
  // A game started from ARMSX2's own menu is one of Xenith's from then on.
  [g_watch invalidate];
  g_watch = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer* timer) {
    NSString* running = XenithPS2Pages.runningGame;
    if (!running || g_game) {
      return;
    }
    [timer invalidate];
    g_watch = nil;
    ShowDone(false);
    void (^done)(void) = g_menu_closed;
    g_menu_closed = nil;
    for (NSDictionary* game in [XenithPS2Pages games]) {
      if ([game[@"boot"] isEqualToString:running] || [game[@"name"] isEqualToString:running]) {
        g_game = [game[@"path"] copy];
      }
    }
    if (g_game) {
      [g_host emulatorGameStarts:g_game];
    }
    if (done) {
      done();
    }
  }];
}

+ (void)closeMenu {
  [g_watch invalidate];
  g_watch = nil;
  ShowDone(false);
  if (!g_game) {
    ShowWindow(false);
  }
  void (^done)(void) = g_menu_closed;
  g_menu_closed = nil;
  if (done) {
    done();
  }
}

// ARMSX2's panel of the game's own settings, over Xenith.
+ (void)openGame:(NSString*)game closed:(void (^)(void))closed {
  if (g_game || g_menu_closed || !SetUpWindow()) {
    if (closed) {
      dispatch_async(dispatch_get_main_queue(), closed);
    }
    return;
  }
  g_menu_closed = [closed copy];
  __block UIViewController* panel = nil;
  panel = [XenithPS2Pages gameSettings:game done:^{
    [panel dismissViewControllerAnimated:YES completion:^{
      [XenithPS2 closeMenu];
    }];
  }];
  if (!panel) {
    [XenithPS2 closeMenu];
    [g_host emulatorGame:game needsAttention:@"This game is not in the PlayStation 2 emulator's library."];
    return;
  }
  ShowWindow(true);
  g_window.rootViewController.view.alpha = 0;  // only the panel, over Xenith's library
  [g_window.rootViewController presentViewController:panel animated:YES completion:nil];
  // Back as it was once the panel has gone.
  void (^done)(void) = g_menu_closed;
  g_menu_closed = ^{
    g_window.rootViewController.view.alpha = 1;
    if (done) {
      done();
    }
  };
}

+ (NSArray<NSDictionary<XenithEmulatorGameKey, id>*>*)games {
  NSMutableArray* list = [NSMutableArray array];
  for (NSDictionary* game in g_games) {
    NSMutableDictionary* entry = [NSMutableDictionary dictionary];
    entry[XenithEmulatorGamePath] = game[@"path"];
    entry[XenithEmulatorGameTitle] = game[@"title"] ?: [game[@"name"] stringByDeletingPathExtension];
    if (game[@"serial"]) {
      entry[XenithEmulatorGameID] = game[@"serial"];
    }
    if (NSString* cover = game[@"cover"]) {
      if (NSData* picture = [NSData dataWithContentsOfFile:cover]) {
        entry[XenithEmulatorGameIcon] = picture;
      }
    }
    entry[XenithEmulatorGameDiscs] = @1;
    entry[XenithEmulatorGameExternal] = game[@"external"] ?: @NO;
    [list addObject:entry];
  }
  return list;
}

// ARMSX2 reads each disc for its title and serial (from its game database); on the main thread, as its Swift
// code wants, a moment after Xenith has drawn its library.
+ (void)refreshGames:(void (^)(void))done {
  dispatch_async(dispatch_get_main_queue(), ^{
    SetUpCore();
    NSMutableArray* games = [NSMutableArray array];
    for (NSDictionary* game in [XenithPS2Pages games]) {
      NSMutableDictionary* kept = [NSMutableDictionary dictionary];
      for (NSString* key in @[ @"name", @"path", @"boot", @"external", @"title", @"serial", @"cover" ]) {
        if (game[key]) {
          kept[key] = game[key];
        }
      }
      [games addObject:kept];
    }
    g_games = games;
    [games writeToFile:GamesFile() atomically:YES];
    if (done) {
      done();
    }
  });
}

+ (void)pictureOf:(NSString*)game wide:(BOOL)wide done:(void (^)(UIImage*))done {
  if (wide) {
    done(nil);
    return;
  }
  SetUpCore();
  [XenithPS2Pages cover:game done:^(NSString* file) {
    dispatch_async(dispatch_get_main_queue(), ^{
      done(file ? [UIImage imageWithContentsOfFile:file] : nil);
    });
  }];
}

// PlayStation 2 discs: images whose ISO 9660 volume says PLAYSTATION as its system (2048-byte sectors in .iso,
// raw 2352-byte ones in .bin and .img), and the compressed formats ARMSX2 reads (CHD, CSO, ZSO, GZ). Not Xbox
// discs, which are .iso too.
+ (BOOL)takesFile:(NSURL*)file {
  NSString* kind = file.pathExtension.lowercaseString;
  if (![kind isEqualToString:@"iso"]) {  // a BIOS, whatever its name ends in (.bin, .rom0 and others)
    const BOOL reading = [file startAccessingSecurityScopedResource];
    const bool bios = IsBIOS(file);
    if (reading) {
      [file stopAccessingSecurityScopedResource];
    }
    if (bios) {
      return YES;
    }
  }
  if ([@[ @"chd", @"cso", @"zso", @"gz" ] containsObject:kind]) {
    return YES;
  }
  if (![@[ @"iso", @"bin", @"img" ] containsObject:kind]) {
    return NO;
  }
  const BOOL reading = [file startAccessingSecurityScopedResource];
  bool found = false;
  if (FILE* disc = std::fopen(file.fileSystemRepresentation, "rb")) {
    // Sector 16 holds the volume descriptor: "\1CD001\1\0" and then the system's name.
    for (const long offset : {16L * 2048, 16L * 2352 + 16, 16L * 2352 + 24}) {
      char descriptor[19] = {};
      if (fseek(disc, offset, SEEK_SET) == 0 && std::fread(descriptor, 1, sizeof(descriptor), disc) == sizeof(descriptor) &&
          std::memcmp(descriptor, "\1CD001", 6) == 0 && std::memcmp(descriptor + 8, "PLAYSTATION", 11) == 0) {
        found = true;
        break;
      }
    }
    std::fclose(disc);
  }
  if (reading) {
    [file stopAccessingSecurityScopedResource];
  }
  return found;
}

// Into ARMSX2's iso folder: moved when it is already in the part's Documents, copied otherwise.
+ (void)addFile:(NSURL*)file progress:(void (^)(double))progress done:(void (^)(NSString*))done {
  const BOOL scoped = [file startAccessingSecurityScopedResource];
  NSString* folder = Folder(g_documents, IsBIOS(file) ? @"bios" : @"iso");  // a BIOS in the bios folder
  if (scoped) {
    [file stopAccessingSecurityScopedResource];
  }
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSFileManager* files = NSFileManager.defaultManager;
    NSString* target = [folder stringByAppendingPathComponent:file.lastPathComponent];
    NSError* error = nil;
    const BOOL reading = [file startAccessingSecurityScopedResource];
    BOOL worked;
    if ([files fileExistsAtPath:target]) {
      worked = YES;
    } else if ([file.path hasPrefix:[g_documents stringByAppendingString:@"/"]]) {
      worked = [files moveItemAtPath:file.path toPath:target error:&error];
    } else {
      worked = [files copyItemAtPath:file.path toPath:target error:&error];
    }
    if (reading) {
      [file stopAccessingSecurityScopedResource];
    }
    NSString* problem = worked ? nil : (error.localizedDescription ?: @"The file could not be added.");
    dispatch_async(dispatch_get_main_queue(), ^{
      if (progress) {
        progress(1);
      }
      if (worked) {
        [XenithPS2Pages refreshLibrary];
      }
      if (done) {
        done(problem);
      }
    });
  });
}

@end

// JIT through Xenith (stage.py calls these from ARMSX2's DeveloperConnection.swift and DarwinMisc.cpp).

extern "C" BOOL XenithPS2MenuShown(void) {
  return g_window && !g_window.hidden;
}

extern "C" BOOL XenithPS2HostProvidesJIT(void) {
  return [g_host respondsToSelector:@selector(emulatorNeedsJIT:)];
}

extern "C" void XenithPS2AttachJIT(void (^done)(BOOL attached, NSString* problem)) {
  if (![g_host respondsToSelector:@selector(emulatorNeedsJIT:)]) {
    done(NO, @"Xenith has no JIT helper.");
    return;
  }
  g_attaching = true;
  [g_host emulatorLog:@"ps2: asks Xenith for JIT"];
  [g_host emulatorNeedsJIT:^(BOOL attached, NSString* problem) {
    [g_host emulatorLog:attached ? @"ps2: debugger attached" : [@"ps2: no JIT: " stringByAppendingString:problem ?: @"?"]];
    if (!attached) {
      g_attaching = false;
    } else {
      // ARMSX2 prepares its region and detaches within seconds; after that the region itself says JIT is there.
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        g_attaching = false;
      });
    }
    done(attached, problem);
  }];
}

// A line in Xenith's log from ARMSX2's JIT code (DarwinMisc.cpp, stage.py), which writes its own only to stderr.
extern "C" void XenithPS2Trace(const char* format, ...) {
  char line[256];
  va_list args;
  va_start(args, format);
  vsnprintf(line, sizeof(line), format, args);
  va_end(args);
  [g_host emulatorLog:@(line)];
}

// Whether ARMSX2 may prepare its code region now: only while the debugger Xenith attached for it is there.
extern "C" bool XenithPS2MayPrepareJIT(void) {
  return g_attaching && Traced();
}

// What stage.py puts in place of the app's own settings, folders and bundle in ARMSX2's sources.

extern "C" NSArray<NSString*>* XenithPS2SearchPaths(NSSearchPathDirectory directory, NSSearchPathDomainMask domain,
                                                    BOOL expand) {
  if (g_library && (domain & NSUserDomainMask)) {
    switch (directory) {
      case NSDocumentDirectory:
        return @[ g_documents ];
      case NSCachesDirectory:
        return @[ Folder(g_library, @"Caches") ];
      case NSApplicationSupportDirectory:
        return @[ Folder(g_library, @"Application Support") ];
      case NSLibraryDirectory:
        return @[ g_library ];
      default:
        break;
    }
  }
  return NSSearchPathForDirectoriesInDomains(directory, domain, expand);
}

@implementation NSUserDefaults (XenithPS2)
+ (NSUserDefaults*)xenithPS2Defaults {
  static NSUserDefaults* const defaults = [[NSUserDefaults alloc] initWithSuiteName:@"org.xenith.emulator.ps2"];
  return defaults;
}
@end

@implementation NSBundle (XenithPS2)
+ (NSBundle*)xenithPS2Bundle {
  return [NSBundle bundleForClass:XenithPS2.class];
}
@end
