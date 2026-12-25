// Xenith's Xbox 360 part: X360iOS, the Xenia emulator for iOS, as an emulator part of Xenith (see
// ../XenithEmulatorPart.h). The whole of X360iOS is inside, with its settings, in-game menu, touch controls,
// profiles, patches and conversions; Xenith's library chooses the game, and the part plays it in a window of
// its own over Xenith's.
//
// Built without prefix.h, so the names it replaces in X360iOS's sources mean the real ones here, and like
// X360iOS without automatic reference counting: its C++ functions taking NSError** have other names under ARC.

#import <GameController/GameController.h>
#import <UIKit/UIKit.h>

#include <SDL3/SDL_gamepad.h>
#define SDL_MAIN_HANDLED
#include <SDL3/SDL_main.h>
#include <fcntl.h>
#include <unistd.h>

#include <cstdio>
#include <cstring>
#include <filesystem>

#import "XenithEmulatorPart.h"
#include "xenia/ui/ios/launcher/ios_file_transfer.h"
#include "xenia/ui/ios/launcher/ios_game_library_store.h"
#include "xenia/ui/ios/launcher/ios_game_art.h"
#include "xenia/ui/ios/launcher/ios_storage.h"
#include "xenia/ui/ios/shared/ios_network_status.h"
#import "xenia/app/x360ios/DeviceSetup.h"

// X360iOS's own classes, as far as the part uses them; defined in its sources (see stage.py).
@interface XeniaAppDelegate : UIResponder
@property(nonatomic, strong) UIWindow* window;
- (BOOL)bootstrapApplicationWithWindow:(UIWindow*)window launchURL:(NSURL*)launch_url sourceTag:(const char*)source_tag;
- (void)xenithLaunchGameAtPath:(NSString*)path;
@end

@interface UIViewController (XenithX360)
- (void)showLauncherOverlay;
- (void)launchGameAtPath:(const std::filesystem::path&)path displayName:(NSString*)name;
- (BOOL)xenithPresentGameAtPath:(NSString*)path;
- (int)xenithBusy;
- (void)xenithCancelPendingLaunch;
- (void)refreshImportedGamesAsyncWithCompletion:(void (^)(void))completion;
- (void)exitGameTapped:(UIButton*)sender;
- (void)showInGameMenuOverlayAnimated:(BOOL)animated;
@property(nonatomic, readonly) UIView* metalView;
- (void)presentSettingsDestinationWithInitialSection:(NSInteger)initial_section
                         preventInteractiveDismissal:(BOOL)prevent_interactive_dismissal;
@end

extern XeniaAppDelegate* xenith_x360_delegate;
void XenithX360ShowPictureIn(UIView* place, BOOL fill);  // ios_external_display.mm, added by stage.py
extern "C" NSArray<NSString*>* XenithX360SearchPaths(NSSearchPathDirectory directory, NSSearchPathDomainMask domain,
                                                     BOOL expand);

@interface XenithXbox360 : NSObject <XenithEmulatorPart>
@end

extern "C" BOOL X360JITIsUsable(void);  // X360iOS: JIT is on and its tool attached where needed

