// Copyright 2026 Xenith (https://github.com/ibuhs/Xenith)
// SPDX-License-Identifier: GPL-2.0-or-later
//
// A GameCube or Wii game held upright: the picture above, DolphiniOS's touch controls below it, and Xenith's drawn
// skin on them (ios-app/pad_skins.h, found by name). Included by XenithWiiPages.mm, and by the stand-in for the
// simulator. Without a skin, and with the device on its side, the controls are DolphiniOS's own.
#pragma once

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#include <algorithm>
#include <cmath>

extern "C" void XenithWiiTrace(const char* format, ...);  // to Xenith's log

@protocol XenithWiiPadSkins
+ (BOOL)dresses:(NSString*)console;
+ (BOOL)dress:(UIView*)deck console:(NSString*)console controls:(NSArray<NSDictionary*>*)controls;
+ (void)undress:(UIView*)deck;
+ (NSDictionary<NSString*, NSValue*>*)places:(CGSize)size bottom:(CGFloat)bottom console:(NSString*)console keys:(NSArray<NSString*>*)keys;
@end

static Class<XenithWiiPadSkins> XenithWiiSkins() {
  static Class found = NSClassFromString(@"XenithPads");
  return found;
}

// Posted by Xenith when another skin was chosen.
static NSNotificationName const kXenithWiiSkinChanged = @"XenithPadSkinChanged";

