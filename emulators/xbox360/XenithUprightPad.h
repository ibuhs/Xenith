// Xenith: the whole Xbox 360 gamepad under the picture of a game held upright, with the player's skin
// (ios-app/pad_skins.mm). stage.py puts it next to X360iOS's touch controls, whose overlay shows it in place of the
// player's layout while a skin is chosen. Arranged as the native games' one (game-host/upright_layout.h). No ARC.
#pragma once

#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>

#include <algorithm>
#include <cmath>
#include <map>

@interface NSObject (XenithPadsClass)
+ (BOOL)dresses:(NSString*)console;
+ (BOOL)dress:(UIView*)deck console:(NSString*)console controls:(NSArray<NSDictionary*>*)controls;
+ (void)undress:(UIView*)deck;
@end

struct XenithUprightState {
  uint16_t buttons = 0;  // as XInput has them
  bool left_trigger = false, right_trigger = false;
  CGPoint left = CGPointZero, right = CGPointZero;  // -1 to 1, down is positive
};

static inline BOOL XenithUprightSkin() {
  return [NSClassFromString(@"XenithPads") dresses:@"xbox360"];
}

// Where the gamepad begins: in the middle, or on a phone much taller than wide right below its picture.
static inline CGFloat XenithUprightHalf(CGSize size, UIEdgeInsets safe) {
  return size.height < size.width * 1.7 ? std::round(size.height / 2) : std::round(safe.top + size.width * 9 / 16 + 24);
}

@interface XenithUprightPad : UIView
@property(nonatomic, copy) void (^changed)(BOOL pressed);  // something was pressed or let go, or a stick moved
@property(nonatomic, copy) void (^menu)(void);
@property(nonatomic) UIEdgeInsets safe;
- (XenithUprightState)state;
- (void)letGo;
@end

namespace xenith_upright {
enum Key { kUp, kDown, kLeft, kRight, kStart, kBack, kLS, kRS, kLB, kRB, kA, kB, kX, kY, kLT, kRT, kMenu, kKeys };
enum Zone { kNone, kKey, kPad, kFace, kLeftStick, kRightStick };
struct Finger {
  Zone zone;
  int key;
  CGPoint at;
};
constexpr CFTimeInterval kTap = 0.1;  // a quick tap lasts this long, so that a slow game sees it
}  // namespace xenith_upright
using namespace xenith_upright;

@implementation XenithUprightPad {
  UIControl* _keys[kKeys];
  CFTimeInterval _pressed[kKeys];
  UIView* _sticks[2];
  UIView* _knobs[2];
  std::map<UITouch*, Finger> _fingers;
  CGFloat _key, _step, _stick;
}

- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.multipleTouchEnabled = YES;
    self.clipsToBounds = YES;
    self.backgroundColor = [UIColor colorWithWhite:0.075 alpha:1];
    // Only places for the skin's pictures and for being held: all touches are taken here, so that a thumb can slide.
    for (UIControl*& key : _keys) {
      key = [[UIControl alloc] init];
      key.userInteractionEnabled = NO;
      [self addSubview:key];
    }
    for (int i = 0; i < 2; ++i) {
      _sticks[i] = [[UIView alloc] init];
      _sticks[i].userInteractionEnabled = NO;
      _knobs[i] = [[UIView alloc] init];
      [_sticks[i] addSubview:_knobs[i]];
      [self addSubview:_sticks[i]];
    }
  }
  return self;
}

- (void)dealloc {
  [NSClassFromString(@"XenithPads") undress:self];
  for (UIControl* key : _keys) {
    [key release];
  }
  for (int i = 0; i < 2; ++i) {
    [_sticks[i] release];
    [_knobs[i] release];
  }
  [_changed release];
  [_menu release];
  [super dealloc];
}

- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat width = CGRectGetWidth(self.bounds), height = CGRectGetHeight(self.bounds);
  if (width < 1 || height < 1) {
    return;
  }
  const CGFloat screen = CGRectGetHeight(self.superview.bounds);
  const CGFloat floor = height - std::max<CGFloat>(self.safe.bottom, 10);
  const CGFloat edge = std::clamp<CGFloat>(width * 0.035, 12, 24);
  const bool tall = screen >= width * 1.7;  // room for the groups below each other instead of side by side
  const CGFloat scale = std::clamp<CGFloat>(std::min((width - 2 * edge) / (tall ? 328 : 434), (floor - 64) / (tall ? 340 : 236)), 0.8, 1.35);
  const CGFloat above = tall ? std::min<CGFloat>(scale, (width - 2 * edge) / 372) : scale;  // of the uppermost row
  const CGFloat key = 41 * scale, step = 45 * scale, stick = 106 * scale, shoulder = 56 * above, row = 42 * above;
  _key = key, _step = step, _stick = stick;
  const auto place = [&](int which, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    _keys[which].frame = CGRectMake(x - w / 2, y - h / 2, w, h);
  };
  const CGFloat rowY = 12 + row / 2, first = edge + shoulder / 2, second = first + shoulder + 8 * above;
  place(kLT, first, rowY, shoulder, row);
  place(kLB, second, rowY, shoulder, row);
  place(kRB, width - second, rowY, shoulder, row);
  place(kRT, width - first, rowY, shoulder, row);
  const CGFloat menu = (tall ? 46 : 58) * std::min<CGFloat>(above, 1.15);
  place(kBack, width / 2 - menu / 2 - 4, rowY, menu, row);
  place(kStart, width / 2 + menu / 2 + 4, rowY, menu, row);

  const CGFloat cluster = step + key / 2;  // from the middle of a group of four to its outer edge
  const CGFloat upper_most = rowY + row / 2 + (tall ? 56 : 10) + cluster, lower_most = floor - 6 - cluster - (tall ? key * 0.7 : 0);
  const CGFloat apart = std::min<CGFloat>(lower_most - upper_most, (tall ? 150 : 122) * scale);
  const CGFloat upper = (upper_most + lower_most - apart) / 2, lower = upper + apart;
  const CGFloat outer = edge + std::max(stick / 2, cluster), inner = outer + (tall ? 24 : 78) * scale;
  place(kMenu, width / 2, tall ? rowY + row / 2 + 30 : upper - step - key / 2 + 24, 40, 40);
  const CGPoint sticks[] = {{outer, upper}, {width - inner, lower}};
  for (int i = 0; i < 2; ++i) {
    _sticks[i].frame = CGRectMake(sticks[i].x - stick / 2, sticks[i].y - stick / 2, stick, stick);
    _knobs[i].bounds = CGRectMake(0, 0, stick * 0.5, stick * 0.5);
    _knobs[i].center = CGPointMake(stick / 2, stick / 2);
  }
  const auto four = [&](CGFloat x, CGFloat y, int up, int down, int left, int right) {
    place(up, x, y - step, key, key);
    place(down, x, y + step, key, key);
    place(left, x - step, y, key, key);
    place(right, x + step, y, key, key);
  };
  four(inner, lower, kUp, kDown, kLeft, kRight);
  four(width - outer, upper, kY, kA, kX, kB);
  const CGFloat clicks = lower + (tall ? cluster + key * 0.2 : step);
  place(kLS, edge + key / 2, clicks, key, key);
  place(kRS, width - edge - key / 2, clicks, key, key);

  NSMutableArray<NSDictionary*>* all = [NSMutableArray array];
  const auto add = [&](int which, NSString* kind, NSString* label, int color) {
    [all addObject:@{@"kind" : kind, @"label" : label, @"color" : @(color), @"view" : _keys[which]}];
  };
  add(kMenu, @"menu", @"", 0);
  add(kA, @"round", @"A", 0);
  add(kB, @"round", @"B", 1);
  add(kX, @"round", @"X", 2);
  add(kY, @"round", @"Y", 3);
  add(kLB, @"shoulder", @"LB", 0);
  add(kRB, @"shoulder", @"RB", 0);
  add(kLT, @"shoulder", @"LT", 0);
  add(kRT, @"shoulder", @"RT", 0);
  add(kBack, @"small", @"◀", 0);
  add(kStart, @"small", @"▶", 0);
  add(kLS, @"small", @"L3", 0);
  add(kRS, @"small", @"R3", 0);
  for (int i = 0; i < 2; ++i) {
    [all addObject:@{@"kind" : @"stick", @"label" : @"", @"color" : @0, @"view" : _sticks[i], @"knob" : _knobs[i]}];
  }
  [all addObject:@{@"kind" : @"pad", @"label" : @"", @"color" : @0, @"views" : @[ _keys[kUp], _keys[kDown], _keys[kLeft], _keys[kRight] ]}];
  [NSClassFromString(@"XenithPads") dress:self console:@"xbox360" controls:all];
  [self show:NO];
}

