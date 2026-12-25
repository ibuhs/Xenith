#import "xbox.h"

#include <cmath>
#include <map>

@interface NSObject (XenithPadsOfXbox)
+ (BOOL)dress:(UIView*)deck console:(NSString*)console controls:(NSArray<NSDictionary*>*)controls;
+ (void)undress:(UIView*)deck;
@end

namespace {
enum Key { kUp, kDown, kLeft, kRight, kStart, kBack, kLS, kRS, kWhite, kBlack, kA, kB, kX, kY, kLT, kRT, kMenu, kKeys };
enum Zone { kNone, kOne, kPad, kFace, kLeftStick, kRightStick };
struct Finger {
  Zone zone;
  int key;
  CGPoint at, from;
};
struct Look {
  const char* kind;
  const char* label;
  const char* name;  // for VoiceOver
  int color;
  uint16_t bit;
};
constexpr Look kLooks[kKeys] = {
    {"", "▲", "Up", 0, XBOX_PAD_UP},
    {"", "▼", "Down", 0, XBOX_PAD_DOWN},
    {"", "◀", "Left", 0, XBOX_PAD_LEFT},
    {"", "▶", "Right", 0, XBOX_PAD_RIGHT},
    {"small", "▶", "Start", 0, XBOX_PAD_START},
    {"small", "◀", "Back", 0, XBOX_PAD_BACK},
    {"small", "L3", "Left Stick Button", 0, XBOX_PAD_LSTICK},
    {"small", "R3", "Right Stick Button", 0, XBOX_PAD_RSTICK},
    {"shoulder", "White", "White", 0, XBOX_PAD_WHITE},
    {"shoulder", "Black", "Black", 0, XBOX_PAD_BLACK},
    {"round", "A", "A", 0, XBOX_PAD_A},
    {"round", "B", "B", 1, XBOX_PAD_B},
    {"round", "X", "X", 2, XBOX_PAD_X},
    {"round", "Y", "Y", 3, XBOX_PAD_Y},
    {"shoulder", "LT", "Left Trigger", 0, 0},
    {"shoulder", "RT", "Right Trigger", 0, 0},
    {"menu", "", "Menu", 0, 0},
};
constexpr CFTimeInterval kTap = 0.1;  // a quick tap lasts this long, so that a slow game sees it
Class Pads() { return NSClassFromString(@"XenithPads"); }
}  // namespace

// One key, see-through, when no skin draws it.
@interface XboxKey : UIControl
@property(nonatomic) BOOL plain;
@end
@implementation XboxKey {
  UILabel* _label;
  UIImageView* _sign;
}
- (instancetype)initWithLook:(const Look&)look {
  self = [super init];
  self.userInteractionEnabled = NO;
  self.isAccessibilityElement = YES;
  self.accessibilityLabel = @(look.name);
  self.accessibilityTraits = UIAccessibilityTraitButton;
  self.layer.borderWidth = 1.5;
  self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
  if (*look.label) {
    _label = [UILabel new];
    _label.text = @(look.label);
    _label.textAlignment = NSTextAlignmentCenter;
    _label.adjustsFontSizeToFitWidth = YES;
    _label.minimumScaleFactor = 0.4;
    UIColor* const colors[] = {[UIColor colorWithRed:0.55 green:0.95 blue:0.5 alpha:1], [UIColor colorWithRed:1 green:0.5 blue:0.45 alpha:1],
                               [UIColor colorWithRed:0.5 green:0.7 blue:1 alpha:1], [UIColor colorWithRed:1 green:0.87 blue:0.4 alpha:1]};
    _label.textColor = strcmp(look.kind, "round") ? UIColor.whiteColor : colors[look.color];
    [self addSubview:_label];
  } else {
    _sign = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"line.3.horizontal"]];
    _sign.tintColor = UIColor.whiteColor;
    _sign.contentMode = UIViewContentModeCenter;
    [self addSubview:_sign];
  }
  _plain = YES;
  [self show];
  return self;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGSize size = self.bounds.size;
  self.layer.cornerRadius = std::min(size.width, size.height) / 2;
  _label.frame = CGRectInset(self.bounds, size.width * 0.14, 0);
  _label.font = [UIFont systemFontOfSize:std::min(size.width, size.height) * 0.42 weight:UIFontWeightBold];
  _sign.frame = self.bounds;
}
- (void)setPlain:(BOOL)plain {
  _plain = plain;
  _label.hidden = _sign.hidden = !plain;
  self.layer.borderWidth = plain ? 1.5 : 0;
  [self show];
}
- (void)setHighlighted:(BOOL)highlighted {
  [super setHighlighted:highlighted];
  [self show];
}
- (void)show {
  self.backgroundColor = _plain ? [UIColor colorWithWhite:self.highlighted ? 0.85 : 0.1 alpha:self.highlighted ? 0.5 : 0.3] : UIColor.clearColor;
}
@end

