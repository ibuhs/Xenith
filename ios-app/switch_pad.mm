#import "switch_pad.h"

#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#include <objc/message.h>
#include <objc/runtime.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <format>
#include <string>
#include <string_view>

#import "host.h"
#import "pad_skins.h"

namespace {

// The buttons as NX2Apple's gamepad numbers them (DmGamepad.m).
enum Button { kA, kB, kX, kY, kL3, kR3, kL, kR, kZL, kZR, kPlus, kMinus, kLeft, kUp, kRight, kDown };

NSString* const kConsole = @"switch";

// What Xenith needs of a game's gamepad class. Every game has a class of its own, named after its title ID.
struct Pad {
  Class type = Nil;
  bool fits = false;
  ptrdiff_t stick = 0, stick_now = 0, right_centre = 0, pad_off = 0, tap = 0;
  ptrdiff_t controls = -1, separated = -1, on_tv = -1;          // in its layout
  ptrdiff_t picture = -1, clip = -1, upper = -1;                // where it takes touches on the picture, and what is above the fold
  ptrdiff_t label = -1;
  ptrdiff_t swap = -1, hidden = -1, full = -1, menu_open = -1;  // -1: not in this version
  Ivar face = nullptr, menu = nullptr;
};

ptrdiff_t Field(Class type, const char* name, const char* encoding) {
  Ivar ivar = class_getInstanceVariable(type, name);
  const char* has = ivar ? ivar_getTypeEncoding(ivar) : nullptr;
  return has && std::strcmp(has, encoding) == 0 ? ivar_getOffset(ivar) : -1;
}

bool Answers(Class type, SEL name, const char* encoding) {
  Method method = class_getInstanceMethod(type, name);
  const char* has = method ? method_getTypeEncoding(method) : nullptr;
  if (!has) {
    return false;
  }
  // Without the offsets, which the compiler may leave out or count differently.
  std::string bare;
  for (const char* c = has; *c; ++c) {
    if (!std::isdigit(static_cast<unsigned char>(*c))) {
      bare += *c;
    }
  }
  return bare == encoding;
}

// The layout is a few rectangles and then a few flags; which ones differs between the gamepad's versions. NO for one with
// anything else in it.
bool ReadLayout(std::string_view shape, ptrdiff_t at, Pad* pad) {
  constexpr std::string_view start = "{?=", rect = "{CGRect=\"origin\"{CGPoint=\"x\"d\"y\"d}\"size\"{CGSize=\"width\"d\"height\"d}}";
  if (!shape.starts_with(start)) {
    return false;
  }
  shape.remove_prefix(start.size());
  bool flags = false;
  while (shape.starts_with('"')) {
    const size_t end = shape.find('"', 1);
    if (end == shape.npos) {
      return false;
    }
    const std::string_view name = shape.substr(1, end - 1);
    shape.remove_prefix(end + 1);
    if (shape.starts_with(rect) && !flags) {
      if (name == "controls") {
        pad->controls = at;
      } else if (name == "game") {
        pad->picture = at;
      } else if (name == "gameClip") {
        pad->clip = at;
      } else if (name == "upper") {
        pad->upper = at;
      }
      at += sizeof(CGRect);
      shape.remove_prefix(rect.size());
    } else if (shape.starts_with('B')) {
      flags = true;
      if (name == "separated") {
        pad->separated = at;
      } else if (name == "onTV") {
        pad->on_tv = at;
      }
      ++at;
      shape.remove_prefix(1);
    } else {
      return false;
    }
  }
  return shape == "}" && pad->controls >= 0 && pad->separated >= 0 && pad->on_tv >= 0;
}

Pad Read(Class type) {
  Pad pad;
  pad.type = type;
  pad.stick = Field(type, "_stick", "[2@\"UITouch\"]");
  pad.stick_now = Field(type, "_stickNow", "[2{CGPoint=\"x\"d\"y\"d}]");
  pad.right_centre = Field(type, "_rCentre", "{CGPoint=\"x\"d\"y\"d}");
  pad.label = Field(type, "_label", "[16@\"CATextLayer\"]");
  pad.pad_off = Field(type, "_padOff", "B");
  pad.tap = Field(type, "_tap", "B");
  pad.face = class_getInstanceVariable(type, "_faceOf");
  pad.menu = class_getInstanceVariable(type, "_menu");
  const char* const face = pad.face ? ivar_getTypeEncoding(pad.face) : "";
  Ivar layout = class_getInstanceVariable(type, "_layout");
  const bool known = layout && ReadLayout(ivar_getTypeEncoding(layout), ivar_getOffset(layout), &pad);
  // The newer versions have settings for its controls; in the older ones a layout without the right stick was the choice.
  pad.swap = Field(type, "_swapFace", "B");
  pad.hidden = Field(type, "_hidden", "[4B]");
  pad.full = Field(type, "_full", "B");
  pad.menu_open = std::max(Field(type, "_menuIsOpen", "B"), Field(type, "_menuOpen", "B"));
  pad.fits = pad.stick >= 0 && pad.stick_now >= 0 && pad.right_centre >= 0 && pad.pad_off >= 0 && pad.tap >= 0 && pad.menu && pad.label >= 0 &&
      known && std::strcmp(face, "@\"NSMapTable\"") == 0 && (pad.full >= 0 || (pad.swap >= 0 && pad.hidden >= 0)) &&
      Answers(type, @selector(recompute), "v@:") && Answers(type, @selector(stickHome), "{CGPoint=dd}@:") &&
      Answers(type, @selector(stickR:), "d@:i");
  return pad;
}

}  // namespace