// The part of a control's view its picture fills, as DolphiniOS's pictures have wide clear edges (a trigger of 115
// points is some 40 high). All of the view stays touchable.
static CGRect XenithWiiDrawnPart(UIImage* image, CGRect in) {
  if (!image.CGImage) {
    return in;
  }
  static const void* kPart = &kPart;
  NSValue* known = objc_getAssociatedObject(image, kPart);
  if (!known) {
    constexpr int kSide = 96;
    static uint8_t alpha[kSide * kSide];  // main thread only
    std::fill_n(alpha, kSide * kSide, uint8_t(0));
    CGContextRef to = CGBitmapContextCreate(alpha, kSide, kSide, 8, kSide, nullptr, kCGImageAlphaOnly);
    CGContextDrawImage(to, CGRectMake(0, 0, kSide, kSide), image.CGImage);
    CGContextRelease(to);
    int left = kSide, right = -1, top = kSide, bottom = -1;
    for (int y = 0; y < kSide; ++y) {
      for (int x = 0; x < kSide; ++x) {
        if (alpha[y * kSide + x] > 60) {
          left = std::min(left, x), right = std::max(right, x);
          top = std::min(top, y), bottom = std::max(bottom, y);
        }
      }
    }
    const CGFloat k = 1.0 / kSide;
    known = [NSValue valueWithCGRect:right < 0 ? CGRectMake(0, 0, 1, 1)
                                               : CGRectMake(left * k, top * k, (right + 1 - left) * k, (bottom + 1 - top) * k)];
    objc_setAssociatedObject(image, kPart, known, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  const CGRect part = known.CGRectValue;
  return CGRectMake(in.origin.x + part.origin.x * in.size.width, in.origin.y + part.origin.y * in.size.height,
                    part.size.width * in.size.width, part.size.height * in.size.height);
}

// What a button is in a skin, by DolphiniOS's number for it (TCButtonType).
static NSDictionary* XenithWiiKey(NSInteger button) {
  static NSDictionary<NSNumber*, NSArray*>* keys = @{
    @0 : @[ @"round", @"A", @0 ], @1 : @[ @"round", @"B", @1 ], @3 : @[ @"round", @"X", @2 ], @4 : @[ @"round", @"Y", @3 ],
    @2 : @[ @"menu", @"", @0 ], @5 : @[ @"shoulder", @"Z", @0 ], @20 : @[ @"shoulder", @"L", @0 ],
    @21 : @[ @"shoulder", @"R", @0 ],
    @100 : @[ @"round", @"A", @0 ], @101 : @[ @"shoulder", @"B", @0 ], @102 : @[ @"small", @"−", @0 ],
    @103 : @[ @"small", @"+", @0 ], @104 : @[ @"menu", @"", @0 ], @105 : @[ @"round", @"1", @2 ],
    @106 : @[ @"round", @"2", @3 ], @200 : @[ @"round", @"C", @1 ], @201 : @[ @"shoulder", @"Z", @0 ],
    @300 : @[ @"round", @"A", @0 ], @301 : @[ @"round", @"B", @1 ], @302 : @[ @"round", @"X", @2 ],
    @303 : @[ @"round", @"Y", @3 ], @304 : @[ @"small", @"−", @0 ], @305 : @[ @"small", @"+", @0 ],
    @306 : @[ @"menu", @"", @0 ], @307 : @[ @"shoulder", @"ZL", @0 ], @308 : @[ @"shoulder", @"ZR", @0 ],
    @323 : @[ @"shoulder", @"L", @0 ], @324 : @[ @"shoulder", @"R", @0 ],
  };
  NSArray* key = keys[@(button)];
  return key ? @{@"kind" : key[0], @"label" : key[1], @"color" : key[2]} : nil;
}

// pad_skins.h's name for a control's place.
static NSString* XenithWiiPlaceKey(UIView* control) {
  static NSDictionary<NSNumber*, NSString*>* buttons = @{
    @0 : @"a", @1 : @"b", @2 : @"start", @3 : @"x", @4 : @"y", @5 : @"z", @20 : @"l1", @21 : @"r1",
    @100 : @"a", @101 : @"b_trigger", @102 : @"minus", @103 : @"plus", @104 : @"home", @105 : @"one", @106 : @"two",
    @200 : @"c", @201 : @"z",
    @300 : @"east", @301 : @"south", @302 : @"north", @303 : @"west", @304 : @"minus", @305 : @"plus", @306 : @"home",
    @307 : @"l2", @308 : @"r2", @323 : @"l1", @324 : @"r1",
  };
  if ([control isKindOfClass:TCButton.class]) {
    return buttons[@(((TCButton*)control).controllerButton)];
  }
  if ([control isKindOfClass:TCJoystick.class]) {
    const NSInteger type = ((TCJoystick*)control).joystickType;
    return type == 15 || type == 318 ? @"rstick" : @"lstick";  // the C stick, the Classic Controller's right one
  }
  return [control isKindOfClass:TCDirectionalPad.class] ? @"dpad" : nil;
}

// A group of DolphiniOS's controls while they stand where the case has them, which may be outside the group: it takes no
// touch itself, which another group's control may be meant by. Only the pad's own view does, for the Wii Remote's pointer.
static BOOL XenithWiiInside(UIView* group, CGPoint point, UIEvent* event) {
  if ([group.superview isKindOfClass:TCView.class] && CGRectContainsPoint(group.bounds, point)) {
    return YES;
  }
  for (UIView* each in group.subviews) {
    if (!each.hidden && each.userInteractionEnabled && [each pointInside:[each convertPoint:point fromView:group] withEvent:event]) {
      return YES;
    }
  }
  return NO;
}

@interface XenithWiiOpenGroup : UIView
@end

@interface XenithWiiOpenStack : UIStackView
@end

@implementation XenithWiiOpenStack
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent*)event { return XenithWiiInside(self, point, event); }
@end

@implementation XenithWiiOpenGroup
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent*)event { return XenithWiiInside(self, point, event); }
@end

// The skin of one game screen.
@interface XenithWiiDeck : NSObject
@property(nonatomic) UIView* deck;   // below the picture, under the controls
@property(nonatomic) UIView* pad;    // DolphiniOS's control view that is dressed, or nil
@property(nonatomic) CGFloat alpha;  // its own, from DolphiniOS's settings
@property(nonatomic) NSString* made;  // what the case was made for; nil: make it again
@property(nonatomic) NSArray<TCJoystick*>* sticks;
@property(nonatomic) NSArray<TCDirectionalPad*>* crosses;
@property(nonatomic) NSArray<UIView*>* placed;  // the controls that stand where the case has them
@property(nonatomic) NSArray<UIView*>* opened;  // their groups
@property(nonatomic) NSValue* change;  // where the key that changes the skin goes
@end