@implementation XboxTouch {
  XboxKey* _keys[kKeys];
  CFTimeInterval _pressed[kKeys];
  UIView* _sticks[2];
  UIView* _knobs[2];
  std::map<void*, Finger> _fingers;
  CGFloat _key, _step, _stick;
  UIImpactFeedbackGenerator* _feedback;
  id _skin;
  BOOL _dressed;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  self.multipleTouchEnabled = YES;
  // Places for the pictures and for being held: all touches are taken by this view, so that a thumb can slide.
  for (int i = 0; i < kKeys; ++i) {
    _keys[i] = [[XboxKey alloc] initWithLook:kLooks[i]];
    [self addSubview:_keys[i]];
  }
  for (int i = 0; i < 2; ++i) {
    _sticks[i] = [UIView new];
    _sticks[i].userInteractionEnabled = NO;
    _knobs[i] = [UIView new];
    [_sticks[i] addSubview:_knobs[i]];
    [self addSubview:_sticks[i]];
  }
  _feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
  __weak XboxTouch* weakSelf = self;
  _skin = [NSNotificationCenter.defaultCenter addObserverForName:@"XenithPadSkinChanged" object:nil queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(NSNotification*) { [weakSelf setNeedsLayout]; }];
  return self;
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:_skin]; }

- (void)setUpright:(BOOL)upright {
  _upright = upright;
  [self letGo];
  [self setNeedsLayout];
}

- (void)setSafe:(UIEdgeInsets)safe {
  _safe = safe;
  [self setNeedsLayout];
}

- (void)place:(int)which x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w h:(CGFloat)h {
  _keys[which].frame = CGRectMake(x - w / 2, y - h / 2, w, h);
}

- (void)place:(const int (&)[4])keys around:(CGPoint)at {
  [self place:keys[0] x:at.x y:at.y - _step w:_key h:_key];
  [self place:keys[1] x:at.x y:at.y + _step w:_key h:_key];
  [self place:keys[2] x:at.x - _step y:at.y w:_key h:_key];
  [self place:keys[3] x:at.x + _step y:at.y w:_key h:_key];
}

- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat width = self.bounds.size.width, height = self.bounds.size.height;
  if (width < 1 || height < 1) {
    return;
  }
  CGPoint sticks[2], pad, face;
  if (_upright) {
    // As the native games' (game-host/upright_layout.h): on a tall case the groups stand below each other.
    const CGFloat floor = height - std::max<CGFloat>(_safe.bottom, 10), edge = std::clamp<CGFloat>(width * 0.035, 12, 24);
    const bool tall = self.superview.bounds.size.height >= width * 1.7;
    const CGFloat scale = std::clamp<CGFloat>(std::min((width - 2 * edge) / (tall ? 328 : 434), (floor - 64) / (tall ? 340 : 236)), 0.8, 1.35) * (tall ? 1 : 0.92);  // the rim of a stick clear of the cross's plate
    const CGFloat above = tall ? std::min<CGFloat>(scale, (width - 2 * edge) / 372) : scale;
    const CGFloat shoulder = 56 * above, row = 42 * above, row_y = 12 + row / 2, first = edge + shoulder / 2, second = first + shoulder + 8 * above;
    _key = 41 * scale, _step = 45 * scale, _stick = 106 * scale;
    [self place:kLT x:first y:row_y w:shoulder h:row];
    [self place:kWhite x:second y:row_y w:shoulder h:row];
    [self place:kBlack x:width - second y:row_y w:shoulder h:row];
    [self place:kRT x:width - first y:row_y w:shoulder h:row];
    const CGFloat middle = (tall ? 46 : 58) * std::min<CGFloat>(above, 1.15);
    [self place:kBack x:width / 2 - middle / 2 - 4 y:row_y w:middle h:row];
    [self place:kStart x:width / 2 + middle / 2 + 4 y:row_y w:middle h:row];
    const CGFloat cluster = _step + _key / 2;
    const CGFloat upper_most = row_y + row / 2 + (tall ? 56 : 10) + cluster, lower_most = floor - 6 - cluster - (tall ? _key * 0.7 : 0);
    const CGFloat apart = std::min<CGFloat>(lower_most - upper_most, (tall ? 150 : 122) * scale);
    const CGFloat upper = (upper_most + lower_most - apart) / 2, lower = upper + apart;
    const CGFloat outer = edge + std::max(_stick / 2, cluster), inner = outer + (tall ? 24 : 88) * scale;
    [self place:kMenu x:width / 2 y:tall ? row_y + row / 2 + 30 : upper - _step - _key / 2 + 24 w:40 h:40];
    sticks[0] = {outer, upper}, sticks[1] = {width - inner, lower};
    pad = {inner, lower}, face = {width - outer, upper};
    const CGFloat clicks = lower + (tall ? cluster + _key * 0.2 : _step);
    [self place:kLS x:edge + _key / 2 y:clicks w:_key h:_key];
    [self place:kRS x:width - edge - _key / 2 y:clicks w:_key h:_key];
  } else {
    // Over the picture, in its lower corners, for the thumbs of two hands.
    const CGFloat left = std::max<CGFloat>(_safe.left, 14) + 6, right = width - std::max<CGFloat>(_safe.right, 14) - 6;
    const CGFloat top = std::max<CGFloat>(_safe.top, 12) + 4, floor = height - std::max<CGFloat>(_safe.bottom, 14) - 4;
    const CGFloat scale = std::clamp<CGFloat>(std::min((right - left) / 760, (floor - top) / 350), 0.72, 1.35);
    _key = 46 * scale, _step = 45 * scale, _stick = 112 * scale;
    const CGFloat shoulder = 62 * scale, row = 40 * scale, row_y = top + row / 2;
    [self place:kLT x:left + shoulder / 2 y:row_y w:shoulder h:row];
    [self place:kWhite x:left + shoulder * 1.5 + 10 * scale y:row_y w:shoulder h:row];
    [self place:kBlack x:right - shoulder * 1.5 - 10 * scale y:row_y w:shoulder h:row];
    [self place:kRT x:right - shoulder / 2 y:row_y w:shoulder h:row];
    const CGFloat cluster = _step + _key / 2, lower = floor - cluster, side = std::max(cluster, _stick / 2);
    // On a wide screen the stick and the cross stand next to each other, else below each other.
    const bool room = floor - top - row - 14 * scale > 2 * cluster + _stick + 10 * scale;
    const CGFloat upper = room ? lower - cluster - _stick / 2 - 14 * scale : top + row + 12 * scale + _stick / 2;
    sticks[0] = {left + side, room ? upper : std::max(upper, floor - _stick * 0.5 - 2 * cluster * 0.62)};
    face = {right - side, sticks[0].y};
    const CGFloat in = room ? side : side + _stick / 2 + cluster * 0.72;
    pad = {left + in, lower}, sticks[1] = {right - in, floor - _stick / 2};
    const CGFloat small = 34 * scale, bottom = floor - small / 2;
    [self place:kBack x:width / 2 - 46 * scale y:bottom w:40 * scale h:small];
    [self place:kMenu x:width / 2 y:bottom w:small h:small];
    [self place:kStart x:width / 2 + 46 * scale y:bottom w:40 * scale h:small];
    [self place:kLS x:width / 2 - 90 * scale y:bottom w:small h:small];
    [self place:kRS x:width / 2 + 90 * scale y:bottom w:small h:small];
  }
  static const int kCross[] = {kUp, kDown, kLeft, kRight}, kRound[] = {kY, kA, kX, kB};
  [self place:kCross around:pad];
  [self place:kRound around:face];
  for (int i = 0; i < 2; ++i) {
    _sticks[i].frame = CGRectMake(sticks[i].x - _stick / 2, sticks[i].y - _stick / 2, _stick, _stick);
    _knobs[i].bounds = CGRectMake(0, 0, _stick * 0.5, _stick * 0.5);
    _knobs[i].center = CGPointMake(_stick / 2, _stick / 2);
  }
  self.backgroundColor = _upright ? [UIColor colorWithWhite:0.075 alpha:1] : UIColor.clearColor;
  BOOL dressed = NO;
  if (_upright) {
    NSMutableArray<NSDictionary*>* all = [NSMutableArray array];
    for (int i = kStart; i < kKeys; ++i) {
      [all addObject:@{@"kind" : @(kLooks[i].kind), @"label" : @(kLooks[i].label), @"color" : @(kLooks[i].color), @"view" : _keys[i]}];
    }
    for (int i = 0; i < 2; ++i) {
      [all addObject:@{@"kind" : @"stick", @"label" : @"", @"color" : @0, @"view" : _sticks[i], @"knob" : _knobs[i]}];
    }
    [all addObject:@{@"kind" : @"pad", @"label" : @"", @"color" : @0, @"views" : @[ _keys[kUp], _keys[kDown], _keys[kLeft], _keys[kRight] ]}];
    // The next console's skins: the two gamepads differ in the keys' names only.
    dressed = [Pads() dress:self console:@"xbox360" controls:all];
  }
  if (!dressed && _dressed) {
    [Pads() undress:self];
  }
  _dressed = dressed;  // not undressed first: that adds views, which asks for this layout again and again
  for (XboxKey* key : _keys) {
    key.plain = !dressed;
  }
  for (int i = 0; i < 2; ++i) {
    _sticks[i].layer.cornerRadius = _stick / 2;
    _sticks[i].layer.borderWidth = dressed ? 0 : 1.5;
    _sticks[i].layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
    _sticks[i].backgroundColor = dressed ? UIColor.clearColor : [UIColor colorWithWhite:0.1 alpha:0.25];
    _knobs[i].layer.cornerRadius = _stick / 4;
    _knobs[i].backgroundColor = dressed ? UIColor.clearColor : [UIColor colorWithWhite:1 alpha:0.35];
  }
  [self show];
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent*)event {
  return _upright ? [super pointInside:point withEvent:event] : [self fingerAt:point].zone != kNone;
}