namespace {

NSString* g_documents;  // Documents/Emulators/Xbox 360
NSString* g_library;    // Library/Emulators/Xbox 360
id<XenithEmulatorHost> g_host;
XeniaAppDelegate* g_delegate;
UIWindow* g_window;
UIWindow* g_below;  // Xenith's window, given back the keyboard and controllers afterwards
bool g_started = false;   // X360iOS has been set up; it stays so until the app ends
NSString* g_game;         // the game running, or nil
void (^g_sheet_closed)(void);
NSTimer* g_sheet_watch;
NSTimer* g_start_watch;
NSTimer* g_input_watch;   // logs what the controller does while a game runs
bool g_covered = false;   // Xenith's starting or closing screen is over X360iOS's
bool g_quit_asked = false;  // Cancel before the game ran
NSString* g_status;       // last told to Xenith

NSString* Folder(NSString* parent, NSString* name) {
  NSString* path = [parent stringByAppendingPathComponent:name];
  [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
  return path;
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

void ShowOwnScreen(bool show);
bool GameRuns();

// X360iOS's window, over Xenith's. Made the first time; X360iOS is set up in it once.
bool ShowWindow() {
  UIWindowScene* scene = ActiveScene();
  if (!scene) {
    return false;
  }
  for (UIWindow* window in scene.windows) {
    if (window.isKeyWindow && window != g_window) {
      [g_below release];
      g_below = [window retain];
    }
  }
  if (!g_window) {
    g_window = [[UIWindow alloc] initWithWindowScene:scene];
    g_window.windowLevel = UIWindowLevelNormal;  // made key last, so over Xenith's; the library hides behind a game
  }
  g_window.hidden = NO;
  if (!g_started) {
    // What X360iOS's main() does before UIKit starts, without its out-of-memory handler, which would be the
    // whole app's. Without SDL_SetMainReady its SDL starts no gamepad support, and controllers do nothing.
    for (int fd : {STDOUT_FILENO, STDERR_FILENO}) {  // a JIT tool that stops reading them must not freeze the app
      const int flags = fcntl(fd, F_GETFL);
      if (flags != -1 && !(flags & O_NONBLOCK)) {
        fcntl(fd, F_SETFL, flags | O_NONBLOCK);
      }
    }
    SDL_SetMainReady();
    // What X360iOS does as its app finishes launching; its background refresh of compatibility data is left out,
    // as that has to be registered before Xenith has finished launching.
    [X360DeviceSetup registerPairing];
    xe_ios_network_status_start();
    xe_ios_storage_launch_maintenance();
    g_delegate = [XeniaAppDelegate new];
    xenith_x360_delegate = g_delegate;
    if (![g_delegate bootstrapApplicationWithWindow:g_window launchURL:nil sourceTag:"xenith"]) {
      [g_host emulatorLog:@"xbox360: X360iOS could not be set up"];
      return false;
    }
    g_started = true;
    [g_host emulatorLog:@"xbox360: X360iOS set up"];
  }
  ShowOwnScreen(GameRuns());
  [g_window makeKeyAndVisible];
  return true;
}

// What Xenith shows while it covers X360iOS's screens; nil uncovers them for good, until the next start or stop.
void Status(NSString* text) {
  if (!g_covered || !g_game) {
    return;
  }
  if (!text) {
    g_covered = false;
  } else if ([text isEqualToString:g_status]) {
    return;
  }
  [g_status release];
  g_status = [text copy];
  if ([g_host respondsToSelector:@selector(emulatorGame:status:)]) {
    [g_host emulatorGame:g_game status:text];
  }
}

// For a while after a game starts: what GameController and X360iOS's SDL see of the controller.
void WatchInput() {
  [g_input_watch invalidate];
  __block int left = 24;
  g_input_watch = [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer* timer) {
    if (!g_game || --left < 0) {
      [timer invalidate];
      g_input_watch = nil;
      return;
    }
    NSMutableString* line = [NSMutableString stringWithFormat:@"xbox360 input: %lu controllers",
                                                               (unsigned long)GCController.controllers.count];
    for (GCController* controller in GCController.controllers) {
      GCExtendedGamepad* pad = controller.extendedGamepad;
      [line appendFormat:@" ['%@'%@%@ A=%d B=%d stick=%.2f,%.2f]", controller.vendorName,
                         controller == GCController.current ? @" current" : @"", pad ? @"" : @" no gamepad",
                         pad.buttonA.pressed, pad.buttonB.pressed, pad.leftThumbstick.xAxis.value,
                         pad.leftThumbstick.yAxis.value];
    }
    int count = 0;
    SDL_JoystickID* ids = SDL_GetGamepads(&count);
    [line appendFormat:@"; SDL %d gamepads", count];
    for (int i = 0; ids && i < count; ++i) {
      SDL_Gamepad* gamepad = SDL_GetGamepadFromID(ids[i]);
      const char* name = SDL_GetGamepadNameForID(ids[i]);
      [line appendFormat:@" ['%s'%@", name ? name : "?", gamepad ? @"" : @" not open"];
      if (gamepad) {
        [line appendFormat:@" A=%d B=%d stick=%d,%d", SDL_GetGamepadButton(gamepad, SDL_GAMEPAD_BUTTON_SOUTH),
                           SDL_GetGamepadButton(gamepad, SDL_GAMEPAD_BUTTON_EAST),
                           SDL_GetGamepadAxis(gamepad, SDL_GAMEPAD_AXIS_LEFTX),
                           SDL_GetGamepadAxis(gamepad, SDL_GAMEPAD_AXIS_LEFTY)];
      }
      [line appendString:@"]"];
    }
    SDL_free(ids);
    UIApplication* app = UIApplication.sharedApplication;
    [line appendFormat:@"; key window %@", app.keyWindow == g_window ? @"X360iOS's" : @"another"];
    [g_host emulatorLog:line];
  }];
}

// X360iOS's own screen (its home screen, and a game's picture) shows only while a game runs; its pages, alerts and
// sheets show at any time, over Xenith's library.
void ShowOwnScreen(bool show) {
  UIViewController* root = g_window.rootViewController;
  [root loadViewIfNeeded];
  root.view.alpha = show ? 1 : 0;
  g_window.backgroundColor = UIColor.clearColor;
}

bool GameRuns() {
  UIViewController* root = g_window.rootViewController;
  return root && [[root valueForKey:@"gameRunning"] boolValue];
}

void HideWindow() {
  g_window.hidden = YES;
  [g_below makeKeyWindow];
}

void EndGame() {
  [g_start_watch invalidate];
  g_start_watch = nil;
  [g_input_watch invalidate];
  g_input_watch = nil;
  g_covered = false;
  g_quit_asked = false;
  if (g_game) {
    NSString* game = [g_game autorelease];
    g_game = nil;
    HideWindow();
    ShowOwnScreen(false);
    [g_host emulatorGameEnded:game];
  }
}

// X360iOS can stop before a game runs: an alert about the file, the memory limit or JIT, which the player closes.
// Nothing tells Xenith then, so this looks: the attempt is over once nothing is being done or shown for a second.
// A start that waits for JIT is given 45 seconds.
void WatchStart() {
  const CFTimeInterval began = CACurrentMediaTime();
  __block int idle = 0;
  g_start_watch = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer* timer) {
    UIViewController* root = g_window.rootViewController;
    if ([root valueForKey:@"gameRunning"] && [[root valueForKey:@"gameRunning"] boolValue]) {
      [timer invalidate];  // the game runs; X360iOS says when it has ended
      g_start_watch = nil;
      if (g_quit_asked) {  // Cancel came while it was loading
        [root exitGameTapped:nil];
        return;
      }
      ShowOwnScreen(true);
      Status(nil);
      WatchInput();
      return;
    }
    if (root.presentedViewController && !g_quit_asked) {
      Status(nil);  // X360iOS asks or tells the player something
    } else if (!g_quit_asked) {
      Status(X360JITIsUsable() ? @"Starting…" : @"Turning on JIT…");
    }
    const int busy = [root xenithBusy];
    idle = busy == 1 || (busy == 2 && CACurrentMediaTime() - began < 45) ? 0 : idle + 1;
    if (idle >= 2) {
      [g_host emulatorLog:@"xbox360: the game was not started"];
      EndGame();
    }
  }];
}

}  // namespace

