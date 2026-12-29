#import "app_page.h"
#import "edition.h"

#include <algorithm>
#include <dlfcn.h>
#include <utility>
#import <objc/message.h>
#import <objc/runtime.h>

#import "cloud_games.h"
#import "dialogs.h"
#import "host.h"
#import "play_time.h"
#import "style.h"

// The way back from a page that fills the screen with someone else's controls. A tab halfway down the left
// edge, in the window above the page: the corners belong to the stream's own buttons and, on an open
// iPhone Duo, to iOS. The first tap opens it, the second one leaves, so that a thumb cannot end a game.
@interface LibraryTab : UIButton
// Beside the opened tab of a cloud gaming page: Fit or Fill for the stream (XenithCloudPicture, read by the page).
@property(nonatomic) UIButton* picture;
// Below that: the touch controls (XenithCloudPad), Auto, On or Off.
@property(nonatomic) UIButton* controls;
// The tab's height in the window; beside the picture while a gamepad is drawn below it.
@property(nonatomic) NSLayoutConstraint* height;
@end

@implementation LibraryTab {
  BOOL _wide;
}

@synthesize picture = _picture, controls = _controls, height = _height;

- (instancetype)init {
  self = [super initWithFrame:CGRectZero];
  self.accessibilityLabel = @"Library";
  self.translatesAutoresizingMaskIntoConstraints = NO;
  [self.heightAnchor constraintEqualToConstant:60].active = YES;
  [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
  [self setWide:YES];  // says what it is for a moment
  return self;
}

- (void)setWide:(BOOL)wide {
  _wide = wide;
  UIButtonConfiguration* look = [UIButtonConfiguration filledButtonConfiguration];
  look.image = [UIImage systemImageNamed:@"chevron.left"
                       withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightBold]];
  look.title = wide ? @"Library" : nil;
  look.imagePadding = 6;
  look.contentInsets = NSDirectionalEdgeInsetsMake(0, 12, 0, wide ? 16 : 12);
  look.baseBackgroundColor = wide ? style::Accent() : [UIColor colorWithWhite:0.08 alpha:0.7];
  look.baseForegroundColor = wide ? style::Ink() : UIColor.whiteColor;
  look.background.cornerRadius = 14;
  look.cornerStyle = UIButtonConfigurationCornerStyleFixed;
  self.configuration = look;
  _picture.hidden = _controls.hidden = !wide;
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  if (wide) {
    [self performSelector:@selector(narrow) withObject:nil afterDelay:4];
  }
}

- (void)narrow {
  [self setWide:NO];
}

static NSInteger Choice(NSString* key) {
  return std::clamp<NSInteger>([NSUserDefaults.standardUserDefaults integerForKey:key], 0, 2);
}

- (UIButton*)below:(UIView*)view in:(UIView*)window action:(SEL)action {
  UIButton* button = [UIButton buttonWithType:UIButtonTypeSystem];
  button.translatesAutoresizingMaskIntoConstraints = NO;
  [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
  [window addSubview:button];
  [NSLayoutConstraint activateConstraints:@[
    [button.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
    [button.topAnchor constraintEqualToAnchor:view.bottomAnchor constant:8],
    [button.heightAnchor constraintEqualToConstant:44],
  ]];
  return button;
}

- (void)addPictureTo:(UIView*)window {
  _picture = [self below:self in:window action:@selector(pictureTapped)];
  _controls = [self below:_picture in:window action:@selector(controlsTapped)];
  [self showPicture];
  _picture.hidden = _controls.hidden = !_wide;
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(padMoved:) name:@"XenithCloudPadLayout" object:nil];
}

- (void)padMoved:(NSNotification*)note {
  const CGFloat middle = [note.object doubleValue];  // of the picture above a drawn gamepad, else below 0
  // With the two buttons below it, all of them are beside that picture.
  const CGFloat height = middle < 0 ? -20 : middle - 52 - self.window.bounds.size.height / 2;
  if (_height.constant != height) {
    _height.constant = height;
  }
}

- (void)removeFromSuperview {
  [NSNotificationCenter.defaultCenter removeObserver:self];
  [_picture removeFromSuperview];
  [_controls removeFromSuperview];
  [super removeFromSuperview];
}

- (void)show:(NSString*)title symbol:(NSString*)symbol on:(UIButton*)button {
  UIButtonConfiguration* look = [UIButtonConfiguration filledButtonConfiguration];
  look.image = [UIImage systemImageNamed:symbol
                       withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightBold]];
  look.title = title;
  look.imagePadding = 6;
  look.contentInsets = NSDirectionalEdgeInsetsMake(0, 12, 0, 14);
  look.baseBackgroundColor = [UIColor colorWithWhite:0.08 alpha:0.8];
  look.baseForegroundColor = UIColor.whiteColor;
  look.background.cornerRadius = 12;
  look.cornerStyle = UIButtonConfigurationCornerStyleFixed;
  button.configuration = look;
}

