#import "welcome.h"

#include <algorithm>
#include <cmath>

#import "consoles.h"
#import "room.h"
#import "style.h"

namespace {

NSString* const kSeen = @"WelcomeSeen";

UILabel* Heading(NSString* text) {
  UILabel* label = [UILabel new];
  label.font = style::Display(30);
  label.adjustsFontForContentSizeCategory = YES;
  label.textColor = UIColor.whiteColor;
  label.numberOfLines = 0;
  label.text = text;
  label.accessibilityTraits |= UIAccessibilityTraitHeader;
  return label;
}

UILabel* Below(NSString* text) {
  UILabel* label = room::Words(17, UIFontWeightRegular, [UIColor colorWithWhite:1 alpha:0.72], 0);
  label.text = text;
  return label;
}

CGFloat High(UILabel* label, CGFloat wide) { return std::ceil([label sizeThatFits:CGSizeMake(wide, CGFLOAT_MAX)].height); }

}  // namespace

namespace xenith {
bool WelcomeSeen() { return [NSUserDefaults.standardUserDefaults boolForKey:kSeen]; }
}

#pragma mark - The consoles going by

@interface ConsoleParade : UIView
@end

@implementation ConsoleParade {
  NSMutableArray<UIView*>* _lines;
  CAGradientLayer* _fade;
  CGSize _made;
}
- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  self.clipsToBounds = YES;
  self.userInteractionEnabled = NO;
  self.accessibilityElementsHidden = YES;
  _lines = [NSMutableArray array];
  _fade = [CAGradientLayer layer];
  _fade.colors = @[ (id)UIColor.clearColor.CGColor, (id)UIColor.blackColor.CGColor, (id)UIColor.blackColor.CGColor, (id)UIColor.clearColor.CGColor ];
  _fade.locations = @[ @0, @0.12, @0.88, @1 ];
  _fade.startPoint = CGPointMake(0, 0.5);
  _fade.endPoint = CGPointMake(1, 0.5);
  self.layer.mask = _fade;
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(move) name:UIApplicationWillEnterForegroundNotification object:nil];
  return self;
}
- (void)didMoveToWindow {
  [super didMoveToWindow];
  [self move];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _fade.frame = self.bounds;
  [CATransaction commit];
  if (CGSizeEqualToSize(_made, self.bounds.size) || self.bounds.size.height < 60) {
    return;
  }
  _made = self.bounds.size;
  for (UIView* line in _lines) {
    [line removeFromSuperview];
  }
  [_lines removeAllObjects];
  std::vector<UIImage*> photos;
  for (const xenith::ConsoleFacts& one : xenith::PlayableConsoles()) {
    if (UIImage* photo = xenith::ConsolePhoto(one.id)) {
      photos.push_back(photo);
    }
  }
  if (photos.empty()) {
    return;
  }
  const int rows = std::clamp(int(_made.height / 120), 1, 3);
  const CGFloat high = std::floor(_made.height / rows), photo_high = std::round(high * 0.72), gap = 30;
  for (int row = 0; row < rows; ++row) {
    UIView* line = [UIView new];
    CGFloat x = 0, once = 0;
    // Twice the same behind each other, so that the end of one is the beginning of the next.
    for (int turn = 0; turn < 8 && (turn < 2 || x < once + _made.width); ++turn) {
      for (size_t i = size_t(row); i < photos.size(); i += size_t(rows)) {
        UIImageView* view = [[UIImageView alloc] initWithImage:photos[i]];
        view.contentMode = UIViewContentModeScaleAspectFit;
        const CGFloat wide = std::min(std::round(photo_high * photos[i].size.width / photos[i].size.height), photo_high * 1.7);
        view.frame = CGRectMake(x, (high - photo_high) / 2, wide, photo_high);
        [line addSubview:view];
        x += wide + gap;
      }
      once = turn == 0 ? x : once;
    }
    line.frame = CGRectMake(0, CGFloat(row) * high, x, high);
    line.tag = NSInteger(once);
    [self addSubview:line];
    [_lines addObject:line];
  }
  [self move];
}
- (void)move {
  if (!self.window || room::Still()) {
    return;
  }
  for (NSUInteger i = 0; i < _lines.count; ++i) {
    CALayer* layer = _lines[i].layer;
    const CGFloat once = CGFloat(_lines[i].tag);
    CABasicAnimation* drift = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
    drift.fromValue = i % 2 ? @(-once) : @0;
    drift.toValue = i % 2 ? @0 : @(-once);
    drift.duration = once / (i % 2 ? 19 : 24);
    drift.repeatCount = HUGE_VALF;
    [layer removeAllAnimations];
    [layer addAnimation:drift forKey:@"drift"];
  }
}
@end