// Called by X360iOS (see stage.py) when a game has ended, on the main thread.
extern "C" void XenithX360GameExited(UIViewController* view_controller) {
  [view_controller showLauncherOverlay];  // puts its own state back, behind the hidden window
  EndGame();
}

// Called by X360iOS (see stage.py) when a game starts to stop: Xenith covers its screens until it has.
extern "C" void XenithX360GameStopping(void) {
  if (!g_game) {
    return;
  }
  g_covered = true;
  [g_status release];
  g_status = nil;
  Status(@"Closing…");
}

// Called by X360iOS (see stage.py) whenever a game is about to start, also from its own pages.
extern "C" void XenithX360GameLaunching(const char* path) {
  if (g_game || !path) {
    return;  // started by play:
  }
  g_game = [@(path) copy];
  [g_host emulatorGameStarts:g_game];
  WatchStart();
}

// Asked by X360iOS before it deletes a game's files (see stage.py).
extern "C" bool XenithX360NativeDisc(const char* path) {
  return path && [g_host respondsToSelector:@selector(emulatorFileIsNative:)] &&
         [g_host emulatorFileIsNative:@(path)];
}

extern "C" void XenithX360GameFailed(UIViewController*, NSString* reason) {
  [g_host emulatorGame:g_game needsAttention:reason.length ? reason : @"The game could not be started."];
}

