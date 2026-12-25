#import "tv_mode.h"

#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>

#include <atomic>
#include <algorithm>
#include <cmath>
#include <format>

#import "../emulators/XenithEmulatorPart.h"
#import "capture.h"
#import "dialogs.h"
#import "emulators.h"
#import "play_menu.h"
#import "play_overlay.h"
#import "style.h"
#include "tv_rules.h"

using xenith::Game;
using xenith::ScreenIs;
using xenith::TvUse;

@interface XenithTvScene : UIResponder <UIWindowSceneDelegate>
@end
@interface XenithTvAnchor : UIViewController
@end
// What the television shows between games, and behind the picture.
@interface XenithTvRoom : UIViewController
@property(nonatomic, readonly) UIView* stage;  // the picture's; inside the edges
- (void)showGame:(const Game*)game;
- (void)showEdges;  // for a moment, after the player has changed them
@end
// On the phone, where the picture was.
@interface XenithTvPanel : UIView
@property(nonatomic, readonly) CGFloat barWidth;    // as a bar one line high
@property(nonatomic, readonly) CGFloat leastWidth;  // only its buttons
@end

namespace {

NSString* const kUse = @"TvUse";
NSString* const kFill = @"TvFill";
NSString* const kEdges = @"TvEdges";

UIWindow* g_anchor = nil;  // holds the view controller the accessory belongs to
id g_registration = nil;   // UISceneAccessoryRegistration, iOS 27
UIWindowScene* g_scene = nil;  // the television's
UIWindow* g_window = nil;
XenithTvRoom* g_room = nil;
bool g_own_screen = false;  // iOS gave the Duo's other screen: not asked for again until the screens change

enum class Answer { None, Asked, Yes, No };
Answer g_answer = Answer::None;  // for this television, until it is gone
CFTimeInterval g_gone_since = 0;
__weak UIAlertController* g_question = nil;

const Game* g_game = nullptr;
NSTimer* g_tick = nil;

// The picture's view while it is on the television, and where it belongs.
struct Home {
  UIView* view = nil;
  __weak UIView* parent = nil;
  NSInteger index = 0;
  CGRect frame = CGRectZero;
  CGFloat scale = 1;
  UIViewAutoresizing resizing = UIViewAutoresizingNone;
  bool translates = true;
  NSArray<NSLayoutConstraint*>* constraints = nil;
  bool native = false;  // the game itself tells its driver the place, from televisionPicture
};
Home g_home;
std::atomic<bool> g_follows = false;  // the native game takes the television's place from here
Class g_placing = nil;  // the part that shows its picture there itself
XenithTvPanel* g_panel = nil;
CGFloat g_brightness = -1;  // the player's own while the screen is dimmed

void Evaluate();
void EvaluateSoon();
void Post() { [NSNotificationCenter.defaultCenter postNotificationName:xenith::TvChanged object:nil]; }

bool SoundOnTv() {
  for (AVAudioSessionPortDescription* port in AVAudioSession.sharedInstance.currentRoute.outputs) {
    if ([port.portType isEqualToString:AVAudioSessionPortHDMI] || [port.portType isEqualToString:AVAudioSessionPortAirPlay] ||
        [port.portType isEqualToString:AVAudioSessionPortDisplayPort]) {
      return true;
    }
  }
  return false;
}

xenith::ScreenFacts FactsOf(UIScreen* screen) {
  double corner = 0;
  // Not public, so only asked for when it is there; the sizes decide without it.
  NSString* name = [@[ @"_display", @"CornerRadius" ] componentsJoinedByString:@""];
  if ([screen respondsToSelector:NSSelectorFromString(name)]) {
    @try {
      corner = [[screen valueForKey:name] doubleValue];
    } @catch (NSException*) {
    }
  }
  const CGSize size = screen.nativeBounds.size;
  return {size.width, size.height, screen.scale, corner, int(screen.availableModes.count), xenith::IsDuo(), SoundOnTv()};
}

std::string Words(UIScreen* screen) {
  const auto facts = FactsOf(screen);
  return std::format("{:.0f} x {:.0f} pixels, scale {:.1f}, corners {:.0f}, {} modes, sound on TV {}", facts.wide, facts.high, facts.scale,
                     facts.corner, facts.modes, facts.tv_sound);
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
// The screens besides the phone's, whether or not they have a scene.
NSArray<UIScreen*>* OtherScreens() {
  NSMutableArray* screens = [NSMutableArray array];
  for (UIScreen* screen in UIScreen.screens) {
    if (screen != UIScreen.mainScreen) {
      [screens addObject:screen];
    }
  }
  return screens;
}
#pragma clang diagnostic pop

// The best that can be said of what is connected now.
struct Found {
  bool any = false;
  bool unsure = false;
};
Found Look() {
  Found found;
  bool doubtful = false;
  if (g_scene) {
    const ScreenIs is = JudgeScreen(FactsOf(g_scene.screen));
    found.any |= is != ScreenIs::OwnScreen;
    doubtful |= is == ScreenIs::Unsure;
  }
  for (UIScreen* screen in OtherScreens()) {
    const ScreenIs is = JudgeScreen(FactsOf(screen));
    found.any |= is == ScreenIs::Television;
    doubtful |= is == ScreenIs::Unsure;
  }
  if (!found.any && !g_own_screen) {
    if (@available(iOS 27.0, *)) {
      // iOS may say only that there is a screen. On a Duo that is always so, and sound on a television decides.
      found.any = [g_registration isAvailable] && (!xenith::IsDuo() || SoundOnTv());
    }
  }
  found.unsure = doubtful;
  found.any |= doubtful;
  return found;
}

// ---- The phone's panel ---

CGRect Frame(const xenith::Place& place) { return CGRectMake(place.x, place.y, place.wide, place.high); }

void Undim() {
  if (g_brightness >= 0) {
    UIScreen.mainScreen.brightness = g_brightness;
    g_brightness = -1;
  }
}

// What a game shows on the phone besides its picture: buttons, sticks, figures. `into` gets their places in the window.
void Taken(UIView* view, UIWindow* window, std::vector<xenith::Place>& into) {
  for (UIView* one in view.subviews) {
    if (one.hidden || one.alpha < 0.05 || one == g_panel.superview || [one.layer isKindOfClass:CAMetalLayer.class]) {
      continue;
    }
    const CGRect at = [one convertRect:one.bounds toView:window];
    const bool small = at.size.width < window.bounds.size.width * 0.6 && at.size.height < window.bounds.size.height * 0.6;
    const bool shows = !one.subviews.count || [one isKindOfClass:UIControl.class] || CGColorGetAlpha(one.layer.backgroundColor) > 0.02 ||
                       one.layer.borderWidth > 0 || one.layer.contents;
    if (small && shows) {
      if (at.size.width > 6 && at.size.height > 6) {
        into.push_back({at.origin.x, at.origin.y, at.size.width, at.size.height});
      }
    } else {
      Taken(one, window, into);
    }
  }
}

// Never over the game's buttons: a card where there is room for one, else a bar, else only its two buttons.
void PlacePanel(XenithTvPanel* panel, CGRect bounds, UIEdgeInsets safe) {
  UIWindow* window = panel.window;
  if (!window || bounds.size.width < 100) {
    return;
  }
  std::vector<xenith::Place> taken;
  Taken(window, window, taken);
  constexpr double kGap = 6;
  const CGRect now = panel.frame;
  static CGSize placed_in = CGSizeZero;
  if (now.size.width > 0 && CGSizeEqualToSize(placed_in, bounds.size) &&
      xenith::Clear(taken, {now.origin.x, now.origin.y, now.size.width, now.size.height}, kGap - 1)) {
    return;  // it stays where it is as long as it is in nobody's way
  }
  placed_in = bounds.size;
  const CGFloat side = 10;
  const xenith::Place room{safe.left + side, safe.top + side, bounds.size.width - safe.left - safe.right - 2 * side,
                           bounds.size.height - safe.top - safe.bottom - 2 * side};
  // Where the picture was: over the gamepad of an upright screen, or in the middle between the thumbs.
  const bool upright = bounds.size.height > bounds.size.width;
  const double x = bounds.size.width / 2;
  const double y = upright ? safe.top + MIN(bounds.size.height * 0.5 - safe.top, bounds.size.width * 9 / 16 + 24) / 2 : bounds.size.height / 2;
  xenith::Place found;
  for (const CGSize size : {CGSizeMake(MIN(300, room.wide), 116), CGSizeMake(MIN(panel.barWidth, room.wide), 56), CGSizeMake(panel.leastWidth, 52)}) {
#if XENITH_PREVIEW
    if (size.height > 80 && [NSProcessInfo.processInfo.arguments containsObject:@"--tv-bar"]) {
      continue;
    }
#endif
    if (xenith::FindClear(taken, room, size.width, size.height, x, y, kGap, found)) {
      panel.frame = Frame(found);
      return;
    }
  }
  panel.frame = CGRectMake(x - panel.leastWidth / 2, room.y, panel.leastWidth, 52);  // no room at all: the top, away from the thumbs
}

void Panel(bool shown) {
  if (shown == (g_panel != nil)) {
    return;
  }
  if (!shown) {
    Undim();
    xenith::RemoveFromOverlay(g_panel);
    g_panel = nil;
    return;
  }
  g_panel = [XenithTvPanel new];
  xenith::AddToOverlay(g_panel, ^(UIView* view, CGRect bounds, UIEdgeInsets safe) { PlacePanel((XenithTvPanel*)view, bounds, safe); });
}

// ---- The picture ---

UIView* NativePicture(UIView* from) {
  // metal-driver/metal_driver.mm's, and the same view in the Xenalloy renderer, where it has a name of its own
  static NSSet<NSString*>* const names = [NSSet setWithObjects:@"XenithPictureView", @"XenalloyPictureView", nil];
  if (from && [names containsObject:NSStringFromClass(from.class)]) {
    return from;
  }
  for (UIView* view in from.subviews) {
    if (UIView* found = NativePicture(view)) {
      return found;
    }
  }
  return nil;
}

// The driver draws 720 lines unless the view asks for more. On a television it gets what the television has.
CGFloat DrawnLines(UIView* view, SEL) {
  if (view != g_home.view || !g_window) {
    return 720;
  }
  const CGFloat lines = xenith::TvPicture().size.height * g_window.windowScene.screen.nativeScale;
  return std::clamp<CGFloat>(lines, 720, 1440);
}

// Whether the running game's picture can go to a television by itself. Otherwise the television shows the phone.
bool CanShow() {
  if (!g_game) {
    return true;
  }
  Class part = xenith::GamePart(*g_game);
  return part ? [part respondsToSelector:@selector(showPictureIn:fill:)] || [part respondsToSelector:@selector(pictureView)] 
              : g_home.view || (g_follows && NativePicture(xenith::GameWindow()));  // never a television that waits for a picture nobody finds
}

xenith::Place ShapeOf(CGFloat shape) {
  const CGSize room = g_room.stage.bounds.size;
  return xenith::PictureIn({0, 0, room.width, room.height}, shape, xenith::TvFill());
}

void PlaceMoved() {
  if (g_placing) {
    [g_placing showPictureIn:g_room.stage fill:xenith::TvFill()];
  } else if (g_home.view && !g_home.native) {
    Class part = g_game ? xenith::GamePart(*g_game) : nil;
    const CGFloat shape = [part respondsToSelector:@selector(pictureShape)] ? [part pictureShape] : 0;
    const CGRect frame = Frame(ShapeOf(shape));
    if (!CGRectEqualToRect(frame, g_home.view.frame)) {
      g_home.view.frame = frame;
      if ([part respondsToSelector:@selector(pictureViewChanged)]) {
        [part pictureViewChanged];
      }
    }
  }
}

void ToTv() {
  if (!g_game || !g_window || g_home.view || g_placing) {
    return;
  }
  [g_room.view layoutIfNeeded];
  Class part = xenith::GamePart(*g_game);
  if ([part respondsToSelector:@selector(showPictureIn:fill:)]) {
    g_placing = part;
    PlaceMoved();
  } else {
    const bool native = !part;
    if (part && ![part respondsToSelector:@selector(pictureView)]) {
      return;  // the native Switch games' part: the television goes back to showing the phone with the next look (CanShow)
    }
    if (native && !g_follows) {
      return;  // not drawing yet, or built before it could: the television shows what the phone shows (CanShow)
    }
    UIView* view = native ? NativePicture(xenith::GameWindow()) : [part pictureView];
    if (!view.superview) {
      return;  // not up yet; looked for again
    }
    g_home = {.view = view, .parent = view.superview, .index = NSInteger([view.superview.subviews indexOfObjectIdenticalTo:view]),
              .frame = view.frame, .scale = view.contentScaleFactor, .resizing = view.autoresizingMask,
              .translates = bool(view.translatesAutoresizingMaskIntoConstraints), .native = native};
    NSMutableArray<NSLayoutConstraint*>* constraints = [NSMutableArray array];
    for (UIView* above = view.superview; above; above = above.superview) {
      for (NSLayoutConstraint* constraint in above.constraints) {
        if (constraint.firstItem == view || constraint.secondItem == view) {
          [constraints addObject:constraint];
        }
      }
    }
    g_home.constraints = constraints;  // taking the view away drops them
    if (native) {
      // Added once for each driver's class; the driver asks for it by this name.
      class_addMethod(view.class, NSSelectorFromString(@"xeniaDrawableHeight"), reinterpret_cast<IMP>(&DrawnLines), "d@:");
    }
    view.translatesAutoresizingMaskIntoConstraints = YES;
    view.autoresizingMask = UIViewAutoresizingNone;
    [g_room.stage addSubview:view];
    if (!native) {  // a native game's driver sets the scale itself, and the place with the next picture
      view.contentScaleFactor = g_window.windowScene.screen.scale;
    }
    PlaceMoved();
  }
  xenith::Log(std::format("TV: {} is on the television", g_game->id));
  [g_room showGame:g_game];
  Panel(true);
  xenith::CapturePictureMoved(true);
  Post();
}

// The television may be gone already.
void ToPhone() {
  if (!g_home.view && !g_placing) {
    return;
  }
  if (g_placing) {
    Class part = g_placing;
    g_placing = nil;
    [part showPictureIn:nil fill:NO];
    for (UIView* left in [g_room.stage.subviews copy]) {  // by a part whose game ended first
      [left removeFromSuperview];
    }
  } else {
    const Home home = g_home;
    g_home = {};
    [home.view removeFromSuperview];
    if (UIView* parent = home.parent) {
      [parent insertSubview:home.view atIndex:std::min<NSInteger>(home.index, NSInteger(parent.subviews.count))];
      home.view.autoresizingMask = home.resizing;
      if (!home.native) {  // its place comes with the next picture, and a frame set here would keep the driver from noticing
        home.view.contentScaleFactor = home.scale;
        home.view.frame = home.frame;
        home.view.translatesAutoresizingMaskIntoConstraints = home.translates;
        [NSLayoutConstraint activateConstraints:home.constraints];
        Class part = g_game ? xenith::GamePart(*g_game) : nil;
        if ([part respondsToSelector:@selector(pictureViewChanged)]) {
          [part pictureViewChanged];
        }
      }
      [parent setNeedsLayout];
    }
  }
  xenith::Log("TV: the picture is back on the phone");
  Panel(false);
  xenith::CapturePictureMoved(false);
  Post();
}

// ---- The television ---

void CloseTv() {
  ToPhone();
  g_window.hidden = YES;
  g_window.rootViewController = nil;
  g_window = nil;
  g_room = nil;
}

void Use(bool on) {
  if (@available(iOS 27.0, *)) {
    UISceneAccessoryRegistration* registration = g_registration;
    if (registration && registration.enabled != on) {
      registration.enabled = on;
      xenith::Log(on ? "TV: Xenith uses it" : "TV: left to iOS");
    }
  }
}

UIViewController* Front() {
  UIWindow* window = xenith::GameWindow();
  if (!window) {
    window = g_anchor.windowScene.keyWindow;
  }
  UIViewController* top = TopPage(window.rootViewController);
  return top.beingPresented || top.beingDismissed || [top isKindOfClass:UIAlertController.class] ? nil : top;
}

void AskPlayer(bool unsure) {
  UIViewController* from = Front();
  if (!from || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
    return;  // asked again with the next look
  }
  g_answer = Answer::Asked;
  UIAlertController* alert = [UIAlertController alertControllerWithTitle:unsure ? @"Is This a TV?" : @"Play on the TV?"
      message:unsure ? @"A second screen is connected. Xenith can put games on it and make this phone the controller."
                     : @"Games go to the TV and this phone becomes the controller. Otherwise the TV shows what the phone shows."
      preferredStyle:UIAlertControllerStyleAlert];
  alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  void (^answer)(bool) = ^(bool yes) {
    if (g_answer == Answer::Asked) {
      g_answer = yes ? Answer::Yes : Answer::No;
      Evaluate();
    }
  };
  [alert addAction:[UIAlertAction actionWithTitle:@"Mirror the Phone" style:UIAlertActionStyleCancel handler:^(UIAlertAction*) { answer(false); }]];
  UIAlertAction* yes = [UIAlertAction actionWithTitle:@"Play on the TV" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) { answer(true); }];
  [alert addAction:yes];
  alert.preferredAction = yes;
  g_question = alert;
  [from presentViewController:alert animated:YES completion:nil];
}

// Decides anew, from what is connected, what the player chose and what runs.
void Evaluate() {
  const Found found = Look();
  if (!found.any) {
    // A connection comes and goes a few times while it is made: the answer holds for some seconds.
    const CFTimeInterval now = CACurrentMediaTime();
    g_gone_since = g_gone_since ?: now;
    if (now - g_gone_since < 5) {
      EvaluateSoon();
      return;
    }
    if (g_answer != Answer::None) {
      g_answer = Answer::None;
      Post();
    }
    [g_question.presentingViewController dismissViewControllerAnimated:YES completion:nil];
    Use(false);
    return;
  }
  g_gone_since = 0;
  const TvUse use = xenith::TvChoice();
  if (use == TvUse::Never || !xenith::TvSupported()) {
    Use(false);
  } else if ((use == TvUse::Ask || found.unsure) && g_answer != Answer::Yes) {
    if (g_answer == Answer::None) {
      AskPlayer(found.unsure);
      if (g_answer == Answer::None) {
        EvaluateSoon();  // something else is on the screen
      }
    }
    Use(false);
  } else {
    Use(CanShow());
  }
  Post();
}

void EvaluateSoon() {
  static NSUInteger turn = 0;
  const NSUInteger mine = ++turn;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 7 / 10), dispatch_get_main_queue(), ^{
    if (mine == turn) {
      Evaluate();
    }
  });
}