#pragma mark - One console in the grid

@interface ConsoleTile : UIView
- (instancetype)initWithConsole:(const xenith::ConsoleFacts&)console;
@end

@implementation ConsoleTile {
  UIImageView* _photo;
  UILabel *_name, *_line;
}
- (instancetype)initWithConsole:(const xenith::ConsoleFacts&)console {
  self = [super initWithFrame:CGRectZero];
  self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.15];
  self.layer.cornerRadius = 18;
  self.layer.cornerCurve = kCACornerCurveContinuous;
  self.layer.borderWidth = 1;
  self.layer.borderColor = style::Line().CGColor;
  _photo = [[UIImageView alloc] initWithImage:xenith::ConsolePhoto(console.id)];
  _photo.contentMode = UIViewContentModeScaleAspectFit;
  _name = room::Words(14, UIFontWeightSemibold, UIColor.whiteColor);
  _name.text = console.name;
  _line = room::Words(12, UIFontWeightMedium, style::Quiet());
  _line.text = console.year ? [NSString stringWithFormat:@"%@, %d", console.maker, console.year] : console.maker;
  for (UILabel* label in @[ _name, _line ]) {
    label.textAlignment = NSTextAlignmentCenter;
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.6;
  }
  for (UIView* view in @[ _photo, _name, _line ]) {
    view.translatesAutoresizingMaskIntoConstraints = YES;
    [self addSubview:view];
  }
  self.isAccessibilityElement = YES;
  self.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", _name.text, _line.text];
  return self;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
  _photo.frame = CGRectMake(12, 12, w - 24, h - 62);
  _name.frame = CGRectMake(6, h - 44, w - 12, 18);
  _line.frame = CGRectMake(6, h - 26, w - 12, 16);
}
@end

#pragma mark - The pages

// A page of the welcome: a heading and a line, and its pieces below them, or beside them on a wide, low screen.
@interface WelcomeSheet : UIScrollView
@property(nonatomic) UIView* mark;
@property(nonatomic) UILabel *heading, *line;
@property(nonatomic) UIView* art;                  // takes the room that is left
@property(nonatomic) NSArray<RoomCard*>* cards;
@property(nonatomic) NSArray<ConsoleTile*>* tiles;
@property(nonatomic) UIEdgeInsets room;            // the safe area, with the bars of the welcome
@end

