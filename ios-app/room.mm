#import "room.h"

#include <algorithm>
#include <cmath>

#import "controller_input.h"
#import "dialogs.h"
#import "style.h"
#import "theme.h"

using xenith::Game;

namespace room {

UIColor* Hex(unsigned value, CGFloat alpha) {
  return [UIColor colorWithRed:(value >> 16 & 255) / 255.0 green:(value >> 8 & 255) / 255.0 blue:(value & 255) / 255.0 alpha:alpha];
}

NSString* Number(NSInteger value) {
  static NSNumberFormatter* const format = [] {
    NSNumberFormatter* made = [NSNumberFormatter new];
    made.numberStyle = NSNumberFormatterDecimalStyle;
    return made;
  }();
  return [format stringFromNumber:@(value)];
}

bool Still() { return UIAccessibilityIsReduceMotionEnabled(); }

void Shade(CGContextRef to, UIBezierPath* path, NSArray<UIColor*>* colors, CGPoint from, CGPoint until) {
  CGContextSaveGState(to);
  [path addClip];
  NSMutableArray* plain = [NSMutableArray array];
  for (UIColor* color in colors) {
    [plain addObject:(id)color.CGColor];
  }
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)plain, nullptr);
  CGContextDrawLinearGradient(to, gradient, from, until, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
  CGGradientRelease(gradient);
  CGColorSpaceRelease(space);
  CGContextRestoreGState(to);
}

void Centered(UIImage* image, CGRect r) {
  const CGFloat k = MIN(r.size.width / image.size.width, r.size.height / image.size.height);
  const CGSize size = CGSizeMake(image.size.width * k, image.size.height * k);
  [image drawInRect:CGRectMake(CGRectGetMidX(r) - size.width / 2, CGRectGetMidY(r) - size.height / 2, size.width, size.height)];
}

void Glow(CALayer* layer, UIColor* color, CGFloat radius, float strength) {
  layer.shadowColor = color.CGColor;
  layer.shadowRadius = radius;
  layer.shadowOpacity = strength;
  layer.shadowOffset = CGSizeZero;
}

UIButton* CloseButton(void (^action)(void)) {
  UIButtonConfiguration* look = [UIButtonConfiguration plainButtonConfiguration];
  look.image = [UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightBold]];
  look.baseForegroundColor = UIColor.whiteColor;
  look.background.visualEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
  look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
  look.contentInsets = NSDirectionalEdgeInsetsZero;
  UIButton* button = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction*) { action(); }]];
  button.accessibilityLabel = @"Close";
  return button;
}

UILabel* Words(CGFloat size, UIFontWeight weight, UIColor* color, NSInteger lines) {
  UILabel* label = style::Label(style::Text(size, weight), color, lines);
  label.translatesAutoresizingMaskIntoConstraints = YES;
  return label;
}

UIColor* Lighter(UIColor* color, CGFloat by) {
  CGFloat r = 0, g = 0, b = 0, a = 0;
  [color getRed:&r green:&g blue:&b alpha:&a];
  return [UIColor colorWithRed:r + (1 - r) * by green:g + (1 - g) * by blue:b + (1 - b) * by alpha:a];
}

UIImage* Plate(NSString* symbol, UIColor* color, CGFloat side) {
  static NSCache<NSString*, UIImage*>* const kept = [NSCache new];
  NSString* key = [NSString stringWithFormat:@"%@ %@ %.0f", symbol, color, side];
  if (UIImage* image = [kept objectForKey:key]) {
    return image;
  }
  UIImage* image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext* context) {
    const CGRect all = CGRectMake(0, 0, side, side);
    UIBezierPath* plate = [UIBezierPath bezierPathWithRoundedRect:all cornerRadius:side * 0.3];
    CGFloat h = 0, s = 0, b = 0, a = 0;
    [color getHue:&h saturation:&s brightness:&b alpha:&a];
    UIColor* deep = [UIColor colorWithHue:h saturation:MIN(1, s * 1.1) brightness:b * 0.42 alpha:1];
    Shade(context.CGContext, plate, @[ color, deep ], CGPointMake(side * 0.15, 0), CGPointMake(side * 0.85, side * 1.1));
    UIBezierPath* edge = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(all, 0.75, 0.75) cornerRadius:side * 0.29];
    edge.lineWidth = 1.5;
    [[UIColor colorWithWhite:1 alpha:0.28] setStroke];
    [edge stroke];
    UIImage* sign = [UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:side * 0.5 weight:UIImageSymbolWeightBold]];
    const CGRect r = CGRectInset(all, side * 0.24, side * 0.24);
    Centered([sign imageWithTintColor:[UIColor colorWithWhite:0 alpha:0.35] renderingMode:UIImageRenderingModeAlwaysOriginal], CGRectOffset(r, 0, side * 0.03));
    Centered([sign imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal], r);
  }];
  [kept setObject:image forKey:key];
  return image;
}