void ScreensChanged() {
  g_own_screen = false;
  EvaluateSoon();
}

void SceneCame(UIWindowScene* scene) {
  xenith::Log("TV: iOS gave a screen of " + Words(scene.screen));
  if (JudgeScreen(FactsOf(scene.screen)) == ScreenIs::OwnScreen) {
    xenith::Log("TV: that is this phone's own second screen, which is left alone");
    g_own_screen = true;
    EvaluateSoon();
    return;
  }
  CloseTv();
  g_scene = scene;
  scene.screen.overscanCompensation = UIScreenOverscanCompensationNone;  // the edges are the player's to set
  g_window = [[UIWindow alloc] initWithWindowScene:scene];
  g_window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  g_room = [XenithTvRoom new];
  g_window.rootViewController = g_room;
  g_window.hidden = NO;
  [g_room showGame:g_game];
  ToTv();
  Post();
}

void SceneWent(UIScene* scene) {
  if (scene != g_scene) {
    return;
  }
  xenith::Log("TV: the screen is gone");
  CloseTv();
  g_scene = nil;
  Post();
  EvaluateSoon();
}

NSInteger Kept(NSString* key, NSInteger otherwise) {
  NSNumber* kept = [NSUserDefaults.standardUserDefaults objectForKey:key];
  return kept ? kept.integerValue : otherwise;
}

}  // namespace

