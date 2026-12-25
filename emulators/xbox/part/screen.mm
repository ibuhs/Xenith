// The game's screen: picture, controls, frame counter, menu. Also the ground for the settings over the library.
#import <QuartzCore/CAMetalLayer.h>

#include <cmath>

#import "xbox.h"

using namespace xbox;

@interface XboxPicture : UIView
@end
@implementation XboxPicture
+ (Class)layerClass { return CAMetalLayer.class; }
@end

@implementation XboxScreen {
  XboxPicture* _picture;
  UIImageView* _plain;  // what the console draws without its graphics chip
  XboxTouch* _touch;
  UILabel* _fps;
  UILabel* _said;
  XboxMenu* _menu;
  CADisplayLink* _link;
  CFTimeInterval _counted;
  int _ports;  // how many controllers the console was told of
  BOOL _playing;
}

- (CAMetalLayer*)layer {
  [self loadViewIfNeeded];
  return (CAMetalLayer*)_picture.layer;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  if (_page) {
    self.view.backgroundColor = UIColor.clearColor;
    return;
  }
  self.view.backgroundColor = UIColor.blackColor;
  _picture = [XboxPicture new];
  _picture.userInteractionEnabled = NO;
  _picture.layer.opaque = YES;
  _picture.backgroundColor = UIColor.blackColor;
  [self.view addSubview:_picture];
  _plain = [UIImageView new];
  _plain.backgroundColor = UIColor.blackColor;
  _plain.clipsToBounds = YES;
  _plain.hidden = YES;
  _plain.isAccessibilityElement = YES;
  _plain.accessibilityLabel = @"The console's own picture";
  [self.view addSubview:_plain];
  _touch = [[XboxTouch alloc] initWithFrame:CGRectZero];
  __weak XboxScreen* weakSelf = self;
  _touch.menu = ^{ [weakSelf openMenu]; };
  [self.view addSubview:_touch];
  _fps = [UILabel new];
  _fps.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightSemibold];
  _fps.textColor = UIColor.whiteColor;
  _fps.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
  _fps.textAlignment = NSTextAlignmentCenter;
  _fps.layer.cornerRadius = 6;
  _fps.clipsToBounds = YES;
  _fps.hidden = YES;
  [self.view addSubview:_fps];
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (_page && !_menu) {
    __weak XboxScreen* weakSelf = self;
    [self showMenu:_page closed:^{
      XboxScreen* screen = weakSelf;
      [screen stopLink];
      if (screen.closed) {
        screen.closed();
      }
    }];
  }
  if (!_link) {
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  }
}

- (void)stopLink {
  [_link invalidate];  // which keeps this screen
  _link = nil;
}

- (BOOL)prefersStatusBarHidden { return !_page; }
- (BOOL)prefersHomeIndicatorAutoHidden { return !_page; }
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return _page ? UIRectEdgeNone : UIRectEdgeAll; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  const CGRect all = self.view.bounds;
  _menu.frame = all;
  if (_page) {
    return;
  }
  const CGSize size = all.size;
  const UIEdgeInsets safe = self.view.safeAreaInsets;
  const bool upright = size.height > size.width;
  CGRect picture = all;
  if (upright) {
    // The case begins in the middle, or on a phone much taller than wide right below a wide picture (XenithUprightHalf).
    const CGFloat half = size.height < size.width * 1.7 ? std::round(size.height / 2) : std::round(safe.top + size.width * 9 / 16 + 24);
    picture = CGRectMake(0, safe.top, size.width, half - safe.top);
    _touch.frame = CGRectMake(0, half, size.width, size.height - half);
  } else {
    _touch.frame = all;
  }
  if (_touch.upright != upright) {
    _touch.upright = upright;
  }
  _touch.safe = upright ? UIEdgeInsetsMake(0, 0, safe.bottom, 0) : safe;
  _picture.frame = picture;
  _picture.layer.contentsScale = self.view.window.windowScene.screen.nativeScale ?: 3;
  _plain.frame = picture;
  _fps.frame = CGRectMake(picture.origin.x + (upright ? 8 : std::max<CGFloat>(safe.left, 10)), picture.origin.y + (upright ? 6 : 8), 96, 20);
  if (!upright) {  // beside the keys in the corner
    _fps.center = CGPointMake(size.width / 2, _fps.center.y);
  }
  [self placeSaid];
}

- (void)playing:(BOOL)on {
  _playing = on;
  if (on) {
    __weak XboxScreen* weakSelf = self;
    _ports = -1;
    g_plain = ^(UIImage* picture) { [weakSelf showPlain:picture]; };
    g_rumble = ^(int port, float weak, float strong) { Rumble(port, weak, strong); };
    [self tick];
  } else {
    g_plain = nil;
    g_rumble = nil;
    StopRumble();
    [self closeMenu];
    [self stopLink];
  }
}

- (void)showPlain:(UIImage*)picture {
  _plain.hidden = picture == nil;
  _plain.image = picture;
  [self scaling];
}

- (BOOL)showsPlain { return !_plain.hidden; }

- (void)scaling {
  const NSInteger mode = Choice(@"XenithPicture");
  _plain.contentMode = mode == 1 ? UIViewContentModeScaleToFill : mode == 2 ? UIViewContentModeScaleAspectFill : UIViewContentModeScaleAspectFit;
}