NSString* Ago(double when) {
  static NSRelativeDateTimeFormatter* const format = [NSRelativeDateTimeFormatter new];
  return NSDate.date.timeIntervalSince1970 - when < 60 ? @"just now"
      : [format localizedStringForDate:[NSDate dateWithTimeIntervalSince1970:when] relativeToDate:NSDate.date];
}

}  // namespace room

using namespace room;

// ---- Ring and light ---

// A ring that fills, with room for something in its middle.
@implementation TrophyRing {
  CAShapeLayer *_track, *_line;
  CAGradientLayer* _paint;
}
- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  self.userInteractionEnabled = NO;
  _thickness = 6;
  _track = [CAShapeLayer layer];
  _line = [CAShapeLayer layer];
  _paint = [CAGradientLayer layer];
  _paint.type = kCAGradientLayerConic;
  _paint.startPoint = CGPointMake(0.5, 0.5);
  _paint.endPoint = CGPointMake(0.5, 0);
  _paint.mask = _line;
  for (CAShapeLayer* layer in @[ _track, _line ]) {
    layer.fillColor = nil;
    layer.lineCap = kCALineCapRound;
    layer.strokeColor = [UIColor colorWithWhite:1 alpha:layer == _track ? 0.1 : 1].CGColor;
  }
  _line.strokeEnd = 0;
  [self.layer addSublayer:_track];
  [self.layer addSublayer:_paint];
  return self;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  UIBezierPath* round = [UIBezierPath bezierPathWithArcCenter:CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds))
                                                       radius:(self.bounds.size.width - _thickness) / 2 startAngle:-M_PI_2 endAngle:M_PI * 1.5 clockwise:YES];
  [CATransaction begin];
  CATransaction.disableActions = YES;
  _paint.frame = self.bounds;
  UIColor* a = _from ?: style::Accent();
  _paint.colors = @[ (id)a.CGColor, (id)(_to ?: a).CGColor, (id)a.CGColor ];
  for (CAShapeLayer* layer in @[ _track, _line ]) {
    layer.path = round.CGPath;
    layer.lineWidth = _thickness;
  }
  [CATransaction commit];
}
- (void)setShare:(CGFloat)share { [self setShare:share animated:NO]; }
- (void)setShare:(CGFloat)share animated:(BOOL)animated {
  _share = share;
  [CATransaction begin];
  CATransaction.disableActions = YES;
  _line.strokeEnd = share;
  _line.hidden = share <= 0;
  [CATransaction commit];
  if (animated && !Still() && share > 0) {
    CABasicAnimation* grow = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
    grow.fromValue = @0;
    grow.toValue = @(share);
    grow.duration = 1.1;
    grow.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.2:0.8:0.2:1];
    [_line addAnimation:grow forKey:@"grow"];
  }
}
@end

// The dark room: slow light in two corners and a little dust in it.
@implementation TrophyLight {
  NSArray<CAGradientLayer*>* _lights;
  CAEmitterLayer* _dust;
}
- (instancetype)initWithColor:(UIColor*)color {
  self = [super initWithFrame:CGRectZero];
  self.userInteractionEnabled = NO;
  self.clipsToBounds = YES;
  self.backgroundColor = xenith::ThemeBase();
  NSMutableArray* lights = [NSMutableArray array];
  NSArray<UIColor*>* const colors = @[ [color colorWithAlphaComponent:0.30], [xenith::ThemeSecond() colorWithAlphaComponent:0.20] ];
  for (UIColor* each in colors) {
    CAGradientLayer* light = [CAGradientLayer layer];
    light.type = kCAGradientLayerRadial;
    light.colors = @[ (id)each.CGColor, (id)[each colorWithAlphaComponent:0].CGColor ];
    light.startPoint = CGPointMake(0.5, 0.5);
    light.endPoint = CGPointMake(1, 1);
    [self.layer addSublayer:light];
    [lights addObject:light];
  }
  _lights = lights;
  xenith::OnTheme(self, ^(TrophyLight* view) {
    for (NSUInteger i = 0; i < colors.count; ++i) {
      view->_lights[i].colors = @[ (id)colors[i].CGColor, (id)[colors[i] colorWithAlphaComponent:0].CGColor ];
    }
  });
  if (!Still()) {
    _dust = [CAEmitterLayer layer];
    _dust.emitterShape = kCAEmitterLayerRectangle;
    CAEmitterCell* cell = [CAEmitterCell emitterCell];
    cell.contents = (id)[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(6, 6)] imageWithActions:^(UIGraphicsImageRendererContext*) {
      [[UIColor colorWithRed:1 green:0.9 blue:0.6 alpha:0.9] setFill];
      [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(1, 1, 4, 4)] fill];
    }].CGImage;
    cell.contentsScale = UIScreen.mainScreen.scale;
    cell.birthRate = 3;
    cell.lifetime = 11;
    cell.velocity = 9;
    cell.velocityRange = 9;
    cell.emissionLongitude = -M_PI_2;
    cell.emissionRange = 1;
    cell.scale = 0.35;
    cell.scaleRange = 0.35;
    cell.color = [UIColor colorWithWhite:1 alpha:0.0].CGColor;
    cell.alphaSpeed = 0.045f;
    _dust.emitterCells = @[ cell ];
    [self.layer addSublayer:_dust];
  }
  return self;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat w = self.bounds.size.width, h = self.bounds.size.height, d = MAX(w, h) * 1.1;
  _lights[0].frame = CGRectMake(-d * 0.35, -d * 0.55, d, d);
  _lights[1].frame = CGRectMake(w - d * 0.5, h - d * 0.45, d, d);
  _dust.frame = self.bounds;
  _dust.emitterPosition = CGPointMake(w / 2, h / 2);
  _dust.emitterSize = self.bounds.size;
}
@end