// SDL, the emulators and Xenith's own code look for a scene to open a window in, and some take the first one. The
// television's is only for this file, so nobody else is told of it.
@implementation UIApplication (XenithTv)
- (NSSet<UIScene*>*)xenith_connectedScenes {
  NSSet<UIScene*>* scenes = [self xenith_connectedScenes];  // the system's own, after the exchange
  if (scenes.count < 2) {
    return scenes;
  }
  return [scenes objectsPassingTest:^BOOL(UIScene* scene, BOOL*) { return ![scene.delegate isKindOfClass:XenithTvScene.class]; }];
}
@end

@implementation XenithTvScene
- (void)scene:(UIScene*)scene willConnectToSession:(UISceneSession*)session options:(UISceneConnectionOptions*)options {
  if ([scene isKindOfClass:UIWindowScene.class]) {
    SceneCame((UIWindowScene*)scene);
  }
}
- (void)sceneDidDisconnect:(UIScene*)scene { SceneWent(scene); }
@end

@implementation XenithTvAnchor
- (void)loadView {
  self.view = [UIView new];
  self.view.userInteractionEnabled = NO;
}
@end

@implementation XenithTvRoom {
  TrophyLight* _light;
  UIImageView *_mark, *_cover;
  UILabel *_name, *_line;
  UIView* _edge;
  bool _playing;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.blackColor;
  _light = [[TrophyLight alloc] initWithColor:style::Accent()];
  _mark = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"mark.png"]];
  _mark.contentMode = UIViewContentModeScaleAspectFit;
  _cover = [UIImageView new];
  _cover.contentMode = UIViewContentModeScaleAspectFill;
  _cover.clipsToBounds = YES;
  _cover.layer.cornerCurve = kCACornerCurveContinuous;
  _name = room::Words(20, UIFontWeightHeavy, UIColor.whiteColor, 2);
  _line = room::Words(20, UIFontWeightMedium, style::Quiet(), 2);
  _name.textAlignment = _line.textAlignment = NSTextAlignmentCenter;
  _stage = [UIView new];
  _stage.clipsToBounds = YES;
  _edge = [UIView new];
  _edge.layer.borderColor = style::Accent().CGColor;
  _edge.alpha = 0;
  for (UIView* view in @[ _light, _mark, _cover, _name, _line, _stage, _edge ]) {
    [self.view addSubview:view];
  }
  [self showGame:nullptr];
}
- (BOOL)prefersStatusBarHidden { return YES; }
- (void)showGame:(const Game*)game {
  _playing = g_home.view || g_placing;
  _light.hidden = _mark.hidden = _cover.hidden = _name.hidden = _line.hidden = _playing;  // only black beside the picture
  _name.text = game ? Str(game->title) : @"Xenith";
  _line.text = game ? @"Starting…" : @"Choose a game on your phone.";
  _cover.image = game ? Cover(*game) : nil;
  _mark.hidden |= _cover.image != nil;
  [self.view setNeedsLayout];
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  const CGSize size = self.view.bounds.size;
  const CGFloat unit = size.height / 100;  // read from across a room, whatever the television's points are
  _light.frame = self.view.bounds;
  _stage.frame = _edge.frame = Frame(xenith::InsideEdges(size.width, size.height, double(xenith::TvEdges())));
  _edge.layer.borderWidth = MAX(2, unit / 2);
  const CGFloat side = unit * 34;
  _mark.frame = _cover.frame = CGRectMake((size.width - side) / 2, unit * 20, side, side);
  _cover.layer.cornerRadius = side * 0.08;
  _name.font = [UIFont systemFontOfSize:unit * 7 weight:UIFontWeightHeavy width:UIFontWidthExpanded];
  _line.font = [UIFont systemFontOfSize:unit * 3.6 weight:UIFontWeightMedium];
  _name.adjustsFontSizeToFitWidth = YES;
  _name.minimumScaleFactor = 0.5;
  _name.frame = CGRectMake(size.width * 0.08, unit * 58, size.width * 0.84, unit * 17);
  _line.frame = CGRectMake(size.width * 0.08, unit * 76, size.width * 0.84, unit * 10);
  PlaceMoved();
}
- (void)showEdges {
  [self.view setNeedsLayout];
  [self.view layoutIfNeeded];
  [_edge.layer removeAllAnimations];
  _edge.alpha = 1;
  [UIView animateWithDuration:0.6 delay:3 options:UIViewAnimationOptionBeginFromCurrentState animations:^{ self->_edge.alpha = 0; } completion:nil];
}
@end