- (Finger)fingerAt:(CGPoint)at {
  const auto from = [&](CGPoint middle) { return std::hypot(at.x - middle.x, at.y - middle.y); };
  for (int i = 0; i < 2; ++i) {
    if (from(_sticks[i].center) < _stick * 0.62) {
      return {i ? kRightStick : kLeftStick, 0, at};
    }
  }
  const CGPoint pad = {_keys[kUp].center.x, _keys[kLeft].center.y}, face = {_keys[kY].center.x, _keys[kX].center.y};
  const CGFloat reach = _step + _key * 0.7;
  if (from(pad) < reach) {
    return {kPad, 0, at};
  }
  if (from(face) < reach) {
    return {kFace, 0, at};
  }
  int nearest = -1;
  CGFloat best = 0;
  for (int which : {kStart, kBack, kLS, kRS, kLB, kRB, kLT, kRT, kMenu}) {
    if (CGRectContainsPoint(CGRectInset(_keys[which].frame, -7, -9), at)) {
      const CGFloat distance = from(_keys[which].center);
      if (nearest < 0 || distance < best) {
        nearest = which;
        best = distance;
      }
    }
  }
  return {nearest < 0 ? kNone : kKey, nearest, at};
}

- (CGPoint)stick:(int)which {
  for (const auto& [touch, finger] : _fingers) {
    if (finger.zone == (which ? kRightStick : kLeftStick)) {
      const CGPoint middle = _sticks[which].center;
      const CGFloat reach = _stick * 0.42;
      CGFloat x = (finger.at.x - middle.x) / reach, y = (finger.at.y - middle.y) / reach;
      const CGFloat length = std::hypot(x, y);
      if (length > 1) {
        x /= length;
        y /= length;
      }
      return length < 0.1 ? CGPointZero : CGPointMake(x, y);
    }
  }
  return CGPointZero;
}

// Which keys are held, shown on the pictures; a press asks for the haptic.
- (void)show:(BOOL)tell {
  bool held[kKeys] = {};
  for (const auto& [touch, finger] : _fingers) {
    if (finger.zone == kKey) {
      held[finger.key] = true;
    } else if (finger.zone == kPad) {
      const CGFloat x = finger.at.x - _keys[kUp].center.x, y = finger.at.y - _keys[kLeft].center.y;
      const CGFloat length = std::hypot(x, y);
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
  BOOL pressed = NO;
  for (int which = 0; which < kKeys; ++which) {
    if (_keys[which].highlighted != held[which]) {
      if (held[which]) {
        pressed = YES;
        _pressed[which] = CACurrentMediaTime();
      }
      _keys[which].highlighted = held[which];
    }
  }
  for (int i = 0; i < 2; ++i) {
    const CGPoint lean = [self stick:i];
    _knobs[i].center = CGPointMake(_stick / 2 + lean.x * _stick * 0.24, _stick / 2 + lean.y * _stick * 0.24);
  }
  if (tell && _changed) {
    _changed(pressed);
  }
  if (pressed) {
    [self performSelector:@selector(tapOver) withObject:nil afterDelay:kTap + 0.01];
  }
}

- (void)tapOver {
  if (_changed) {
    _changed(NO);
  }
}

- (XenithUprightState)state {
  static const uint16_t kBits[] = {0x0001, 0x0002, 0x0004, 0x0008, 0x0010, 0x0020, 0x0040, 0x0080, 0x0100, 0x0200, 0x1000, 0x2000, 0x4000, 0x8000};
  XenithUprightState state;
  const CFTimeInterval now = CACurrentMediaTime();
  const auto on = [&](int which) { return _keys[which].highlighted || now - _pressed[which] < kTap; };
  for (int which = kUp; which <= kY; ++which) {
    state.buttons |= on(which) ? kBits[which] : 0;
  }
  state.left_trigger = on(kLT);
  state.right_trigger = on(kRT);
  state.left = [self stick:0];
  state.right = [self stick:1];
  return state;
}

- (void)letGo {
  std::fill(std::begin(_pressed), std::end(_pressed), 0);
  if (!_fingers.empty()) {
    _fingers.clear();
    [self show:NO];
  }
}

- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  for (UITouch* touch in touches) {
    _fingers[touch] = [self fingerAt:[touch locationInView:self]];
  }
  [self show:YES];
}

- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  for (UITouch* touch in touches) {
    const auto found = _fingers.find(touch);
    if (found != _fingers.end()) {
      found->second.at = [touch locationInView:self];
    }
  }
  [self show:YES];
}

- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  BOOL menu = NO;
  for (UITouch* touch in touches) {
    const auto found = _fingers.find(touch);
    if (found != _fingers.end()) {
      menu |= found->second.zone == kKey && found->second.key == kMenu &&
              CGRectContainsPoint(CGRectInset(_keys[kMenu].frame, -14, -14), [touch locationInView:self]);
      _fingers.erase(found);
    }
  }
  [self show:YES];
  if (menu && _menu) {
    _menu();
  }
}

- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  for (UITouch* touch in touches) {
    _fingers.erase(touch);
  }
  [self show:YES];
}
@end