// ---- Cards and tiles ---

static void Glass(UIView* view, CGFloat round) {
  view.layer.cornerRadius = round;
  view.layer.cornerCurve = kCACornerCurveContinuous;
  view.layer.borderWidth = 1;
}

static void Sink(UIView* view, BOOL down) {
  [UIView animateWithDuration:0.15 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                   animations:^{ view.transform = down ? CGAffineTransformMakeScale(0.97, 0.97) : CGAffineTransformIdentity; } completion:nil];
}

@implementation RoomCard {
  UIImageView *_plate, *_arrow;
  UIView *_track, *_fill;
  UIColor* _color;
  BOOL _acts;
}
- (instancetype)initWithSymbol:(NSString*)symbol color:(UIColor*)color title:(NSString*)title line:(NSString*)line
                         value:(NSString*)value action:(void (^)(void))action {
  self = [super initWithFrame:CGRectZero];
  _color = color;
  _acts = action != nil;
  _progress = -1;
  self.backgroundColor = [color colorWithAlphaComponent:0.10];
  Glass(self, 20);
  self.layer.borderColor = [color colorWithAlphaComponent:0.28].CGColor;
  _plate = [[UIImageView alloc] initWithImage:symbol ? Plate(symbol, color, 44) : nil];
  _plate.contentMode = UIViewContentModeScaleAspectFill;
  _plate.clipsToBounds = YES;
  _plate.layer.cornerRadius = 12;
  _plate.layer.cornerCurve = kCACornerCurveContinuous;
  _title = Words(16, UIFontWeightBold, UIColor.whiteColor, 2);
  _title.text = title;
  _line = Words(13, UIFontWeightMedium, style::Quiet(), 0);
  _line.text = line;
  _value = Words(14, UIFontWeightHeavy, Lighter(color, 0.45));
  _value.text = value;
  _value.textAlignment = NSTextAlignmentRight;
  _arrow = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"
                                                      withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightBold]]];
  _arrow.tintColor = [UIColor colorWithWhite:1 alpha:0.35];
  _arrow.contentMode = UIViewContentModeCenter;
  _track = [UIView new];
  _track.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
  _fill = [UIView new];
  _fill.backgroundColor = color;
  _track.layer.cornerRadius = _fill.layer.cornerRadius = 2.5;
  for (UIView* view in @[ _plate, _title, _line, _value, _arrow, _track, _fill ]) {
    view.userInteractionEnabled = NO;
    [self addSubview:view];
  }
  self.isAccessibilityElement = YES;
  if (action) {
    self.accessibilityTraits = UIAccessibilityTraitButton;
    [self addAction:[UIAction actionWithHandler:^(UIAction*) { action(); }] forControlEvents:UIControlEventTouchUpInside];
  }
  return self;
}
- (NSString*)accessibilityLabel {
  if (NSString* own = super.accessibilityLabel) {
    return own;
  }
  NSMutableArray* parts = [NSMutableArray arrayWithObject:_title.text ?: @""];
  for (UILabel* label in @[ _line, _value ]) {
    if (label.text.length) {
      [parts addObject:label.text];
    }
  }
  return [parts componentsJoinedByString:@", "];
}
- (void)setPicture:(UIImage*)picture { _plate.image = picture; }
- (UIImage*)picture { return _plate.image; }
- (void)setAccessory:(UIView*)accessory {
  [_accessory removeFromSuperview];
  _accessory = accessory;
  if (accessory) {
    [self addSubview:accessory];
    self.isAccessibilityElement = NO;  // it has something of its own to press, next to the card itself
  }
}
- (NSArray*)accessibilityElements {
  if (!_accessory) {
    return nil;
  }
  UIAccessibilityElement* card = [[UIAccessibilityElement alloc] initWithAccessibilityContainer:self];
  card.accessibilityLabel = self.accessibilityLabel;
  card.accessibilityTraits = _acts ? UIAccessibilityTraitButton : UIAccessibilityTraitStaticText;
  card.accessibilityFrameInContainerSpace = CGRectMake(0, 0, CGRectGetMinX(_accessory.frame), self.bounds.size.height);
  return @[ card, _accessory ];
}
- (void)setProgress:(CGFloat)progress {
  _progress = progress;
  [self setNeedsLayout];
}
- (void)setChosen:(BOOL)chosen {
  _chosen = chosen;
  self.layer.borderWidth = chosen ? 3 : 1;
  self.layer.borderColor = chosen ? UIColor.whiteColor.CGColor : [_color colorWithAlphaComponent:0.28].CGColor;
}
- (void)setHighlighted:(BOOL)highlighted {
  [super setHighlighted:highlighted];
  Sink(self, highlighted && _acts);
}
- (CGFloat)end {  // what the text leaves free on its right
  if (_accessory) {
    return _accessory.bounds.size.width + 24;
  }
  const CGFloat value = _value.text.length ? std::ceil([_value sizeThatFits:CGSizeMake(200, 30)].width) + 12 : 0;
  return 14 + value + (_acts && !_plain ? 18 : 0);
}
- (CGFloat)heightFor:(CGFloat)width {
  const CGFloat text = width - 70 - [self end];
  CGFloat h = std::ceil([_title sizeThatFits:CGSizeMake(text, 200)].height);
  if (_line.text.length) {
    h += 2 + std::ceil([_line sizeThatFits:CGSizeMake(text, 400)].height);
  }
  return MAX(68, h + 24 + (_progress >= 0 ? 13 : 0));
}
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat w = self.bounds.size.width, h = self.bounds.size.height, end = [self end], text = w - 70 - end;
  const CGFloat bar = _progress >= 0 ? 13 : 0;
  _plate.frame = CGRectMake(12, MIN((h - 44) / 2, 14), 44, 44);
  const CGFloat a = std::ceil([_title sizeThatFits:CGSizeMake(text, 200)].height);
  const CGFloat b = _line.text.length ? std::ceil([_line sizeThatFits:CGSizeMake(text, 400)].height) : 0;
  const CGFloat top = (h - bar - a - (b ? b + 2 : 0)) / 2;
  _title.frame = CGRectMake(70, top, text, a);
  _line.frame = CGRectMake(70, top + a + 2, text, b);
  _arrow.hidden = !_acts || _plain || _accessory != nil;
  _arrow.frame = CGRectMake(w - 28, 0, 14, h);
  const CGFloat right = w - 14 - (_arrow.hidden ? 0 : 18);
  _value.frame = CGRectMake(70 + text, 0, right - 70 - text, h - bar);
  _accessory.center = CGPointMake(w - 12 - _accessory.bounds.size.width / 2, (h - bar) / 2);
  _track.hidden = _fill.hidden = bar == 0;
  _track.frame = CGRectMake(70, h - 15, w - 70 - 14, 5);
  _fill.frame = CGRectMake(70, h - 15, (w - 84) * std::clamp<CGFloat>(_progress, 0, 1), 5);
}
@end