@implementation XenithTvPanel {
  UILabel *_name, *_line;
  UIButton *_menu, *_dim;
}
- (instancetype)init {
  self = [super initWithFrame:CGRectZero];
  self.backgroundColor = [UIColor colorWithRed:0.065 green:0.085 blue:0.07 alpha:0.92];
  self.layer.cornerRadius = 22;
  self.layer.cornerCurve = kCACornerCurveContinuous;
  self.layer.borderWidth = 1;
  self.layer.borderColor = style::Line().CGColor;
  _name = room::Words(16, UIFontWeightBold, UIColor.whiteColor);
  _name.text = Str(g_game->title);
  _line = room::Words(13, UIFontWeightMedium, style::Quiet());
  _line.text = @"On the TV";
  _name.textAlignment = _line.textAlignment = NSTextAlignmentCenter;
  Class part = xenith::GamePart(*g_game);
  if (!part || [part respondsToSelector:@selector(openMenu)]) {
    _menu = style::Button(@"Menu", @"line.3.horizontal", false, ^{
      if (part) {
        [part openMenu];
      } else {
        xenith::OpenPlayMenu();
      }
    });
  }
  __weak XenithTvPanel* weakSelf = self;
  _dim = style::Button(@"Dim", @"sun.min", false, ^{ [weakSelf dim]; });
  for (UIView* view in _menu ? @[ _name, _line, _menu, _dim ] : @[ _name, _line, _dim ]) {
    view.translatesAutoresizingMaskIntoConstraints = YES;
    [self addSubview:view];
  }
  return self;
}
- (void)dim {
  if (g_brightness >= 0) {
    Undim();
  } else {
    g_brightness = UIScreen.mainScreen.brightness;
    UIScreen.mainScreen.brightness = 0;
  }
  UIButtonConfiguration* look = _dim.configuration;
  look.image = [UIImage systemImageNamed:g_brightness >= 0 ? @"sun.max" : @"sun.min"];
  _dim.configuration = look;
  [self setNeedsLayout];
}
- (CGFloat)leastWidth { return _menu ? 108 : 62; }
- (CGFloat)barWidth {
  const CGFloat words = MAX([_name sizeThatFits:CGSizeMake(400, 30)].width, [_line sizeThatFits:CGSizeMake(400, 30)].width);
  return std::ceil(MIN(words, 180)) + 28 + self.leastWidth - 8;
}
- (void)words:(bool)shown on:(UIButton*)button title:(NSString*)title {
  button.accessibilityLabel = title;
  UIButtonConfiguration* look = button.configuration;
  NSString* wanted = shown ? title : nil;
  if (wanted != look.title && ![wanted isEqualToString:look.title]) {
    look.title = wanted;
    button.configuration = look;
  }
}
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
  const bool card = h > 80, bar = !card && w > self.leastWidth + 20;
  self.layer.cornerRadius = card ? 22 : h / 2;
  [self words:card on:_menu title:@"Menu"];
  [self words:card on:_dim title:g_brightness >= 0 ? @"Light" : @"Dim"];
  _name.hidden = _line.hidden = !card && !bar;
  _name.textAlignment = _line.textAlignment = card ? NSTextAlignmentCenter : NSTextAlignmentNatural;
  if (card) {
    const CGFloat each = _menu ? (w - 34) / 2 : w - 24;
    _name.frame = CGRectMake(14, 10, w - 28, 21);
    _line.frame = CGRectMake(14, 31, w - 28, 18);
    _menu.frame = CGRectMake(12, h - 54, each, 42);
    _dim.frame = CGRectMake(w - 12 - each, h - 54, each, 42);
    return;
  }
  const CGFloat top = (h - 42) / 2;
  _dim.frame = CGRectMake(w - 7 - 44, top, 44, 42);
  _menu.frame = CGRectMake(w - 7 - 44 - 6 - 44, top, 44, 42);
  const CGFloat words = w - self.leastWidth - 20;
  _name.frame = CGRectMake(20, h / 2 - 20, words, 21);
  _line.frame = CGRectMake(20, h / 2 + 1, words, 18);
}
@end