// Once per picture of the phone's: the controllers.
- (void)tick {
  const Pads pads = ReadPads();
  if (_menu) {
    [_menu pads:pads];
    return;
  }
  if (_page || !_playing) {
    return;
  }
  if (pads.menu) {
    [self openMenu];
    return;
  }
  const bool touch = _touch.upright || pads.count == 0;
  _touch.hidden = !touch;
  // The first port has a controller always: the screen's.
  XboxPad first = pads.pads[0];
  if (touch) {
    const XboxPad own = [_touch pad];
    first.buttons |= own.buttons;
    first.left_trigger = std::max(first.left_trigger, own.left_trigger);
    first.right_trigger = std::max(first.right_trigger, own.right_trigger);
    const auto add = [](int16_t& to, int16_t from) { to = std::abs(from) > std::abs(to) ? from : to; };
    add(first.left_x, own.left_x), add(first.left_y, own.left_y), add(first.right_x, own.right_x), add(first.right_y, own.right_y);
  }
  ConsolePad(0, &first);
  for (int i = 1; i < 4; ++i) {
    if (i < pads.count) {
      ConsolePad(i, &pads.pads[i]);
    } else if (i < _ports || _ports < 0) {
      ConsolePad(i, nullptr);
    }
  }
  _ports = std::max(1, pads.count);

  const CFTimeInterval now = CACurrentMediaTime();
  _fps.hidden = !Choice(@"FPS");
  if (!_fps.hidden && now - _counted > 0.5) {
    _counted = now;
    float shown = 0, made = 0;
    ConsoleRate(&shown, &made);
    _fps.text = [NSString stringWithFormat:@"%.0f FPS", double(made > 0 ? made : shown)];
  }
}

- (void)showMenu:(XboxPage*)page closed:(void (^)(void))closed {
  _menu = [[XboxMenu alloc] initWithPage:page closed:closed];
  _menu.frame = self.view.bounds;
  _menu.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:_menu];
  if (!UIAccessibilityIsReduceMotionEnabled()) {
    _menu.alpha = 0;
    [UIView animateWithDuration:0.15 animations:^{ self->_menu.alpha = 1; }];
  }
  UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, _menu);
}

- (void)openMenu {
  if (_menu || !_playing) {
    return;
  }
  [_touch letGo];
  const XboxPad nothing = {};
  for (int i = 0; i < std::max(1, _ports); ++i) {
    ConsolePad(i, &nothing);
  }
  StopRumble();
  SetSound(false);
  PauseConsole(true, false);
  __weak XboxScreen* weakSelf = self;
  XboxMenu* (^menu)(void) = ^XboxMenu* {
    XboxScreen* screen = weakSelf;
    return screen ? screen->_menu : nil;
  };
  void (^changed)(void) = ^{
    ConsolePicture(int(Choice(@"XenithPicture")));
    ConsoleScale(int(Choice(@"Scale")));
    [weakSelf scaling];
  };
  NSArray<XboxRow*>* (^own)(XboxMenu * (^)(void)) = _menuRows;
  [self showMenu:[XboxPage title:self.title ?: @"Xbox" rows:^{
    NSMutableArray<XboxRow*>* rows = [NSMutableArray array];
    [rows addObject:[XboxRow title:@"Resume" symbol:@"play.fill" value:nil action:^{ [menu() close]; }]];
    if (own) {
      [rows addObjectsFromArray:own(menu)];
    }
    [rows addObject:[XboxRow title:@"Settings" symbol:@"slider.horizontal.3" value:nil action:^{
      [menu() push:[XboxPage title:@"Settings" rows:^{ return [PictureRows(menu, changed) arrayByAddingObjectsFromArray:ConsoleRows(menu)]; }]];
    }]];
    [rows addObject:[XboxRow title:@"Quit to Library" symbol:@"xmark.circle" value:nil action:^{
      XboxScreen* screen = weakSelf;
      if (screen.quit) {
        screen.quit();
      }
    }]];
    return rows;
  }] closed:^{
    XboxScreen* screen = weakSelf;
    if (!screen) {
      return;
    }
    [screen->_menu removeFromSuperview];
    screen->_menu = nil;
    if (screen->_playing && ConsoleRuns()) {
      PauseConsole(false, false);
      SetSound(true);
    }
  }];
}

- (XboxMenu*)menu { return _menu; }

- (void)resume {
  if (_playing && !_menu) {
    PauseConsole(false, false);
    SetSound(true);
  }
}

- (void)closeMenu {
  [_menu removeFromSuperview];
  _menu = nil;
}

- (void)placeSaid {
  if (_said) {
    const CGFloat width = std::min<CGFloat>(self.view.bounds.size.width - 40, 420);
    const CGSize fits = [_said sizeThatFits:CGSizeMake(width - 28, 200)];
    _said.frame = CGRectIntegral(CGRectMake((self.view.bounds.size.width - fits.width - 28) / 2, self.view.safeAreaInsets.top + 34, fits.width + 28, fits.height + 16));
  }
}

- (void)say:(NSString*)text {
  [_said removeFromSuperview];
  UILabel* label = _said = [UILabel new];
  label.text = text;
  label.numberOfLines = 0;
  label.textAlignment = NSTextAlignmentCenter;
  label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
  label.textColor = UIColor.whiteColor;
  label.backgroundColor = [UIColor colorWithWhite:0.05 alpha:0.86];
  label.layer.cornerRadius = 14;
  label.clipsToBounds = YES;
  [self.view addSubview:label];
  [self placeSaid];
  UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);
  __weak XboxScreen* weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    [label removeFromSuperview];
    XboxScreen* screen = weakSelf;
    if (screen && screen->_said == label) {
      screen->_said = nil;
    }
  });
}
@end