- (void)showPicture {
  // The choice now; a tap goes on to the next one.
  static NSArray<NSString*>* const names = @[ @"Fit", @"Fill", @"Zoom" ];
  static NSArray<NSString*>* const symbols = @[ @"rectangle", @"arrow.left.and.right", @"plus.magnifyingglass" ];
  static NSArray<NSString*>* const pads = @[ @"Auto", @"On", @"Off" ];
  const NSInteger now = Choice(@"XenithCloudPicture"), pad = Choice(@"XenithCloudPad");
  [self show:names[now] symbol:symbols[now] on:_picture];
  _picture.accessibilityLabel = [NSString stringWithFormat:@"Picture: %@", names[now]];
  [self show:pads[pad] symbol:@"gamecontroller" on:_controls];
  _controls.accessibilityLabel = [NSString stringWithFormat:@"Touch controls: %@", pads[pad]];
}

- (void)next:(NSString*)key {
  const NSInteger now = (Choice(key) + 1) % 3;
  [NSUserDefaults.standardUserDefaults setInteger:now forKey:key];
  xenith::Log("library tab: " + std::string(key.UTF8String) + " " + std::to_string(now));
  [self showPicture];
  [self setWide:YES];  // stays open a while longer
}

- (void)pictureTapped {
  [self next:@"XenithCloudPicture"];
}

- (void)controlsTapped {
  [self next:@"XenithCloudPad"];
}

- (void)tapped {
  xenith::Log(_wide ? "library tab: leave" : "library tab: opened");
  if (_wide) {
    CloseApp();
  } else {
    [self setWide:YES];
  }
}
@end

namespace {

LibraryTab* g_tab = nil;

bool g_open = false;
std::string g_name;  // Game::app of the open one
void (^g_close)(void) = nil;
unsigned long (*g_orientations)() = nullptr;  // what the open app or Switch game allows, when it has a say

UIInterfaceOrientationMask Orientations(id, SEL, UIApplication*, UIWindow*) {
  return g_orientations ? g_orientations() : UIInterfaceOrientationMaskAllButUpsideDown;
}

// iOS asks the app delegate, whose class is SDL's and has no answer of its own. iOS notes what a delegate
// can answer when the app starts, so this has to come before that.
__attribute__((constructor)) void AnswerForOrientations() {
#if !XENITH_NATIVE
  Class delegate = objc_getClass("XenithApp");
#else
  Class delegate = objc_getClass("SDLUIKitDelegate");
#endif
  if (delegate) {
    class_addMethod(delegate, @selector(application:supportedInterfaceOrientationsForWindow:),
                    reinterpret_cast<IMP>(Orientations), "Q@:@@");
  }
}

}  // namespace

bool AppIsOpen() { return g_open; }
std::string OpenAppName() { return g_open ? g_name : ""; }

void SetAppOrientations(unsigned long (*orientations)()) { g_orientations = orientations; }

void CloseApp() {
  void (^close)(void) = g_close;
  g_close = nil;  // a second tap while the page goes away does nothing
  if (close) {
    close();
  }
}

namespace {

// iOS has no public way to open another app that declares no URL scheme. LSApplicationWorkspace, the system's own
// app launcher, does it by bundle ID; a personal build may use it. Failing that, a shortcut in the Shortcuts app
// named "Open <title>" (one Open App step) does it.
bool OpenByBundle(NSString* bundle) {
  Class workspace = NSClassFromString(@"LSApplicationWorkspace");
  SEL shared = NSSelectorFromString(@"defaultWorkspace"), open = NSSelectorFromString(@"openApplicationWithBundleID:");
  if (!workspace || ![workspace respondsToSelector:shared]) {
    return false;
  }
  id launcher = reinterpret_cast<id (*)(id, SEL)>(objc_msgSend)(workspace, shared);
  return [launcher respondsToSelector:open] && reinterpret_cast<BOOL (*)(id, SEL, NSString*)>(objc_msgSend)(launcher, open, bundle);
}

void OpenOtherApp(UIViewController* from, const xenith::Game& app) {
  xenith::NotePlayed(app);
  if (!app.launch.empty() && OpenByBundle(Str(app.launch))) {
    xenith::Log("opened " + app.launch);
    return;
  }
  NSString* name = app.shortcut.empty() ? [NSString stringWithFormat:@"Open %@", Str(app.title)] : Str(app.shortcut);
  NSURLComponents* url = [NSURLComponents componentsWithString:@"shortcuts://run-shortcut"];
  url.queryItems = @[ [NSURLQueryItem queryItemWithName:@"name" value:name] ];
  if (!app.shortcut.empty()) {  // added by its shortcut
    xenith::Log("running shortcut for " + app.id);
    [UIApplication.sharedApplication openURL:url.URL options:@{} completionHandler:nil];
    return;
  }
  xenith::Log("could not open " + app.launch + " directly, asking Shortcuts");
  UIAlertController* ask = [UIAlertController
      alertControllerWithTitle:[NSString stringWithFormat:@"%@ could not be opened directly", Str(app.title)]
                       message:[NSString stringWithFormat:@"Xenith can run a shortcut instead. In the Shortcuts app, make one named "
                                                          @"\u201C%@\u201D with the single action Open App, choosing the game.", name]
                preferredStyle:UIAlertControllerStyleAlert];
  [ask addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [ask addAction:[UIAlertAction actionWithTitle:@"Run Shortcut" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
         [UIApplication.sharedApplication openURL:url.URL options:@{} completionHandler:nil];
       }]];
  [from presentViewController:ask animated:YES completion:nil];
}

}  // namespace