namespace xenith {

NSNotificationName const TvChanged = @"XenithTvChanged";

TvUse TvChoice() { return TvUse(std::clamp<NSInteger>(Kept(kUse, 0), 0, 2)); }
void SetTvChoice(TvUse use) {
  [NSUserDefaults.standardUserDefaults setInteger:NSInteger(use) forKey:kUse];
  // Chosen while a television is there: "Ask" asks now.
  g_answer = Answer::None;
  EvaluateSoon();
}
bool TvFill() { return Kept(kFill, 0) != 0; }
void SetTvFill(bool fill) {
  [NSUserDefaults.standardUserDefaults setInteger:fill forKey:kFill];
  PlaceMoved();
}
NSInteger TvEdges() { return std::clamp<NSInteger>(Kept(kEdges, 0), 0, 8); }
void SetTvEdges(NSInteger percent) {
  [NSUserDefaults.standardUserDefaults setInteger:percent forKey:kEdges];
  [g_room showEdges];
}

bool TvSupported() {
  if (@available(iOS 27.0, *)) {
    return true;
  }
  return false;
}
bool TvFound() { return Look().any; }
bool TvInUse() { return g_window != nil; }
UIView* TvPictureView() { return g_home.view; }
void TvGameFollows() { g_follows = true; }
CGRect TvPicture() {
  return g_home.view && g_home.native && g_window ? Frame(ShapeOf(16.0 / 9)) : CGRectNull;
}

void OpenTvMode(UIWindowScene* phone) {
  if (g_anchor || !TvSupported()) {
    return;
  }
  method_exchangeImplementations(class_getInstanceMethod(UIApplication.class, @selector(connectedScenes)),
                                 class_getInstanceMethod(UIApplication.class, @selector(xenith_connectedScenes)));
  // A window of one point, always there: the library's is hidden in some games, and a page of it may close.
  g_anchor = [[UIWindow alloc] initWithWindowScene:phone];
  g_anchor.frame = CGRectMake(0, 0, 1, 1);
  g_anchor.windowLevel = UIWindowLevelNormal - 1;
  g_anchor.userInteractionEnabled = NO;
  g_anchor.rootViewController = [XenithTvAnchor new];
  g_anchor.hidden = NO;
  if (@available(iOS 27.0, *)) {
    UISceneConfiguration* scene = [[UISceneConfiguration alloc] initWithName:@"XenithTelevision"
                                                                 sessionRole:UIWindowSceneSessionRoleExternalDisplayNonInteractive];
    scene.delegateClass = XenithTvScene.class;
    UISceneAccessoryRegistration* registration = [g_anchor.rootViewController
        registerSceneAccessory:[UISceneAccessory externalNonInteractiveSceneAccessoryWithConfiguration:scene]];
    registration.enabled = NO;
    g_registration = registration;
  }
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  for (NSNotificationName name in @[ UIScreenDidConnectNotification, UIScreenDidDisconnectNotification, AVAudioSessionRouteChangeNotification,
                                     UIApplicationDidBecomeActiveNotification ]) {
#pragma clang diagnostic pop
    [center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification*) { ScreensChanged(); }];
  }
  [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification*) {
    if (g_brightness >= 0) {
      [g_panel dim];  // the brightness is the whole phone's
    }
  }];
  for (UIScreen* screen in OtherScreens()) {
    Log("TV: another screen of " + Words(screen));
  }
  EvaluateSoon();
}

