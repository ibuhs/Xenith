// Copyright 2026 Xenith (https://github.com/ibuhs/Xenith)
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Xenith's bridge into DolphiniOS, built with DolphiniOS's own app code (stage.py adds it to its project as
// Common/Xenith/XenithWiiPages.mm), so that Xenith's side of the part (XenithWii.mm) needs none of DolphiniOS's
// headers. It does what DolphiniOS's app delegate and game list do: starts DolphiniOS's services, lists its games,
// opens its in-game screen for one of them, and its settings and game pages.
//
// Built with automatic reference counting, as DolphiniOS's app code is.

#import <GameController/GameController.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#include <string>

#import "Common/FileUtil.h"
#import "Common/IniFile.h"
#import "Core/HW/GCPad.h"
#import "Core/HW/Wiimote.h"
#import "InputCommon/ControllerEmu/ControllerEmu.h"
#import "InputCommon/ControllerInterface/ControllerInterface.h"
#import "InputCommon/InputConfig.h"
#import "Core/Core.h"
#import "Core/System.h"
#import "DiscIO/Enums.h"
#import "UICommon/GameFile.h"

#import "DolphinCoreService.h"
#import "EmulationBootParameter.h"
#import "EmulationCoordinator.h"
#import "EmulationViewController.h"
#import "EmulationiOSViewController.h"
#import "FirstRunInitializationService.h"
#import "FoundationStringUtil.h"
#import "GameFileCacheManager.h"
#import "GameFilePtrWrapper.h"
#import "JitManager.h"
#import "LegacyInputConfigMigrationService.h"
#import "MainSceneCoordinator.h"
#import "SoftwarePropertiesViewController.h"
#import "Swift.h"

#import "XenithWiiUpright.h"

@interface XenithWiiPages : NSObject
@end

extern "C" NSBundle* XenithWiiBundle(void);
extern "C" void XenithWiiTrace(const char* format, ...);  // to Xenith's log (XenithWii.mm)

namespace {

UIApplication* App() {
  return UIApplication.sharedApplication;
}

// DolphiniOS's services, as its ServiceManager starts them at launch, but for JIT (Xenith's), Firebase (not built
// in) and the update check (Xenith's builds are not DolphiniOS's releases).
DolphinCoreService* g_core;
NSMutableArray<id>* g_observers;

UINavigationController* g_emulation;  // DolphiniOS's in-game screen, while presented
NSString* g_playing;                  // its game
bool g_is_wii = false;
bool g_started = false;               // the core has been running
bool g_stop_when_started = false;
void (^g_ended)(NSString*);

GameFilePtrWrapper* Find(NSString* path) {
  for (GameFilePtrWrapper* wrapper in [[GameFileCacheManager sharedManager] getGames]) {
    if ([CppToFoundationString(wrapper.gameFile->GetFilePath()) isEqualToString:path]) {
      return wrapper;
    }
  }
  return nil;
}

NSString* Console(DiscIO::Platform platform) {
  return platform == DiscIO::Platform::GameCubeDisc ? @"gamecube" : @"wii";
}

NSString* CoverFile(const UICommon::GameFile& game) {
  if (game.GetGameTDBID().empty()) {
    return nil;
  }
  const std::string path = File::GetUserPath(D_COVERCACHE_IDX) + "/" + game.GetGameTDBID() + ".png";
  NSString* file = CppToFoundationString(path);
  return [NSFileManager.defaultManager fileExistsAtPath:file] ? file : nil;
}

void Stop() {
  Core::QueueHostJob([](Core::System& system) { Core::Stop(system); });
}

// Calls `closed` once a page presented by the part has gone, however it went (its own button, a swipe).
void WatchClosing(UIViewController* page, void (^closed)(void)) {
  [NSTimer scheduledTimerWithTimeInterval:0.3 repeats:YES block:^(NSTimer* timer) {
    if (!page.presentingViewController) {
      [timer invalidate];
      if (closed) {
        closed();
      }
    }
  }];
}

}  // namespace

// Controllers, as in Xenith's other emulators: DolphiniOS uses whatever device a port's mapping names, the touchscreen
// by default, and switching is left to its settings (pick the controller, load its "Physical Controller" defaults).
// Port 1 here (the Wii Remote and the GameCube pad) gets those defaults when a controller is connected, and the
// "Touchscreen" defaults again when none is. Only a port on the touchscreen, or on a controller when none is left,
// changes; one mapped by hand to a controller keeps its mapping while a controller is there.
namespace {

// The first controller a player holds: not a keyboard, not one drawn on the screen.
GCController* PhysicalController() {
  for (GCController* controller in GCController.controllers) {
    if (!controller.extendedGamepad && !controller.microGamepad) {
      continue;
    }
    if ([controller.productCategory localizedCaseInsensitiveContainsString:@"virtual"]) {
      continue;
    }
    return controller;
  }
  return nil;
}

bool FitPort(InputConfig* config, const char* touch_device, GCController* physical) {
  ControllerEmu::EmulatedController* controller = config->GetController(0);
  const ciface::Core::DeviceQualifier now = controller->GetDefaultDevice();
  std::string profile, device;
  if (physical && now.source == "iOS") {
    profile = "Physical Controller";
    device = "MFi/0/" + std::string((physical.vendorName ?: @"Unknown Controller").UTF8String);
  } else if (!physical && now.source == "MFi" && now.name != "Keyboard") {
    profile = "Touchscreen";
    device = touch_device;
  } else {
    return false;
  }
  Common::IniFile ini;
  if (!ini.Load(config->GetSysProfileDirectoryPath() + profile + ".ini")) {
    XenithWiiTrace("controllers: no %s profile", profile.c_str());
    return false;
  }
  {
    const auto lock = ControllerEmu::EmulatedController::GetStateLock();
    controller->LoadConfig(ini.GetOrCreateSection("Profile"));
    controller->SetDefaultDevice(device);
    controller->UpdateReferences(g_controller_interface);
  }
  config->SaveConfig();
  XenithWiiTrace("controllers: %s port 1 now on %s", config->GetProfileKey().c_str(), device.c_str());
  return true;
}

// Whether a mapping changed. Wii Remotes use the touchscreen as device 4, GameCube pads as device 0.
bool FitControllers() {
  GCController* physical = PhysicalController();
  bool changed = FitPort(Wiimote::GetConfig(), "iOS/4/Touchscreen", physical);
  changed |= FitPort(Pad::GetConfig(), "iOS/0/Touchscreen", physical);
  return changed;
}

}  // namespace

// Its touch controls go when a controller is connected.
@interface XenithWiiScreen : XenithWiiDressedScreen
@end

@implementation XenithWiiScreen

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  for (NSNotificationName name in @[ GCControllerDidConnectNotification, GCControllerDidDisconnectNotification ]) {
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(xenithControllersChanged)
                                               name:name object:nil];
  }
}

- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  [NSNotificationCenter.defaultCenter removeObserver:self name:GCControllerDidConnectNotification object:nil];
  [NSNotificationCenter.defaultCenter removeObserver:self name:GCControllerDidDisconnectNotification object:nil];
}

// After Dolphin's own scanner has added or removed the device (it hears the same notification).
- (void)xenithControllersChanged {
  __weak XenithWiiScreen* weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
    XenithWiiScreen* screen = weakSelf;
    if (!screen || !FitControllers()) {
      return;
    }
    const Core::State state = Core::GetState(Core::System::GetInstance());
    if (state != Core::State::Running && state != Core::State::Paused) {
      return;  // the screen picks its touch controls when the game's title is known
    }
    if (PhysicalController()) {
      [screen updateVisibleTouchPadWithType:0];
    } else if (Core::System::GetInstance().IsWii()) {
      [screen updateVisibleTouchPadToWii];
    } else {
      [screen updateVisibleTouchPadToGameCube];
    }
  });
}

@end

@implementation XenithWiiPages

+ (void)setUp {
  if (g_core) {
    return;
  }
  NSDictionary* none = @{};
  g_core = [[DolphinCoreService alloc] init];
  for (id<UIApplicationDelegate> service in @[ [[DefaultsInitService alloc] init], g_core,
                                               [[FirstRunInitializationService alloc] init],
                                               [[LegacyInputConfigMigrationService alloc] init],
                                               [[GameFileCacheService alloc] init],
                                               [[AudioSessionCategoryService alloc] init] ]) {
    [service application:App() didFinishLaunchingWithOptions:none];
  }
  // What DolphiniOS's scene delegate passes on: a running game pauses while Xenith is not in front.
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  g_observers = [NSMutableArray array];
  [g_observers addObject:[center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                                         usingBlock:^(NSNotification*) { [g_core applicationDidBecomeActive:App()]; }]];
  [g_observers addObject:[center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil
                                         usingBlock:^(NSNotification*) { [g_core applicationWillResignActive:App()]; }]];
  [g_observers addObject:[center addObserverForName:UIApplicationWillTerminateNotification object:nil queue:nil
                                         usingBlock:^(NSNotification*) { [g_core applicationWillTerminate:App()]; }]];
  [g_observers addObject:[center addObserverForName:DOLEmulationDidStartNotification object:nil queue:NSOperationQueue.mainQueue
                                         usingBlock:^(NSNotification*) {
                                           g_started = true;
                                           if (g_stop_when_started) {
                                             g_stop_when_started = false;
                                             Stop();
                                           }
                                         }]];
  [g_observers addObject:[center addObserverForName:DOLEmulationDidEndNotification object:nil queue:NSOperationQueue.mainQueue
                                         usingBlock:^(NSNotification*) {
                                           NSString* game = g_playing;
                                           g_playing = nil;
                                           g_started = false;
                                           // DolphiniOS's in-game screen fades out and goes; then Xenith's library.
                                           dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 600 * NSEC_PER_MSEC),
                                                          dispatch_get_main_queue(), ^{
                                                            g_emulation = nil;
                                                            if (game && g_ended) {
                                                              g_ended(game);
                                                            }
                                                          });
                                         }]];
}