- (Finger)fingerAt:(CGPoint)at {
  const auto from = [&](CGPoint middle) { return std::hypot(at.x - middle.x, at.y - middle.y); };
  // The small keys first: on a lying screen some stand close to a stick.
  int nearest = -1;
  CGFloat best = 0;
  for (int which : {kStart, kBack, kLS, kRS, kWhite, kBlack, kLT, kRT, kMenu}) {
    const CGRect frame = _keys[which].frame;
    if (CGRectContainsPoint(CGRectInset(frame, -7, -9), at)) {
      const CGFloat distance = from(_keys[which].center) + (CGRectContainsPoint(frame, at) ? 0 : 100);
      if (nearest < 0 || distance < best) {
        nearest = which;
        best = distance;
      }
    }
  }
  if (nearest >= 0 && best < 100) {
    return {kOne, nearest, at, at};
  }
  for (int i = 0; i < 2; ++i) {
    if (from(_sticks[i].center) < _stick * 0.62) {
      return {i ? kRightStick : kLeftStick, 0, at, at};
    }
  }
  const CGPoint pad = {_keys[kUp].center.x, _keys[kLeft].center.y}, face = {_keys[kY].center.x, _keys[kX].center.y};
  const CGFloat reach = _step + _key * 0.7;
  if (from(pad) < reach) {
    return {kPad, 0, at, at};
  }
  if (from(face) < reach) {
    return {kFace, 0, at, at};
  }
  return {nearest < 0 ? kNone : kOne, nearest, at, at};
}