@implementation WelcomeSheet {
  CGRect _placed;
}
- (void)setRoom:(UIEdgeInsets)room {
  _room = room;
  _placed = CGRectNull;
  [self setNeedsLayout];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGSize size = self.bounds.size;
  if (CGSizeEqualToSize(_placed.size, size) || size.width < 100) {
    return;
  }
  _placed = CGRectMake(0, 0, size.width, size.height);
  const CGFloat left = _room.left + 24, wide = size.width - left - _room.right - 24, top = _room.top, low = size.height - _room.bottom;
  const bool beside = size.width > size.height * 1.15 && !_tiles;
  CGFloat x = left, w = MIN(wide, 620), y = top + 8;
  if (beside) {
    w = std::floor(wide * 0.42);
  } else {
    x = left + (wide - w) / 2;
  }
  const NSTextAlignment way = beside || _tiles ? NSTextAlignmentNatural : NSTextAlignmentCenter;
  _heading.textAlignment = _line.textAlignment = way;
  if (_tiles) {
    x = left;
    w = wide;
  }
  const CGFloat mark = _mark ? 64 : 0, a = High(_heading, w), b = High(_line, w), words = (_mark ? mark + 16 : 0) + a + 10 + b;
  if (beside) {
    y = MAX(top, top + (low - top - words) / 2);
  } else if (_art) {  // the art above, the words under it
    const CGFloat high = MAX(80, low - top - words - 40);
    _art.frame = CGRectMake(0, top, size.width, high);
    y = top + high + 24;
  } else if (_cards) {
    CGFloat all = words + 26;
    for (RoomCard* card in _cards) {
      all += [card heightFor:w] + 10;
    }
    y = MAX(top + 8, top + (low - top - all) / 2);
  }
  if (_mark) {
    _mark.frame = CGRectMake(way == NSTextAlignmentCenter ? x + (w - mark) / 2 : x, y, mark, mark);
    y += mark + 16;
  }
  _heading.frame = CGRectMake(x, y, w, a);
  _line.frame = CGRectMake(x, y + a + 10, w, b);
  CGFloat end = y + a + 10 + b;
  if (beside) {
    const CGFloat from = x + w + 32, rest = left + wide - from;
    _art.frame = CGRectMake(from, top, size.width - from, low - top);
    CGFloat all = -8;
    for (RoomCard* card in _cards) {
      all += [card heightFor:rest] + 8;
    }
    CGFloat at = MAX(top, top + (low - top - all) / 2);
    for (RoomCard* card in _cards) {
      card.frame = CGRectMake(from, at, rest, [card heightFor:rest]);
      at += card.frame.size.height + 8;
    }
    end = MAX(end, _cards ? at - 8 : 0);
  } else {
    y = end + 26;
    for (RoomCard* card in _cards) {
      card.frame = CGRectMake(x, y, w, [card heightFor:w]);
      y += card.frame.size.height + 10;
      end = y - 10;
    }
  }
  if (_tiles) {
    y = end + 22;
    const CGFloat gap = 10;
    const NSInteger across = MAX(3, NSInteger((wide + gap) / 140));
    const CGFloat each = std::floor((wide - gap * CGFloat(across - 1)) / CGFloat(across)), high = std::round(each * 0.72) + 50;
    for (NSUInteger i = 0; i < _tiles.count; ++i) {
      _tiles[i].frame = CGRectMake(left + CGFloat(NSInteger(i) % across) * (each + gap), y + CGFloat(NSInteger(i) / across) * (high + gap), each, high);
      end = CGRectGetMaxY(_tiles[i].frame);
    }
  }
  self.contentSize = CGSizeMake(size.width, MAX(size.height, end + size.height - low + 12));
}
@end

@interface WelcomePage () <UIScrollViewDelegate>
@end

@implementation WelcomePage {
  void (^_import)(void);
  TrophyLight* _light;
  UIScrollView* _pager;
  NSArray<WelcomeSheet*>* _sheets;
  UIVisualEffectView* _bar;
  UIPageControl* _dots;
  UIButton *_next, *_skip, *_add;
  NSInteger _at;
  CGSize _placed;
}

- (instancetype)initWithImport:(void (^)(void))import {
  self = [super init];
  _import = import;
  self.modalPresentationStyle = UIModalPresentationFullScreen;
  self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  return self;
}

- (WelcomeSheet*)sheet:(NSString*)heading line:(NSString*)line {
  WelcomeSheet* sheet = [WelcomeSheet new];
  sheet.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  sheet.showsVerticalScrollIndicator = NO;
  sheet.heading = Heading(heading);
  sheet.line = Below(line);
  sheet.heading.translatesAutoresizingMaskIntoConstraints = sheet.line.translatesAutoresizingMaskIntoConstraints = YES;
  [sheet addSubview:sheet.heading];
  [sheet addSubview:sheet.line];
  return sheet;
}