+ (void)setScene:(UIWindowScene*)scene {
  [MainSceneCoordinator shared].mainScene = scene;
}

+ (UIViewController*)makeRoot {
  UIViewController* root = [[UIViewController alloc] init];
  root.view.backgroundColor = UIColor.clearColor;
  return root;
}

// path, title, id, console ("gamecube" or "wii") and cover (a file), for each game DolphiniOS knows.
+ (NSArray<NSDictionary*>*)games {
  NSMutableArray* games = [NSMutableArray array];
  for (GameFilePtrWrapper* wrapper in [[GameFileCacheManager sharedManager] getGames]) {
    const UICommon::GameFile& game = *wrapper.gameFile;
    NSMutableDictionary* entry = [NSMutableDictionary dictionary];
    entry[@"path"] = CppToFoundationString(game.GetFilePath());
    entry[@"title"] = CppToFoundationString(game.GetName(UICommon::GameFile::Variant::LongAndPossiblyCustom));
    if (!game.GetGameID().empty()) {
      entry[@"id"] = CppToFoundationString(game.GetGameID());
    }
    entry[@"console"] = Console(game.GetPlatform());
    if (NSString* cover = CoverFile(game)) {
      entry[@"cover"] = cover;
    }
    [games addObject:entry];
  }
  return games;
}

// Looks at the Software folder again and fetches what is missing (covers from GameTDB, as DolphiniOS does).
+ (void)refresh:(void (^)(void))done {
  [[GameFileCacheManager sharedManager] rescanAndFetchMetadataWithCompletionHandler:^{
    dispatch_async(dispatch_get_main_queue(), ^{
      if (done) {
        done();
      }
    });
  }];
}

+ (NSString*)softwareFolder {
  return [UserFolderUtil getSoftwareFolder];
}

+ (BOOL)knows:(NSString*)path {
  return Find(path) != nil;
}

+ (BOOL)play:(NSString*)path from:(UIViewController*)root {
  if (g_emulation && !g_emulation.presentingViewController) {
    XenithWiiTrace("a start that never came up is cleared away");
    g_emulation = nil;
    g_playing = nil;
  }
  if (g_emulation) {
    return NO;
  }
  GameFilePtrWrapper* wrapper = Find(path);
  if (!wrapper) {
    return NO;
  }
  g_is_wii = DiscIO::IsWii(wrapper.gameFile->GetPlatform());
  FitControllers();  // a controller already connected is used from the start, without touch controls
  g_started = false;
  g_stop_when_started = false;
  [[JitManager shared] recheckIfJitIsAcquired];

  EmulationBootParameter* boot = [[EmulationBootParameter alloc] init];
  boot.bootType = EmulationBootTypeFile;
  boot.path = path;
  boot.isNKit = wrapper.gameFile->IsNKit();
  UIStoryboard* storyboard = [UIStoryboard storyboardWithName:@"Emulation" bundle:XenithWiiBundle()];
  UINavigationController* emulation = [storyboard instantiateInitialViewController];
  object_setClass(emulation, XenithWiiNavigation.class);  // subclasses without state of their own (XenithWiiUpright.h)
  if ([emulation.viewControllers.firstObject isMemberOfClass:EmulationiOSViewController.class]) {
    object_setClass(emulation.viewControllers.firstObject, XenithWiiScreen.class);
  }
  ((EmulationViewController*)emulation.viewControllers.firstObject).bootParameter = boot;
  g_emulation = emulation;
  g_playing = [path copy];
  [root presentViewController:emulation animated:NO completion:nil];
  return YES;
}