@implementation XenithXbox360

+ (void)openWithDocuments:(NSURL*)documents library:(NSURL*)library host:(id<XenithEmulatorHost>)host {
  g_documents = [Folder(documents.path, @"") retain];
  g_library = [Folder(library.path, @"") retain];
  g_host = [host retain];
}

+ (BOOL)needsJIT {
  return YES;
}

// Xenith's JIT for all its emulators: this part holds the pairing record, the VPN and the helper.
+ (BOOL)providesJIT {
  return YES;
}

+ (void)attachJIT:(void (^)(BOOL, NSString*))done {
  [X360DeviceSetup attachForOtherEmulator:done];
}

+ (NSDictionary<NSString*, id>*)jitSetup:(NSString*)step file:(NSURL*)file {
  return [X360DeviceSetup setup:step file:file];
}

+ (void)play:(NSString*)game {
  if (g_game) {
    return;
  }
  if (!ShowWindow()) {
    HideWindow();
    [g_host emulatorGame:game needsAttention:@"The Xbox 360 emulator could not be started."];
    return;
  }
  g_game = [game copy];
  g_covered = true;
  g_quit_asked = false;
  [g_status release];
  g_status = nil;
  [g_host emulatorGameStarts:g_game];
  Status(X360JITIsUsable() ? @"Starting…" : @"Turning on JIT…");
  // X360iOS's own way in: it unlocks a linked folder, checks the memory limit and JIT, then starts it.
  [g_window.rootViewController launchGameAtPath:std::filesystem::path(g_game.UTF8String) displayName:nil];
  WatchStart();
}

+ (void)quit {
  if (!g_game) {
    return;
  }
  UIViewController* root = g_window.rootViewController;
  if ([[root valueForKey:@"gameRunning"] boolValue]) {
    [root exitGameTapped:nil];  // X360iOS stops it; XenithX360GameExited follows
  } else if ([root xenithBusy] == 1 && !root.presentedViewController) {
    g_quit_asked = true;  // being loaded: stopped as soon as it runs (WatchStart)
    Status(@"Closing…");
  } else {  // waiting for JIT, or an alert or a sheet about it is up
    [root xenithCancelPendingLaunch];
    [root dismissViewControllerAnimated:NO completion:nil];
    EndGame();
  }
}

// The gallery and TV mode.
+ (UIView*)pictureView {
  return g_game ? [g_window.rootViewController metalView] : nil;
}

+ (void)showPictureIn:(UIView*)place fill:(BOOL)fill {
  XenithX360ShowPictureIn(place, fill);
}

+ (void)openMenu {
  if (g_game) {
    [g_window.rootViewController showInGameMenuOverlayAnimated:YES];
  }
}

+ (BOOL)isRunning {
  return g_game != nil;
}

+ (UIInterfaceOrientationMask)orientations {
  return g_game ? g_window.rootViewController.supportedInterfaceOrientations : 0;
}

