#import "play_overlay.h"

#include <cmath>

#import "emulators.h"
#import "room.h"
#import "style.h"
#import "switch_games.h"

@interface PlayOverlay : UIView
@end

namespace {

NSMutableArray<UIView*>* g_views = nil;
NSMapTable<UIView*, id>* g_places = nil;
PlayOverlay* g_overlay = nil;
NSTimer* g_follow = nil;
bool g_hidden = false;
UIView* g_note = nil;

UIWindowScene* PhoneScene() {
  UIWindowScene* found = nil;
  for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
    if ([scene isKindOfClass:UIWindowScene.class] && [scene.session.role isEqual:UIWindowSceneSessionRoleApplication] &&
        (!found || scene.activationState == UISceneActivationStateForegroundActive)) {
      found = (UIWindowScene*)scene;
    }
  }
  return found;
}

// An emulator can change its window during a game, and put views over ours.
void Follow() {
  if (!g_overlay) {
    return;
  }
  UIWindow* window = xenith::GameWindow();
  if (window != g_overlay.superview) {
    [g_overlay removeFromSuperview];
    g_overlay.frame = window.bounds;
    [window addSubview:g_overlay];
  } else if (window && window.subviews.lastObject != g_overlay && !window.rootViewController.presentedViewController) {
    [window bringSubviewToFront:g_overlay];
  }
}

}  // namespace

@implementation PlayOverlay
- (instancetype)init {
  self = [super initWithFrame:CGRectZero];
  self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  self.tintColor = style::Accent();
  return self;
}
- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
  UIView* hit = [super hitTest:point withEvent:event];
  return hit == self ? nil : hit;  // the game's
}
- (void)safeAreaInsetsDidChange {
  [super safeAreaInsetsDidChange];
  [self setNeedsLayout];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  for (UIView* view in g_views) {
    void (^place)(UIView*, CGRect, UIEdgeInsets) = [g_places objectForKey:view];
    place(view, self.bounds, self.safeAreaInsets);
  }
}
@end

namespace xenith {

UIWindow* GameWindow() {
  Class library = NSClassFromString(@"LibraryController");
  UIWindow* front = nil;
  for (UIWindow* window in PhoneScene().windows) {  // from the back to the front
    // Over the normal level are Xenith's cover while a game starts, alerts and the keyboard.
    if (!window.hidden && window.alpha > 0 && window.windowLevel <= UIWindowLevelNormal && window.rootViewController &&
        window.bounds.size.width > 100 && ![window.rootViewController isKindOfClass:library]) {
      front = window;
    }
  }
  return front;
}

Class GamePart(const Game& game) {
  return IsEmulated(game) ? RunningEmulatorPart() : IsSwitch(game) ? NSClassFromString(@"XenithSwitch") : nil;
}

void OverlayGameStarts() {
  g_views = g_views ?: [NSMutableArray array];
  g_places = g_places ?: [NSMapTable weakToStrongObjectsMapTable];
  g_overlay = [PlayOverlay new];
  g_hidden = false;
  for (UIView* view in g_views) {
    [g_overlay addSubview:view];
  }
  [g_follow invalidate];
  g_follow = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer*) { Follow(); }];
  [NSRunLoop.mainRunLoop addTimer:g_follow forMode:NSRunLoopCommonModes];
}

void OverlayGameEnded() {
  [g_follow invalidate];
  g_follow = nil;
  [g_overlay removeFromSuperview];
  g_overlay = nil;
}

void AddToOverlay(UIView* view, void (^place)(UIView*, CGRect, UIEdgeInsets)) {
  if ([g_views containsObject:view] || !g_views) {
    return;
  }
  [g_views addObject:view];
  [g_places setObject:[place copy] forKey:view];
  [g_overlay addSubview:view];
  [g_overlay setNeedsLayout];
  Follow();
}

void RemoveFromOverlay(UIView* view) {
  if (view) {
    [view removeFromSuperview];
    [g_places removeObjectForKey:view];
    [g_views removeObjectIdenticalTo:view];
  }
}

void LayOutOverlay() { [g_overlay setNeedsLayout]; }

void HideOverlay(bool hidden) {
  g_hidden = hidden;
  g_overlay.hidden = hidden;
}

void ShowNote(NSString* text, NSString* symbol, UIImage* picture) {
  UIWindow* window = GameWindow() ?: PhoneScene().keyWindow;
  if (!window) {
    return;
  }
  [g_note removeFromSuperview];
  UIView* note = [UIView new];
  note.userInteractionEnabled = NO;
  note.backgroundColor = [UIColor colorWithRed:0.05 green:0.07 blue:0.055 alpha:0.94];
  note.layer.cornerRadius = 18;
  note.layer.cornerCurve = kCACornerCurveContinuous;
  note.layer.borderWidth = 1;
  note.layer.borderColor = style::Line().CGColor;
  UIImageView* sign = [[UIImageView alloc] initWithImage:picture ?: [UIImage systemImageNamed:symbol]];
  sign.tintColor = style::Accent();
  sign.contentMode = picture ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
  sign.clipsToBounds = YES;
  sign.layer.cornerRadius = picture ? 7 : 0;
  UILabel* label = room::Words(15, UIFontWeightSemibold, UIColor.whiteColor, 2);
  label.text = text;
  const CGFloat side = picture ? 58 : 24, most = MIN(420, window.bounds.size.width - 40) - side - 38;
  const CGSize size = [label sizeThatFits:CGSizeMake(most, 60)];
  const CGFloat wide = std::ceil(MIN(size.width, most)) + side + 38, high = MAX(picture ? 52 : 44, std::ceil(size.height) + 18);
  // In the overlay where there is one, so that it is hidden with it for the next screenshot.
  UIView* over = !g_hidden && g_overlay.superview == window ? g_overlay : window;
  note.frame = CGRectMake((window.bounds.size.width - wide) / 2, MAX(window.safeAreaInsets.top, 10) + 4, wide, high);
  note.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
  sign.frame = CGRectMake(12, picture ? 8 : 0, side, picture ? high - 16 : high);
  label.frame = CGRectMake(side + 24, 0, wide - side - 36, high);
  [note addSubview:sign];
  [note addSubview:label];
  [over addSubview:note];
  g_note = note;
  UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);
  const bool still = room::Still();
  note.alpha = 0;
  note.transform = still ? CGAffineTransformIdentity : CGAffineTransformMakeTranslation(0, -20);
  [UIView animateWithDuration:0.25 animations:^{
    note.alpha = 1;
    note.transform = CGAffineTransformIdentity;
  } completion:^(BOOL) {
    [UIView animateWithDuration:0.35 delay:2.2 options:0 animations:^{ note.alpha = 0; } completion:^(BOOL) { [note removeFromSuperview]; }];
  }];
}

}  // namespace xenith