@implementation XenithWiiDeck

// The control view the player sees; none while a controller is used.
+ (TCView*)shown:(NSArray<TCView*>*)pads {
  for (TCView* pad in pads) {
    if (pad.userInteractionEnabled) {
      return pad;
    }
  }
  return nil;
}

+ (NSString*)console:(TCView*)pad {
  return [pad isKindOfClass:TCGameCubePad.class] ? @"gamecube" : @"wii";
}

+ (BOOL)wears:(NSArray<TCView*>*)pads {
  TCView* pad = [self shown:pads];
  return pad && [XenithWiiSkins() dresses:[self console:pad]];
}

// DolphiniOS's buttons have one size and are laid out from the bottom up. On a short screen (the Duo, an iPhone SE) the
// top ones would be over the picture: then all are drawn smaller, each towards the bottom and its own side. Also on the
// Duo, iOS keeps DolphiniOS's layout 32 points from the right although the view has no inset left: moved by what it is.
// 0: as DolphiniOS has them.
- (void)fit:(CGFloat)scale {
  UIView* inside = self.pad.subviews.firstObject;
  const CGSize all = inside.bounds.size;
  const CGRect used = inside.safeAreaLayoutGuide.layoutFrame;
  const CGFloat middle = CGRectGetMidX(used);
  for (UIView* each in inside.subviews) {  // a group as one, as its buttons are only touched inside it
    if (scale == 0) {
      each.transform = CGAffineTransformIdentity;
      continue;
    }
    const CGPoint at = each.center;
    // The small row at the bottom (-, HOME, +) stays in the middle, everything else with its side.
    const bool central = std::abs(at.x - middle) < 60 && each.bounds.size.width <= 32 && at.y > all.height - 60;
    const bool left = at.x < middle;
    // The GameCube's cross and C stick are laid out from the middle, out of a thumb's reach on an iPad: there they stand as
    // far from the sides as on a phone.
    const bool reach = std::abs(at.x - middle) < 70 && each.bounds.size.width > 100;
    const CGFloat half = reach ? std::min(all.width / 2, 201.0) : 0;
    // Where it is counted from, now and on the case.
    const CGFloat from = central || reach ? middle : left ? CGRectGetMinX(used) : CGRectGetMaxX(used);
    const CGFloat to = central ? all.width / 2 : left ? half : all.width - half;
    each.transform = CGAffineTransformMake(scale, 0, 0, scale, to + (at.x - from) * scale - at.x, (all.height - at.y) * (1 - scale));
  }
}

// Without room below the picture there is nothing to put a case on.
+ (BOOL)wears:(NSArray<TCView*>*)pads on:(UIView*)screen below:(UIView*)picture {
  const CGSize size = screen.bounds.size;
  return size.height > size.width && size.height - CGRectGetMaxY(picture.frame) > 100 && [self wears:pads];
}

