// Xenith's Wii U part: EspressU, the Cemu-based Wii U emulator for iOS, as an emulator part of Xenith (see
// ../XenithEmulatorPart.h). EspressU's in-game screen (its touch controls, HOME menu, GamePad screen), its settings
// and its game pages are all inside; Xenith's library chooses the game, and EspressU plays it in a window of its
// own over Xenith's.
//
// JIT is Xenith's: EspressU's own pairing and helper are not built (stage.py). Before a game starts, the part asks
// Xenith to attach a debugger (emulatorNeedsJIT:), and EspressU's core then has it prepare its code region, which it
// keeps below 8 GB, and lets it go. The region stays for the rest of the session, so later games need no debugger.
//
// Built with automatic reference counting.

#import <UIKit/UIKit.h>

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstring>

#import "XenithEmulatorPart.h"

// EspressU's Swift code, as far as the part uses it (stage.py adds XenithWiiUPages: App/Xenith).
@interface XenithWiiUPages : NSObject
+ (void)setUp;
+ (UIViewController*)makeRoot;
+ (NSArray<NSDictionary*>*)games;
+ (void)refresh:(void (^)(void))done;
+ (void)cover:(NSString*)path done:(void (^)(NSString* _Nullable file))done;
+ (void)wide:(NSString*)path done:(void (^)(NSString* _Nullable file))done;
+ (BOOL)takesFile:(NSURL*)url;
+ (void)add:(NSURL*)url done:(void (^)(NSString* _Nullable problem))done;
@property(class, readonly) BOOL wantsJIT;
+ (BOOL)play:(NSString*)path;
@property(class, readonly) NSInteger phase;
+ (void)quit;
@property(class, nonatomic, readonly, nullable) UIView* picture;
+ (void)showPictureIn:(nullable UIView*)place;
+ (void)openMenu;
@property(class, readonly) NSUInteger orientations;
+ (UIViewController*)settings:(void (^)(void))closed;
+ (nullable UIViewController*)gamePage:(NSString*)path closed:(void (^)(void))closed;
@property(class, copy, nullable) void (^ended)(NSString*);
@property(class, copy, nullable) void (^libraryChanged)(void);
@end

@interface XenithWiiU : NSObject <XenithEmulatorPart>
@end