@implementation RoomTile {
  const Game* _game;
  UIImageView *_cover, *_badgeView;
  UILabel *_title, *_line;
  CAGradientLayer* _shade;
  void (^_load)(void (^)(UIImage*));
  BOOL _seen;
}
- (instancetype)initWithGame:(const Game&)game line:(NSString*)line action:(void (^)(void))action {
  self = [self initWithTitle:Str(game.title) line:line load:nil action:action];
  _game = &game;
  return self;
}
- (instancetype)initWithTitle:(NSString*)title line:(NSString*)line load:(void (^)(void (^)(UIImage*)))load action:(void (^)(void))action {
  self = [super initWithFrame:CGRectZero];
  _load = [load copy];
  self.backgroundColor = Hex(0x131814);
  self.clipsToBounds = YES;
  Glass(self, 20);
  self.layer.borderColor = style::Line().CGColor;
  _cover = [UIImageView new];
  _cover.contentMode = UIViewContentModeScaleAspectFill;
  _cover.clipsToBounds = YES;
  _shade = [CAGradientLayer layer];
  _shade.colors = @[ (id)Hex(0x131814, 0).CGColor, (id)Hex(0x131814, 1).CGColor ];
  _shade.startPoint = CGPointMake(0, 0.35);
  _shade.endPoint = CGPointMake(0, 1);
  [_cover.layer addSublayer:_shade];
  _badgeView = [UIImageView new];
  _badgeView.contentMode = UIViewContentModeScaleAspectFit;
  Glow(_badgeView.layer, UIColor.blackColor, 8, 0.7f);
  _title = Words(15, UIFontWeightBold, UIColor.whiteColor, 2);
  _title.text = title;
  _line = Words(12, UIFontWeightSemibold, style::Quiet());
  _line.text = line;
  _line.adjustsFontSizeToFitWidth = YES;
  _line.minimumScaleFactor = 0.75;
  for (UIView* view in @[ _cover, _badgeView, _title, _line ]) {
    view.userInteractionEnabled = NO;
    [self addSubview:view];
  }
  self.isAccessibilityElement = YES;
  self.accessibilityTraits = UIAccessibilityTraitButton;
  self.accessibilityLabel = line.length ? [NSString stringWithFormat:@"%@, %@", _title.text, line] : _title.text;
  [self addAction:[UIAction actionWithHandler:^(UIAction*) { action(); }] forControlEvents:UIControlEventTouchUpInside];
  return self;
}
- (void)setMenuFor:(UIMenu* (^)(void))menuFor {
  _menuFor = [menuFor copy];
  self.contextMenuInteractionEnabled = menuFor != nil;
}
- (UIContextMenuConfiguration*)contextMenuInteraction:(UIContextMenuInteraction*)interaction configurationForMenuAtLocation:(CGPoint)location {
  UIMenu* (^menu)(void) = _menuFor;
  return !menu ? nil : [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu*(NSArray*) { return menu(); }];
}
- (NSString*)words { return _line.text; }
- (void)setWords:(NSString*)words {
  _line.text = words;
  self.accessibilityLabel = words.length ? [NSString stringWithFormat:@"%@, %@", _title.text, words] : _title.text;
}
- (void)inView:(BOOL)shown {
  if (!_game) {
    if (shown == _seen) {
      return;
    }
    _seen = shown;
    if (!shown) {
      _cover.image = nil;
    } else if (_load) {
      __weak RoomTile* weakSelf = self;
      _load(^(UIImage* picture) {
        if (RoomTile* tile = weakSelf; tile && tile->_seen) {
          tile->_cover.image = picture;
        }
      });
    }
    return;
  }
  if (shown != (_cover.image != nil)) {
    _cover.image = shown ? Cover(*_game) : nil;
  }
}
- (void)setBadge:(UIImage*)badge { _badgeView.image = badge; }
- (UIImage*)badge { return _badgeView.image; }
- (void)setTint:(UIColor*)tint {
  _tint = tint;
  _line.textColor = tint;
}
- (void)setChosen:(BOOL)chosen {
  _chosen = chosen;
  self.layer.borderWidth = chosen ? 3 : 1;
  self.layer.borderColor = chosen ? UIColor.whiteColor.CGColor : style::Line().CGColor;
}
- (void)setHighlighted:(BOOL)highlighted {
  [super setHighlighted:highlighted];
  Sink(self, highlighted);
}
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
  _cover.frame = CGRectMake(0, 0, w, h - 38);
  [CATransaction begin];
  CATransaction.disableActions = YES;
  _shade.frame = _cover.bounds;
  [CATransaction commit];
  _badgeView.frame = CGRectMake(w - 44, 10, 34, 34);
  const CGFloat tall = MIN(40, std::ceil([_title sizeThatFits:CGSizeMake(w - 24, 60)].height));
  _title.frame = CGRectMake(12, h - 30 - tall, w - 24, tall);
  _line.frame = CGRectMake(12, h - 28, w - 24, 17);
}
@end