// Shows something of X360iOS's over Xenith; `closed` runs when nothing is presented over its screen any more,
// unless a game was started from it.
static void ShowSheet(void (^present)(UIViewController* root), void (^closed)(void)) {
  if (g_game || g_sheet_closed || !ShowWindow()) {
    if (closed) {  // refused: Xenith still hears that it is over
      dispatch_async(dispatch_get_main_queue(), closed);
    }
    return;
  }
  g_sheet_closed = [closed copy];
  UIViewController* root = g_window.rootViewController;
  present(root);
  // A page may come a moment later (after X360iOS looks for a new game); until then, or for 5 s, it is not over.
  const CFTimeInterval began = CACurrentMediaTime();
  __block bool shown = false;
  g_sheet_watch = [NSTimer scheduledTimerWithTimeInterval:0.3 repeats:YES block:^(NSTimer* timer) {
    shown = shown || root.presentedViewController;
    if (!g_game && (root.presentedViewController || root.isBeingDismissed ||
                    (!shown && CACurrentMediaTime() - began < 5))) {
      return;
    }
    [timer invalidate];
    g_sheet_watch = nil;
    if (!g_game) {
      HideWindow();
    }
    void (^done)(void) = g_sheet_closed;
    g_sheet_closed = nil;
    if (done) {
      done();
      [done release];
    }
  }];
}

+ (void)openSettingsClosed:(void (^)(void))closed {
  ShowSheet(^(UIViewController* root) {
    [root presentSettingsDestinationWithInitialSection:0 preventInteractiveDismissal:YES];
  }, closed);
}

+ (void)openGame:(NSString*)game closed:(void (^)(void))closed {
  ShowSheet(^(UIViewController* root) {
    if (![root xenithPresentGameAtPath:game]) {
      // Not in its list yet: look again, then open it.
      [root refreshImportedGamesAsyncWithCompletion:^{
        [root xenithPresentGameAtPath:game];
      }];
    }
  }, closed);
}

+ (NSArray<NSDictionary<XenithEmulatorGameKey, id>*>*)games {
  NSMutableArray* list = [NSMutableArray array];
  for (const auto& game : xe::ui::LoadCachedIOSGameLibrary()) {
    NSMutableDictionary* entry = [NSMutableDictionary dictionary];
    entry[XenithEmulatorGamePath] = @(game.path.c_str());
    entry[XenithEmulatorGameTitle] = game.title.empty() ? @(game.path.stem().c_str()) : @(game.title.c_str());
    if (game.title_id) {
      entry[XenithEmulatorGameID] = [NSString stringWithFormat:@"%08X", game.title_id];
    }
    if (!game.icon_data.empty()) {
      entry[XenithEmulatorGameIcon] = [NSData dataWithBytes:game.icon_data.data() length:game.icon_data.size()];
    }
    entry[XenithEmulatorGameDiscs] = @(std::max<size_t>(1, game.discs.size()));
    entry[XenithEmulatorGameExternal] = @(game.is_external);
    [list addObject:entry];
  }
  return list;
}

+ (void)refreshGames:(void (^)(void))done {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSString* names = [XenithX360SearchPaths(NSCachesDirectory, NSUserDomainMask, YES).firstObject
        stringByAppendingPathComponent:@"title-names.plist"];
    xe::ui::ScanIOSGameLibrary([NSDictionary dictionaryWithContentsOfFile:names]);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (done) {
        done();
      }
    });
  });
}

+ (void)pictureOf:(NSString*)game wide:(BOOL)wide done:(void (^)(UIImage*))done {
  uint32_t title_id = 0;
  for (const auto& entry : xe::ui::LoadCachedIOSGameLibrary()) {
    if (entry.path == std::filesystem::path(game.UTF8String)) {
      title_id = entry.title_id;
    }
  }
  if (!title_id) {
    done(nil);
    return;
  }
  if (UIImage* cached = wide ? xe_cached_game_background_art(title_id) : xe_cached_game_art(title_id)) {
    done(cached);
    return;
  }
  void (^answer)(UIImage*) = [[done copy] autorelease];
  void (^arrived)(UIImage*) = ^(UIImage* image) {
    dispatch_async(dispatch_get_main_queue(), ^{ answer(image); });
  };
  wide ? xe_fetch_game_background_art(title_id, arrived) : xe_fetch_game_art(title_id, arrived);
}

