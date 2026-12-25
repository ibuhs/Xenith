#import "play_menu.h"

#import <CoreMotion/CoreMotion.h>
#import <GameController/GameController.h>
#import <UIKit/UIKit.h>

#include <dlfcn.h>

#include <algorithm>
#include <atomic>

#import "achievements.h"
#import "capture.h"
#import "gallery.h"
#import "trophies.h"
#import "controller_input.h"
#import "continue_row.h"
#import "controls_page.h"
#import "dialogs.h"
#import "pad_skins.h"
#import "page.h"
#include "pads.h"
#import "style.h"
#import "tv_mode.h"

@interface PlayMenu : RowsPage
@end

namespace xenith {

namespace {

// In the game's own settings.
NSString* const kFrameLimit = @"XenithFrameLimit";
NSString* const kUpscaling = @"XenithMetalFX";
NSString* const kOwnPlayers = @"XenithOwnPlayers";
NSString* const kFillDisplay = @"FillDisplay";  // the port's own, which it reads at its start

const Game* g_playing = nullptr;
NSString* g_library = nil;  // the driver the game was started with
NSTimer* g_timer = nil;
CMMotionManager* g_motion = nil;
UIImpactFeedbackGenerator* g_feedback = nil;
__weak PlayMenu* g_menu = nil;
int g_ticks = 0;

NSUserDefaults* Kept() { return GameDefaults(*g_playing); }

// Calls a function of the driver that draws the game. Both drivers can be loaded, and it is gone with the game, so it is
// looked up every time. False when it is not there or lacks the function.
template <typename Function, typename... Arguments>
bool Driver(const char* name, Arguments... arguments) {
  NSString* path = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:g_library ?: @""];
  void* const driver = dlopen(path.fileSystemRepresentation, RTLD_NOLOAD | RTLD_LAZY);
  const auto function = driver ? reinterpret_cast<Function>(dlsym(driver, name)) : nullptr;
  if constexpr (sizeof...(Arguments) > 0) {
    if (function) {
      function(arguments...);
    }
  }
  if (driver) {
    dlclose(driver);
  }
  return function != nullptr;
}
#if XENITH_PREVIEW
bool DriverHas(const char*) { return true; }
#else
bool DriverHas(const char* name) { return Driver<void (*)()>(name); }
#endif

UIWindow* GameWindow() {
  for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
    if ([scene isKindOfClass:UIWindowScene.class] && [scene.session.role isEqual:UIWindowSceneSessionRoleApplication]) {
      if (UIWindow* window = ((UIWindowScene*)scene).keyWindow) {
        return window;
      }
    }
  }
  return nil;
}

ScreenTurn HowHeld() {
  switch (GameWindow().windowScene.effectiveGeometry.interfaceOrientation) {
    case UIInterfaceOrientationLandscapeLeft: return ScreenTurn::TopRight;  // named after the side of the old home button
    case UIInterfaceOrientationLandscapeRight: return ScreenTurn::TopLeft;
    case UIInterfaceOrientationPortraitUpsideDown: return ScreenTurn::UpsideDown;
    default: return ScreenTurn::Upright;
  }
}

void FollowMotion(bool wanted) {
  if (!wanted) {
    if (g_motion) {
      [g_motion stopDeviceMotionUpdates];
      g_motion = nil;
      TurnPads({});
    }
    return;
  }
  if (g_motion || !(g_motion = [CMMotionManager new]).deviceMotionAvailable) {
    return;
  }
  g_motion.deviceMotionUpdateInterval = 1.0 / 100;
  NSOperationQueue* queue = [NSOperationQueue new];
  queue.maxConcurrentOperationCount = 1;
  queue.qualityOfService = NSQualityOfServiceUserInteractive;
  static std::atomic<ScreenTurn> held;
  held = HowHeld();
  [g_motion startDeviceMotionUpdatesToQueue:queue withHandler:^(CMDeviceMotion* motion, NSError*) {
    if (motion) {
      TurnPads(TurnOnScreen(float(motion.rotationRate.x), float(motion.rotationRate.y), held));
    }
  }];
  // The way the phone is held is asked on the main thread, now and then.
  __weak CMMotionManager* running = g_motion;
  [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer* timer) {
    if (running) {
      held = HowHeld();
    } else {
      [timer invalidate];
    }
  }];
}

void UseControls() {
  const Controls controls = ControlsFor(g_playing);
  SetPadRules(controls.rules);
  FollowMotion(controls.rules.gyro != Gyro::Off);
  g_feedback = controls.touch_feedback ? [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] : nil;
}