// ---- The page ---

@implementation RoomPage {
  NSString* _name;
  TrophyLight* _light;
  UIButton* _close;
  UIView* _pieces;
  NSMutableArray<RoomTile*>* _tiles;
  CGFloat _width;
  UIEdgeInsets _safe;
  __weak UIControl* _focus;
}

- (instancetype)initWithTitle:(NSString*)title color:(UIColor*)color {
  self = [super initWithNibName:nil bundle:nil];
  _name = title;
  _color = color;
  self.modalPresentationStyle = UIModalPresentationFullScreen;
  self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  return self;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }
- (BOOL)prefersStatusBarHidden { return YES; }

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.blackColor;
  self.view.tintColor = style::Accent();
  _light = [[TrophyLight alloc] initWithColor:_color];
  [self.view addSubview:_light];
  _scroll = [UIScrollView new];
  _scroll.showsVerticalScrollIndicator = NO;
  _scroll.alwaysBounceVertical = YES;
  _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  _scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
  _scroll.delegate = (id<UIScrollViewDelegate>)self;
  [self.view addSubview:_scroll];
  __weak RoomPage* weakSelf = self;
  _close = CloseButton(^{ [weakSelf back]; });
  [self.view addSubview:_close];
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  _shown = YES;
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  const UIEdgeInsets safe = self.view.safeAreaInsets;
  const CGFloat w = self.view.bounds.size.width;
  _light.frame = _scroll.frame = self.view.bounds;
  _close.frame = CGRectMake(w - MAX(safe.right, 16) - 38, MAX(safe.top, 16) - 2, 38, 38);
  if (_width != w || !UIEdgeInsetsEqualToEdgeInsets(_safe, safe)) {
    _width = w;
    _safe = safe;
    [self rebuild];
  }
  [self showTiles];
}