- (CGPoint)stick:(int)which {
  for (const auto& [touch, finger] : _fingers) {
    if (finger.zone == (which ? kRightStick : kLeftStick)) {
      const CGPoint middle = _sticks[which].center;
      const CGFloat reach = _stick * 0.42;
      const CGFloat x = (finger.at.x - middle.x) / reach, y = (finger.at.y - middle.y) / reach, length = std::hypot(x, y);
      return length < 0.1 ? CGPointZero : length > 1 ? CGPointMake(x / length, y / length) : CGPointMake(x, y);
    }
  }
  return CGPointZero;
}

// Which keys are held, shown on them.
- (void)show {
  bool held[kKeys] = {};
  for (const auto& [touch, finger] : _fingers) {
    if (finger.zone == kOne) {
      held[finger.key] = true;
    } else if (finger.zone == kPad) {
      const CGFloat x = finger.at.x - _keys[kUp].center.x, y = finger.at.y - _keys[kLeft].center.y, length = std::hypot(x, y);
      if (length > _key * 0.28) {  // eight ways
        held[kRight] |= x > length * 0.383;
        held[kLeft] |= x < -length * 0.383;
        held[kDown] |= y > length * 0.383;
        held[kUp] |= y < -length * 0.383;
      }
    } else if (finger.zone == kFace) {
      for (int which : {kA, kB, kX, kY}) {  // between two of them: both
        const CGPoint middle = _keys[which].center;
        held[which] |= std::hypot(finger.at.x - middle.x, finger.at.y - middle.y) < _key * 0.82;
      }
    }
  }
  bool pressed = false;
  for (int which = 0; which < kKeys; ++which) {
    if (_keys[which].highlighted != held[which]) {
      if (held[which]) {
        pressed = true;
        _pressed[which] = CACurrentMediaTime();
      }
      _keys[which].highlighted = held[which];
    }
  }
  for (int i = 0; i < 2; ++i) {
    const CGPoint lean = [self stick:i];
    _knobs[i].center = CGPointMake(_stick / 2 + lean.x * _stick * 0.24, _stick / 2 + lean.y * _stick * 0.24);
  }
  if (pressed && xbox::Choice(@"Haptics")) {
    [_feedback impactOccurred];
  }
}

- (XboxPad)pad {
  XboxPad pad = {};
  const CFTimeInterval now = CACurrentMediaTime();
  const auto on = [&](int which) { return self->_keys[which].highlighted || now - self->_pressed[which] < kTap; };
  for (int which = 0; which < kKeys; ++which) {
    pad.buttons |= on(which) ? kLooks[which].bit : 0;
  }
  pad.left_trigger = on(kLT) ? 255 : 0;
  pad.right_trigger = on(kRT) ? 255 : 0;
  const CGPoint left = [self stick:0], right = [self stick:1];
  pad.left_x = int16_t(left.x * 32767), pad.left_y = int16_t(-left.y * 32767);
  pad.right_x = int16_t(right.x * 32767), pad.right_y = int16_t(-right.y * 32767);
  return pad;
}

- (void)letGo {
  std::fill(std::begin(_pressed), std::end(_pressed), 0);
  _fingers.clear();
  [self show];
}

- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  for (UITouch* touch in touches) {
    _fingers[(__bridge void*)touch] = [self fingerAt:[touch locationInView:self]];
  }
  [self show];
}

- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  for (UITouch* touch in touches) {
    const auto found = _fingers.find((__bridge void*)touch);
    if (found != _fingers.end()) {
      found->second.at = [touch locationInView:self];
    }
  }
  [self show];
}

- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  BOOL menu = NO;
  for (UITouch* touch in touches) {
    const auto found = _fingers.find((__bridge void*)touch);
    if (found != _fingers.end()) {
      menu |= found->second.zone == kOne && found->second.key == kMenu &&
              CGRectContainsPoint(CGRectInset(_keys[kMenu].frame, -14, -14), [touch locationInView:self]);
      _fingers.erase(found);
    }
  }
  [self show];
  if (menu && _menu) {
    _menu();
  }
}

- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  for (UITouch* touch in touches) {
    _fingers.erase((__bridge void*)touch);
  }
  [self show];
}
@end