void OpenApp(UIViewController* from, const xenith::Game& app, void (^closed)(void)) {
  if (!app.launch.empty() || !app.shortcut.empty()) {
    OpenOtherApp(from, app);
    return;
  }
  NSString* library = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingFormat:@"/libapp_%s.dylib", app.app.c_str()];
  void* code = dlopen(library.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
  auto* make = code ? reinterpret_cast<void* (*)(void (^)(void))>(dlsym(code, "XenithAppPage")) : nullptr;
  if (!make) {
    const char* reason = dlerror();
    xenith::Log(app.id + " did not load: " + (reason ? reason : "no entry point"));
    ShowText(from, [NSString stringWithFormat:@"%@ could not be opened", Str(app.title)],
             @"It may need a newer version of iOS.");
    return;
  }
  g_open = true;
  g_name = app.app;
  if (auto* start = reinterpret_cast<void (*)(const char*)>(dlsym(code, "XenithAppStart"))) {
    start(xenith::IsCloudGame(app) ? app.file.c_str() : "");
  }
  auto* leaving = reinterpret_cast<void (*)(void (^)(void))>(dlsym(code, "XenithAppLeaving"));
  g_orientations = reinterpret_cast<unsigned long (*)()>(dlsym(code, "XenithAppOrientations"));
  xenith::NotePlayed(app);
  const xenith::Game* service = xenith::IsCloudGame(app) ? xenith::ServiceOf(app) : nullptr;
  xenith::StartPlayClock(service ? *service : app);  // the time counts for the service
  xenith::Log("open " + app.id);
  const std::string name = app.id;
  __weak UIViewController* library_page = from;
  g_close = ^{
    xenith::StopPlayClock();
    [g_tab removeFromSuperview];
    g_tab = nil;
    __block bool gone = false;
    void (^dismiss)(void) = ^{
      if (std::exchange(gone, true)) {
        return;
      }
      [library_page dismissViewControllerAnimated:YES completion:^{
        g_open = false;
        g_orientations = nullptr;
        xenith::Log("closed " + name);
        closed();
      }];
    };
    if (!leaving) {
      dismiss();
      return;
    }
    // The page takes a last picture of its game, if one runs. A page that does not answer is closed all the same.
    leaving(^{ dispatch_async(dispatch_get_main_queue(), dismiss); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 8 / 10), dispatch_get_main_queue(), dismiss);
  };
  UIViewController* page = (__bridge_transfer UIViewController*)make(^{ CloseApp(); });
  page.modalPresentationStyle = UIModalPresentationFullScreen;
  page.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
  const bool needs_tab = app.app != "playstation";  // Remote Play has a toolbar of its own
  const bool cloud = app.console == "cloud";
  [from presentViewController:page animated:YES completion:^{
    UIWindow* window = library_page.view.window ?: page.view.window;
    if (!needs_tab || !g_close || !window) {
      return;
    }
    g_tab = [LibraryTab new];
    [window addSubview:g_tab];
    g_tab.height = [g_tab.centerYAnchor constraintEqualToAnchor:window.centerYAnchor constant:-20];
    [NSLayoutConstraint activateConstraints:@[
      [g_tab.leadingAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.leadingAnchor constant:4],
      g_tab.height,
    ]];
    if (cloud) {
      [g_tab addPictureTo:window];
      [NSNotificationCenter.defaultCenter postNotificationName:@"XenithCloudPadAsk" object:nil];
    }
  }];
}