void TvGameStarts(const Game& game) {
  g_follows = false;
  g_game = &game;
  [g_room showGame:g_game];
  // The picture's view comes up some time into the start, and an emulator may replace it.
  g_tick = [NSTimer timerWithTimeInterval:0.25 repeats:YES block:^(NSTimer*) {
    if (static int turn = 0; g_panel && ++turn % 2 == 0) {
      xenith::LayOutOverlay();  // a game shows, hides and moves its buttons as it likes
    }
    if (static bool could = false; could != CanShow()) {
      could = !could;
      xenith::Log(could ? "TV: this game's picture can go to a television" : "TV: this game's picture cannot go to a television");
      EvaluateSoon();
    }
    if (g_home.view && g_home.view.superview != g_room.stage) {  // the emulator took it back or made a new one
      g_home = {};
    }
    ToTv();
  }];
  [NSRunLoop.mainRunLoop addTimer:g_tick forMode:NSRunLoopCommonModes];
#if XENITH_PREVIEW
  if ([NSProcessInfo.processInfo.arguments containsObject:@"--tv-card"]) {  // the card without a television, for tests
    Panel(true);
  }
#endif
  if (g_window && !CanShow() && GamePart(game)) {
    ShowNote(@"The TV shows the phone while this game runs.", @"tv");
  }
  EvaluateSoon();
}