// Each side by itself: an open Duo has its camera on one of them.
- (CGFloat)side { return MAX(20, _safe.left + 8); }
- (CGFloat)wide { return _width - [self side] - MAX(20, _safe.right + 8); }

- (void)build {}
- (void)back { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)reload { [self rebuild]; }

- (void)rebuild {
  if (_width <= 0) {
    return;
  }
  const CGPoint at = _scroll.contentOffset;
  const NSInteger focused = _focus ? NSInteger([[self controls] indexOfObjectIdenticalTo:_focus]) : -1;
  [_pieces removeFromSuperview];
  _pieces = [[UIView alloc] initWithFrame:CGRectMake(0, 0, _width, 10)];
  [_scroll addSubview:_pieces];
  _tiles = [NSMutableArray array];
  _y = MAX(_safe.top, 16);
  if (_name) {
    UILabel* title = style::Label(style::Display(26), UIColor.whiteColor);
    title.translatesAutoresizingMaskIntoConstraints = YES;
    title.adjustsFontSizeToFitWidth = YES;
    title.minimumScaleFactor = 0.6;
    title.text = _name;
    title.accessibilityTraits |= UIAccessibilityTraitHeader;
    title.frame = CGRectMake([self side], _y, [self wide] - 50, 34);
    [_pieces addSubview:title];
    _y += 50;
  }
  [self build];
  _pieces.frame = CGRectMake(0, 0, _width, _y);
  _scroll.contentSize = CGSizeMake(_width, _y + _safe.bottom + 24);
  const CGFloat most = MAX(0, _scroll.contentSize.height - _scroll.bounds.size.height + _scroll.contentInset.bottom);
  _scroll.contentOffset = CGPointMake(0, std::clamp<CGFloat>(at.y, 0, most));
  [self showTiles];
  NSArray<UIControl*>* controls = [self controls];
  _focus = nil;
  if (focused >= 0 && controls.count) {
    [self focus:controls[NSUInteger(std::min<NSInteger>(focused, NSInteger(controls.count) - 1))] scroll:NO];
  }
}

- (void)scrollViewDidScroll:(UIScrollView*)scroll { [self showTiles]; }

- (void)showTiles {
  const CGRect seen = CGRectInset(_scroll.bounds, 0, -300);
  for (RoomTile* tile in _tiles) {
    [tile inView:CGRectIntersectsRect(seen, tile.frame)];
  }
}

- (void)put:(UIView*)view height:(CGFloat)height gap:(CGFloat)gap {
  view.frame = CGRectMake([self side], _y, [self wide], height);
  [_pieces addSubview:view];
  _y += height + gap;
}

- (void)heading:(NSString*)text {
  _y += 12;
  UILabel* label = style::Label(style::Display(18), UIColor.whiteColor);
  label.translatesAutoresizingMaskIntoConstraints = YES;
  label.adjustsFontSizeToFitWidth = YES;
  label.minimumScaleFactor = 0.7;
  label.text = text;
  label.accessibilityTraits |= UIAccessibilityTraitHeader;
  [self put:label height:26 gap:10];
}

- (UILabel*)text:(NSString*)text {
  UILabel* label = Words(15, UIFontWeightRegular, style::Quiet(), 0);
  label.text = text;
  [self put:label height:std::ceil([label sizeThatFits:CGSizeMake([self wide], 2000)].height) gap:16];
  return label;
}

- (void)cards:(NSArray<RoomCard*>*)cards {
  const CGFloat gap = 10;
  const NSUInteger across = [self wide] > 640 ? 2 : 1;
  const CGFloat each = ([self wide] - gap * CGFloat(across - 1)) / CGFloat(across);
  for (NSUInteger i = 0; i < cards.count; i += across) {
    CGFloat high = 0;
    for (NSUInteger j = i; j < MIN(cards.count, i + across); ++j) {
      high = MAX(high, [cards[j] heightFor:each]);
    }
    for (NSUInteger j = i; j < MIN(cards.count, i + across); ++j) {
      cards[j].frame = CGRectMake([self side] + CGFloat(j - i) * (each + gap), _y, each, high);
      [_pieces addSubview:cards[j]];
    }
    _y += high + gap;
  }
  _y += cards.count ? 8 : 0;
}