// What the gamepad's class has, for the calls below.
@protocol XenithSwitchGamepad
- (void)recompute;
- (CGPoint)stickHome;
- (CGFloat)stickR:(int)stick;
- (int)padScale;
- (void)showMenu;
- (void)fwKind;
- (void)panelToggle;
@end

namespace {

// What decides where the controls are and which there are. Compared a few times a second.
struct Wanted {
  CGRect controls = CGRectZero;
  CGFloat bottom = 0, size = 1;
  bool shown = false, swap = false, left = true, cross = true, right = true, clicks = true, menu = true;
  bool operator==(const Wanted& other) const {
    return CGRectEqualToRect(controls, other.controls) && bottom == other.bottom && size == other.size && shown == other.shown &&
        swap == other.swap && left == other.left && cross == other.cross && right == other.right && clicks == other.clicks && menu == other.menu;
  }
};

template <typename T>
T& At(UIView* view, ptrdiff_t offset) {
  return *reinterpret_cast<T*>(reinterpret_cast<char*>((__bridge void*)view) + offset);
}

// Whether the gamepad numbers its buttons as this file does, by what is written on them.
bool Numbered(UIView* view, const Pad& pad) {
  NSArray<NSString*>* const names = @[ @"A", @"B", @"X", @"Y", @"L3", @"R3", @"L", @"R", @"ZL", @"ZR", @"+", @"−" ];
  for (NSUInteger i = 0; i < names.count; ++i) {
    CATextLayer* const label = At<__strong CATextLayer*>(view, pad.label + ptrdiff_t(i * sizeof(id)));
    if (![label.string isEqual:names[i]]) {
      return false;
    }
  }
  return true;
}

// A page of the game's own (its manual) lies between the picture and the gamepad and is read by touch.
bool ShowsPage(UIView* pad) {
  static const Class web = NSClassFromString(@"WKWebView");
  for (UIView* view in pad.superview.subviews) {
    if (view == pad) {
      break;
    }
    if (web && !view.hidden) {
      for (UIView* inner in [@[view] arrayByAddingObjectsFromArray:view.subviews]) {
        if ([inner isKindOfClass:web]) {
          return true;
        }
      }
    }
  }
  return false;
}

// The game's frame rate stands where the skin has a key; it goes to the picture's lower edge, beside the capture button.
// The game puts it back whenever it lays out.
void MoveFigures(UIView* pad, CGRect controls) {
  bool above = false;
  for (UIView* view in pad.superview.subviews) {
    above = above || view == pad;
    if (above && [view isKindOfClass:UILabel.class] && CGSizeEqualToSize(view.frame.size, CGSizeMake(64, 22)) && CGRectIntersectsRect(view.frame, controls)) {
      view.frame = CGRectMake(controls.origin.x + 60, controls.origin.y - 41, 64, 22);
    }
  }
}

UIView* MetalView(UIView* view, UIView* pad, int depth) {
  if (view == pad) {
    return nil;
  }
  if ([view.layer isKindOfClass:CAMetalLayer.class]) {
    return view;
  }
  for (UIView* inner in depth ? view.subviews : @[]) {
    if (UIView* found = MetalView(inner, pad, depth - 1)) {
      return found;
    }
  }
  return nil;
}

Wanted Ask(UIView* view, const Pad& pad) {
  Wanted want;
  const CGSize size = view.bounds.size;
  UIView* menu = object_getIvar(view, pad.menu);
  want.controls = At<CGRect>(view, pad.controls);
  want.bottom = view.superview.safeAreaInsets.bottom;
  want.shown = view.window && size.height > size.width && !view.hidden && At<BOOL>(view, pad.separated) &&
      !At<BOOL>(view, pad.on_tv) && !At<BOOL>(view, pad.pad_off) && !At<BOOL>(view, pad.tap) &&
      want.controls.size.height >= 240 && [XenithPads dresses:kConsole] && !ShowsPage(view);
  want.menu = !menu.hidden;
  if (pad.hidden >= 0) {
    const BOOL* const hidden = &At<BOOL>(view, pad.hidden);  // left stick, cross, right stick, L3 and R3
    want.left = !hidden[0], want.cross = !hidden[1], want.right = !hidden[2], want.clicks = !hidden[3];
    want.swap = At<BOOL>(view, pad.swap);
  } else {
    want.right = want.clicks = At<BOOL>(view, pad.full);
  }
  if ([view respondsToSelector:@selector(padScale)]) {
    want.size = [(id<XenithSwitchGamepad>)view padScale] / 100.0;
  } else {
    const char* text = getenv("DM_TOUCH_SIZE_PORTRAIT");
    text = text && *text ? text : getenv("DM_TOUCH_SIZE");
    want.size = !text ? 1 : !std::strcmp(text, "small") ? 0.8 : !std::strcmp(text, "large") ? 1.2 : 1;
  }
  return want;
}

}  // namespace