void TvGameEnded() {
  [g_tick invalidate];
  g_tick = nil;
  ToPhone();
  g_game = nullptr;
  [g_room showGame:nullptr];
  EvaluateSoon();
}

}  // namespace xenith

// ---- The page ---

@implementation TvPage
- (instancetype)init { return [super initWithTitle:@"TV" color:room::Hex(0x5AB6FF)]; }

- (void)viewDidLoad {
  [super viewDidLoad];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(rebuild) name:xenith::TvChanged object:nil];
}

- (void)build {
  __weak TvPage* weakSelf = self;
  if (!xenith::TvSupported()) {
    [self text:@"Playing on the TV with the phone as the controller needs iOS 27. On this version of iOS the TV shows what the phone shows."];
    [self howTo];
    return;
  }
  NSString* now = xenith::TvInUse() ? @"Xenith is on the TV." : xenith::TvFound() ? @"A TV is connected and shows the phone." : @"No TV is connected.";
  RoomCard* card = [[RoomCard alloc] initWithSymbol:xenith::TvInUse() ? @"tv.fill" : @"tv" color:self.color title:now
      line:@"Games fill the TV and this phone becomes the controller, with Menu and Dim where the picture was." value:nil action:nil];
  [self cards:@[ card ]];

  [self heading:@"When a TV Is Connected"];
  [self choices:@[ @"Ask", @"Play on TV", @"Mirror" ] symbols:@[ @"questionmark.circle", @"tv.fill", @"rectangle.on.rectangle" ]
         chosen:NSInteger(xenith::TvChoice()) action:^(NSInteger index) {
           xenith::SetTvChoice(TvUse(index));
           [weakSelf rebuild];
         }];
  [self text:@"Mirror shows on the TV what the phone shows, as every app does."];

  [self heading:@"Picture"];
  [self choices:@[ @"Fit", @"Fill" ] symbols:@[ @"rectangle.center.inset.filled", @"rectangle.fill" ] chosen:xenith::TvFill() action:^(NSInteger index) {
    xenith::SetTvFill(index == 1);
    [weakSelf rebuild];
  }];
  [self text:@"Fit keeps the game’s own shape. Fill stretches it to the edges. PlayStation 2 games keep the shape set in ARMSX2’s settings."];

  [self heading:@"Edges"];
  NSArray<NSNumber*>* const edges = @[ @0, @2, @4, @6 ];
  const NSUInteger chosen = [edges indexOfObject:@(xenith::TvEdges())];
  [self choices:@[ @"Full", @"2 %", @"4 %", @"6 %" ] symbols:@[ @"square", @"square.dashed", @"square.dashed.inset.filled", @"square.inset.filled" ]
         chosen:chosen == NSNotFound ? 0 : NSInteger(chosen) action:^(NSInteger index) {
           xenith::SetTvEdges(edges[NSUInteger(index)].integerValue);
           [weakSelf rebuild];
         }];
  [self text:@"For a TV that cuts off the edges of the picture. A green frame shows them on the TV for a moment."];
  [self howTo];
}

- (void)howTo {
  [self heading:@"How to Connect"];
  [self text:@"Without a cable: open Control Center, tap Screen Mirroring and choose the TV. With a cable: a USB-C to HDMI cable or adapter, which "
              "reacts faster. Sound goes to the TV by itself."];
  [self text:@"Some games draw straight to the phone’s screen. While one of them runs the TV shows the phone. Clips are not recorded while the picture is on the TV."];
}
@end