// 0: no game; 1: being started; 2: running; 3: the core is starting; 4: DolphiniOS asks the player something before
// the start (a warning about the game's file, the Wii Remote pointer's questions).
// TV mode, as DolphiniOS's own external display screen does it: the one Metal view goes into `place`, and back into the
// game's screen for nil.
+ (void)showPictureIn:(UIView*)place {
  EmulationCoordinator* coordinator = [EmulationCoordinator shared];
  if (place) {
    coordinator.isExternalDisplayConnected = true;
    [coordinator registerExternalDisplayView:place];
  } else if (coordinator.isExternalDisplayConnected) {
    coordinator.isExternalDisplayConnected = false;
  }
}

+ (UIView*)pictureView {
  UIView* view = [EmulationCoordinator shared].xenithPicture;
  return view.window ? view : nil;
}

+ (NSInteger)phase {
  if (!g_emulation || !g_emulation.presentingViewController) {
    return 0;
  }
  switch (Core::GetState(Core::System::GetInstance())) {
    case Core::State::Running:
    case Core::State::Paused:
      return 2;
    case Core::State::Starting:
      return 3;
    default:
      break;
  }
  if (g_started) {
    return 1;  // stopping
  }
  UIViewController* screen = g_emulation.viewControllers.firstObject;
  return screen.presentedViewController && !screen.presentedViewController.isBeingDismissed ? 4 : 1;
}

+ (void)quit {
  if (!g_emulation) {
    return;
  }
  switch (Core::GetState(Core::System::GetInstance())) {
    case Core::State::Running:
    case Core::State::Paused:
      Stop();
      return;
    case Core::State::Starting:
      g_stop_when_started = true;
      return;
    default:
      break;
  }
  if (g_started) {
    return;  // already stopping
  }
  // Not started (a question is up): its screen goes, and the game ends.
  NSString* game = g_playing;
  g_playing = nil;
  UINavigationController* emulation = g_emulation;
  [emulation dismissViewControllerAnimated:NO completion:^{
    g_emulation = nil;
    if (game && g_ended) {
      g_ended(game);
    }
  }];
}

+ (UIViewController*)settings:(void (^)(void))closed {
  UIStoryboard* storyboard = [UIStoryboard storyboardWithName:@"SettingsRoot" bundle:XenithWiiBundle()];
  UINavigationController* settings = [storyboard instantiateInitialViewController];
  UIViewController* root = settings.viewControllers.firstObject;
  __weak UINavigationController* weak = settings;
  root.navigationItem.leftBarButtonItem =
      [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                             primaryAction:[UIAction actionWithHandler:^(UIAction*) {
                                               [weak dismissViewControllerAnimated:YES completion:nil];
                                             }]];
  settings.modalPresentationStyle = UIModalPresentationFullScreen;
  dispatch_async(dispatch_get_main_queue(), ^{
    WatchClosing(settings, closed);
  });
  return settings;
}

+ (UIViewController*)gamePage:(NSString*)path closed:(void (^)(void))closed {
  GameFilePtrWrapper* wrapper = Find(path);
  if (!wrapper) {
    return nil;
  }
  UIStoryboard* storyboard = [UIStoryboard storyboardWithName:@"SoftwareProperties" bundle:XenithWiiBundle()];
  UINavigationController* page = [storyboard instantiateViewControllerWithIdentifier:@"Root"];
  ((SoftwarePropertiesViewController*)page.viewControllers.firstObject).gameFileWrapper = wrapper;
  dispatch_async(dispatch_get_main_queue(), ^{
    WatchClosing(page, closed);
  });
  return page;
}

+ (void)setEnded:(void (^)(NSString*))ended {
  g_ended = [ended copy];
}

@end

// For DolphiniOS's own code (declared there by stage.py).

extern "C" NSBundle* XenithWiiBundle(void) {
  return [NSBundle bundleForClass:XenithWiiPages.class];
}

extern "C" NSUserDefaults* XenithWiiDefaults(void) {
  static NSUserDefaults* defaults = [[NSUserDefaults alloc] initWithSuiteName:@"org.xenith.emulator.wii"];
  return defaults;
}

extern "C" __attribute__((weak)) void XenithWiiTrace(const char*, ...) {}

// Stand-ins for what Xenith's side of the part (XenithWii.mm) defines, so that DolphiniOS's own app still links from
// the staged source; in the part, Xenith's side's definitions are used.
extern "C" __attribute__((weak)) const char* XenithWiiUserFolder(void) {
  return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject.fileSystemRepresentation;
}

extern "C" __attribute__((weak)) bool XenithWiiJITAvailable(void) {
  return false;
}

// The Wii Remote pointer's questions come before Wii games only.
extern "C" bool XenithWiiAsksCalibration(void) {
  return g_is_wii;
}