// The driver forgets its options when a game's title ends, and is not there at once, so they are set again and again.
void UseOptions() {
  NSUserDefaults* kept = Kept();
  Driver<void (*)(double)>("RexMetalSetFrameLimit", [kept doubleForKey:kFrameLimit]);
  Driver<void (*)(bool)>("RexMetalSetUpscaling", bool([kept boolForKey:kUpscaling]));
}

void Tick() {
  PadsTick();
  if (g_ticks % 4 == 0) {
    UseOptions();
  }
  if (g_ticks % 40 == 20) {
    KeepAchievements(*g_playing);
  }
  ++g_ticks;
}

}  // namespace

bool SaveDriverPicture(NSString* file, void (^done)(bool written)) {
  if (!g_playing || !Driver<void (*)()>("RexMetalSaveGuestPicture")) {
    return false;
  }
  const std::string path = file.fileSystemRepresentation;
  NSString* driver_path = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:g_library ?: @""];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    bool written = false;
    if (void* driver = dlopen(driver_path.fileSystemRepresentation, RTLD_NOLOAD | RTLD_LAZY)) {
      const auto save = reinterpret_cast<bool (*)(const char*)>(dlsym(driver, "RexMetalSaveGuestPicture"));
      written = save && save(path.c_str());
      dlclose(driver);
    }
    dispatch_async(dispatch_get_main_queue(), ^{ done(written); });
  });
  return true;
}

void StartPlay(const Game& game, NSString* renderer_library, std::vector<std::string>& arguments) {
  g_playing = &game;
  g_library = renderer_library;
  g_ticks = 0;
  const bool own = [Kept() boolForKey:kOwnPlayers];
  if (own) {
    // The console's users have to be signed in before the game looks.
    setenv("REX_LOCAL_PLAYERS", std::to_string(std::clamp<int>(int(GCController.controllers.count), 2, 4)).c_str(), 1);
    arguments.push_back("--hid.shared_pads=false");
  } else {
    unsetenv("REX_LOCAL_PLAYERS");
  }
  PadsSetup setup;
  setup.own_players = own;
  setup.touched = [] { dispatch_async(dispatch_get_main_queue(), ^{ [g_feedback impactOccurred]; }); };
  setup.menu = [] { OpenPlayMenu(); };
  StartPads(std::move(setup));
  UseControls();
  g_timer = [NSTimer timerWithTimeInterval:0.25 repeats:YES block:^(NSTimer*) { Tick(); }];
  [NSRunLoop.mainRunLoop addTimer:g_timer forMode:NSRunLoopCommonModes];
}

void EndPlay() {
  [g_timer invalidate];
  g_timer = nil;
  FollowMotion(false);
  g_feedback = nil;
  [g_menu.presentingViewController dismissViewControllerAnimated:NO completion:nil];
  StopPads();
  unsetenv("REX_LOCAL_PLAYERS");
  g_playing = nullptr;
}

void OpenPlayMenu() {
  UIViewController* top = TopPage(GameWindow().rootViewController);
  if (!g_playing || g_menu || !top) {
    return;
  }
  KeepPictureOfRunningGame("menu");
  PlayMenu* menu = [[PlayMenu alloc] initWithTitle:Str(g_playing->title)];
  g_menu = menu;
  BlockPads(true);
  Log("menu opened over the game");
  [top presentViewController:menu animated:YES completion:nil];
}

}  // namespace xenith

using namespace xenith;

@implementation PlayMenu {
  ControllerInput* _controller;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  _controller = [ControllerInput new];
  __weak PlayMenu* weakSelf = self;
  _controller.pressed = ^(PadButton button) {
    UIViewController* top = TopPage(weakSelf);
    if ([top isKindOfClass:UIAlertController.class]) {
      AnswerWithController((UIAlertController*)top, button);
    } else if ([top conformsToProtocol:@protocol(ControllerPage)]) {
      [(id<ControllerPage>)top press:button];
    }
  };
  _controller.connectionChanged = ^{ [weakSelf reload]; };
}

- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (self.beingDismissed || !self.presentingViewController) {
    _controller.paused = YES;
    _controller = nil;
    BlockPads(false);
  }
}

