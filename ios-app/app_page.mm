#import "app_page.h"

#include <dlfcn.h>
#import <objc/runtime.h>

#import "dialogs.h"
#import "host.h"
#import "play_time.h"
#import "style.h"

// The way back from a page that fills the screen with someone else's controls. A tab halfway down the left
// edge, in the window above the page: the corners belong to the stream's own buttons and, on an open
// iPhone Duo, to iOS. The first tap opens it, the second one leaves, so that a thumb cannot end a game.
@interface LibraryTab : UIButton
@end

@implementation LibraryTab {
  BOOL _wide;
}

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
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  if (wide) {
    [self performSelector:@selector(narrow) withObject:nil afterDelay:4];
  }
}

- (void)narrow {
  [self setWide:NO];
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
void (^g_close)(void) = nil;
unsigned long (*g_orientations)() = nullptr;  // what the open app or Switch game allows, when it has a say

UIInterfaceOrientationMask Orientations(id, SEL, UIApplication*, UIWindow*) {
  return g_orientations ? g_orientations() : UIInterfaceOrientationMaskAllButUpsideDown;
}

// iOS asks the app delegate, whose class is SDL's and has no answer of its own. iOS notes what a delegate
// can answer when the app starts, so this has to come before that.
__attribute__((constructor)) void AnswerForOrientations() {
#if XENITH_PREVIEW
  Class delegate = objc_getClass("PreviewApp");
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

void SetAppOrientations(unsigned long (*orientations)()) { g_orientations = orientations; }

void CloseApp() {
  void (^close)(void) = g_close;
  g_close = nil;  // a second tap while the page goes away does nothing
  if (close) {
    close();
  }
}

void OpenApp(UIViewController* from, const xenith::Game& app, void (^closed)(void)) {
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
  g_orientations = reinterpret_cast<unsigned long (*)()>(dlsym(code, "XenithAppOrientations"));
  xenith::NotePlayed(app);
  xenith::StartPlayClock(app);
  xenith::Log("open " + app.id);
  const std::string name = app.id;
  __weak UIViewController* library_page = from;
  g_close = ^{
    xenith::StopPlayClock();
    [g_tab removeFromSuperview];
    g_tab = nil;
    [library_page dismissViewControllerAnimated:YES completion:^{
      g_open = false;
      g_orientations = nullptr;
      xenith::Log("closed " + name);
      closed();
    }];
  };
  UIViewController* page = (__bridge_transfer UIViewController*)make(^{ CloseApp(); });
  page.modalPresentationStyle = UIModalPresentationFullScreen;
  page.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
  const bool needs_tab = app.app == "xbox";  // the other page has a toolbar of its own
  [from presentViewController:page animated:YES completion:^{
    UIWindow* window = library_page.view.window ?: page.view.window;
    if (!needs_tab || !g_close || !window) {
      return;
    }
    g_tab = [LibraryTab new];
    [window addSubview:g_tab];
    [NSLayoutConstraint activateConstraints:@[
      [g_tab.leadingAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.leadingAnchor constant:4],
      [g_tab.centerYAnchor constraintEqualToAnchor:window.centerYAnchor constant:-20],
    ]];
  }];
}