- (void)tiles:(NSArray<RoomTile*>*)tiles {
  const NSUInteger across = NSUInteger(MAX(2, NSInteger(([self wide] + 12) / 178)));
  const CGFloat w = std::floor(([self wide] - 12 * CGFloat(across - 1)) / CGFloat(across)), h = std::round(w * 0.92) + 46;
  for (NSUInteger i = 0; i < tiles.count; ++i) {
    tiles[i].frame = CGRectMake([self side] + CGFloat(i % across) * (w + 12), _y + CGFloat(i / across) * (h + 12), w, h);
    [_pieces addSubview:tiles[i]];
  }
  [_tiles addObjectsFromArray:tiles];
  _y += CGFloat((tiles.count + across - 1) / across) * (h + 12) + 8;
}

- (void)buttons:(NSArray<UIButton*>*)buttons {
  CGFloat x = 0;
  for (UIButton* button in buttons) {
    UIButtonConfiguration* look = button.configuration;
    const CGFloat w = MIN([self wide], look.title.length ? style::ButtonWidth(look.title, look.image != nil) + 6 : 48);
    if (x > 0 && x + w > [self wide]) {
      x = 0;
      _y += 56;
    }
    button.translatesAutoresizingMaskIntoConstraints = YES;
    button.frame = CGRectMake([self side] + x, _y, w, 46);
    [_pieces addSubview:button];
    x += w + 10;
  }
  _y += buttons.count ? 46 + 18 : 0;
}

- (void)choices:(NSArray<NSString*>*)names symbols:(NSArray<NSString*>*)symbols chosen:(NSInteger)chosen action:(void (^)(NSInteger))action {
  const CGFloat gap = 8, each = ([self wide] - gap * CGFloat(names.count - 1)) / CGFloat(names.count);
  for (NSUInteger i = 0; i < names.count; ++i) {
    const BOOL lit = NSInteger(i) == chosen;
    RoomCard* box = [[RoomCard alloc] initWithSymbol:nil color:lit ? _color : UIColor.whiteColor title:nil line:nil value:nil action:^{
      [[UISelectionFeedbackGenerator new] selectionChanged];
      action(NSInteger(i));
    }];
    box.plain = YES;
    box.backgroundColor = lit ? [_color colorWithAlphaComponent:0.32] : [UIColor colorWithWhite:1 alpha:0.06];
    box.layer.borderColor = (lit ? [Lighter(_color, 0.3) colorWithAlphaComponent:0.9] : style::Line()).CGColor;
    box.frame = CGRectMake([self side] + CGFloat(i) * (each + gap), _y, each, 74);
    if (lit) {
      Glow(box.layer, _color, 12, 0.5f);
    }
    UIImageView* sign = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbols[i] withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightBold]]];
    sign.tintColor = lit ? UIColor.whiteColor : style::Quiet();
    sign.contentMode = UIViewContentModeCenter;
    sign.frame = CGRectMake(0, 12, each, 26);
    UILabel* name = Words(13, UIFontWeightBold, lit ? UIColor.whiteColor : style::Quiet());
    name.textAlignment = NSTextAlignmentCenter;
    name.adjustsFontSizeToFitWidth = YES;
    name.minimumScaleFactor = 0.7;
    name.text = names[i];
    name.frame = CGRectMake(4, 44, each - 8, 18);
    [box addSubview:sign];
    [box addSubview:name];
    box.accessibilityLabel = names[i];
    box.accessibilityTraits = UIAccessibilityTraitButton | (lit ? UIAccessibilityTraitSelected : 0);
    [_pieces addSubview:box];
  }
  _y += 74 + 16;
}