// Every control to its place on the case (ios-app/pad_places.h). The frames that are drawn, by control; nil when a control
// has no place there: then `fit:` shows DolphiniOS's own arrangement.
- (NSMapTable<UIView*, NSValue*>*)place {
  [self putBack];
  NSMutableArray<UIView*>* controls = [NSMutableArray array];
  NSMutableArray<UIView*>* groups = [NSMutableArray array];
  NSMutableArray<NSString*>* keys = [NSMutableArray array];
  NSMutableArray<UIView*>* look = [NSMutableArray arrayWithObject:self.pad.subviews.firstObject];
  while (look.count) {
    UIView* view = look.lastObject;
    [look removeLastObject];
    if (![view isKindOfClass:TCButton.class] && ![view isKindOfClass:TCJoystick.class] && ![view isKindOfClass:TCDirectionalPad.class]) {
      if (view.subviews.count) {
        [groups addObject:view];
        [look addObjectsFromArray:view.subviews];
      }
      continue;
    }
    if (view.hidden) {
      continue;
    }
    NSString* key = XenithWiiPlaceKey(view);
    if (!key || [keys containsObject:key]) {
      XenithWiiTrace("no place on the case for %s", key ? key.UTF8String : NSStringFromClass(view.class).UTF8String);
      return nil;
    }
    [controls addObject:view];
    [keys addObject:key];
  }
  Class<XenithWiiPadSkins> pads = XenithWiiSkins();
  if (!controls.count || ![(Class)pads respondsToSelector:@selector(places:bottom:console:keys:)]) {
    return nil;
  }
  NSString* console = [keys containsObject:@"south"] ? @"classic" : [XenithWiiDeck console:(TCView*)self.pad];
  NSDictionary<NSString*, NSValue*>* places = [pads places:self.deck.bounds.size bottom:self.deck.window.safeAreaInsets.bottom
                                                   console:console keys:[keys arrayByAddingObject:@"skin"]];
  for (NSString* key in keys) {
    if (!places[key]) {
      XenithWiiTrace("no place on the case for %s", key.UTF8String);
      return nil;
    }
  }
  [self.pad layoutIfNeeded];
  NSMapTable<UIView*, NSValue*>* frames = [NSMapTable strongToStrongObjectsMapTable];
  for (NSUInteger i = 0; i < controls.count; ++i) {
    UIView* control = controls[i];
    const CGRect frame = places[keys[i]].CGRectValue;
    // A stick's ring is four fifths of its view, and a cross 0.88 of its; a button's whole view is the button.
    const CGFloat part = [control isKindOfClass:TCJoystick.class] ? 0.8 : [control isKindOfClass:TCDirectionalPad.class] ? 0.88 : 0.92;
    const CGSize own = control.bounds.size;
    const CGPoint to = [control.superview convertPoint:CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame)) fromView:self.deck];
    control.transform = CGAffineTransformMake(frame.size.width / part / own.width, 0, 0, frame.size.height / part / own.height,
                                              to.x - control.center.x, to.y - control.center.y);
    [frames setObject:[NSValue valueWithCGRect:frame] forKey:control];
  }
  NSMutableArray<UIView*>* opened = [NSMutableArray array];
  for (UIView* group in groups) {
    const bool stack = [group isMemberOfClass:UIStackView.class];
    if (stack || [group isMemberOfClass:UIView.class]) {
      object_setClass(group, stack ? XenithWiiOpenStack.class : XenithWiiOpenGroup.class);
      [opened addObject:group];
    }
  }
  self.placed = controls;
  self.opened = opened;
  self.change = places[@"skin"];
  return frames;
}

- (void)putBack {
  for (UIView* control in self.placed) {
    control.transform = CGAffineTransformIdentity;
  }
  for (UIView* group in self.opened) {
    object_setClass(group, [group isKindOfClass:UIStackView.class] ? UIStackView.class : UIView.class);
  }
  self.placed = nil;
  self.opened = nil;
  self.change = nil;
}

- (void)undress {
  if (!self.pad) {
    return;
  }
  self.made = nil;
  [self putBack];
  [self fit:0];
  [XenithWiiSkins() undress:self.deck];
  [self.deck removeFromSuperview];
  for (TCJoystick* stick in self.sticks) {
    [stick updateImages];
  }
  for (TCDirectionalPad* cross in self.crosses) {
    cross.subviews.firstObject.alpha = 1;
    for (UIView* key in cross.xenithKeys) {
      [key removeFromSuperview];
    }
    cross.xenithKeys = @[];
  }
  if (self.pad.userInteractionEnabled) {  // else DolphiniOS has just hidden it
    self.pad.alpha = self.alpha;
  }
  self.pad = nil;
  self.sticks = nil;
  self.crosses = nil;
}