@interface XenithSwitchKey : UIControl
@property(nonatomic) int button;  // -1: the menu
@property(nonatomic, copy) NSString *kind, *label;
@property(nonatomic) int color;
@end
@implementation XenithSwitchKey
@end

@interface XenithSwitchStick : UIView
@property(nonatomic) UIView* knob;
@property(nonatomic) id token;     // stands for the finger in the game's gamepad
@property(nonatomic) CGPoint tilt;  // -1 to 1, the game takes its dead zone off
@property(nonatomic) BOOL held;
@end
@implementation XenithSwitchStick
- (void)layoutSubviews {
  [super layoutSubviews];
  if (!self.held) {
    const CGFloat w = self.bounds.size.width;
    self.knob.bounds = CGRectMake(0, 0, w / 2, w / 2);
    self.knob.center = CGPointMake(w / 2, self.bounds.size.height / 2);
  }
}
@end

// The controls, over the game's. The arrangement and the touch rules are those of the other Switch games
// (emulators/switch/XenithMeloNXPad.swift, and NX18's framework).
@interface XenithSwitchPad : UIView
- (instancetype)initOver:(UIView*)game pad:(const Pad&)pad;
- (void)take:(const Wanted&)want;
- (void)letGo;
- (void)leave;
@end

@implementation XenithSwitchPad {
  __weak UIView* _game;
  Pad _pad;
  Wanted _want;
  UIView* _deck;
  NSArray<XenithSwitchKey*>*_cross, *_single;  // the cross: up, down, left, right
  XenithSwitchKey *_a, *_b, *_x, *_y, *_l, *_r, *_zl, *_zr, *_minus, *_plus, *_l3, *_r3, *_menu;
  XenithSwitchStick *_left, *_right;
  NSMapTable<UITouch*, id>* _fingers;  // a stick, or the set of keys under it
  NSSet<XenithSwitchKey*>* _held;
  NSObject* _keys;  // stands for the fingers on keys in the game's gamepad
}

- (XenithSwitchKey*)key:(int)button kind:(NSString*)kind label:(NSString*)label color:(int)color {
  XenithSwitchKey* key = [XenithSwitchKey new];
  key.button = button, key.kind = kind, key.label = label, key.color = color;
  key.userInteractionEnabled = NO;
  key.isAccessibilityElement = YES;
  key.accessibilityLabel = label;
  [_deck addSubview:key];
  return key;
}

- (instancetype)initOver:(UIView*)game pad:(const Pad&)pad {
  if ((self = [super initWithFrame:CGRectZero])) {
    _game = game;
    _pad = pad;
    self.multipleTouchEnabled = YES;
    self.backgroundColor = UIColor.blackColor;
    _deck = [UIView new];
    _deck.backgroundColor = [UIColor colorWithWhite:0.075 alpha:1];
    _deck.clipsToBounds = YES;
    [self addSubview:_deck];
    _cross = @[[self key:kUp kind:@"pad" label:@"Up" color:0], [self key:kDown kind:@"pad" label:@"Down" color:0],
               [self key:kLeft kind:@"pad" label:@"Left" color:0], [self key:kRight kind:@"pad" label:@"Right" color:0]];
    _a = [self key:kA kind:@"round" label:@"A" color:0], _b = [self key:kB kind:@"round" label:@"B" color:1];
    _x = [self key:kX kind:@"round" label:@"X" color:2], _y = [self key:kY kind:@"round" label:@"Y" color:3];
    _l = [self key:kL kind:@"shoulder" label:@"L" color:0], _r = [self key:kR kind:@"shoulder" label:@"R" color:0];
    _zl = [self key:kZL kind:@"shoulder" label:@"ZL" color:0], _zr = [self key:kZR kind:@"shoulder" label:@"ZR" color:0];
    _minus = [self key:kMinus kind:@"small" label:@"−" color:0], _plus = [self key:kPlus kind:@"small" label:@"+" color:0];
    _l3 = [self key:kL3 kind:@"small" label:@"L3" color:0], _r3 = [self key:kR3 kind:@"small" label:@"R3" color:0];
    _menu = [self key:-1 kind:@"menu" label:@"" color:0];
    _menu.accessibilityLabel = @"Menu";
    _single = @[_a, _b, _x, _y, _l, _r, _zl, _zr, _minus, _plus, _l3, _r3, _menu];
    _left = [XenithSwitchStick new], _right = [XenithSwitchStick new];
    for (XenithSwitchStick* stick in @[_left, _right]) {
      stick.userInteractionEnabled = NO;
      stick.token = [NSObject new];
      stick.isAccessibilityElement = YES;
      stick.accessibilityLabel = stick == _left ? @"Left stick" : @"Right stick";
      stick.knob = [UIView new];
      [stick addSubview:stick.knob];
      [_deck addSubview:stick];
    }
    _keys = [NSObject new];
    _fingers = [NSMapTable strongToStrongObjectsMapTable];
    _held = [NSSet set];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(setNeedsLayout) name:XenithPadSkinChanged object:nil];
  }
  return self;
}