- (void)build {
  if (!g_playing) {
    return;
  }
  __weak PlayMenu* weakSelf = self;
  NSUserDefaults* kept = Kept();
  [self text:@"The game goes on behind this menu, so pause it first where that matters."];
  [self section:@"Screenshots and Clips" note:nil];
  for (NSDictionary* item in [XenithHost captureItems]) {
    void (^act)(void) = item[@"act"];
    [self item:item[@"name"] line:nil value:nil image:nil action:^{
      [weakSelf dismissViewControllerAnimated:YES completion:act];  // the menu is not what the clip should show
    }];
  }
  [self item:@"Gallery" line:@"What you have kept of this game, and how it is recorded" value:nil image:nil action:^{
    OpenGameGallery(weakSelf, g_playing->id, g_playing->title);
  }];

  [self section:@"Picture" note:nil];
  if (DriverHas("RexMetalSetFrameLimit")) {
    NSArray<NSNumber*>* const limits = @[ @0, @60, @40, @30 ];
    const NSUInteger now = [limits indexOfObject:@([kept integerForKey:kFrameLimit])];
    [self row:@"Frame Limit" help:@"Pictures a second at most. A lower limit keeps the phone cooler. Some games run slower instead of only showing fewer pictures; choose Off there."
        choices:@[ @"Off", @"60", @"40", @"30" ] chosen:now == NSNotFound ? 0 : NSInteger(now) action:^(NSInteger chosen) {
      [kept setInteger:limits[NSUInteger(chosen)].integerValue forKey:kFrameLimit];
      UseOptions();
    }];
  }
  if (DriverHas("RexMetalSetFillDisplay")) {
    [self row:@"Shape" help:@"Fill stretches the picture to the edges" choices:@[ @"Fit", @"Fill" ] chosen:[kept boolForKey:kFillDisplay]
        action:^(NSInteger chosen) {
      [kept setBool:chosen == 1 forKey:kFillDisplay];
      Driver<bool (*)(bool)>("RexMetalSetFillDisplay", chosen == 1);
    }];
  }
  if (DriverHas("RexMetalSetUpscaling")) {
    [self row:@"MetalFX" help:@"Apple’s upscaling, for a sharper picture. It costs some graphics power." choices:@[ @"Off", @"On" ]
        chosen:[kept boolForKey:kUpscaling] action:^(NSInteger chosen) {
      [kept setBool:chosen == 1 forKey:kUpscaling];
      UseOptions();
    }];
  }

  [self item:@"TV" line:@"The game on a television, with the phone as its controller" value:nil image:nil action:^{
    [weakSelf presentViewController:[TvPage new] animated:YES completion:nil];
  }];
  if (UprightGames()) {
    [self item:@"Upright Skin" line:@"The gamepad below the picture when the phone is held upright" value:nil image:nil action:^{
      [weakSelf presentViewController:[[PadSkinsPage alloc] initWithConsole:@"xbox360"] animated:YES completion:nil];
    }];
  }

  [self section:@"Controllers" note:nil];
  [self item:@"Controls" line:@"Buttons, sticks and aiming by turning the phone" value:nil image:nil action:^{
    [weakSelf presentViewController:[[ControlsPage alloc] initWithGame:g_playing changed:^{ UseControls(); }] animated:YES completion:nil];
  }];
  const bool own = OwnPlayers();
  [self row:@"Several Players" help:@"Each controller is a player of its own, for games with split screen or taking turns. Otherwise all of them are player 1."
      choices:@[ @"Off", @"On" ] chosen:own action:^(NSInteger chosen) {
    [kept setBool:chosen == 1 forKey:kOwnPlayers];
    SetOwnPlayers(chosen == 1);
    [weakSelf reload];
    if (chosen == 1) {
      ShowText(weakSelf, @"Start the game again", @"The controllers are separate now. Most games also want the other players signed in, "
                         @"which happens when the game starts: quit to the library and play it again with all controllers connected.");
    }
  }];
  if (own) {
    size_t player = 0;
    const std::vector<PadName> pads = ConnectedPads();
    for (const PadName& pad : pads) {
      const size_t next = (player + 1) % pads.size();
      const unsigned id = pad.id;
      [self item:[NSString stringWithFormat:@"Player %zu", player + 1] line:Str(pad.name) value:pads.size() > 1 ? @"Change" : nil image:nil action:^{
        MakePlayer(id, next);
        [weakSelf reload];
      }];
      ++player;
    }
    if (pads.empty()) {
      [self text:@"No controller is connected."];
    }
  }

  KeepAchievements(*g_playing);
  if (NSString* line = AchievementLine(*g_playing)) {
    [self section:@"Achievements" note:nil];
    [self item:@"Achievements" line:line value:nil image:nil action:^{
      [weakSelf presentViewController:[[TrophyTrail alloc] initWithGame:*g_playing] animated:YES completion:nil];
    }];
  }

  [self section:@"" note:nil];
  [self buttons:@[
    style::Button(@"Keep Playing", @"play.fill", true, ^{ [weakSelf dismissViewControllerAnimated:YES completion:nil]; }),
    style::Button(@"Quit to Library", @"square.grid.2x2.fill", false, ^{
      Ask(weakSelf, @"Quit to Library?", WithControllerHint(@"Anything since your last save in the game is lost.", @"Quit", @"Keep Playing"),
          @"Quit", @"Keep Playing", true, ^{ [NSClassFromString(@"XenithHost") performSelector:@selector(quitGame)]; });
    }),
  ]];
}
@end