- (void)figures:(NSArray<NSString*>*)figures names:(NSArray<NSString*>*)names symbols:(NSArray<NSString*>*)symbols
         colors:(NSArray<UIColor*>*)colors action:(void (^)(NSInteger))action {
  UIView* box = [UIView new];
  box.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
  Glass(box, 22);
  box.layer.borderColor = style::Line().CGColor;
  [self put:box height:94 gap:18];
  const CGFloat each = [self wide] / CGFloat(figures.count);
  for (NSUInteger i = 0; i < figures.count; ++i) {
    UIButton* part = [UIButton buttonWithType:UIButtonTypeCustom primaryAction:action ? [UIAction actionWithHandler:^(UIAction*) { action(NSInteger(i)); }] : nil];
    part.userInteractionEnabled = action != nil;
    part.frame = CGRectMake(CGFloat(i) * each, 0, each, 94);
    part.accessibilityLabel = [NSString stringWithFormat:@"%@ %@", figures[i], names[i]];
    UIImageView* sign = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbols[i] withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightBold]]];
    sign.tintColor = colors[i];
    sign.contentMode = UIViewContentModeCenter;
    sign.frame = CGRectMake(0, 11, each, 26);
    Glow(sign.layer, colors[i], 7, 0.6f);
    UILabel* figure = Words(18, UIFontWeightHeavy, UIColor.whiteColor);
    figure.text = figures[i];
    figure.frame = CGRectMake(3, 41, each - 6, 22);
    UILabel* name = Words(11, UIFontWeightSemibold, style::Quiet());
    name.text = names[i];
    name.frame = CGRectMake(3, 65, each - 6, 15);
    for (UILabel* label in @[ figure, name ]) {
      label.textAlignment = NSTextAlignmentCenter;
      label.adjustsFontSizeToFitWidth = YES;
      label.minimumScaleFactor = 0.6;
    }
    for (UIView* view in @[ sign, figure, name ]) {
      view.userInteractionEnabled = NO;
      [part addSubview:view];
    }
    [box addSubview:part];
  }
}

// ---- With a controller: the nearest thing to press in the direction ---

- (NSArray<UIControl*>*)controls {
  NSMutableArray<UIControl*>* found = [NSMutableArray array];
  NSMutableArray<UIView*>* open = [NSMutableArray arrayWithArray:_pieces.subviews ?: @[]];
  while (open.count) {
    UIView* view = open.firstObject;
    [open removeObjectAtIndex:0];
    UIControl* control = [view isKindOfClass:UIControl.class] ? (UIControl*)view : nil;
    if (control && control.enabled && !control.hidden && control.userInteractionEnabled && control.allControlEvents) {
      [found addObject:control];
    }
    [open addObjectsFromArray:view.subviews];
  }
  return found;
}

- (void)light:(UIControl*)control on:(BOOL)on {
  if ([control isKindOfClass:RoomCard.class] || [control isKindOfClass:RoomTile.class]) {
    [(RoomCard*)control setChosen:on];
  } else if ([control isKindOfClass:UIButton.class] && ((UIButton*)control).configuration) {
    style::Outline((UIButton*)control, on);
  } else {
    control.layer.cornerRadius = 18;
    control.layer.borderWidth = on ? 3 : 0;
    control.layer.borderColor = UIColor.whiteColor.CGColor;
  }
}

- (void)focus:(UIControl*)control scroll:(BOOL)scroll {
  if (_focus) {
    [self light:_focus on:NO];
  }
  _focus = control;
  if (control) {
    [self light:control on:YES];
    if (scroll) {
      const CGRect r = [control convertRect:control.bounds toView:_scroll];
      [_scroll scrollRectToVisible:CGRectInset(r, 0, -110) animated:YES];
    }
  }
}

- (void)press:(PadButton)button {
  if (button == PadB) {
    [self back];
    return;
  }
  if (button == PadA) {
    [_focus sendActionsForControlEvents:[_focus isKindOfClass:UIButton.class] ? UIControlEventPrimaryActionTriggered : UIControlEventTouchUpInside];
    return;
  }
  if (button > PadDown) {
    return;
  }
  NSArray<UIControl*>* all = [self controls];
  if (!_focus) {
    [self focus:all.firstObject scroll:YES];
    return;
  }
  const CGRect from = [_focus convertRect:_focus.bounds toView:_scroll];
  UIControl* best = nil;
  CGFloat least = CGFLOAT_MAX;
  for (UIControl* control in all) {
    if (control == _focus) {
      continue;
    }
    const CGRect to = [control convertRect:control.bounds toView:_scroll];
    const bool across = button == PadLeft || button == PadRight;
    const CGFloat ahead = button == PadRight ? CGRectGetMidX(to) - CGRectGetMidX(from) : button == PadLeft ? CGRectGetMidX(from) - CGRectGetMidX(to)
        : button == PadDown ? CGRectGetMidY(to) - CGRectGetMidY(from) : CGRectGetMidY(from) - CGRectGetMidY(to);
    const CGFloat aside = across ? std::abs(CGRectGetMidY(to) - CGRectGetMidY(from)) : std::abs(CGRectGetMidX(to) - CGRectGetMidX(from));
    if (ahead < 6 || (across && aside > MAX(from.size.height, to.size.height) * 0.6)) {
      continue;
    }
    if (const CGFloat way = ahead + aside * (across ? 2 : 0.35); way < least) {
      least = way;
      best = control;
    }
  }
  if (best) {
    [self focus:best scroll:YES];
  } else if (button == PadUp) {
    [_scroll setContentOffset:CGPointZero animated:YES];
  }
}
- (void)showFocus {
  if (!ControllerInput.connected) {
    [self focus:nil scroll:NO];
  }
}
@end