- (void)take:(const Wanted&)want {
  if (want == _want) {
    return;
  }
  [self letGo];
  _want = want;
  self.frame = want.controls;
  _l3.hidden = _r3.hidden = !want.clicks;
  _left.hidden = !want.left, _right.hidden = !want.right;
  _menu.hidden = !want.menu;
  for (XenithSwitchKey* key in _cross) {
    key.hidden = !want.cross;
  }
  [self setNeedsLayout];
}

- (void)leave {
  [NSNotificationCenter.defaultCenter removeObserver:self];
  [self letGo];
  [XenithPads undress:_deck];
  [self removeFromSuperview];
}

static void Place(UIView* view, CGFloat x, CGFloat y, CGFloat w, CGFloat h) { view.frame = CGRectMake(x - w / 2, y - h / 2, w, h); }

- (void)four:(NSArray<UIView*>*)keys x:(CGFloat)x y:(CGFloat)y step:(CGFloat)step key:(CGFloat)key {
  Place(keys[0], x, y - step, key, key), Place(keys[1], x, y + step, key, key);
  Place(keys[2], x - step, y, key, key), Place(keys[3], x + step, y, key, key);
}

- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
  if (w <= 0 || h <= 0 || !self.window) {
    return;
  }
  _deck.frame = self.bounds;
  const CGFloat floor = h - std::max<CGFloat>(_want.bottom, 10), edge = std::clamp<CGFloat>(w * 0.035, 12, 24);
  const bool tall = h > w * 0.95;  // the groups below each other instead of side by side
  const CGFloat fits = std::min((w - 2 * edge) / (tall ? 328 : 434), (floor - 64) / (tall ? 340 : 236));
  // The player's size, as far as it fits.
  const CGFloat scale = std::min(std::clamp<CGFloat>(fits, 0.8, 1.35) * _want.size, std::max<CGFloat>(fits, 0.8));
  const CGFloat above = tall ? std::min(scale, (w - 2 * edge) / 372) : scale;  // of the uppermost row
  const CGFloat key = 41 * scale, step = 45 * scale, stick = 106 * scale, shoulder = 56 * above, row = 42 * above, rowY = 12 + row / 2;
  const CGFloat first = edge + shoulder / 2, second = first + shoulder + 8 * above;
  Place(_zl, first, rowY, shoulder, row), Place(_l, second, rowY, shoulder, row);
  Place(_r, w - second, rowY, shoulder, row), Place(_zr, w - first, rowY, shoulder, row);
  const CGFloat small = (tall ? 46 : 58) * std::min<CGFloat>(above, 1.15);
  Place(_minus, w / 2 - small / 2 - 4, rowY, row, row), Place(_plus, w / 2 + small / 2 + 4, rowY, row, row);
  const CGFloat cluster = step + key / 2;  // from the middle of a group of four to its outer edge
  const CGFloat highest = rowY + row / 2 + (tall ? 56 : 10) + cluster, lowest = floor - 6 - cluster - (tall ? key * 0.7 : 0);
  const CGFloat apart = std::min(lowest - highest, (tall ? 150 : 122) * scale), upper = (highest + lowest - apart) / 2, lower = upper + apart;
  const CGFloat outer = edge + std::max(stick / 2, cluster), inner = outer + (tall ? 24 : 78) * scale;
  Place(_left, outer, upper, stick, stick), Place(_right, w - inner, lower, stick, stick);
  [self four:_cross x:inner y:lower step:step key:key];
  [self four:_want.swap ? @[_y, _a, _x, _b] : @[_x, _b, _y, _a] x:w - outer y:upper step:step key:key];
  const CGFloat click = lower + (tall ? cluster + key * 0.2 : step);
  Place(_l3, edge + key / 2, click, key, key), Place(_r3, w - edge - key / 2, click, key, key);
  Place(_menu, w / 2, (tall ? rowY + row / 2 + 10 : upper - step - key / 2 + 4) + 20, 40, 40);
  [_left layoutIfNeeded], [_right layoutIfNeeded];
  NSMutableArray<NSDictionary*>* controls = [NSMutableArray array];
  for (XenithSwitchKey* each in _single) {
    if (!each.hidden) {
      [controls addObject:@{@"kind" : each.kind, @"label" : each.label, @"color" : @(each.color), @"view" : each}];
    }
  }
  for (XenithSwitchStick* each in @[_left, _right]) {
    if (!each.hidden) {
      [controls addObject:@{@"kind" : @"stick", @"label" : @"", @"color" : @0, @"view" : each, @"knob" : each.knob}];
    }
  }
  if (_want.cross) {
    [controls addObject:@{@"kind" : @"pad", @"label" : @"", @"color" : @0, @"views" : _cross}];
  }
  [XenithPads dress:_deck console:kConsole controls:controls];
}

