#import "pad_skins.h"

#import <objc/runtime.h>

#include <algorithm>
#include <cmath>

#import "../emulators/retro/skins.h"
#import "pad_places.h"

namespace xr {
// What the drawing asks of the retro part. Here the places and names of the keys come with each call.
const Machine* g_machine;
const std::vector<Key>& Keys() {
  static const std::vector<Key> none;
  return none;
}
// Of the retro consoles' own controls, which are not drawn here.
int Sticks() { return 0; }
const std::array<unsigned, 4>* SecondPad() { return nullptr; }
bool Offered(NSString*) { return false; }
}  // namespace xr

namespace {

struct Pad {
  const char* id;
  NSString* name;
  xr::Machine machine;
};

xr::Machine Drawn(const char* id, unsigned seed) {
  xr::Machine machine{};
  machine.id = id;
  machine.name = id;
  machine.shoulders = machine.four = machine.sticks = true;
  machine.achievements = seed;  // so that the grain of the wood and the like differ
  return machine;
}

const std::array<Pad, 9>& Pads() {
  static const std::array<Pad, 9> pads = {{
      {"xbox360", @"Xbox 360", Drawn("xbox360", 10)},
      {"ps2", @"PlayStation 2", Drawn("ps2", 21)},
      {"psp", @"PSP", Drawn("psp", 41)},
      {"vita", @"PlayStation Vita", Drawn("vita", 42)},
      {"gamecube", @"GameCube", Drawn("gamecube", 16)},
      {"wii", @"Wii", Drawn("wii", 19)},
      {"wiiu", @"Wii U", Drawn("wiiu", 20)},
      {"switch", @"Nintendo Switch", Drawn("switch", 23)},
      {"cloud", @"Cloud Gaming", Drawn("cloud", 33)},  // Xbox, GeForce NOW and Luna (apps/cloud/CloudPad.swift)
  }};
  return pads;
}

const Pad* PadOf(NSString* console) {
  for (const Pad& pad : Pads()) {
    if ([console isEqualToString:@(pad.id)]) {
      return &pad;
    }
  }
  return nullptr;
}

NSString* KeyOf(NSString* console) { return [@"PadSkin." stringByAppendingString:console]; }

// The app's own settings: a game in play has others as its standard ones.
NSString* StyleOf(NSString* console) {
  NSString* style = [NSUserDefaults.standardUserDefaults stringForKey:KeyOf(console)] ?: @"original";
  return PadOf(console) && ![style isEqualToString:@"none"] ? style : nil;
}

UIImage* DeckImage(NSString* style, NSString* console, CGSize size, NSArray<NSDictionary*>* controls, CGFloat scale) {
  xr::g_machine = &PadOf(console)->machine;
  return xr::DrawnDeck(style, size, controls, scale);
}

UIImage* ButtonImage(NSString* style, NSString* console, NSString* kind, NSString* label, NSInteger color, CGSize size, CGFloat scale) {
  xr::g_machine = &PadOf(console)->machine;
  NSString* what = [NSString stringWithFormat:@"%@|%@|%ld", kind, [label ?: @"" stringByReplacingOccurrencesOfString:@"/" withString:@"⁄"], long(color)];
  return xr::DrawnPicture([[@"xenith:" stringByAppendingString:style] stringByAppendingPathComponent:what], size, scale);
}

CGFloat Scale() { return UIScreen.mainScreen.scale; }

const void* const kDressed = &kDressed;

}  // namespace

// A button's picture, over what the button draws itself. It gives way while the button is held.
@interface XenithPadLook : UIImageView
@end

@implementation XenithPadLook {
  NSArray<UIControl*>* _followed;
  UIImageView* _leaning;  // a pad's picture: inside this flat view it cannot cut through the case and the other buttons
}

- (void)follow:(NSArray<UIControl*>*)controls {
  for (UIControl* control in _followed) {
    [control removeObserver:self forKeyPath:@"highlighted"];
  }
  _followed = controls;
  if (controls.count > 1 && !_leaning) {
    _leaning = [[UIImageView alloc] initWithImage:self.image];
    _leaning.frame = self.bounds;
    [self addSubview:_leaning];
    self.image = nil;
  }
  for (UIControl* control in controls) {
    [control addObserver:self forKeyPath:@"highlighted" options:0 context:nil];
  }
}