- (RoomCard*)card:(NSString*)symbol color:(unsigned)color title:(NSString*)title line:(NSString*)line {
  RoomCard* card = [[RoomCard alloc] initWithSymbol:symbol color:room::Hex(color) title:title line:line value:nil action:nil];
  card.plain = YES;
  card.userInteractionEnabled = NO;
  card.translatesAutoresizingMaskIntoConstraints = YES;
  return card;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  _light = [[TrophyLight alloc] initWithColor:style::Accent()];
  _light.frame = self.view.bounds;
  _light.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:_light];
  _pager = [UIScrollView new];
  _pager.pagingEnabled = YES;
  _pager.showsHorizontalScrollIndicator = NO;
  _pager.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  _pager.delegate = self;
  [self.view addSubview:_pager];

  WelcomeSheet* hello = [self sheet:@"Welcome to Xenith" line:@"The consoles you grew up with, together on your phone."];
  UIImageView* mark = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"mark.png"]];
  mark.contentMode = UIViewContentModeScaleAspectFit;
  hello.mark = mark;
  hello.art = [ConsoleParade new];
  [hello addSubview:hello.art];
  [hello addSubview:mark];

  WelcomeSheet* bring = [self sheet:@"Bring Your Games" line:@"Xenith plays games you own. Tap the plus at the top to add them."];
  bring.cards = @[
    [self card:@"folder.fill" color:0x4C9BFF title:@"From this phone" line:@"Pick discs and cartridges in Files. Xenith finds out which console they are for."],
    [self card:@"externaldrive.fill.badge.wifi" color:0x8BFA1A title:@"From your network" line:@"Browse a drive or computer at home and download what you want to play."],
    [self card:@"photo.fill" color:0xFFB23E title:@"Covers found for you" line:@"Box art is looked up as games come in."],
  ];

  WelcomeSheet* play = [self sheet:@"Play Your Way" line:@"Pick up where you left off, on the phone or on the big screen."];
  play.cards = @[
    [self card:@"gamecontroller.fill" color:0x8BFA1A title:@"Touch or controller" line:@"Pick a skin for the buttons, or connect a controller."],
    [self card:@"tv.fill" color:0x4C9BFF title:@"On the TV" line:@"Use AirPlay or a cable, and the phone becomes the controller."],
    [self card:@"camera.fill" color:0xFF5C7A title:@"Screenshots and clips" line:@"Turn on Capture Button in Settings. Hold a cover to see its Gallery."],
    [self card:@"trophy.fill" color:0xFFB23E title:@"Achievements" line:@"Earn trophies and watch your level grow in Settings."],
  ];

  const auto& consoles = xenith::PlayableConsoles();
  WelcomeSheet* all = [self sheet:@"Everything It Plays"
                             line:[NSString stringWithFormat:@"%zu systems, from living rooms, pockets and arcades.", consoles.size()]];
  NSMutableArray<ConsoleTile*>* tiles = [NSMutableArray array];
  for (const xenith::ConsoleFacts& one : consoles) {
    ConsoleTile* tile = [[ConsoleTile alloc] initWithConsole:one];
    [tiles addObject:tile];
    [all addSubview:tile];
  }
  all.tiles = tiles;
  all.alwaysBounceVertical = YES;

  _sheets = @[ hello, bring, play, all ];
  for (WelcomeSheet* sheet in _sheets) {
    for (RoomCard* card in sheet.cards) {
      [sheet addSubview:card];
    }
    [_pager addSubview:sheet];
  }

  __weak WelcomePage* weakSelf = self;
  _bar = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
  [self.view addSubview:_bar];
  _dots = [UIPageControl new];
  _dots.numberOfPages = NSInteger(_sheets.count);
  _dots.currentPageIndicatorTintColor = style::Accent();
  [_dots addAction:[UIAction actionWithHandler:^(UIAction*) {
    if (WelcomePage* page = weakSelf) {
      [page go:page->_dots.currentPage];
    }
  }] forControlEvents:UIControlEventValueChanged];
  _next = style::Button(@"Next", nil, true, ^{ [weakSelf forward]; });
  _add = style::Button(@"Add a Game", @"plus", false, ^{ [weakSelf leave:YES]; });
  _skip = style::Button(@"Skip", nil, false, ^{ [weakSelf leave:NO]; });
  for (UIView* view in @[ _dots, _add, _next, _skip ]) {
    view.translatesAutoresizingMaskIntoConstraints = YES;
    [self.view addSubview:view];
  }
  [self showButtons];
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  const CGSize size = self.view.bounds.size;
  UIEdgeInsets safe = self.view.safeAreaInsets;
  const CGFloat corner = safe.right;
  if (size.height > size.width) {
    safe.left = safe.right = 0;  // the Duo's front keeps a margin on one side only, which would push everything off the middle
  }
  const CGFloat bar = 68 + safe.bottom, top = MAX(safe.top, 12);
  const CGFloat side = 24;
  const bool lying = size.width > size.height;
  _bar.frame = CGRectMake(0, size.height - bar, size.width, bar);
  const CGFloat y = size.height - bar + 10, right = size.width - safe.right - side;
  const CGFloat next = MAX(120, style::ButtonWidth(@"Start Playing", false));
  _next.frame = CGRectMake(right - next, y, next, 48);
  const CGFloat add = style::ButtonWidth(@"Add a Game", true);
  _add.frame = CGRectMake(safe.left + side, y, add, 48);
  const CGSize dots = [_dots sizeForNumberOfPages:_dots.numberOfPages];
  _dots.frame = CGRectMake(safe.left + side - 12, y, dots.width + 24, 48);
  const CGFloat skip = style::ButtonWidth(@"Skip", false);
  _skip.frame = lying ? CGRectMake(right - next - 12 - skip, y, skip, 48)  // no line of its own on a low screen
                      : CGRectMake(size.width - corner - side - skip, top, skip, 40);
  if (!CGSizeEqualToSize(_placed, size)) {  // turned or unfolded: the same page stays
    _placed = size;
    _pager.frame = self.view.bounds;
    _pager.contentSize = CGSizeMake(size.width * CGFloat(_sheets.count), size.height);
    _pager.contentOffset = CGPointMake(size.width * CGFloat(_at), 0);
  }
  for (NSUInteger i = 0; i < _sheets.count; ++i) {
    _sheets[i].frame = CGRectMake(size.width * CGFloat(i), 0, size.width, size.height);
    _sheets[i].room = UIEdgeInsetsMake(lying ? top : top + 48, safe.left, bar + 8, safe.right);
  }
}