#pragma mark - Touches

// All come here but the brush key's, so that a finger can slide from key to key and the cross has its diagonals.
- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
  UIView* hit = [super hitTest:point withEvent:event];
  return !hit || [hit isKindOfClass:UIControl.class] ? hit : self;
}

// How far from a control's middle, 1 at its edge.
static CGFloat Reach(CGPoint point, UIView* view, bool round) {
  const CGFloat dx = std::abs(point.x - view.center.x) / (view.bounds.size.width / 2);
  const CGFloat dy = std::abs(point.y - view.center.y) / (view.bounds.size.height / 2);
  return round ? std::hypot(dx, dy) : std::max(dx, dy);
}

- (NSSet<XenithSwitchKey*>*)keysAt:(CGPoint)point within:(CGFloat)limit {
  if (_want.cross) {
    const CGFloat key = _cross[0].bounds.size.width;
    const CGFloat dx = point.x - _cross[0].center.x, dy = point.y - _cross[2].center.y, far = std::hypot(dx, dy);
    if (far <= _cross[2].center.y - _cross[0].center.y + key * 0.7) {
      NSMutableSet* on = [NSMutableSet set];
      if (far > key * 0.25) {  // eight directions of 45 degrees
        if (std::abs(dx) > far * 0.383) {
          [on addObject:_cross[dx < 0 ? 2 : 3]];
        }
        if (std::abs(dy) > far * 0.383) {
          [on addObject:_cross[dy < 0 ? 0 : 1]];
        }
      }
      return on;
    }
  }
  XenithSwitchKey* near = nil;
  for (XenithSwitchKey* key in _single) {
    const CGFloat reach = key.hidden ? INFINITY : Reach(point, key, ![key.kind isEqualToString:@"shoulder"]);
    if (reach <= limit) {
      limit = reach, near = key;
    }
  }
  return near ? [NSSet setWithObject:near] : [NSSet set];
}

- (void)move:(XenithSwitchStick*)stick to:(CGPoint)point {
  const CGFloat reach = stick.bounds.size.width * 0.36;
  CGFloat dx = (point.x - stick.center.x) / reach, dy = (point.y - stick.center.y) / reach;
  const CGFloat far = std::max<CGFloat>(std::hypot(dx, dy), 1);
  dx /= far, dy /= far;
  stick.knob.center = CGPointMake(CGRectGetMidX(stick.bounds) + dx * reach, CGRectGetMidY(stick.bounds) + dy * reach);
  stick.tilt = CGPointMake(dx, dy);
}

- (void)rest:(XenithSwitchStick*)stick {
  stick.held = NO;
  stick.tilt = CGPointZero;
  [UIView animateWithDuration:0.12 animations:^{ stick.knob.center = CGPointMake(CGRectGetMidX(stick.bounds), CGRectGetMidY(stick.bounds)); }];
}