- (void)observeValueForKeyPath:(NSString*)path ofObject:(id)object change:(NSDictionary*)change context:(void*)context {
  if (_followed.count == 1) {
    const bool held = _followed[0].highlighted;
    self.transform = held ? CGAffineTransformMakeScale(0.93, 0.93) : CGAffineTransformIdentity;
    self.alpha = held ? 0.78 : 1;
    return;
  }
  // A pad leans to the side that is held.
  const auto held = [&](NSUInteger i) { return self->_followed[i].highlighted ? 1.0 : 0.0; };
  const CGFloat x = held(3) - held(2), y = held(1) - held(0);
  CATransform3D lean = CATransform3DIdentity;
  lean.m34 = -1.0 / 260;
  if (x != 0 || y != 0) {
    lean = CATransform3DRotate(lean, 0.3, -y, x, 0);
  }
  _leaning.layer.transform = lean;
}

- (void)dealloc {
  [self follow:nil];
}
@end

// The key that changes the skin.
@interface XenithSkinKey : UIControl
- (instancetype)initWithConsole:(NSString*)console;
@end

@implementation XenithSkinKey {
  NSString* _console;
  NSString* _made;
  UIImageView* _look;
  UIResponder* _listener;  // for a keyboard, before the menu was opened
}

- (instancetype)initWithConsole:(NSString*)console {
  if ((self = [super initWithFrame:CGRectZero])) {
    _console = [console copy];
    _look = [UIImageView new];
    [self addSubview:_look];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = @"Next Skin";
    self.contextMenuInteractionEnabled = YES;
    [self addTarget:self action:@selector(next) forControlEvents:UIControlEventTouchUpInside];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(setNeedsLayout) name:XenithPadSkinChanged object:nil];
  }
  return self;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  NSString* style = StyleOf(_console);
  const CGSize size = self.bounds.size;
  self.hidden = !style;
  NSString* made = [NSString stringWithFormat:@"%@ %@", style, NSStringFromCGSize(size)];
  if (style && size.width > 0 && ![made isEqualToString:_made]) {
    _made = made;
    _look.image = ButtonImage(style, _console, @"small", @"skin", 0, size, Scale());
  }
  _look.bounds = self.bounds;
  _look.center = CGPointMake(size.width / 2, size.height / 2);
}

- (void)setHighlighted:(BOOL)highlighted {
  [super setHighlighted:highlighted];
  _look.transform = highlighted ? CGAffineTransformMakeScale(0.93, 0.93) : CGAffineTransformIdentity;
  _look.alpha = highlighted ? 0.78 : 1;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent*)event { return CGRectContainsPoint(CGRectInset(self.bounds, -5, -5), point); }

- (void)next {
  NSString* now = StyleOf(_console);
  size_t at = 0;
  for (size_t i = 0; i < xr::kSkinStyles.size(); ++i) {
    at = [now isEqualToString:@(xr::kSkinStyles[i].id)] ? i + 1 : at;
  }
  [self choose:@(xr::kSkinStyles[at % xr::kSkinStyles.size()].id)];
}

- (void)choose:(NSString*)style {
  UIWindow* window = self.window;  // the game may put another key in this one's place
  const CGPoint at = [self convertPoint:CGPointMake(self.bounds.size.width / 2, -30) toView:window];
  NSString* name = @"No skin. Upright Skins in Xenith's settings brings it back.";
  for (const xr::SkinStyle& each : xr::kSkinStyles) {
    name = [style isEqualToString:@(each.id)] ? each.title : name;
  }
  [NSUserDefaults.standardUserDefaults setObject:style forKey:KeyOf(_console)];
  [NSNotificationCenter.defaultCenter postNotificationName:XenithPadSkinChanged object:nil];

  static __weak UILabel* shown;
  [shown removeFromSuperview];
  UILabel* label = [UILabel new];
  label.text = name;
  label.numberOfLines = 2;
  label.textAlignment = NSTextAlignmentCenter;
  label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
  label.textColor = UIColor.whiteColor;
  label.backgroundColor = [UIColor colorWithWhite:0.05 alpha:0.86];
  label.clipsToBounds = YES;
  const CGSize fits = [label sizeThatFits:CGSizeMake(260, 80)];
  label.frame = CGRectIntegral(CGRectMake(at.x - fits.width / 2 - 16, at.y - fits.height / 2 - 8, fits.width + 32, fits.height + 16));
  label.layer.cornerRadius = 16;
  [window addSubview:label];
  shown = label;
  [UIView animateWithDuration:0.35 delay:style.length && ![style isEqualToString:@"none"] ? 0.9 : 3 options:0 animations:^{ label.alpha = 0; }
                   completion:^(BOOL) { [label removeFromSuperview]; }];
}