- (void)look:(UIView*)view into:(NSMutableArray<NSDictionary*>*)controls sticks:(NSMutableArray*)sticks crosses:(NSMutableArray*)crosses {
  for (UIView* each in view.subviews) {
    if ([each isKindOfClass:TCButton.class]) {
      TCButton* button = (TCButton*)each;
      NSMutableDictionary* key = [XenithWiiKey(button.controllerButton) mutableCopy];
      if (!key || button.hidden) {
        continue;
      }
      CGRect drawn = [self.deck convertRect:XenithWiiDrawnPart([button imageForState:UIControlStateNormal], button.bounds) fromView:button];
      if ([key[@"kind"] isEqualToString:@"shoulder"] && drawn.size.width > drawn.size.height && drawn.size.height > 44) {
        drawn = CGRectInset(drawn, 0, (drawn.size.height - 44) / 2);  // a high one reaches into the stick's ring
      }
      const CGRect inside = CGRectInset(self.deck.bounds, 6, 6);  // DolphiniOS has some at the very edge
      drawn = CGRectIntersection(drawn, CGRectMake(inside.origin.x, drawn.origin.y, inside.size.width, drawn.size.height));
      key[@"view"] = button;
      key[@"frame"] = [NSValue valueWithCGRect:drawn];
      [controls addObject:key];
    } else if ([each isKindOfClass:TCJoystick.class]) {
      TCJoystick* stick = (TCJoystick*)each;
      const CGFloat in = stick.bounds.size.width * 0.1;  // neighbours touch it
      if (stick.subviews.count < 2) {
        continue;
      }
      [controls addObject:@{@"kind" : @"stick", @"label" : @"", @"color" : @(stick.joystickType == 15 ? 1 : 0), @"view" : stick,
                            @"knob" : stick.subviews[1], 
                            @"frame" : [NSValue valueWithCGRect:[self.deck convertRect:CGRectInset(stick.bounds, in, in) fromView:stick]]}];
      [sticks addObject:stick];
    } else if ([each isKindOfClass:TCDirectionalPad.class]) {
      TCDirectionalPad* cross = (TCDirectionalPad*)each;
      if (!cross.xenithKeys.count) {
        // Four keys for the skin to follow; DolphiniOS's pad, which takes the finger, says which are held (stage.py).
        NSMutableArray<UIControl*>* keys = [NSMutableArray array];
        for (int i = 0; i < 4; ++i) {
          UIControl* key = [[UIControl alloc] init];
          key.userInteractionEnabled = NO;
          [cross addSubview:key];
          [keys addObject:key];
        }
        cross.xenithKeys = keys;
      }
      const CGFloat side = cross.bounds.size.width * 0.88, w = side / 3, edge = (cross.bounds.size.width - side) / 2;
      const CGPoint at[] = {{1, 0}, {1, 2}, {0, 1}, {2, 1}};  // up, down, left, right
      for (int i = 0; i < 4; ++i) {
        cross.xenithKeys[i].frame = CGRectMake(edge + at[i].x * w, edge + at[i].y * w, w, w);
      }
      [controls addObject:@{@"kind" : @"pad", @"label" : @"", @"color" : @0, @"views" : cross.xenithKeys}];
      [crosses addObject:cross];
    } else {
      [self look:each into:controls sticks:sticks crosses:crosses];
    }
  }
}