// Tells the game's gamepad as if the fingers were on its own controls: keys as a finger on its round buttons, which takes
// any button, and each stick as a finger so far from its middle.
- (void)tell {
  NSMutableSet<XenithSwitchKey*>* now = [NSMutableSet set];
  for (UITouch* touch in _fingers) {
    id at = [_fingers objectForKey:touch];
    if ([at isKindOfClass:NSSet.class]) {
      [now unionSet:at];
    }
  }
  uint64_t bits = 0;
  for (XenithSwitchKey* key in now) {
    key.highlighted = YES;
    bits |= key.button >= 0 ? 1ull << key.button : 0;
  }
  for (XenithSwitchKey* key in _held) {
    if (![now containsObject:key]) {
      key.highlighted = NO;
    }
  }
  _held = now;
  UIView* game = _game;
  if (!game.window) {  // it is being quit
    return;
  }
  NSMapTable* face = object_getIvar(game, _pad.face);
  bits ? [face setObject:@(bits) forKey:_keys] : [face removeObjectForKey:_keys];
  id<XenithSwitchGamepad> pad = (id<XenithSwitchGamepad>)game;
  for (int i = 0; i < 2; ++i) {
    XenithSwitchStick* stick = i ? _right : _left;
    __strong id* const finger = &At<__strong id>(game, _pad.stick + i * ptrdiff_t(sizeof(id)));
    if (stick.held) {
      const CGPoint home = [pad stickHome];
      const CGFloat full = [pad stickR:i];
      if (i) {
        At<CGPoint>(game, _pad.right_centre) = home;  // it has no place of its own
      }
      At<CGPoint>(game, _pad.stick_now + i * ptrdiff_t(sizeof(CGPoint))) = CGPointMake(home.x + stick.tilt.x * full, home.y + stick.tilt.y * full);
      *finger = stick.token;
    } else if (*finger == stick.token) {
      *finger = nil;
    }
  }
  [pad recompute];
}

- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  for (UITouch* touch in touches) {
    const CGPoint point = [touch locationInView:_deck];
    NSSet* direct = [self keysAt:point within:1];
    XenithSwitchStick* on = nil;
    if (!direct.count) {
      for (XenithSwitchStick* stick in @[_left, _right]) {
        if (!stick.hidden && !stick.held && Reach(point, stick, true) <= 1.15) {
          on = stick;
          break;
        }
      }
    }
    if (on) {
      on.held = YES;
      [_fingers setObject:on forKey:touch];
      [self move:on to:point];
    } else {
      [_fingers setObject:direct.count ? direct : [self keysAt:point within:1.35] forKey:touch];
    }
  }
  [self tell];
}

- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  for (UITouch* touch in touches) {
    id at = [_fingers objectForKey:touch];
    const CGPoint point = [touch locationInView:_deck];
    if ([at isKindOfClass:XenithSwitchStick.class]) {
      [self move:at to:point];
    } else if (at) {
      [_fingers setObject:[self keysAt:point within:1.35] forKey:touch];
    }
  }
  [self tell];
}

- (void)end:(NSSet<UITouch*>*)touches menu:(BOOL)may {
  BOOL menu = NO;
  for (UITouch* touch in touches) {
    id at = [_fingers objectForKey:touch];
    [_fingers removeObjectForKey:touch];
    if ([at isKindOfClass:XenithSwitchStick.class]) {
      [self rest:at];
    } else {
      menu |= [at containsObject:_menu];
    }
  }
  [self tell];
  if (menu && may) {
    [self openMenu];
  }
}

- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event { [self end:touches menu:YES]; }
- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event { [self end:touches menu:NO]; }

- (void)letGo {
  if (!_fingers.count) {
    return;
  }
  for (UITouch* touch in _fingers) {
    id at = [_fingers objectForKey:touch];
    if ([at isKindOfClass:XenithSwitchStick.class]) {
      [self rest:at];
    }
  }
  [_fingers removeAllObjects];
  [self tell];
}

// The game's own menu, which hangs from its own button below the skin. With nothing held behind it.
- (void)openMenu {
  [self letGo];
  UIView* game = _game;
  UIButton* button = game ? object_getIvar(game, _pad.menu) : nil;
  if (![button isKindOfClass:UIButton.class] || button.hidden) {
    return;
  }
  if ([game respondsToSelector:@selector(showMenu)]) {
    [(id<XenithSwitchGamepad>)game showMenu];  // it fades when it is not used
  }
  button.center = [game convertPoint:_menu.center fromView:_deck];  // the menu opens where the finger was
  [button performPrimaryAction];
}
@end

#pragma mark - The picture upright

// Settings, Picture: these games stretch and fill in landscape only, and upright leave bars above and below the picture. As
// the other Switch games do, the picture covers all there is above the controls on a screen as wide as an open Duo's. The
// game draws as before; only its view is scaled, as XenithSwitch does in landscape. That one leaves a scale of others alone,
// but takes the view some games keep around an upright picture for a landscape screen: its scale goes first.
@interface XenithSwitchPicture : NSObject
- (void)follow:(UIView*)game pad:(const Pad&)pad;
- (void)leave;
@end