// Whether a disc image is an Xbox 360 (or Xbox) one: its game partition's volume descriptor says
// MICROSOFT*XBOX*MEDIA 64 KB in. The partition starts at 0 in a rebuilt image and further in on a whole disc
// (XGD3, XGD2, XGD1). Other consoles' images (PlayStation 2 and others are .iso too) are not this part's.
static bool XboxDisc(NSURL* file) {
  const BOOL reading = [file startAccessingSecurityScopedResource];
  bool found = false;
  if (FILE* disc = std::fopen(file.fileSystemRepresentation, "rb")) {
    for (const long long partition : {0LL, 0x2080000LL, 0xFD90000LL, 0x18300000LL}) {
      char magic[20] = {};
      if (fseeko(disc, partition + 0x10000, SEEK_SET) == 0 && std::fread(magic, 1, sizeof(magic), disc) == sizeof(magic) &&
          std::memcmp(magic, "MICROSOFT*XBOX*MEDIA", sizeof(magic)) == 0) {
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

+ (BOOL)takesFile:(NSURL*)file {
  NSString* kind = file.pathExtension.lowercaseString;
  BOOL folder = NO;
  [NSFileManager.defaultManager fileExistsAtPath:file.path isDirectory:&folder];
  if ([kind isEqualToString:@"iso"]) {
    return XboxDisc(file);
  }
  // ZAR archives, extracted folders and the console's own packages (no extension, an STFS header: a file without an
  // extension may also be another console's, such as a PlayStation 2 BIOS).
  if (kind.length == 0 && !folder) {
    char magic[4] = {};
    bool package = false;
    const BOOL reading = [file startAccessingSecurityScopedResource];
    if (FILE* start = std::fopen(file.fileSystemRepresentation, "rb")) {
      package = std::fread(magic, 1, 4, start) == 4 &&
                (!std::memcmp(magic, "CON ", 4) || !std::memcmp(magic, "LIVE", 4) || !std::memcmp(magic, "PIRS", 4));
      std::fclose(start);
    }
    if (reading) {
      [file stopAccessingSecurityScopedResource];
    }
    return package;
  }
  return folder || [@[ @"zar", @"xex" ] containsObject:kind];
}

+ (void)addFile:(NSURL*)file progress:(void (^)(double))progress done:(void (^)(NSString*))done {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSError* error = nil;
    // X360iOS copies through this object (a file outside the app's Documents is copied, not moved).
    XeniaIOSFileTransfer* transfer = [[[XeniaIOSFileTransfer alloc] init] autorelease];
    const BOOL reading = [file startAccessingSecurityScopedResource];
    const auto path = xe::ui::ImportGameIntoIOSLibrary(file, transfer, ^(uint64_t copied, uint64_t total) {
      if (progress && total) {
        const double share = double(copied) / double(total);
        dispatch_async(dispatch_get_main_queue(), ^{ progress(share); });
      }
    }, &error);
    if (reading) {
      [file stopAccessingSecurityScopedResource];
    }
    NSString* problem = path.empty() ? (error.localizedDescription ?: @"The file could not be added.") : nil;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (done) {
        done(problem);
      }
    });
  });
}

@end

// What prefix.h puts in place of the app's own settings, folders and bundle in X360iOS's sources.

extern "C" NSArray<NSString*>* XenithX360SearchPaths(NSSearchPathDirectory directory, NSSearchPathDomainMask domain,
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

// X360iOS builds some paths from the home folder (Library/Application Support/XeniOS and the like).
extern "C" NSString* XenithX360Home(void) {
  return g_library ? Folder(g_library, @"Home") : NSHomeDirectory();
}

@implementation NSUserDefaults (XenithX360)
+ (NSUserDefaults*)xenithX360Defaults {
  static NSUserDefaults* const defaults = [[NSUserDefaults alloc] initWithSuiteName:@"org.xenith.emulator.xbox360"];  // kept
  return defaults;
}
@end

@implementation NSBundle (XenithX360)
+ (NSBundle*)xenithX360Bundle {
  return [NSBundle bundleForClass:XenithXbox360.class];
}
@end