- (UIContextMenuConfiguration*)contextMenuInteraction:(UIContextMenuInteraction*)interaction configurationForMenuAtLocation:(CGPoint)location {
  // A screen that listens for a hardware keyboard, as PPSSPP's does, would get the soft one with the menu.
  for (UIResponder* each = self.nextResponder; each && !_listener; each = each.nextResponder) {
    _listener = each.isFirstResponder ? each : nil;
  }
  [_listener resignFirstResponder];
  __weak XenithSkinKey* weakSelf = self;
  return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu*(NSArray<UIMenuElement*>*) {
    XenithSkinKey* key = weakSelf;
    if (!key) {
      return nil;
    }
    NSString* now = StyleOf(key->_console);
    NSMutableArray<UIMenuElement*>* all = [NSMutableArray array];
    const auto add = ^(NSString* title, NSString* style) {
      UIAction* one = [UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction*) { [weakSelf choose:style]; }];
      one.state = [now isEqualToString:style] ? UIMenuElementStateOn : UIMenuElementStateOff;
      [all addObject:one];
    };
    for (const xr::SkinStyle& each : xr::kSkinStyles) {
      add(each.title, @(each.id));
    }
    add(@"None", @"none");
    return [UIMenu menuWithTitle:@"Skin" children:all];
  }];
}

- (void)contextMenuInteraction:(UIContextMenuInteraction*)interaction willEndForConfiguration:(UIContextMenuConfiguration*)configuration
                      animator:(id<UIContextMenuInteractionAnimating>)animator {
  [super contextMenuInteraction:interaction willEndForConfiguration:configuration animator:animator];
  UIResponder* listener = _listener;
  _listener = nil;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ [listener becomeFirstResponder]; });
}
@end

// A place for that key on a deck whose controls are where somebody else put them: near the middle, rather high than low.
static CGRect FreePlace(CGSize size, NSArray<NSDictionary*>* controls) {
  const CGFloat side = std::clamp<CGFloat>(size.width * 0.085, 34, 42);
  CGFloat height = size.height * 0.3;
  for (NSDictionary* control in controls) {
    if ([control[@"kind"] isEqualToString:@"menu"]) {
      height = CGRectGetMidY([control[@"frame"] CGRectValue]);  // beside the menu's key
    }
  }
  CGFloat best = CGFLOAT_MAX;
  CGRect found = CGRectNull;
  for (CGFloat y = side / 2 + 10; y < size.height - side / 2 - 24; y += 3) {
    for (CGFloat x = side / 2 + 12; x < size.width - side / 2 - 12; x += 3) {
      const CGFloat cost = std::abs(x - size.width / 2) + 1.3 * std::abs(y - height);
      if (cost >= best) {
        continue;
      }
      const CGRect at = CGRectMake(x - side / 2, y - side / 2, side, side);
      bool clear = true;
      for (NSDictionary* control in controls) {
        const CGRect r = [control[@"frame"] CGRectValue];
        const bool wide = [control[@"kind"] isEqualToString:@"stick"] || [control[@"kind"] isEqualToString:@"pad"];
        clear = clear && !CGRectIntersectsRect(at, CGRectInset(r, wide ? -r.size.width * 0.1 - 4 : -8, wide ? -r.size.width * 0.1 - 4 : -8));
      }
      if (clear) {
        best = cost;
        found = at;
      }
    }
  }
  return found;
}

// What `dress` did to a deck, and how it was before.
@interface XenithDressed : NSObject
@property(nonatomic) UIImageView* body;
@property(nonatomic) NSMutableArray<XenithPadLook*>* looks;
@property(nonatomic) NSMutableArray<void (^)(void)>* undo;
@property(nonatomic) NSString* made;
@property(nonatomic) XenithSkinKey* key;
@end
@implementation XenithDressed
@end