// Call after every layout of the game screen.
- (void)dress:(NSArray<TCView*>*)pads on:(UIView*)screen below:(UIView*)picture {
  TCView* pad = [XenithWiiDeck shown:pads];
  const CGSize size = screen.bounds.size;
  const CGFloat top = CGRectGetMaxY(picture.frame);
  const bool wear = [XenithWiiDeck wears:pads on:screen below:picture];
  if (self.pad && (!wear || self.pad != pad)) {
    [self undress];
  }
  if (!wear) {
    return;
  }
  if (!self.deck) {
    self.deck = [[UIView alloc] init];
    self.deck.userInteractionEnabled = NO;  // the Wii Remote's pointer is moved by touching between the buttons
  }
  if (self.deck.superview != screen) {
    [screen insertSubview:self.deck aboveSubview:picture];
  }
  self.deck.frame = CGRectMake(0, top, size.width, size.height - top);
  // Only when something is new: dressing lays the controls out, which would ask for this again without end.
  [pad layoutIfNeeded];
  NSString* made = [NSString stringWithFormat:@"%@ %@ %@ %ld %ld", NSStringFromCGRect(self.deck.frame), NSStringFromCGRect(pad.frame),
                                              NSStringFromCGRect(pad.subviews.firstObject.safeAreaLayoutGuide.layoutFrame),
                                              long(pad.traitCollection.horizontalSizeClass), long(pad.traitCollection.verticalSizeClass)];
  if (self.pad && [self.made isEqualToString:made]) {
    return;
  }
  self.made = made;
  __weak UIView* again = screen;
  dispatch_async(dispatch_get_main_queue(), ^{ [again setNeedsLayout]; });  // iOS may settle the safe area after this
  NSMutableArray<NSDictionary*>* controls = [NSMutableArray array];
  NSMutableArray* sticks = [NSMutableArray array];
  NSMutableArray* crosses = [NSMutableArray array];
  if (!self.pad) {
    self.pad = pad;
    self.alpha = pad.alpha;
    pad.alpha = 1;  // the sticks' caps are in it
  }
  [self fit:0];
  NSMapTable<UIView*, NSValue*>* places = [self place];
  if (!places) {
    [self fit:1];
  }
  [self look:pad into:controls sticks:sticks crosses:crosses];
  constexpr CGFloat kEdge = 10;
  CGFloat highest = kEdge, scale = 1;
  for (NSDictionary* control in controls) {
    if (NSValue* frame = control[@"frame"]) {
      highest = std::min(highest, CGRectGetMinY(frame.CGRectValue));
    }
  }
  if (places) {
    for (NSUInteger i = 0; i < controls.count; ++i) {
      if (NSValue* frame = [places objectForKey:controls[i][@"view"]]) {
        NSMutableDictionary* control = [controls[i] mutableCopy];
        control[@"frame"] = frame;
        if ([control[@"kind"] isEqualToString:@"round"] && std::abs(frame.CGRectValue.size.width - frame.CGRectValue.size.height) > 4) {
          control[@"kind"] = @"plate";  // a GameCube's X and Y
        }
        controls[i] = control;
      }
    }
  } else if (highest < kEdge) {
    const CGFloat bottom = CGRectGetMaxY(pad.frame) - top;
    scale = (bottom - kEdge) / (bottom - highest);
    [self fit:scale];
    [controls removeAllObjects];
    [sticks removeAllObjects];
    [crosses removeAllObjects];
    [self look:pad into:controls sticks:sticks crosses:crosses];
  }
  if (self.change) {
    [controls addObject:@{@"kind" : @"skin", @"frame" : self.change}];
  }
  self.sticks = sticks;
  self.crosses = crosses;
  if (![XenithWiiSkins() dress:self.deck console:[XenithWiiDeck console:pad] controls:controls]) {
    [self undress];
    return;
  }
  // The case is well behind the rest: a pad that leans is turned in space, and would sink into it.
  self.deck.subviews.firstObject.layer.zPosition = -1000;
  for (TCJoystick* stick in sticks) {
    UIImageView* knob = (UIImageView*)stick.subviews[1];
    knob.image = nil;  // the skin's cap is on it, sized for the screen
    const CGFloat drawn = places ? stick.transform.a : scale;
    knob.subviews.lastObject.transform = CGAffineTransformMakeScale(1 / drawn, 1 / drawn);
  }
  for (TCDirectionalPad* cross in crosses) {
    cross.subviews.firstObject.alpha = 0.02;  // still there for the finger
  }
}

@end

// DolphiniOS's game screen lays the picture and the touch controls out by size class: the picture in the top half and
// the controls below it only in an iPhone's upright class (compact width, regular height). A two-screen iPhone such as
// the Duo reports regular width when it is upright, as an iPad does, so the picture sat in the middle of the screen with
// the controls over it. Upright on a phone, the game screen is told it is compact width; turned, it keeps its own.
// An upright iPad is told so only while the controls wear a skin, whose case needs the room below the picture.
@interface XenithWiiNavigation : UINavigationController
@end