#if XENITH_PREVIEW
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if ([NSProcessInfo.processInfo.arguments containsObject:@"--lying"]) {
    [self.view.window.windowScene
        requestGeometryUpdateWithPreferences:[[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:UIInterfaceOrientationMaskLandscapeRight]
                                errorHandler:nil];
  }
}
#endif

- (void)showButtons {
  const bool last = _at + 1 == NSInteger(_sheets.count);
  _dots.currentPage = _at;
  UIButtonConfiguration* look = _next.configuration;
  look.title = last ? @"Start Playing" : @"Next";
  look.contentInsets = NSDirectionalEdgeInsetsMake(11, 12, 11, 12);
  _next.configuration = look;
  _skip.hidden = last;
  _add.hidden = !last;
  _dots.hidden = last;
}

- (void)go:(NSInteger)page {
  _at = std::clamp<NSInteger>(page, 0, NSInteger(_sheets.count) - 1);
  [_pager setContentOffset:CGPointMake(_pager.bounds.size.width * CGFloat(_at), 0) animated:!room::Still()];
  [self showButtons];
  UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, _sheets[NSUInteger(_at)].heading);
}

- (void)forward {
  _at + 1 == NSInteger(_sheets.count) ? [self leave:NO] : [self go:_at + 1];
}

- (void)leave:(BOOL)import {
  if (self.beingDismissed) {
    return;
  }
  [NSUserDefaults.standardUserDefaults setBool:YES forKey:kSeen];
  void (^then)(void) = import ? _import : (void (^)(void))nil;
  [self.presentingViewController dismissViewControllerAnimated:YES completion:then];
}

- (void)scrollViewDidScroll:(UIScrollView*)scroll {
  if ((scroll.dragging || scroll.decelerating) && scroll.bounds.size.width > 0) {
    const NSInteger at = std::clamp<NSInteger>(NSInteger(std::lround(scroll.contentOffset.x / scroll.bounds.size.width)), 0, NSInteger(_sheets.count) - 1);
    if (at != _at) {
      _at = at;
      [self showButtons];
    }
  }
}

- (void)press:(PadButton)button {
  WelcomeSheet* sheet = _sheets[NSUInteger(_at)];
  switch (button) {
    case PadA:
      [self forward];
      break;
    case PadRight:
      if (_at + 1 < NSInteger(_sheets.count)) {
        [self go:_at + 1];
      }
      break;
    case PadLeft:
    case PadB:
      if (_at > 0) {
        [self go:_at - 1];
      }
      break;
    case PadUp:
    case PadDown: {
      const CGFloat most = MAX(0, sheet.contentSize.height - sheet.bounds.size.height);
      [sheet setContentOffset:CGPointMake(0, std::clamp<CGFloat>(sheet.contentOffset.y + (button == PadDown ? 260 : -260), 0, most)) animated:YES];
      break;
    }
    case PadMenu:
      [self leave:NO];
      break;
    default:
      break;
  }
}
- (void)showFocus {
}
- (void)reload {
}
- (BOOL)prefersStatusBarHidden {
  return YES;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
  return UIInterfaceOrientationMaskAllButUpsideDown;
}
@end