@implementation XenithPads

+ (BOOL)dresses:(NSString*)console {
  return StyleOf(console) != nil;
}

+ (UIImage*)deck:(CGSize)size console:(NSString*)console controls:(NSArray<NSDictionary*>*)controls {
  NSString* style = StyleOf(console);
  return style && size.width > 0 && size.height > 0 ? DeckImage(style, console, size, controls, Scale()) : nil;
}

+ (UIImage*)button:(NSString*)kind label:(NSString*)label color:(NSInteger)color size:(CGSize)size console:(NSString*)console {
  NSString* style = StyleOf(console);
  return style && size.width > 0 && size.height > 0 ? ButtonImage(style, console, kind, label, color, size, Scale()) : nil;
}

+ (NSDictionary<NSString*, NSValue*>*)places:(CGSize)size bottom:(CGFloat)bottom console:(NSString*)console keys:(NSArray<NSString*>*)keys {
  std::set<std::string> wanted;
  for (NSString* key in keys) {
    wanted.insert(key.UTF8String);
  }
  NSMutableDictionary* found = [NSMutableDictionary dictionary];
  for (const auto& [key, place] : xpads::Find(size, bottom, console.UTF8String, wanted)) {
    found[@(key.c_str())] = [NSValue valueWithCGRect:place.frame];
  }
  return found;
}

+ (CGRect)skinPlace:(CGSize)size controls:(NSArray<NSDictionary*>*)controls {
  return FreePlace(size, controls);
}

+ (UIControl*)skinKey:(NSString*)console {
  return [[XenithSkinKey alloc] initWithConsole:console];
}