@implementation XenithWiiNavigation

- (void)xenithFitClasses:(CGSize)size {
  EmulationiOSViewController* screen = (EmulationiOSViewController*)self.viewControllers.firstObject;
  const bool upright = size.height > size.width &&
                       (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone ||
                        ([screen isKindOfClass:EmulationiOSViewController.class] && [XenithWiiDeck wears:screen.touchPads]));
  const bool overridden = [self.traitOverrides containsTrait:UITraitHorizontalSizeClass.class];
  if (upright && !overridden) {
    self.traitOverrides.horizontalSizeClass = UIUserInterfaceSizeClassCompact;
  } else if (!upright && overridden) {
    [self.traitOverrides removeTrait:UITraitHorizontalSizeClass.class];
  }
}

- (void)viewWillLayoutSubviews {
  [self xenithFitClasses:self.view.bounds.size];
  [super viewWillLayoutSubviews];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
  [self xenithFitClasses:size];
  [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
}

@end

@interface EmulationiOSViewController (XenithTouchPads)
- (void)updateVisibleTouchPadToWii;
- (void)updateVisibleTouchPadToGameCube;
- (void)updateVisibleTouchPadWithType:(NSInteger)touchPad;  // 0: none
@end

// DolphiniOS's game screen with the skin. An object of DolphiniOS's class is turned into one of these, so there are no
// variables of its own here.
@interface XenithWiiDressedScreen : EmulationiOSViewController
@end

@implementation XenithWiiDressedScreen

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(xenithDressAgain) name:kXenithWiiSkinChanged object:nil];
  [self xenithDressAgain];
}

- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  [NSNotificationCenter.defaultCenter removeObserver:self name:kXenithWiiSkinChanged object:nil];
}