// A view's frame means something else while it is scaled, and the game sets it at every layout, which a new scale brings
// about: this one view then takes its size and place instead. NO when it is not a plain view.
static BOOL KeepsItsSize(UIView* view) {
  Class const own = object_getClass(view);
  static const char* const kEnd = "_XenithPicture";
  const std::string name = class_getName(own);
  if (name.ends_with(kEnd)) {
    return YES;
  }
  if (own != view.class) {
    return NO;
  }
  Class made = objc_lookUpClass((name + kEnd).c_str());
  if (!made) {
    made = objc_allocateClassPair(own, (name + kEnd).c_str(), 0);
    if (!made) {
      return NO;
    }
    class_addMethod(made, @selector(setFrame:), imp_implementationWithBlock(^(UIView* me, CGRect frame) {
                      me.bounds = CGRectMake(0, 0, frame.size.width, frame.size.height);
                      me.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
                    }), method_getTypeEncoding(class_getInstanceMethod(UIView.class, @selector(setFrame:))));
    objc_registerClassPair(made);
  }
  object_setClass(view, made);
  return YES;
}

@implementation XenithSwitchPicture {
  __weak UIView *_view, *_root, *_ready;
  CGAffineTransform _set;
  BOOL _on, _clipped;
}

// What the picture is to cover, in the game's root view; nothing where the game's own way stays.
static CGRect Above(UIView* game, const Pad& pad) {
  const CGSize size = game.bounds.size;
  const char* const fit = getenv("DM_PICTURE_FIT");
  if (!game.window || size.height <= size.width || size.height >= size.width * 1.7 || !fit || (std::strcmp(fit, "stretch") && std::strcmp(fit, "fill")) ||
      !At<BOOL>(game, pad.separated) || At<BOOL>(game, pad.on_tv) || ShowsPage(game)) {
    return CGRectZero;
  }
  CGFloat bottom = CGRectGetMinY(At<CGRect>(game, pad.controls));
  UIResponder* const root = game.superview.nextResponder;  // half open the picture ends at the fold
  if ([root respondsToSelector:NSSelectorFromString(@"partiallyOpen")] && [[(id)root valueForKey:@"partiallyOpen"] boolValue]) {
    bottom = pad.upper >= 0 ? std::min(bottom, CGRectGetMaxY(At<CGRect>(game, pad.upper))) : 0;
  }
  return bottom > 0 ? CGRectMake(0, 0, size.width, bottom) : CGRectZero;
}

- (void)follow:(UIView*)game pad:(const Pad&)pad {
  const CGRect above = Above(game, pad);
  if (_on && (!_view.window || CGRectIsEmpty(above))) {
    [self leave];
  }
  UIView* const root = game.superview;
  if (CGRectIsEmpty(above)) {
    // In landscape XenithSwitch scales it, which the game's layouts would undo in the same way.
    const char* const fit = getenv("DM_PICTURE_FIT");
    if (fit && !std::strcmp(fit, "stretch") && !_ready) {
      if (UIView* const picture = MetalView(root, game, 3); picture && CGAffineTransformIsIdentity(picture.transform)) {
        _ready = KeepsItsSize(picture) ? picture : nil;
      }
    }
    return;
  }
  UIView* const picture = _on ? _view : MetalView(root, game, 3);
  if (!picture || (!_on && !KeepsItsSize(picture))) {
    return;
  }
  const CGSize size = picture.bounds.size;
  if (size.width <= 0 || size.height <= 0) {
    return;
  }
  CGFloat x = above.size.width / size.width, y = above.size.height / size.height;
  if (!std::strcmp(getenv("DM_PICTURE_FIT"), "fill")) {
    x = y = std::max(x, y);
  }
  if (!(x >= 0.99 && y >= 0.99 && x <= 4 && y <= 4)) {
    return;
  }
  const CGPoint middle = [picture.superview convertPoint:CGPointMake(CGRectGetMidX(above), CGRectGetMidY(above)) fromView:root];
  const CGAffineTransform want = CGAffineTransformMake(x, 0, 0, y, middle.x - picture.center.x, middle.y - picture.center.y);
  if (!_on) {
    _view = picture, _root = root;
    _clipped = picture.superview != root && picture.superview.clipsToBounds;
    _on = YES;
    xenith::Log(std::format("switch picture: {} upright, {:.0f}x{:.0f} by {:.3f} and {:.3f}", getenv("DM_PICTURE_FIT"), size.width, size.height, x, y));
  }
  if (_clipped) {
    picture.superview.clipsToBounds = NO;
  }
  if (!CGAffineTransformEqualToTransform(want, picture.transform)) {
    [UIView performWithoutAnimation:^{ picture.transform = want; }];
    _set = want;
  }
  const CGRect target = CGRectMake(CGRectGetMidX(above) - size.width * x / 2, CGRectGetMidY(above) - size.height * y / 2, size.width * x, size.height * y);
  // A finger on the picture means what is seen there. The game puts its own back when it lays out.
  if (pad.picture >= 0 && !CGRectEqualToRect(At<CGRect>(game, pad.picture), target)) {
    At<CGRect>(game, pad.picture) = target;
    if (pad.clip >= 0) {
      At<CGRect>(game, pad.clip) = above;
    }
  }
}