+ (void)undress:(UIView*)deck {
  XenithDressed* dressed = objc_getAssociatedObject(deck, kDressed);
  if (!dressed) {
    return;
  }
  objc_setAssociatedObject(deck, kDressed, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [dressed.body removeFromSuperview];
  [dressed.key removeFromSuperview];
  for (XenithPadLook* look in dressed.looks) {
    [look follow:nil];
    [look removeFromSuperview];
  }
  for (void (^undo)(void) in dressed.undo) {
    undo();
  }
}

+ (BOOL)dress:(UIView*)deck console:(NSString*)console controls:(NSArray<NSDictionary*>*)controls {
  NSString* style = StyleOf(console);
  if (!style || deck.bounds.size.width < 1 || deck.bounds.size.height < 1) {
    [self undress:deck];
    return NO;
  }
  // Where everything is now; the same as last time needs nothing more. Four keys that are no longer a cross are four.
  NSMutableArray<NSMutableDictionary*>* placed = [NSMutableArray array];
  NSMutableString* made = [NSMutableString stringWithFormat:@"%@ %@ %@", style, console, NSStringFromCGRect(deck.bounds)];
  const auto frame = [&](UIView* view) { return [deck convertRect:view.bounds fromView:view]; };
  bool key_placed = false;
  for (NSDictionary* control in controls) {
    if ([control[@"kind"] isEqualToString:@"skin"]) {
      key_placed = true;
      [placed addObject:[@{@"kind" : @"small", @"label" : @"skin", @"color" : @0, @"frame" : control[@"frame"]} mutableCopy]];
      [made appendFormat:@" skin %@", NSStringFromCGRect([control[@"frame"] CGRectValue])];
      continue;
    }
    NSArray<UIView*>* views = control[@"views"];
    NSMutableArray<NSDictionary*>* parts = [NSMutableArray array];
    if (views) {
      CGRect all = CGRectNull;
      for (UIView* view in views) {
        all = CGRectUnion(all, frame(view));
      }
      const auto off = [&](NSUInteger i, CGFloat x, CGFloat y) {
        const CGRect r = frame(views[i]);
        return std::hypot(CGRectGetMidX(r) - x, CGRectGetMidY(r) - y) > r.size.width * 0.35;
      };
      const CGFloat x = CGRectGetMidX(all), y = CGRectGetMidY(all), w = views[0].bounds.size.width / 2;
      if (std::abs(all.size.width - all.size.height) > w || off(0, x, CGRectGetMinY(all) + w) || off(1, x, CGRectGetMaxY(all) - w) ||
          off(2, CGRectGetMinX(all) + w, y) || off(3, CGRectGetMaxX(all) - w, y)) {
        NSArray<NSString*>* arrows = @[ @"▲", @"▼", @"◀", @"▶" ];
        for (NSUInteger i = 0; i < 4; ++i) {
          [parts addObject:@{@"kind" : @"small", @"label" : arrows[i], @"view" : views[i], @"frame" : [NSValue valueWithCGRect:frame(views[i])]}];
        }
      } else {
        NSMutableDictionary* pad = [control mutableCopy];
        pad[@"frame"] = [NSValue valueWithCGRect:all];
        [parts addObject:pad];
      }
    } else {
      UIView* view = control[@"view"];
      if (view.hidden) {
        continue;
      }
      NSMutableDictionary* one = [control mutableCopy];
      one[@"frame"] = one[@"frame"] ?: [NSValue valueWithCGRect:frame(view)];
      NSString* kind = one[@"kind"];
      if ([kind isEqualToString:@"small"] || [kind isEqualToString:@"menu"]) {  // round, whatever may be touched
        const CGRect r = [one[@"frame"] CGRectValue];
        const CGFloat side = MIN(r.size.width, r.size.height);
        one[@"frame"] = [NSValue valueWithCGRect:CGRectMake(CGRectGetMidX(r) - side / 2, CGRectGetMidY(r) - side / 2, side, side)];
      }
      [parts addObject:one];
    }
    for (NSDictionary* part in parts) {
      [placed addObject:[part mutableCopy]];
      const CGRect r = [part[@"frame"] CGRectValue];
      [made appendFormat:@" %@ %@ %.1f %.1f %.1f %.1f", part[@"kind"], part[@"label"], r.origin.x, r.origin.y, r.size.width, r.size.height];
    }
  }
  XenithDressed* before = objc_getAssociatedObject(deck, kDressed);
  if ([before.made isEqualToString:made]) {
    [deck sendSubviewToBack:before.body];
    for (XenithPadLook* look in before.looks) {
      if (look.superview == deck) {
        [deck insertSubview:look aboveSubview:before.body];
      }
    }
    return YES;
  }
  [self undress:deck];
  if (!key_placed) {
    const CGRect at = FreePlace(deck.bounds.size, placed);
    if (!CGRectIsNull(at)) {
      [placed addObject:[@{@"kind" : @"small", @"label" : @"skin", @"color" : @0, @"frame" : [NSValue valueWithCGRect:at]} mutableCopy]];
    }
  }
  XenithDressed* dressed = [XenithDressed new];
  dressed.made = made;
  dressed.looks = [NSMutableArray array];
  dressed.undo = [NSMutableArray array];
  dressed.body = [[UIImageView alloc] initWithImage:DeckImage(style, console, deck.bounds.size, placed, Scale())];
  dressed.body.frame = deck.bounds;
  dressed.body.layer.zPosition = -1000;  // a pressed cross leans in 3D: its far side stays above the case
  [deck insertSubview:dressed.body atIndex:0];
  const auto keep = [&](UIView* view, CGFloat alpha) {
    const CGFloat was = view.alpha;
    view.alpha = alpha;
    [dressed.undo addObject:^{ view.alpha = was; }];
  };
  const auto look = [&](NSDictionary* control, CGRect r, UIView* on) {
    XenithPadLook* made_look = [[XenithPadLook alloc] initWithImage:ButtonImage(style, console, control[@"kind"], control[@"label"],
                                                                               [control[@"color"] integerValue], r.size, Scale())];
    made_look.frame = r;
    [on addSubview:made_look];
    [dressed.looks addObject:made_look];
    return made_look;
  };
  for (NSDictionary* control in placed) {
    const CGRect r = [control[@"frame"] CGRectValue];
    UIView* view = control[@"view"];
    if (!view && [control[@"label"] isEqualToString:@"skin"]) {
      // In the deck where that takes touches, else beside it: over the controls, but below what opens over those.
      UIView* host = deck.userInteractionEnabled || !deck.superview ? deck : deck.superview;
      NSUInteger above = host == deck ? deck.subviews.count : [host.subviews indexOfObject:deck] + 1;
      for (NSDictionary* each in host == deck ? @[] : controls) {
        for (UIView* up = each[@"view"] ?: [each[@"views"] firstObject]; up; up = up.superview) {
          if (up.superview == host) {
            above = MAX(above, [host.subviews indexOfObject:up] + 1);
          }
        }
      }
      dressed.key = [[XenithSkinKey alloc] initWithConsole:console];
      dressed.key.frame = [host convertRect:r fromView:deck];
      [host insertSubview:dressed.key atIndex:NSInteger(above)];
    } else if (NSArray<UIView*>* views = control[@"views"]) {
      XenithPadLook* pad = look(control, r, deck);
      [deck insertSubview:pad aboveSubview:dressed.body];
      for (UIView* each in views) {
        keep(each, 0.02);  // still there for the finger
      }
      if ([views[0] isKindOfClass:UIControl.class]) {
        [pad follow:(NSArray<UIControl*>*)views];
      }
    } else if (UIView* knob = control[@"knob"]) {
      UIColor* color = view.backgroundColor;
      const CGFloat width = view.layer.borderWidth, cap = r.size.width * 0.66;
      view.backgroundColor = UIColor.clearColor;
      view.layer.borderWidth = 0;
      [dressed.undo addObject:^{
        view.backgroundColor = color;
        view.layer.borderWidth = width;
      }];
      for (UIView* each in view.subviews) {
        if (each != knob && ![knob isDescendantOfView:each]) {
          keep(each, 0);  // the ring it had
        }
      }
      UIColor* own = knob.backgroundColor;
      const BOOL cut = view.clipsToBounds;
      view.clipsToBounds = NO;  // the cap reaches over the ring
      knob.backgroundColor = UIColor.clearColor;
      [dressed.undo addObject:^{
        view.clipsToBounds = cut;
        knob.backgroundColor = own;
      }];
      UIView* top = look(control, CGRectMake(CGRectGetMidX(knob.bounds) - cap / 2, CGRectGetMidY(knob.bounds) - cap / 2, cap, cap), knob);
      top.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    } else if (view && ![control[@"kind"] isEqualToString:@"other"]) {
      XenithPadLook* own = look(control, r, deck);
      [deck insertSubview:own aboveSubview:dressed.body];
      keep(view, 0.02);
      if ([view isKindOfClass:UIControl.class]) {
        [own follow:@[ (UIControl*)view ]];
      }
    }
  }
  objc_setAssociatedObject(deck, kDressed, dressed, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return YES;
}
@end

// ---- The choice ---

// A gamepad as the native games have it, for the pictures in the list.
static NSArray<NSDictionary*>* Sample(NSString* console, CGSize size) {
  NSMutableArray* all = [NSMutableArray array];
  const CGFloat w = size.width, k = w / 402;
  const auto add = [&](NSString* kind, NSString* label, int color, CGFloat x, CGFloat y, CGFloat a, CGFloat b) {
    [all addObject:@{@"kind" : kind, @"label" : label, @"color" : @(color), @"frame" : [NSValue valueWithCGRect:CGRectMake((x - a / 2) * k, (y - b / 2) * k, a * k, b * k)]}];
  };
  const auto is = [&](NSString* id) { return [console isEqualToString:id]; };
  const bool sony = is(@"ps2") || is(@"psp") || is(@"vita"), nintendo = is(@"wii") || is(@"wiiu") || is(@"switch");
  add(@"shoulder", is(@"xbox360") || is(@"cloud") ? @"LT" : is(@"ps2") ? @"L2" : @"L", 0, 60, 30, 96, 34);
  add(@"shoulder", is(@"xbox360") || is(@"cloud") ? @"RT" : is(@"ps2") ? @"R2" : @"R", 0, 342, 30, 96, 34);
  add(@"stick", @"", 0, 74, 118, 104, 104);
  add(@"pad", @"", 0, 128, 240, 118, 118);
  const CGFloat x = 326, y = 122, d = 44, b = 50;
  if (is(@"gamecube")) {
    add(@"round", @"A", 0, x - 4, y, 66, 66);
    add(@"round", @"B", 1, x - 56, y + 30, 42, 42);
    add(@"round", @"X", 2, x + 50, y - 4, 44, 44);
    add(@"round", @"Y", 3, x - 14, y - 52, 38, 38);
  } else {
    add(@"round", sony ? @"○" : nintendo ? @"A" : @"B", nintendo ? 0 : 1, x + d, y, b, b);
    add(@"round", sony ? @"✕" : nintendo ? @"B" : @"A", nintendo ? 1 : 0, x, y + d, b, b);
    add(@"round", sony ? @"△" : nintendo ? @"X" : @"Y", nintendo ? 2 : 3, x, y - d, b, b);
    add(@"round", sony ? @"□" : nintendo ? @"Y" : @"X", nintendo ? 3 : 2, x - d, y, b, b);
  }
  if (!is(@"psp")) {
    add(@"stick", @"", is(@"gamecube"), 274, 246, 96, 96);
  }
  add(@"menu", @"", 0, 201, 100, 34, 34);
  return all;
}

@implementation PadSkinsPage {
  NSString* _console;
}

- (instancetype)init {
  return [super initWithTitle:@"Upright Skins"];
}

- (instancetype)initWithConsole:(NSString*)console {
  self = [super initWithTitle:PadOf(console)->name];
  _console = console;
  return self;
}

- (void)build {
  __weak PadSkinsPage* weakSelf = self;
  if (!_console) {
    [self text:@"The case and buttons under the picture when a game is held upright. The brush on the case takes the next one while you play; hold it to see them all. On its side a game keeps its own see-through "
               @"controls. NES, PlayStation, DS and the other classic consoles have theirs in the menu of a game, under Skins."];
    for (const Pad& pad : Pads()) {
      NSString* console = @(pad.id);
      NSString* style = StyleOf(console);
      NSString* name = @"None";
      for (const xr::SkinStyle& each : xr::kSkinStyles) {
        name = [style isEqualToString:@(each.id)] ? each.title : name;
      }
      [self item:pad.name line:nil value:name image:nil action:^{
        PadSkinsPage* page = [[PadSkinsPage alloc] initWithConsole:console];
        [weakSelf presentViewController:page animated:YES completion:nil];
      }];
    }
    return;
  }
  NSString* console = _console;
  NSString* now = StyleOf(console) ?: @"none";
  const auto choose = ^(NSString* style) {
    [NSUserDefaults.standardUserDefaults setObject:style forKey:KeyOf(console)];
    [NSNotificationCenter.defaultCenter postNotificationName:XenithPadSkinChanged object:nil];
    [weakSelf reload];
    if ([weakSelf.presentingViewController isKindOfClass:PadSkinsPage.class]) {
      [(PadSkinsPage*)weakSelf.presentingViewController reload];
    }
  };
  const CGSize size = CGSizeMake(402, 310), small = CGSizeMake(130, 130 * size.height / size.width);
  for (const xr::SkinStyle& each : xr::kSkinStyles) {
    NSString* style = @(each.id);
    UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat preferredFormat];
    UIImage* picture = [[[UIGraphicsImageRenderer alloc] initWithSize:small format:format] imageWithActions:^(UIGraphicsImageRendererContext*) {
      [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, small.width, small.height) cornerRadius:9] addClip];
      const CGFloat k = small.width / size.width;
      NSArray* controls = Sample(console, size);
      [DeckImage(style, console, size, controls, 1) drawInRect:CGRectMake(0, 0, small.width, small.height)];
      for (NSDictionary* control in controls) {
        CGRect r = [control[@"frame"] CGRectValue];
        if ([control[@"kind"] isEqualToString:@"stick"]) {
          r = CGRectInset(r, r.size.width * 0.17, r.size.width * 0.17);
        }
        [ButtonImage(style, console, control[@"kind"], control[@"label"], [control[@"color"] integerValue], r.size, 1)
            drawInRect:CGRectMake(r.origin.x * k, r.origin.y * k, r.size.width * k, r.size.height * k)];
      }
    }];
    [self item:each.title line:each.detail value:[now isEqualToString:style] ? @"✓" : nil image:picture action:^{ choose(style); }];
  }
  [self item:@"None" line:@"The plain controls" value:[now isEqualToString:@"none"] ? @"✓" : nil image:nil action:^{ choose(@"none"); }];
}
@end