- (XenithWiiDeck*)xenithDeck {
  static const void* kDeck = &kDeck;
  XenithWiiDeck* deck = objc_getAssociatedObject(self, kDeck);
  if (!deck) {
    deck = [[XenithWiiDeck alloc] init];
    objc_setAssociatedObject(self, kDeck, deck, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  return deck;
}

- (void)updateVisibleTouchPadWithType:(NSInteger)touchPad {
  [super updateVisibleTouchPadWithType:touchPad];
  [self xenithDressAgain];
}

- (void)xenithDressAgain {
  self.xenithDeck.made = nil;
  [self.navigationController.view setNeedsLayout];  // an iPad's size class
  [self.view setNeedsLayout];
}

// The touch controls are pinned to the safe area, which on the Duo turned sideways is inset on one side only (about 200
// pixels): the controls on that side stood well in from the edge. On a phone they use the smaller of the two side
// insets on both sides; on an iPhone with equal insets nothing changes.
- (void)xenithEvenInsets {
  UIView* screen = self.view;
  const UIEdgeInsets insets = screen.safeAreaInsets;
  const CGFloat even = MIN(insets.left, insets.right);
  static CGFloat logged_left = -1, logged_right = -1;
  if (insets.left != logged_left || insets.right != logged_right) {
    logged_left = insets.left;
    logged_right = insets.right;
    XenithWiiTrace("game screen %.0f x %.0f, safe area insets left %.0f, right %.0f", screen.bounds.size.width,
                   screen.bounds.size.height, insets.left, insets.right);
  }
  // DolphiniOS pins each touch control's view to the screen's safe area, and inside it each group of buttons to that
  // view's own safe area, which iOS insets by the same amount: both levels move outwards by the difference to the
  // smaller inset. Either item of a constraint may be the guide.
  const CGFloat out_left = insets.left - even, out_right = insets.right - even;
  NSMutableSet<NSString*>* seen = [NSMutableSet set];
  NSMutableArray<UIView*>* pads = [NSMutableArray array];
  const auto even_out = [&](UIView* owner, bool only_controls) {
    int adjusted = 0;
    for (NSLayoutConstraint* constraint in owner.constraints) {
      const bool guide_first = constraint.firstItem == owner.safeAreaLayoutGuide;
      const bool guide_second = constraint.secondItem == owner.safeAreaLayoutGuide;
      id other = guide_first ? constraint.secondItem : guide_second ? constraint.firstItem : nil;
      if (!other || constraint.firstAttribute != constraint.secondAttribute) {
        continue;
      }
      if (only_controls) {
        [seen addObject:NSStringFromClass([other class])];
        if (![other isKindOfClass:UIView.class] || ![NSStringFromClass([other class]) containsString:@"TC"]) {
          continue;
        }
        if (![pads containsObject:other]) {
          [pads addObject:other];
        }
      }
      CGFloat outwards;  // how far the item's edge goes beyond the guide's
      const NSLayoutAttribute edge = constraint.firstAttribute;
      if (edge == NSLayoutAttributeLeading || edge == NSLayoutAttributeLeft) {
        outwards = -out_left;
      } else if (edge == NSLayoutAttributeTrailing || edge == NSLayoutAttributeRight) {
        outwards = out_right;
      } else {
        continue;
      }
      // The storyboard's own constant is kept as the base the first time a constraint is seen.
      static const void* kBase = &kBase;
      NSNumber* base = objc_getAssociatedObject(constraint, kBase);
      if (!base) {
        base = @(constraint.constant);
        objc_setAssociatedObject(constraint, kBase, base, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      }
      // guide first: guide.edge = item.edge + constant; item first: item.edge = guide.edge + constant.
      const CGFloat want = base.doubleValue + (guide_first ? -outwards : outwards);
      if (constraint.constant != want) {
        constraint.constant = want;
        ++adjusted;
      }
    }
    return adjusted;
  };
  int adjusted = even_out(screen, true);
  // Each control view loads its layout and adds the layout's own top view inside it: the groups of buttons are pinned
  // to that view's safe area, so every view inside a control view is looked at.
  for (UIView* pad in pads) {
    NSMutableArray<UIView*>* inside = [NSMutableArray arrayWithObject:pad];
    while (inside.count) {
      UIView* view = inside.lastObject;
      [inside removeLastObject];
      adjusted += even_out(view, false);
      [inside addObjectsFromArray:view.subviews];
    }
  }
  if (adjusted) {
    XenithWiiTrace("touch controls: %d edges moved for even side insets of %.0f (%lu control views)", adjusted, even,
                   (unsigned long)pads.count);
  } else if (insets.left != insets.right) {
    static bool told = false;
    if (!told) {
      told = true;
      XenithWiiTrace("touch controls: none moved; items pinned to the safe area: %s",
                     [[seen.allObjects componentsJoinedByString:@", "] UTF8String]);
    }
  }
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  // The Duo's safe area is inset on one side upright too, but the case goes from side to side: no inset at the sides
  // while the skin is worn, so that what DolphiniOS has in the middle is in its middle.
  const bool wears = XenithWiiSkins() && [XenithWiiDeck wears:self.touchPads on:self.view below:self.rendererView];
  const UIEdgeInsets now = self.view.safeAreaInsets, more = self.additionalSafeAreaInsets;
  const UIEdgeInsets want = wears ? UIEdgeInsetsMake(0, more.left - now.left, 0, more.right - now.right) : UIEdgeInsetsZero;
  if (!UIEdgeInsetsEqualToEdgeInsets(want, more)) {
    self.additionalSafeAreaInsets = want;
    __weak UIView* view = self.view;
    dispatch_async(dispatch_get_main_queue(), ^{ [view setNeedsLayout]; });  // asked for during a layout, it is forgotten
    return;  // and here again with the new ones
  }
  if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone) {
    [self xenithEvenInsets];
  }
  if (!XenithWiiSkins()) {
    return;
  }
  [self.xenithDeck dress:self.touchPads on:self.view below:self.rendererView];
}

@end