- (void)leave {
  if (!_on) {
    return;
  }
  _on = NO;
  UIView* const view = _view;
  [UIView performWithoutAnimation:^{
    if (CGAffineTransformEqualToTransform(view.transform, self->_set)) {
      view.transform = CGAffineTransformIdentity;
    }
    if (self->_clipped) {
      view.superview.clipsToBounds = YES;
    }
    [self->_root setNeedsLayout];
    [self->_root layoutIfNeeded];
  }];
  _view = _root = nil;
}
@end

#pragma mark - While a game runs

@interface XenithSwitchPadWatch : NSObject
@end

@implementation XenithSwitchPadWatch {
  NSTimer* _timer;
  __weak UIView* _game;
  Pad _pad;
  XenithSwitchPad* _skin;
  XenithSwitchPicture* _picture;
  BOOL _menuWasOpen;
  int _until;  // looks left before the next search, which goes through every view
}

- (void)start {
  [self stop];
  __weak XenithSwitchPadWatch* weak = self;
  _timer = [NSTimer timerWithTimeInterval:1.0 / 15 repeats:YES block:^(NSTimer*) { [weak look]; }];
  _timer.tolerance = 0.01;
  [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)stop {
  [_timer invalidate];
  _timer = nil;
  [_skin leave];
  _skin = nil;
  [_picture leave];
  _picture = nil;
  _game = nil;
  _pad = {};
  _until = 0;
}

- (UIView*)gamepadIn:(UIView*)view depth:(int)depth {
  static NSRegularExpression* const name = [NSRegularExpression regularExpressionWithPattern:@"^DmFw_[0-9A-F]{16}(_\\w+)?_DmGamepad$" options:0 error:nil];
  NSString* type = NSStringFromClass(view.class);
  if ([type hasSuffix:@"_DmGamepad"] && [name firstMatchInString:type options:0 range:NSMakeRange(0, type.length)]) {
    return view;
  }
  for (UIView* inner in depth ? view.subviews : @[]) {
    if (UIView* found = [self gamepadIn:inner depth:depth - 1]) {
      return found;
    }
  }
  return nil;
}

- (void)look {
  UIView* game = _game;
  if (!game.window) {
    [_skin leave];
    _skin = nil;
    [_picture leave];
    _game = game = nil;
    if (--_until > 0) {
      return;
    }
    _until = 6;
    for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
      for (UIWindow* window in [scene isKindOfClass:UIWindowScene.class] ? ((UIWindowScene*)scene).windows : @[]) {
        game = game ?: (window.hidden ? nil : [self gamepadIn:window depth:8]);
      }
    }
    if (!game) {
      return;
    }
    _game = game;
    if (game.class != _pad.type) {
      _pad = Read(game.class);
      const bool own = [game respondsToSelector:@selector(fwKind)] || [game respondsToSelector:@selector(panelToggle)];
      _pad.fits = _pad.fits && !own && Numbered(game, _pad);
      xenith::Log(std::string("switch pad: ") + class_getName(game.class) +
                  (own ? " brings its skins" : !_pad.fits ? " is not the gamepad Xenith knows: its own controls stay" : _pad.full >= 0 ? " takes skins (older)" : " takes skins"));
    }
  }
  if (!_pad.fits) {
    return;
  }
  _picture = _picture ?: [XenithSwitchPicture new];
  [_picture follow:game pad:_pad];
  const Wanted want = Ask(game, _pad);
  if (!want.shown) {
    if (_skin) {
      [_skin leave];
      _skin = nil;
      [game setNeedsLayout];  // its menu button back to its place, and the frame rate
      [game.superview setNeedsLayout];
    }
    return;
  }
  if (!_skin) {
    _skin = [[XenithSwitchPad alloc] initOver:game pad:_pad];
    [game.superview insertSubview:_skin aboveSubview:game];
  }
  [_skin take:want];
  MoveFigures(game, want.controls);
  const BOOL open = _pad.menu_open >= 0 && At<BOOL>(game, _pad.menu_open);
  if (open && !_menuWasOpen) {
    [_skin letGo];
  }
  _menuWasOpen = open;
}
@end

namespace xenith {

void SkinSwitchPad(bool playing) {
  static XenithSwitchPadWatch* const watch = [XenithSwitchPadWatch new];
  playing ? [watch start] : [watch stop];
}

}  // namespace xenith