namespace {

NSString* g_documents;  // Documents/Emulators/Wii U
NSString* g_library;    // Library/Emulators/Wii U
id<XenithEmulatorHost> g_host;
UIWindow* g_window;     // the part's: EspressU's in-game screen, and its pages over Xenith
UIWindow* g_below;      // Xenith's, given back the keyboard and controllers afterwards
UIViewController* g_page;  // EspressU's settings or game page, while shown
void (^g_page_closed)(void);
NSString* g_game;       // the game running or starting, or nil
bool g_covered = false;  // Xenith's starting or closing screen is over EspressU's
NSString* g_status;
NSTimer* g_watch;
NSArray<NSDictionary*>* g_games;  // as last seen; kept in the part's Library between launches

NSString* Folder(NSString* parent, NSString* name) {
  NSString* path = name.length ? [parent stringByAppendingPathComponent:name] : parent;
  [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
  return path;
}

NSString* GamesFile() {
  return [g_library stringByAppendingPathComponent:@"Xenith games.plist"];
}

void Log(NSString* line) {
  [g_host emulatorLog:[@"wiiu: " stringByAppendingString:line]];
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

bool SetUpWindow() {
  if (g_window) {
    return true;
  }
  UIWindowScene* scene = ActiveScene();
  if (!scene) {
    return false;
  }
  [XenithWiiUPages setUp];
  XenithWiiUPages.ended = ^(NSString* path) {
    Log([@"ended: " stringByAppendingString:path.lastPathComponent]);
    EndGame();
  };
  XenithWiiUPages.libraryChanged = ^{
    [XenithWiiU refreshGames:^{}];
  };
  g_window = [[UIWindow alloc] initWithWindowScene:scene];
  g_window.backgroundColor = UIColor.clearColor;
  g_window.rootViewController = [XenithWiiUPages makeRoot];
  g_window.hidden = YES;
  Log(@"EspressU's window set up");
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
  g_watch = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer* timer) {
    switch (XenithWiiUPages.phase) {
      case 2:  // running: the cover goes once the first frames are up
        if (!running) {
          running = CACurrentMediaTime();
        } else if (CACurrentMediaTime() - running > 1) {
          [timer invalidate];
          g_watch = nil;
          Status(nil);
        }
        break;
      case 4:  // EspressU says why the game did not start
        Status(nil);
        break;
      case 1:
      case 3:
        idle = 0;
        break;
      default:
        if (++idle >= 6) {
          Log(@"the game was not started");
          EndGame();
        }
    }
  }];
}

bool InLibrary(NSString* path) {
  for (NSDictionary* game in [XenithWiiUPages games]) {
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
  if ([XenithWiiUPages play:game]) {
    WatchStart();
    return;
  }
  // EspressU may not have read its folder yet (Xenith was just opened): once more after it has.
  [XenithWiiU refreshGames:^{
    if (![g_game isEqualToString:game]) {
      return;  // quit meanwhile
    }
    if (![XenithWiiUPages play:game]) {
      [g_host emulatorGame:game needsAttention:@"This game is not in the Wii U emulator's library."];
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
  g_window.rootViewController.view.alpha = 0;  // only the page, over Xenith's library
  [g_window.rootViewController presentViewController:page animated:NO completion:nil];
}

void PageClosed() {
  UIViewController* page = g_page;
  void (^closed)(void) = g_page_closed;
  g_page = nil;
  g_page_closed = nil;
  [page dismissViewControllerAnimated:NO completion:nil];
  g_window.rootViewController.view.alpha = 1;
  if (!g_game) {
    ShowWindow(false);
  }
  if (closed) {
    closed();
  }
}

}  // namespace

namespace {
// iOS gives the app's data folder a new name at each install: games kept in the part's own folder are moved to
// where that folder is now. Games elsewhere (opened in place from another app's folder) keep their path.
NSArray<NSDictionary*>* Rebased(NSArray<NSDictionary*>* games) {
  NSString* const mark = @"/Documents/Emulators/Wii U/";
  NSMutableArray* rebased = [NSMutableArray arrayWithCapacity:games.count];
  for (NSDictionary* game in games) {
    NSString* path = game[@"path"];
    const NSRange at = [path rangeOfString:mark];
    if (at.location == NSNotFound) {
      [rebased addObject:game];
      continue;
    }
    NSMutableDictionary* moved = [game mutableCopy];
    moved[@"path"] = [g_documents stringByAppendingPathComponent:[path substringFromIndex:NSMaxRange(at)]];
    if (NSString* cover = game[@"cover"]; [cover rangeOfString:mark].location != NSNotFound) {
      moved[@"cover"] = [g_documents stringByAppendingPathComponent:
                                          [cover substringFromIndex:NSMaxRange([cover rangeOfString:mark])]];
    }
    [rebased addObject:moved];
  }
  return rebased;
}
}  // namespace

// In Cemu.framework, read by its picture placement (LatteRenderTarget.cpp).
extern "C" std::atomic<int> XenithWiiUPicture;

// Xenith's Picture setting for this console's games (Settings, the emulator's section, Picture): 0 Fit, 1 Fill, 2 Zoom.
// Read when the part opens and again whenever defaults change, on the thread that changed them: never queued to the
// main thread, which a defaults write elsewhere would then wait for.
static std::atomic<int> g_tv_picture{-1};  // while the game is on a television: 0 Fit, 1 Fill

static void ReadPicture() {
  if (const int tv = g_tv_picture.load(); tv >= 0) {
    XenithWiiUPicture.store(tv, std::memory_order_relaxed);
    return;
  }
  NSUserDefaults* defaults = [[NSUserDefaults alloc] initWithSuiteName:@"org.xenith.emulator.wiiu"];
  XenithWiiUPicture.store(int(std::clamp<NSInteger>([defaults integerForKey:@"XenithPicture"], 0, 2)), std::memory_order_relaxed);
}

static void WatchPicture() {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    ReadPicture();
    [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:nil queue:nil
                                                usingBlock:^(NSNotification*) { ReadPicture(); }];
  });
}

@implementation XenithWiiU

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
    [g_host emulatorGame:game needsAttention:@"The Wii U emulator could not be started."];
    return;
  }
  if (!InLibrary(game)) {
    [g_host emulatorGame:game needsAttention:@"This game is not in the Wii U emulator's library."];
    return;
  }
  g_game = [game copy];
  g_covered = true;
  g_status = nil;
  [g_host emulatorGameStarts:g_game];
  ShowWindow(true);
  if (XenithWiiUPages.wantsJIT && [g_host respondsToSelector:@selector(emulatorNeedsJIT:)]) {
    Status(@"Turning on JIT…");
    Log(@"asks Xenith for JIT");
    [g_host emulatorNeedsJIT:^(BOOL attached, NSString* problem) {
      if (![g_game isEqualToString:game]) {
        return;
      }
      if (!attached) {
        Log([@"no JIT: " stringByAppendingString:problem ?: @"?"]);
        [g_host emulatorGame:game
              needsAttention:[NSString stringWithFormat:@"JIT could not be turned on for the Wii U emulator: %@ Without "
                                                        @"it (EspressU's Settings, JIT) games run very slowly.",
                                                        problem ?: @""]];
        EndGame();
        return;
      }
      Log(@"debugger attached");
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
  if (XenithWiiUPages.phase == 0) {
    EndGame();  // not started yet (JIT being turned on)
  } else {
    [XenithWiiUPages quit];  // ended follows
  }
}

// The gallery and TV mode.
+ (UIView*)pictureView {
  UIView* view = g_game ? XenithWiiUPages.picture : nil;
  return view.window ? view : nil;
}

+ (void)showPictureIn:(UIView*)place fill:(BOOL)fill {
  g_tv_picture.store(place ? fill : -1);
  ReadPicture();
  [XenithWiiUPages showPictureIn:place];
}

+ (void)openMenu {
  if (g_game) {
    [XenithWiiUPages openMenu];
  }
}

+ (BOOL)isRunning {
  return g_game != nil;
}

+ (UIInterfaceOrientationMask)orientations {
  return g_game ? (UIInterfaceOrientationMask)XenithWiiUPages.orientations : 0;
}

+ (void)openSettingsClosed:(void (^)(void))closed {
  if (g_game || g_page || !SetUpWindow()) {
    if (closed) {
      dispatch_async(dispatch_get_main_queue(), closed);
    }
    return;
  }
  PresentPage([XenithWiiUPages settings:^{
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
  UIViewController* page = [XenithWiiUPages gamePage:game closed:^{
    PageClosed();
  }];
  if (!page) {
    [g_host emulatorGame:game needsAttention:@"This game is not in the Wii U emulator's library."];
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

// EspressU looks at its library (titles, title IDs, covers) on the main thread, as its Swift code wants.
+ (void)refreshGames:(void (^)(void))done {
  dispatch_async(dispatch_get_main_queue(), ^{
    [XenithWiiUPages refresh:^{
      NSMutableArray* games = [NSMutableArray array];
      for (NSDictionary* game in [XenithWiiUPages games]) {
        NSMutableDictionary* kept = [NSMutableDictionary dictionary];
        for (NSString* key in @[ @"path", @"title", @"id", @"cover", @"external" ]) {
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
    }];
  });
}

+ (void)pictureOf:(NSString*)game wide:(BOOL)wide done:(void (^)(UIImage*))done {
  if (wide) {  // the game's own TV picture
    [XenithWiiUPages wide:game done:^(NSString* file) {
      UIImage* picture = file ? [UIImage imageWithContentsOfFile:file] : nil;
      dispatch_async(dispatch_get_main_queue(), ^{
        done(picture);
      });
    }];
    return;
  }
  [XenithWiiUPages cover:game done:^(NSString* file) {
    dispatch_async(dispatch_get_main_queue(), ^{
      done(file ? [UIImage imageWithContentsOfFile:file] : nil);
    });
  }];
}

// Wii U games in the formats EspressU reads: .wua, .wux, .wud, .wuhb, .rpx, and a disc image or ELF only when it
// carries the Wii U's marks (other consoles use .iso and .elf too); folders of a game's files or a NUS download.
+ (BOOL)takesFile:(NSURL*)file {
  const BOOL reading = [file startAccessingSecurityScopedResource];
  const BOOL takes = [XenithWiiUPages takesFile:file];
  if (reading) {
    [file stopAccessingSecurityScopedResource];
  }
  return takes;
}

// Into EspressU's Roms folder. A file in Xenith's own Documents (put there in Files or from a computer) is moved, as
// a Wii U game is often over 10 GB; others are copied, as EspressU's own import does. A file already there is only
// looked at again.
+ (void)addFile:(NSURL*)file progress:(void (^)(double))progress done:(void (^)(NSString*))done {
  const auto plain = [](NSString* path) {
    path = path.stringByStandardizingPath;
    return [path hasPrefix:@"/private/"] ? [path substringFromIndex:8] : path;
  };
  NSString* roms = Folder(g_documents, @"Roms");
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
    [XenithWiiU refreshGames:^{
      if (done) {
        done(nil);
      }
    }];
  };
  if ([path hasPrefix:[plain(roms) stringByAppendingString:@"/"]]) {
    finish(nil);
    return;
  }
  if ([path hasPrefix:[documents stringByAppendingString:@"/"]]) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      NSFileManager* files = NSFileManager.defaultManager;
      NSString* target = [roms stringByAppendingPathComponent:path.lastPathComponent];
      NSError* error = nil;
      BOOL worked;
      if ([files fileExistsAtPath:target]) {  // the same game, added before: the second copy goes
        const unsigned long long size = [files attributesOfItemAtPath:path error:nil].fileSize;
        worked = size == [files attributesOfItemAtPath:target error:nil].fileSize && [files removeItemAtPath:path error:&error];
        if (!worked && !error) {
          error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteFileExistsError userInfo:nil];
        }
      } else {
        worked = [files moveItemAtPath:path toPath:target error:&error];
      }
      NSString* problem = worked ? nil : (error.localizedDescription ?: @"The file could not be added.");
      dispatch_async(dispatch_get_main_queue(), ^{
        finish(problem);
      });
    });
    return;
  }
  SetUpWindow();
  const BOOL reading = [file startAccessingSecurityScopedResource];
  [XenithWiiUPages add:file done:^(NSString* problem) {
    if (reading) {
      [file stopAccessingSecurityScopedResource];
    }
    finish(problem);
  }];
}

@end

// For EspressU's Swift code (declared in its bridging header by stage.py).

extern "C" const char* XenithWiiUFolder(int which) {
  if (!g_library) {
    NSSearchPathDirectory directory = which == 0 ? NSDocumentDirectory : NSApplicationSupportDirectory;
    return NSSearchPathForDirectoriesInDomains(directory, NSUserDomainMask, YES).firstObject.fileSystemRepresentation;
  }
  return (which == 0 ? g_documents : Folder(g_library, @"Application Support")).fileSystemRepresentation;
}

extern "C" BOOL XenithWiiUHostProvidesJIT(void) {
  return [g_host respondsToSelector:@selector(emulatorNeedsJIT:)];
}

extern "C" void XenithWiiUPlay(NSString* path) {
  dispatch_async(dispatch_get_main_queue(), ^{
    [XenithWiiU play:path];
  });
}
