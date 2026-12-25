#import "trophies.h"

#include <algorithm>
#include <cmath>
#include <fstream>
#include <map>
#include <regex>

#import "achievements.h"
#import "dialogs.h"
#import "emulators.h"
#import "host.h"
#import "room.h"
#import "style.h"

using xenith::Game;
using xenith::Trophy;
using xenith::TrophySet;
using namespace room;

// ---- What was earned ---

namespace xenith {

int TrophySet::Medal() const { return all.empty() ? 0 : got == int(all.size()) ? 4 : std::min(3, int(got * 4 / int(all.size()))); }

namespace {

// The runtime's own record of a native game's unlocks, kept with its saves.
std::map<int, NSTimeInterval> Unlocks(const Game& game) {
  std::map<int, NSTimeInterval> found;
  if (IsEmulated(game) || game.title_id.empty()) {
    return found;
  }
  std::string name = game.title_id;
  std::transform(name.begin(), name.end(), name.begin(), [](unsigned char c) { return char(std::toupper(c)); });
  std::ifstream file(GameFolder(GamesFolder(), game) / "user/achievements" / (name + ".toml"));
  static const std::regex head(R"(\s*\[unlocked\.\"?(\d+)\"?\]\s*)"), when(R"(\s*filetime\s*=\s*(\d+)\s*)");
  int id = 0;
  std::smatch match;
  for (std::string line; std::getline(file, line);) {
    if (std::regex_match(line, match, head)) {
      id = std::atoi(match[1].str().c_str());
      found[id] = 0;
    } else if (id && std::regex_match(line, match, when)) {
      const double seconds = std::strtod(match[1].str().c_str(), nullptr) / 1e7 - 11644473600.0;  // counted since 1601
      found[id] = seconds > 0 ? seconds : 0;
    }
  }
  return found;
}

}  // namespace

TrophySet TrophiesOf(const Game& game) {
  TrophySet set;
  set.game = &game;
  NSString* const bundled = [NSBundle.mainBundle.resourcePath stringByAppendingFormat:@"/achievements/%@", Str(game.id)];
  NSArray<NSDictionary*>* list = SavedAchievements(game);
  NSString* pictures = AchievementPictures(game).path;
  std::map<int, bool> secret;
  if (NSData* data = [NSData dataWithContentsOfFile:[bundled stringByAppendingPathComponent:@"list.json"]]) {
    NSArray<NSDictionary*>* own = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    for (NSDictionary* one in own) {
      secret[[one[@"id"] intValue]] = [one[@"secret"] boolValue];
    }
    if (!list.count) {
      list = own;
      pictures = bundled;
    }
  }
  const std::map<int, NSTimeInterval> unlocks = Unlocks(game);
  for (NSDictionary* one in list) {
    Trophy trophy;
    trophy.id = [one[@"id"] intValue];
    trophy.name = one[@"name"];
    trophy.done = one[@"done"];
    trophy.todo = one[@"todo"];
    trophy.score = [one[@"score"] intValue];
    trophy.unlocked = [one[@"unlocked"] boolValue];
    trophy.time = [one[@"time"] doubleValue];
    if (const auto found = unlocks.find(trophy.id); found != unlocks.end()) {
      trophy.unlocked = true;
      trophy.time = found->second > 0 ? found->second : trophy.time;
    }
    trophy.secret = secret[trophy.id] && !trophy.unlocked;
    id image = one[@"image"];
    trophy.picture = [image isKindOfClass:NSString.class] ? image
        : [pictures stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.png", image]];
    set.got += trophy.unlocked;
    set.score += trophy.unlocked ? trophy.score : 0;
    set.most += trophy.score;
    set.last = trophy.unlocked ? std::max(set.last, trophy.time) : set.last;
    set.all.push_back(trophy);
  }
  return set;
}

std::vector<TrophySet> AllTrophies() {
  std::vector<TrophySet> all;
  const auto add = [&](const Game& game) {
    if (TrophySet set = TrophiesOf(game); !set.all.empty()) {
      all.push_back(std::move(set));
    }
  };
  for (const Game& game : Games()) {
    add(game);
  }
  for (const Game* game : EmulatedGames()) {
    add(*game);
  }
  return all;
}

}  // namespace xenith

// ---- Metal and light ---

namespace {

struct Metal {
  NSString* name;
  UIColor *light, *body, *dark;
};

const Metal& MetalOf(int medal) {
  static const Metal metals[5] = {
      {@"No medal yet", Hex(0x5A625B), Hex(0x343A35), Hex(0x1C201D)},
      {@"Bronze", Hex(0xFFCBA0), Hex(0xC9793F), Hex(0x6E3714)},
      {@"Silver", Hex(0xFFFFFF), Hex(0xAEB9C6), Hex(0x59636F)},
      {@"Gold", Hex(0xFFF3B0), Hex(0xF2B632), Hex(0x8F5A05)},
      {@"Platinum", Hex(0xF1FFFE), Hex(0x86E3E8), Hex(0x3F5FA8)},
  };
  return metals[std::clamp(medal, 0, 4)];
}

// How much an achievement is worth, as a color and a word.
struct Worth {
  NSString* name;
  UIColor* color;
};
const Worth& WorthOf(int score) {
  static const Worth all[4] = {{@"Common", Hex(0x9FD6A8)}, {@"Rare", Hex(0x5AB6FF)}, {@"Epic", Hex(0xC07BFF)}, {@"Legendary", Hex(0xFFB937)}};
  return all[score >= 60 ? 3 : score >= 30 ? 2 : score >= 15 ? 1 : 0];
}

// From 50 points for the first level, each takes 100 more than the one before.
int LevelOf(int points) { return int((std::sqrt(1 + points / 12.5) - 1) / 2) + 1; }
int PointsFor(int level) { return 50 * level * (level - 1); }

NSString* RankOf(int level) {
  static NSArray<NSString*>* const names = @[ @"Rookie", @"Contender", @"Challenger", @"Veteran", @"Elite", @"Master", @"Legend", @"Mythic" ];
  return names[NSUInteger(std::min(level / 5, 7))];
}

UIBezierPath* Hexagon(CGRect r, CGFloat round) {
  // Point up, with rounded corners.
  UIBezierPath* path = [UIBezierPath bezierPath];
  const CGPoint middle = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
  const CGFloat radius = MIN(r.size.width, r.size.height) / 2;
  CGPoint corners[6];
  for (int i = 0; i < 6; ++i) {
    const CGFloat a = CGFloat(i) * CGFloat(M_PI) / 3 - CGFloat(M_PI_2);
    corners[i] = CGPointMake(middle.x + radius * std::cos(a), middle.y + radius * std::sin(a));
  }
  const auto toward = [&](int from, int to) {
    const CGPoint a = corners[from], b = corners[(to + 6) % 6];
    return CGPointMake(a.x + (b.x - a.x) * round, a.y + (b.y - a.y) * round);
  };
  for (int i = 0; i < 6; ++i) {
    const CGPoint in = toward(i, i - 1), out = toward(i, i + 1);
    i ? [path addLineToPoint:in] : [path moveToPoint:in];
    [path addQuadCurveToPoint:out controlPoint:corners[i]];
  }
  [path closePath];
  return path;
}

// A struck medal: a hexagon with a bevel and a sign, or a text, on it.
UIImage* MedalImage(int medal, CGFloat side, NSString* text = nil) {
  static NSCache<NSString*, UIImage*>* const kept = [NSCache new];
  NSString* key = [NSString stringWithFormat:@"%d %.0f %@", medal, side, text];
  if (UIImage* image = [kept objectForKey:key]) {
    return image;
  }
  const Metal& metal = MetalOf(medal);
  UIImage* image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext* context) {
    CGContextRef to = context.CGContext;
    const CGRect all = CGRectInset(CGRectMake(0, 0, side, side), side * 0.03, side * 0.03);
    const CGPoint top = CGPointMake(side * 0.2, 0), bottom = CGPointMake(side * 0.8, side);
    Shade(to, Hexagon(all, 0.14), @[ metal.light, metal.body, metal.dark ], top, bottom);
    Shade(to, Hexagon(CGRectInset(all, side * 0.07, side * 0.07), 0.14), @[ metal.dark, metal.body, metal.light ], top, bottom);
    Shade(to, Hexagon(CGRectInset(all, side * 0.1, side * 0.1), 0.14), @[ metal.body, metal.dark ], top, bottom);
    // Light falls over the upper left half.
    CGContextSaveGState(to);
    [Hexagon(CGRectInset(all, side * 0.1, side * 0.1), 0.14) addClip];
    UIBezierPath* light = [UIBezierPath bezierPath];
    [light moveToPoint:CGPointZero];
    [light addLineToPoint:CGPointMake(side * 0.85, 0)];
    [light addLineToPoint:CGPointMake(0, side * 0.95)];
    [light closePath];
    [[metal.light colorWithAlphaComponent:0.16] setFill];
    [light fill];
    CGContextRestoreGState(to);
    if (text) {
      UIFont* font = [UIFont systemFontOfSize:side * (text.length > 2 ? 0.26 : 0.36) weight:UIFontWeightBlack width:UIFontWidthExpanded];
      NSDictionary* look = @{NSFontAttributeName : font, NSForegroundColorAttributeName : metal.light};
      NSDictionary* shadow = @{NSFontAttributeName : font, NSForegroundColorAttributeName : [UIColor colorWithWhite:0 alpha:0.45]};
      const CGSize size = [text sizeWithAttributes:look];
      const CGPoint at = CGPointMake((side - size.width) / 2, (side - size.height) / 2);
      [text drawAtPoint:CGPointMake(at.x, at.y + side * 0.02) withAttributes:shadow];
      [text drawAtPoint:at withAttributes:look];
    } else {
      NSString* name = medal == 0 ? @"lock.fill" : medal == 4 ? @"crown.fill" : medal == 3 ? @"trophy.fill" : @"star.fill";
      UIImage* sign = [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:side * 0.4 weight:UIImageSymbolWeightBold]];
      const CGRect r = CGRectInset(CGRectMake(0, 0, side, side), side * 0.29, side * 0.29);
      Centered([sign imageWithTintColor:[UIColor colorWithWhite:0 alpha:0.4] renderingMode:UIImageRenderingModeAlwaysOriginal], CGRectOffset(r, 0, side * 0.02));
      Centered([sign imageWithTintColor:metal.light renderingMode:UIImageRenderingModeAlwaysOriginal], r);
    }
  }];
  [kept setObject:image forKey:key];
  return image;
}

// The achievement's own picture in a hexagon: lit when it was earned, dark and with a lock when not.
UIImage* BadgeImage(const Trophy& trophy, UIImage* picture, CGFloat side) {
  UIColor* color = WorthOf(trophy.score).color;
  const bool lit = trophy.unlocked;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext* context) {
    CGContextRef to = context.CGContext;
    const CGRect all = CGRectInset(CGRectMake(0, 0, side, side), 1, 1);
    const CGPoint top = CGPointMake(side * 0.2, 0), bottom = CGPointMake(side * 0.8, side);
    if (lit) {
      Shade(to, Hexagon(all, 0.16), @[ UIColor.whiteColor, color, [color colorWithAlphaComponent:0.55] ], top, bottom);
    } else {
      Shade(to, Hexagon(all, 0.16), @[ Hex(0x4B544D), Hex(0x272C28) ], top, bottom);
    }
    UIBezierPath* inside = Hexagon(CGRectInset(all, side * 0.055, side * 0.055), 0.16);
    [Hex(0x141815) setFill];
    [inside fill];
    CGContextSaveGState(to);
    [inside addClip];
    if (picture && !trophy.secret) {
      // The picture is square: a little larger than the hexagon is wide.
      const CGRect r = CGRectInset(all, side * 0.03, side * 0.03);
      [picture drawInRect:r];
      if (!lit) {  // without its color, and dark
        [UIColor.grayColor setFill];
        UIRectFillUsingBlendMode(all, kCGBlendModeSaturation);
        [Hex(0x0B0E0C, 0.62) setFill];
        UIRectFillUsingBlendMode(all, kCGBlendModeNormal);
      }
    }
    CGContextRestoreGState(to);
    if (!lit || !picture) {
      NSString* name = lit ? @"trophy.fill" : trophy.secret ? @"questionmark" : @"lock.fill";
      UIImage* sign = [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:side * 0.3 weight:UIImageSymbolWeightHeavy]];
      const CGFloat in = side * (trophy.secret || lit ? 0.32 : 0.36);
      Centered([sign imageWithTintColor:lit ? color : [UIColor colorWithWhite:1 alpha:0.62] renderingMode:UIImageRenderingModeAlwaysOriginal],
               CGRectInset(CGRectMake(0, 0, side, side), in, in));
    }
  }];
}

// The picture of an achievement; `then` runs once, at once when it is here. RetroAchievements' come from its site and are kept.
void PictureOf(const Trophy& trophy, void (^then)(UIImage*)) {
  static NSCache<NSString*, UIImage*>* const kept = [NSCache new];
  NSString* from = trophy.picture;
  if (UIImage* image = [kept objectForKey:from]) {
    then(image);
    return;
  }
  const auto done = ^(UIImage* image) {
    if (image) {
      [kept setObject:image forKey:from];
    }
    then(image);
  };
  if (![from hasPrefix:@"http"]) {
    done([UIImage imageWithContentsOfFile:from]);
    return;
  }
  NSString* folder = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Badges"];
  NSString* file = [folder stringByAppendingPathComponent:from.lastPathComponent];
  if (UIImage* image = [UIImage imageWithContentsOfFile:file]) {
    done(image);
    return;
  }
  [[NSURLSession.sharedSession dataTaskWithURL:[NSURL URLWithString:from] completionHandler:^(NSData* data, NSURLResponse*, NSError*) {
    UIImage* image = data ? [UIImage imageWithData:data] : nil;
    if (image) {
      [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
      [data writeToFile:file atomically:YES];
    }
    dispatch_async(dispatch_get_main_queue(), ^{ done(image); });
  }] resume];
}

void Confetti(UIView* over, CGPoint at) {
  if (Still()) {
    return;
  }
  CAEmitterLayer* source = [CAEmitterLayer layer];
  source.emitterPosition = at;
  source.emitterShape = kCAEmitterLayerPoint;
  source.beginTime = CACurrentMediaTime();
  NSMutableArray* cells = [NSMutableArray array];
  for (UIColor* color in @[ Hex(0xFFD75E), Hex(0x8CFA1A), Hex(0x5AB6FF), Hex(0xC07BFF), Hex(0xFF6B6B), UIColor.whiteColor ]) {
    CAEmitterCell* cell = [CAEmitterCell emitterCell];
    cell.contents = (id)[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(7, 11)] imageWithActions:^(UIGraphicsImageRendererContext*) {
      [color setFill];
      [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 7, 11) cornerRadius:2] fill];
    }].CGImage;
    cell.contentsScale = UIScreen.mainScreen.scale;
    cell.birthRate = 90;
    cell.lifetime = 2.6;
    cell.velocity = 330;
    cell.velocityRange = 170;
    cell.emissionLongitude = -M_PI_2;
    cell.emissionRange = M_PI * 0.8;
    cell.yAcceleration = 480;
    cell.spin = 4;
    cell.spinRange = 9;
    cell.scale = 0.9;
    cell.scaleRange = 0.5;
    cell.alphaSpeed = -0.36f;
    [cells addObject:cell];
  }
  source.emitterCells = cells;
  [over.layer addSublayer:source];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ source.birthRate = 0; });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [source removeFromSuperlayer]; });
}

NSString* Day(NSTimeInterval time) {
  return [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:time] dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterNoStyle];
}

NSString* Points(const Game& game) { return xenith::IsEmulated(game) && game.emulator != "xbox360" ? @"points" : @"G"; }

}  // namespace

// ---- Pieces ---

// One achievement up close, over the page.
@interface TrophyCard : UIView
@property(nonatomic, copy) void (^closed)(void);
- (void)close;
- (void)reveal;
@end
@implementation TrophyCard {
  Trophy _trophy;
  UIView* _card;
  UIImageView* _badge;
  UILabel *_name, *_text, *_worth, *_when;
  UIButton* _reveal;
}
- (instancetype)initWithTrophy:(const Trophy&)trophy points:(NSString*)points {
  self = [super initWithFrame:CGRectZero];
  _trophy = trophy;
  UIVisualEffectView* blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
  blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self addSubview:blur];
  [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)]];
  self.accessibilityViewIsModal = YES;
  const Worth& worth = WorthOf(trophy.score);
  _card = [UIView new];
  _card.backgroundColor = Hex(0x111512);
  _card.layer.cornerRadius = 30;
  _card.layer.cornerCurve = kCACornerCurveContinuous;
  _card.layer.borderWidth = 1;
  _card.layer.borderColor = [(trophy.unlocked ? worth.color : UIColor.whiteColor) colorWithAlphaComponent:trophy.unlocked ? 0.55 : 0.12].CGColor;
  Glow(_card.layer, trophy.unlocked ? worth.color : UIColor.blackColor, 34, trophy.unlocked ? 0.4f : 0.6f);
  [self addSubview:_card];
  _badge = [UIImageView new];
  Glow(_badge.layer, worth.color, 22, trophy.unlocked ? 0.75f : 0);
  _worth = Words(13, UIFontWeightBold, worth.color);
  _worth.text = [NSString stringWithFormat:@"%@  ·  %d %@", worth.name.uppercaseString, trophy.score, points];
  _name = style::Label(style::Display(21), UIColor.whiteColor, 0);
  _name.translatesAutoresizingMaskIntoConstraints = YES;
  _text = Words(16, UIFontWeightRegular, [UIColor colorWithWhite:1 alpha:0.78], 0);
  _when = Words(13, UIFontWeightMedium, style::Quiet());
  _when.text = !trophy.unlocked ? @"Not earned yet" : trophy.time > 0 ? [@"Earned " stringByAppendingString:Day(trophy.time)] : @"Earned";
  for (UILabel* label in @[ _worth, _name, _text, _when ]) {
    label.textAlignment = NSTextAlignmentCenter;
    [_card addSubview:label];
  }
  [_card addSubview:_badge];
  __weak TrophyCard* weakSelf = self;
  _reveal = style::Button(@"Reveal", @"eye.fill", true, ^{ [weakSelf reveal]; });
  _reveal.translatesAutoresizingMaskIntoConstraints = YES;
  _reveal.hidden = !trophy.secret;
  [_card addSubview:_reveal];
  [self fill];
  return self;
}
- (void)fill {
  _name.text = _trophy.secret ? @"Secret Achievement" : _trophy.name;
  NSString* text = _trophy.unlocked && _trophy.done.length ? _trophy.done : _trophy.todo.length ? _trophy.todo : _trophy.done;
  _text.text = _trophy.secret ? @"It may give away part of the story." : text;
  __weak TrophyCard* weakSelf = self;
  PictureOf(_trophy, ^(UIImage* image) { [weakSelf show:image]; });
}
- (void)show:(UIImage*)image { _badge.image = BadgeImage(_trophy, image, 132); }
- (void)layoutSubviews {
  [super layoutSubviews];
  self.subviews.firstObject.frame = self.bounds;
  const CGFloat w = MIN(self.bounds.size.width - 40, 380), in = w - 48;
  CGFloat y = 28;
  _badge.bounds = CGRectMake(0, 0, 132, 132);
  _badge.center = CGPointMake(w / 2, y + 66);
  y += 132 + 18;
  for (UILabel* label in @[ _worth, _name, _text, _when ]) {
    const CGFloat h = std::ceil([label sizeThatFits:CGSizeMake(in, 400)].height);
    label.frame = CGRectMake(24, y, in, h);
    y += h + (label == _worth ? 8 : label == _name ? 8 : 14);
  }
  if (!_reveal.hidden) {
    _reveal.frame = CGRectMake(w / 2 - 75, y + 2, 150, 46);
    y += 60;
  }
  _card.bounds = CGRectMake(0, 0, w, y + 12);
  _card.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
}
- (void)appear {
  [self layoutIfNeeded];
  self.alpha = 0;
  _card.transform = Still() ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.82, 0.82);
  [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
    self.alpha = 1;
    self->_card.transform = CGAffineTransformIdentity;
  } completion:nil];
  if (!Still()) {  // the badge turns once, like a coin
    CABasicAnimation* turn = [CABasicAnimation animationWithKeyPath:@"transform.rotation.y"];
    turn.fromValue = @(-M_PI);
    turn.toValue = @0;
    turn.duration = 0.75;
    turn.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [_badge.layer addAnimation:turn forKey:@"turn"];
  }
  UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, _name);
}
- (void)reveal {
  if (!_trophy.secret) {
    return;
  }
  _trophy.secret = false;
  _reveal.hidden = YES;
  [UIView transitionWithView:_card duration:Still() ? 0 : 0.5 options:UIViewAnimationOptionTransitionFlipFromRight animations:^{
    [self fill];
    [self setNeedsLayout];
    [self layoutIfNeeded];
  } completion:nil];
}
- (void)close {
  [UIView animateWithDuration:0.18 animations:^{ self.alpha = 0; } completion:^(BOOL) { [self removeFromSuperview]; }];
  if (_closed) {
    _closed();
  }
}
- (BOOL)accessibilityPerformEscape {
  [self close];
  return YES;
}
@end

// ---- One game's trail ---

@interface TrophyNode : UIControl
@property(nonatomic) UIImageView* badge;
@property(nonatomic) UILabel* caption;
@property(nonatomic) BOOL chosen;  // by a controller
@end
@implementation TrophyNode
- (void)setHighlighted:(BOOL)highlighted {
  [super setHighlighted:highlighted];
  [UIView animateWithDuration:0.15 animations:^{ self.badge.transform = highlighted ? CGAffineTransformMakeScale(0.9, 0.9) : CGAffineTransformIdentity; }];
}
- (void)setChosen:(BOOL)chosen {
  _chosen = chosen;
  [UIView animateWithDuration:0.15 animations:^{ self.badge.transform = chosen ? CGAffineTransformMakeScale(1.18, 1.18) : CGAffineTransformIdentity; }];
  Glow(_badge.layer, chosen ? UIColor.whiteColor : UIColor.clearColor, 12, chosen ? 1 : 0);
}
@end

@implementation TrophyTrail {
  TrophySet _set;
  std::vector<const Trophy*> _order;  // earned ones in the order they were earned, then the cheapest first
  int _seen;                          // how many were earned when the page was last open; -1 the first time
  TrophyLight* _light;
  UIScrollView* _scroll;
  UIImageView* _art;
  CAGradientLayer* _artFade;
  UILabel *_title, *_line, *_goal;
  TrophyRing* _ring;
  UIImageView* _medal;
  UIView *_bar, *_fill;
  NSMutableArray<UIImageView*>* _steps;  // the four medals on the bar
  UIView* _map;
  CAShapeLayer *_road, *_dots, *_gone;
  UIView* _here;
  NSMutableArray<TrophyNode*>* _nodes;
  NSMutableArray<UIImageView*>* _flags;
  UIButton* _close;
  TrophyCard* _card;
  NSInteger _focus, _columns;
  CGFloat _width;
  BOOL _shown;
}

- (instancetype)initWithGame:(const Game&)game {
  self = [super initWithNibName:nil bundle:nil];
  _set = xenith::TrophiesOf(game);
  for (const Trophy& trophy : _set.all) {
    _order.push_back(&trophy);
  }
  std::stable_sort(_order.begin(), _order.end(), [](const Trophy* a, const Trophy* b) {
    return a->unlocked != b->unlocked ? a->unlocked : a->unlocked ? a->time < b->time : a->score < b->score;
  });
  NSUserDefaults* kept = xenith::GameDefaults(game);
  _seen = [kept objectForKey:@"XenithTrophiesSeen"] ? int([kept integerForKey:@"XenithTrophiesSeen"]) : -1;
  [kept setInteger:_set.got forKey:@"XenithTrophiesSeen"];
  _focus = -1;
  self.modalPresentationStyle = UIModalPresentationFullScreen;
  self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  return self;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }
- (BOOL)prefersStatusBarHidden { return YES; }

- (void)viewDidLoad {
  [super viewDidLoad];
  const Game& game = *_set.game;
  const int medal = _set.Medal();
  _light = [[TrophyLight alloc] initWithColor:medal ? MetalOf(medal).body : style::Accent()];
  [self.view addSubview:_light];
  _scroll = [UIScrollView new];
  _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  _scroll.showsVerticalScrollIndicator = NO;
  _scroll.alwaysBounceVertical = YES;
  [self.view addSubview:_scroll];
  _art = [[UIImageView alloc] initWithImage:[UIImage imageWithContentsOfFile:[NSBundle.mainBundle.resourcePath
      stringByAppendingFormat:@"/backdrops/%@.jpg", Str(game.id)]] ?: (xenith::IsEmulated(game) ? xenith::EmulatedPicture(game, true) ?: xenith::EmulatedPicture(game, false) : Cover(game))];
  _art.contentMode = UIViewContentModeScaleAspectFill;
  _art.clipsToBounds = YES;
  _artFade = [CAGradientLayer layer];
  _artFade.colors = @[ (id)[UIColor colorWithWhite:0 alpha:0.75].CGColor, (id)[UIColor colorWithWhite:0 alpha:0.35].CGColor, (id)UIColor.clearColor.CGColor ];
  _art.layer.mask = _artFade;
  [_scroll addSubview:_art];
  _ring = [TrophyRing new];
  _ring.thickness = 7;
  _ring.from = medal ? MetalOf(medal).body : style::Accent();
  _ring.to = medal ? MetalOf(medal).light : style::Accent();
  _medal = [[UIImageView alloc] initWithImage:MedalImage(medal, 78)];
  _title = style::Label(style::Display(27), UIColor.whiteColor, 2);
  _title.translatesAutoresizingMaskIntoConstraints = YES;
  _title.text = Str(game.title);
  _title.adjustsFontSizeToFitWidth = YES;
  _title.minimumScaleFactor = 0.6;
  _title.accessibilityTraits |= UIAccessibilityTraitHeader;
  _line = Words(15, UIFontWeightSemibold, [UIColor colorWithWhite:1 alpha:0.85]);
  _line.text = [NSString stringWithFormat:@"%d of %zu  ·  %@ of %@ %@", _set.got, _set.all.size(), Number(_set.score), Number(_set.most), Points(game)];
  _line.adjustsFontSizeToFitWidth = YES;
  _goal = Words(14, UIFontWeightMedium, MetalOf(std::min(medal + 1, 4)).light);
  const int size = int(_set.all.size()), need = medal >= 3 ? size : (size * (medal + 1) + 3) / 4;
  _goal.text = medal == 4 ? @"Every single one. Platinum!"
                          : [NSString stringWithFormat:@"%d more for %@", need - _set.got, MetalOf(medal + 1).name];
  _bar = [UIView new];
  _bar.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
  _fill = [UIView new];
  _fill.backgroundColor = medal ? MetalOf(medal).body : style::Accent();
  Glow(_fill.layer, _fill.backgroundColor, 7, 0.8f);
  for (UIView* view in @[ _ring, _medal, _title, _line, _goal, _bar, _fill ]) {
    [_scroll addSubview:view];
  }
  _steps = [NSMutableArray array];
  for (int i = 1; i <= 4; ++i) {
    UIImageView* step = [[UIImageView alloc] initWithImage:MedalImage(medal >= i ? i : 0, 34)];
    step.isAccessibilityElement = YES;
    step.accessibilityLabel = [NSString stringWithFormat:@"%@ medal, %@", MetalOf(i).name, medal >= i ? @"earned" : @"not earned"];
    [_steps addObject:step];
    [_scroll addSubview:step];
  }
  _map = [UIView new];
  [_scroll addSubview:_map];
  _road = [CAShapeLayer layer];
  _road.strokeColor = [UIColor colorWithWhite:1 alpha:0.07].CGColor;
  _road.lineWidth = 16;
  _dots = [CAShapeLayer layer];
  _dots.strokeColor = [UIColor colorWithWhite:1 alpha:0.2].CGColor;
  _dots.lineWidth = 2.5;
  _dots.lineDashPattern = @[ @0.1, @11 ];
  _gone = [CAShapeLayer layer];
  _gone.strokeColor = Hex(0xF2B632).CGColor;
  _gone.lineWidth = 6;
  Glow(_gone, Hex(0xFFC94A), 8, 0.9f);
  for (CAShapeLayer* layer in @[ _road, _dots, _gone ]) {
    layer.fillColor = nil;
    layer.lineCap = kCALineCapRound;
    layer.lineJoin = kCALineJoinRound;
    [_map.layer addSublayer:layer];
  }
  _here = [UIView new];
  _here.userInteractionEnabled = NO;
  _here.layer.borderWidth = 3;
  _here.layer.borderColor = style::Accent().CGColor;
  _here.hidden = _set.got == int(_set.all.size());
  [_map addSubview:_here];
  _nodes = [NSMutableArray array];
  __weak TrophyTrail* weakSelf = self;
  for (size_t i = 0; i < _order.size(); ++i) {
    const Trophy& trophy = *_order[i];
    TrophyNode* node = [TrophyNode new];
    node.badge = [UIImageView new];
    node.caption = Words(11, UIFontWeightSemibold, [UIColor colorWithWhite:1 alpha:trophy.unlocked ? 0.92 : 0.5], 2);
    node.caption.textAlignment = NSTextAlignmentCenter;
    node.caption.text = trophy.secret ? @"Secret" : trophy.name;
    [node addSubview:node.badge];
    [node addSubview:node.caption];
    [node addAction:[UIAction actionWithHandler:^(UIAction*) { [weakSelf open:NSInteger(i)]; }] forControlEvents:UIControlEventTouchUpInside];
    node.isAccessibilityElement = YES;
    node.accessibilityTraits = UIAccessibilityTraitButton;
    node.accessibilityLabel = [NSString stringWithFormat:@"%@, %d %@, %@", node.caption.text, trophy.score, Points(game), trophy.unlocked ? @"earned" : @"not earned"];
    [_nodes addObject:node];
    [_map addSubview:node];
    __weak TrophyNode* weakNode = node;
    PictureOf(trophy, ^(UIImage* image) { weakNode.badge.image = BadgeImage(trophy, image, 68); });
  }
  _flags = [NSMutableArray array];
  for (int i = 1; i <= 4; ++i) {
    UIImageView* flag = [[UIImageView alloc] initWithImage:MedalImage(i, 30)];
    flag.alpha = medal >= i ? 1 : 0.4;
    [_flags addObject:flag];
    [_map addSubview:flag];
  }
  _close = CloseButton(^{ [weakSelf dismissViewControllerAnimated:YES completion:nil]; });
  [self.view addSubview:_close];
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  const CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
  const UIEdgeInsets safe = self.view.safeAreaInsets;
  _light.frame = self.view.bounds;
  _scroll.frame = self.view.bounds;
  // Away from a camera in the corner.
  _close.frame = CGRectMake(w - MAX(safe.right, 16) - 38, MAX(safe.top, 16), 38, 38);
  _card.frame = self.view.bounds;
  if (_width == w && _map.frame.size.height > 0) {
    return;
  }
  _width = w;
  const CGFloat side = MAX(20, safe.left + 8), right = MAX(20, safe.right + 8), room = MIN(w - side - right, 820), x = side + (w - side - right - room) / 2;
  CGFloat y = MAX(safe.top, 16) + 30;
  _art.frame = CGRectMake(0, 0, w, y + 190);
  _artFade.frame = _art.bounds;
  _ring.frame = CGRectMake(x, y, 116, 116);
  _medal.center = _ring.center;
  const CGFloat text = x + 116 + 18, wide = x + room - text;
  _title.frame = CGRectMake(text, y, wide - (h > w ? 0 : 50), 62);
  _line.frame = CGRectMake(text, y + 66, wide, 22);
  _goal.frame = CGRectMake(text, y + 90, wide, 20);
  y += 116 + 30;
  const CGFloat bar = room - 17;
  _bar.frame = CGRectMake(x, y + 13, bar, 8);
  _fill.frame = CGRectMake(x, y + 13, MAX(8, bar * _set.Share()), 8);
  _fill.hidden = _set.got == 0;
  _bar.layer.cornerRadius = _fill.layer.cornerRadius = 4;
  for (int i = 0; i < 4; ++i) {
    _steps[NSUInteger(i)].frame = CGRectMake(x + bar * (i + 1) / 4 - 17, y, 34, 34);
  }
  y += 34 + 34;

  // The trail goes to the right, turns, comes back, and so on.
  const CGFloat badge = 68, cell = 92, line = 128;
  _columns = MAX(3, NSInteger(room / cell));
  const CGFloat step = room / CGFloat(_columns);
  const NSInteger count = NSInteger(_nodes.count), lines = (count + _columns - 1) / _columns;
  _map.frame = CGRectMake(x, y, room, CGFloat(lines) * line + 20);
  const auto at = [&](NSInteger i) {
    const NSInteger row = i / _columns, in = i % _columns;
    const CGFloat column = CGFloat(row % 2 ? _columns - 1 - in : in);
    // A little up and down, so that it is a path and not a table.
    return CGPointMake(step * (column + 0.5), CGFloat(row) * line + badge / 2 + 10 + (NSInteger(column) % 2 ? 9 : -5));
  };
  const auto path = [&](NSInteger until) {
    UIBezierPath* road = [UIBezierPath bezierPath];
    [road moveToPoint:at(0)];
    for (NSInteger i = 1; i <= until; ++i) {
      const CGPoint a = at(i - 1), b = at(i);
      if (i % _columns) {
        const CGFloat mid = (a.x + b.x) / 2;
        [road addCurveToPoint:b controlPoint1:CGPointMake(mid, a.y) controlPoint2:CGPointMake(mid, b.y)];
      } else {
        const CGFloat out = ((i / _columns) % 2 ? 1 : -1) * step * 0.62;
        [road addCurveToPoint:b controlPoint1:CGPointMake(a.x + out, a.y) controlPoint2:CGPointMake(b.x + out, b.y)];
      }
    }
    return road;
  };
  _road.path = _dots.path = path(count - 1).CGPath;
  _gone.path = _set.got > 1 ? path(_set.got - 1).CGPath : nil;
  for (NSInteger i = 0; i < count; ++i) {
    TrophyNode* node = _nodes[NSUInteger(i)];
    const CGPoint middle = at(i);
    node.frame = CGRectMake(middle.x - step / 2, middle.y - badge / 2, step, badge + 34);
    node.badge.bounds = CGRectMake(0, 0, badge, badge);
    node.badge.center = CGPointMake(step / 2, badge / 2);
    const CGFloat tall = MIN(30, std::ceil([node.caption sizeThatFits:CGSizeMake(step - 8, 40)].height));
    node.caption.frame = CGRectMake(4, badge + 3, step - 8, tall);
  }
  for (int i = 0; i < 4; ++i) {
    const NSInteger there = MAX(1, (count * (i + 1) + 3) / 4) - 1;
    _flags[NSUInteger(i)].frame = CGRectMake(at(there).x + badge * 0.2, at(there).y - badge * 0.62, 30, 30);
  }
  if (_set.got < count) {
    const CGFloat d = badge + 14;
    _here.bounds = CGRectMake(0, 0, d, d);
    _here.center = at(_set.got);
    _here.layer.cornerRadius = d / 2;
  }
  _scroll.contentSize = CGSizeMake(w, CGRectGetMaxY(_map.frame) + safe.bottom + 30);
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (_shown) {
    return;
  }
  _shown = YES;
  [_ring setShare:_set.Share() animated:YES];
  if (Still()) {
    return;
  }
  CABasicAnimation* pulse = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
  pulse.fromValue = @0.94;
  pulse.toValue = @1.08;
  pulse.duration = 0.95;
  pulse.autoreverses = YES;
  pulse.repeatCount = HUGE_VALF;
  pulse.removedOnCompletion = NO;
  [_here.layer addAnimation:pulse forKey:@"pulse"];
  CABasicAnimation* walk = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
  walk.fromValue = @0;
  walk.toValue = @1;
  walk.duration = MIN(1.6, 0.25 + 0.05 * _set.got);
  walk.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
  [_gone addAnimation:walk forKey:@"walk"];
  // What was earned since the last visit is celebrated.
  if (_seen >= 0 && _set.got > _seen) {
    TrophyNode* first = _nodes[NSUInteger(_seen)];
    [_scroll scrollRectToVisible:CGRectInset([_scroll convertRect:first.bounds fromView:first], 0, -140) animated:YES];
    __weak TrophyTrail* weakSelf = self;
    for (int i = _seen; i < _set.got; ++i) {
      UIView* badge = _nodes[NSUInteger(i)].badge;
      badge.transform = CGAffineTransformMakeScale(0.01, 0.01);
      const double wait = 0.6 + 0.16 * MIN(i - _seen, 12);
      [UIView animateWithDuration:0.6 delay:wait usingSpringWithDamping:0.45 initialSpringVelocity:6 options:UIViewAnimationOptionAllowUserInteraction
                       animations:^{ badge.transform = CGAffineTransformIdentity; } completion:nil];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(0.75 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf celebrate:first]; });
  }
}

- (void)celebrate:(TrophyNode*)node {
  Confetti(self.view, [self.view convertPoint:node.badge.center fromView:node]);
  [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
}

- (void)open:(NSInteger)index {
  if (_card || index < 0 || index >= NSInteger(_order.size())) {
    return;
  }
  [[UIImpactFeedbackGenerator new] impactOccurred];
  _card = [[TrophyCard alloc] initWithTrophy:*_order[size_t(index)] points:Points(*_set.game)];
  _card.frame = self.view.bounds;
  __weak TrophyTrail* weakSelf = self;
  _card.closed = ^{ [weakSelf cardClosed]; };
  [self.view addSubview:_card];
  [_card appear];
}
- (void)cardClosed { _card = nil; }

- (void)press:(PadButton)button {
  if (_card) {
    if (button == PadB) {
      [_card close];
    } else if (button == PadA) {
      [_card reveal];
    }
    return;
  }
  if (button == PadB) {
    [self dismissViewControllerAnimated:YES completion:nil];
    return;
  }
  if (button == PadA && _focus >= 0) {
    [self open:_focus];
    return;
  }
  const NSInteger count = NSInteger(_nodes.count);
  if (button > PadDown || !count) {
    return;
  }
  NSInteger next = _focus;
  if (next < 0) {
    next = MIN(_set.got, count - 1);  // starts where the player stands
  } else {
    const NSInteger row = next / _columns, in = next % _columns;
    if (button == PadLeft || button == PadRight) {
      next += (button == PadRight) == (row % 2 == 0) ? 1 : -1;
    } else {
      // The same column in the line above or below, which runs the other way.
      next = (row + (button == PadDown ? 1 : -1)) * _columns + (_columns - 1 - in);
      next = button == PadDown && next >= count && row < (count - 1) / _columns ? count - 1 : next;
    }
  }
  if (next < 0 || next >= count) {
    return;
  }
  if (_focus >= 0) {
    _nodes[NSUInteger(_focus)].chosen = NO;
  }
  _focus = next;
  TrophyNode* node = _nodes[NSUInteger(next)];
  node.chosen = YES;
  [_scroll scrollRectToVisible:CGRectInset([_scroll convertRect:node.bounds fromView:node], 0, -110) animated:YES];
}
- (void)showFocus {}
- (void)reload {}
@end

// ---- The room ---

@interface TrophyTile : UICollectionViewCell
- (void)show:(const TrophySet&)set;
@property(nonatomic) BOOL chosen;
@end
@implementation TrophyTile {
  UIImageView *_cover, *_medal;
  UILabel *_title, *_line, *_percent;
  UIView *_track, *_fill;
  CAGradientLayer* _shade;
  CGFloat _share;
}
- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  UIView* box = self.contentView;
  box.backgroundColor = Hex(0x131814);
  box.layer.cornerRadius = 20;
  box.layer.cornerCurve = kCACornerCurveContinuous;
  box.layer.borderWidth = 1;
  box.clipsToBounds = YES;
  _cover = [UIImageView new];
  _cover.contentMode = UIViewContentModeScaleAspectFill;
  _cover.clipsToBounds = YES;
  _shade = [CAGradientLayer layer];
  _shade.colors = @[ (id)Hex(0x131814, 0).CGColor, (id)Hex(0x131814, 1).CGColor ];
  _shade.startPoint = CGPointMake(0, 0.35);
  _shade.endPoint = CGPointMake(0, 1);
  [_cover.layer addSublayer:_shade];
  _medal = [UIImageView new];
  Glow(_medal.layer, UIColor.blackColor, 8, 0.7f);
  _title = Words(15, UIFontWeightBold, UIColor.whiteColor, 2);
  _line = Words(12, UIFontWeightMedium, style::Quiet());
  _line.adjustsFontSizeToFitWidth = YES;
  _line.minimumScaleFactor = 0.7;
  _percent = Words(12, UIFontWeightHeavy, UIColor.whiteColor);
  _percent.textAlignment = NSTextAlignmentRight;
  _track = [UIView new];
  _track.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
  _fill = [UIView new];
  for (UIView* view in @[ _cover, _medal, _title, _line, _percent, _track, _fill ]) {
    [box addSubview:view];
  }
  self.isAccessibilityElement = YES;
  self.accessibilityTraits = UIAccessibilityTraitButton;
  return self;
}
- (void)show:(const TrophySet&)set {
  const int medal = set.Medal();
  _share = set.Share();
  _cover.image = Cover(*set.game);
  _cover.alpha = set.got ? 1 : 0.45;
  _medal.image = MedalImage(medal, 52);
  _medal.hidden = medal == 0;
  _title.text = Str(set.game->title);
  _line.text = [NSString stringWithFormat:@"%d / %zu  ·  %@ %@", set.got, set.all.size(), Number(set.score), Points(*set.game)];
  _percent.text = [NSString stringWithFormat:@"%.0f%%", std::floor(_share * 100)];
  _percent.textColor = medal ? MetalOf(medal).light : [UIColor colorWithWhite:1 alpha:0.6];
  _fill.backgroundColor = medal ? MetalOf(medal).body : style::Accent();
  self.accessibilityLabel = [NSString stringWithFormat:@"%@, %d of %zu, %@", _title.text, set.got, set.all.size(), MetalOf(medal).name];
  self.contentView.layer.borderColor = medal ? [MetalOf(medal).body colorWithAlphaComponent:0.5].CGColor : style::Line().CGColor;
  [self setNeedsLayout];
}
- (void)setChosen:(BOOL)chosen {
  _chosen = chosen;
  self.contentView.layer.borderWidth = chosen ? 3 : 1;
  if (chosen) {
    self.contentView.layer.borderColor = UIColor.whiteColor.CGColor;
  }
}
- (void)setHighlighted:(BOOL)highlighted {
  [super setHighlighted:highlighted];
  [UIView animateWithDuration:0.15 animations:^{ self.transform = highlighted ? CGAffineTransformMakeScale(0.96, 0.96) : CGAffineTransformIdentity; }];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height, art = h - 74;
  _cover.frame = CGRectMake(0, 0, w, art + 20);
  [CATransaction begin];
  CATransaction.disableActions = YES;
  _shade.frame = _cover.bounds;
  [CATransaction commit];
  _medal.frame = CGRectMake(w - 60, 8, 52, 52);
  const CGFloat tall = MIN(40, std::ceil([_title sizeThatFits:CGSizeMake(w - 24, 60)].height));
  _title.frame = CGRectMake(12, h - 38 - tall, w - 24, tall);
  _line.frame = CGRectMake(12, h - 35, w - 24 - 42, 16);
  _percent.frame = CGRectMake(w - 12 - 44, h - 35, 44, 16);
  _track.frame = CGRectMake(12, h - 14, w - 24, 4);
  _fill.frame = CGRectMake(12, h - 14, (w - 24) * _share, 4);
  _track.layer.cornerRadius = _fill.layer.cornerRadius = 2;
}
@end

@interface TrophyRoom () <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>
@end

// Everything over the games: level, latest and what is within reach.
@interface TrophyHead : UICollectionReusableView
@property(nonatomic) UIView* content;
@end
@implementation TrophyHead
- (void)setContent:(UIView*)content {
  if (content != _content) {
    [_content removeFromSuperview];
    _content = content;
  }
  if (content) {
    [self addSubview:content];
  }
}
@end

@implementation TrophyRoom {
  std::vector<TrophySet> _sets;
  std::vector<std::vector<const TrophySet*>> _groups;
  NSMutableArray<NSString*>* _names;
  std::vector<std::pair<const TrophySet*, const Trophy*>> _latest;
  UICollectionView* _list;
  UICollectionViewFlowLayout* _flow;
  UIView* _head;
  TrophyRing* _ring;
  UIButton* _close;
  TrophyLight* _light;
  TrophyCard* _card;
  NSIndexPath* _focus;
  CGFloat _width;
  int _score, _level;
  BOOL _shown;
}

- (instancetype)init {
  self = [super initWithNibName:nil bundle:nil];
  self.modalPresentationStyle = UIModalPresentationFullScreen;
  self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  return self;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }
- (BOOL)prefersStatusBarHidden { return YES; }

- (void)gather {
  _sets = xenith::AllTrophies();
  _latest.clear();
  _score = 0;
  std::vector<const TrophySet*> going, whole, fresh;
  for (const TrophySet& set : _sets) {
    _score += set.score;
    (set.Medal() == 4 ? whole : set.got ? going : fresh).push_back(&set);
    for (const Trophy& trophy : set.all) {
      if (trophy.unlocked) {
        _latest.push_back({&set, &trophy});
      }
    }
  }
  _level = LevelOf(_score);
  std::stable_sort(_latest.begin(), _latest.end(), [](const auto& a, const auto& b) { return a.second->time > b.second->time; });
  const auto newest = [](const TrophySet* a, const TrophySet* b) { return a->last > b->last; };
  std::stable_sort(going.begin(), going.end(), newest);
  std::stable_sort(whole.begin(), whole.end(), newest);
  std::stable_sort(fresh.begin(), fresh.end(), [](const TrophySet* a, const TrophySet* b) {
    return [Str(a->game->title) localizedStandardCompare:Str(b->game->title)] == NSOrderedAscending;
  });
  _groups.clear();
  _names = [NSMutableArray array];
  const auto add = [&](const std::vector<const TrophySet*>& group, NSString* name) {
    if (!group.empty()) {
      _groups.push_back(group);
      [_names addObject:name];
    }
  };
  add(going, @"On the Trail");
  add(whole, @"Platinum");
  add(fresh, @"Not Started");
}

- (void)viewDidLoad {
  [super viewDidLoad];
  [self gather];
  _light = [[TrophyLight alloc] initWithColor:Hex(0xFFB937)];
  [self.view addSubview:_light];
  _flow = [UICollectionViewFlowLayout new];
  _flow.minimumInteritemSpacing = 12;
  _flow.minimumLineSpacing = 12;
  _list = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:_flow];
  _list.backgroundColor = UIColor.clearColor;
  _list.showsVerticalScrollIndicator = NO;
  _list.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  _list.alwaysBounceVertical = YES;
  _list.dataSource = self;
  _list.delegate = self;
  [_list registerClass:TrophyTile.class forCellWithReuseIdentifier:@"tile"];
  [_list registerClass:TrophyHead.class forSupplementaryViewOfKind:UICollectionElementKindSectionHeader withReuseIdentifier:@"head"];
  [self.view addSubview:_list];
  __weak TrophyRoom* weakSelf = self;
  _close = CloseButton(^{ [weakSelf dismissViewControllerAnimated:YES completion:nil]; });
  [self.view addSubview:_close];
}

// Each side by itself: an open Duo has its camera on one of them.
- (CGFloat)side { return MAX(20, self.view.safeAreaInsets.left + 8); }
- (CGFloat)right { return MAX(20, self.view.safeAreaInsets.right + 8); }

- (UILabel*)heading:(NSString*)text at:(CGFloat)y in:(UIView*)view {
  UILabel* label = style::Label(style::Display(18), UIColor.whiteColor);
  label.translatesAutoresizingMaskIntoConstraints = YES;
  label.text = text;
  label.accessibilityTraits |= UIAccessibilityTraitHeader;
  label.frame = CGRectMake([self side], y, view.bounds.size.width - [self side] - [self right], 26);
  [view addSubview:label];
  return label;
}

- (void)makeHead {
  const CGFloat w = _width, side = [self side], right = [self right], top = MAX(self.view.safeAreaInsets.top, 16);
  UIView* head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 100)];
  __weak TrophyRoom* weakSelf = self;
  UILabel* title = [self heading:@"Achievements" at:top + 2 in:head];
  title.font = style::Display(26);
  title.frame = CGRectMake(side, top, w - side - right - 50, 34);
  CGFloat y = top + 52;

  // The level: a struck medal in the ring that leads to the next one.
  _ring = [[TrophyRing alloc] initWithFrame:CGRectMake(side, y, 132, 132)];
  _ring.thickness = 9;
  _ring.from = Hex(0xF2B632);
  _ring.to = Hex(0xFFF3B0);
  Glow(_ring.layer, Hex(0xFFB937), 14, 0.55f);
  UIImageView* emblem = [[UIImageView alloc] initWithImage:MedalImage(std::clamp(_level / 5 + 1, 1, 4), 92, [NSString stringWithFormat:@"%d", _level])];
  emblem.center = _ring.center;
  const int start = PointsFor(_level), end = PointsFor(_level + 1);
  _ring.share = CGFloat(_score - start) / CGFloat(end - start);
  const CGFloat text = side + 132 + 20, wide = w - right - text;
  UILabel* rank = style::Label(style::Display(28), UIColor.whiteColor);
  rank.translatesAutoresizingMaskIntoConstraints = YES;
  rank.text = RankOf(_level);
  rank.adjustsFontSizeToFitWidth = YES;
  rank.minimumScaleFactor = 0.6;
  rank.frame = CGRectMake(text, y + 16, wide, 36);
  UILabel* points = Words(17, UIFontWeightHeavy, Hex(0xFFD75E));
  points.text = [Number(_score) stringByAppendingString:@" points"];
  points.frame = CGRectMake(text, y + 54, wide, 22);
  UILabel* next = Words(14, UIFontWeightMedium, style::Quiet(), 2);
  next.text = [NSString stringWithFormat:@"%@ more to level %d", Number(end - _score), _level + 1];
  next.frame = CGRectMake(text, y + 78, wide, 22);
  for (UIView* view in @[ _ring, emblem, rank, points, next ]) {
    [head addSubview:view];
  }
  y += 132 + 22;

  // Counts.
  int medals[5] = {};
  for (const TrophySet& set : _sets) {
    ++medals[set.Medal()];
  }
  NSInteger total = 0;
  for (const TrophySet& set : _sets) {
    total += NSInteger(set.all.size());
  }
  UIView* counts = [[UIView alloc] initWithFrame:CGRectMake(side, y, w - side - right, 76)];
  counts.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
  counts.layer.cornerRadius = 22;
  counts.layer.cornerCurve = kCACornerCurveContinuous;
  counts.layer.borderWidth = 1;
  counts.layer.borderColor = style::Line().CGColor;
  const CGFloat each = counts.bounds.size.width / 5;
  for (int i = 0; i < 5; ++i) {
    const CGFloat x = each * (CGFloat(i) + 0.5);
    UIImageView* sign = [UIImageView new];
    sign.contentMode = UIViewContentModeScaleAspectFit;
    sign.image = i == 0 ? [[UIImage systemImageNamed:@"trophy.fill"] imageWithTintColor:style::Accent() renderingMode:UIImageRenderingModeAlwaysOriginal]
                        : MedalImage(5 - i, 34);
    sign.frame = CGRectMake(x - 17, 10, 34, 32);
    if (i == 0) {
      sign.frame = CGRectInset(sign.frame, 3, 3);
    }
    UILabel* count = Words(15, UIFontWeightHeavy, UIColor.whiteColor);
    count.textAlignment = NSTextAlignmentCenter;
    count.adjustsFontSizeToFitWidth = YES;
    count.text = Number(i == 0 ? NSInteger(_latest.size()) : medals[5 - i]);
    count.accessibilityLabel = i == 0 ? [NSString stringWithFormat:@"%zu of %ld achievements", _latest.size(), long(total)]
                                      : [NSString stringWithFormat:@"%d %@", medals[5 - i], MetalOf(5 - i).name];
    count.frame = CGRectMake(x - each / 2 + 2, 46, each - 4, 20);
    [counts addSubview:sign];
    [counts addSubview:count];
  }
  [head addSubview:counts];
  y += 76 + 28;

  if (!_latest.empty()) {
    [self heading:@"Latest" at:y in:head];
    y += 36;
    UIScrollView* strip = [[UIScrollView alloc] initWithFrame:CGRectMake(0, y, w, 132)];
    strip.showsHorizontalScrollIndicator = NO;
    strip.clipsToBounds = NO;  // as wide as the screen; the badges' glow reaches over its top
    strip.contentInset = UIEdgeInsetsMake(0, side - 6, 0, right - 6);
    const size_t count = std::min<size_t>(_latest.size(), 16);
    for (size_t i = 0; i < count; ++i) {
      const Trophy& trophy = *_latest[i].second;
      TrophyNode* node = [[TrophyNode alloc] initWithFrame:CGRectMake(CGFloat(i) * 100, 0, 100, 132)];
      node.badge = [[UIImageView alloc] initWithFrame:CGRectMake(12, 4, 76, 76)];
      Glow(node.badge.layer, WorthOf(trophy.score).color, 9, 0.55f);
      node.caption = Words(12, UIFontWeightSemibold, UIColor.whiteColor, 2);
      node.caption.textAlignment = NSTextAlignmentCenter;
      node.caption.text = trophy.name;
      node.caption.frame = CGRectMake(4, 84, 92, 32);
      UILabel* from = Words(10.5, UIFontWeightMedium, style::Quiet());
      from.textAlignment = NSTextAlignmentCenter;
      from.text = Str(_latest[i].first->game->title);
      from.frame = CGRectMake(4, 116, 92, 14);
      for (UIView* view in @[ node.badge, node.caption, from ]) {
        [node addSubview:view];
      }
      node.isAccessibilityElement = YES;
      node.accessibilityTraits = UIAccessibilityTraitButton;
      node.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", trophy.name, from.text];
      [node addAction:[UIAction actionWithHandler:^(UIAction*) { [weakSelf openLatest:i]; }] forControlEvents:UIControlEventTouchUpInside];
      UIImageView* badge = node.badge;
      const Trophy copy = trophy;
      PictureOf(trophy, ^(UIImage* image) { badge.image = BadgeImage(copy, image, 76); });
      [strip addSubview:node];
    }
    strip.contentSize = CGSizeMake(CGFloat(count) * 100, 132);
    strip.contentOffset = CGPointMake(-strip.contentInset.left, 0);
    [head addSubview:strip];
    y += 132 + 26;
  }

  // The medals that need the fewest more.
  std::vector<std::pair<int, const TrophySet*>> near;
  for (const TrophySet& set : _sets) {
    if (set.got && set.Medal() < 4) {
      const int size = int(set.all.size()), medal = set.Medal(), need = medal >= 3 ? size : (size * (medal + 1) + 3) / 4;
      near.push_back({need - set.got, &set});
    }
  }
  std::stable_sort(near.begin(), near.end(), [](const auto& a, const auto& b) { return a.first < b.first; });
  if (!near.empty()) {
    [self heading:@"Within Reach" at:y in:head];
    y += 36;
    const NSInteger columns = w > 640 ? 3 : 1;
    const CGFloat gap = 10, box = (w - side - right - gap * CGFloat(columns - 1)) / CGFloat(columns);
    for (size_t i = 0; i < std::min<size_t>(near.size(), 3); ++i) {
      const TrophySet& set = *near[i].second;
      const int goal = set.Medal() + 1;
      UIButton* row = [UIButton buttonWithType:UIButtonTypeCustom
                                 primaryAction:[UIAction actionWithHandler:^(UIAction*) { [weakSelf openGame:*near[i].second->game]; }]];
      row.frame = CGRectMake(side + CGFloat(i % size_t(columns)) * (box + gap), y + CGFloat(i / size_t(columns)) * 74, box, 64);
      row.backgroundColor = [MetalOf(goal).body colorWithAlphaComponent:0.13];
      row.layer.cornerRadius = 20;
      row.layer.cornerCurve = kCACornerCurveContinuous;
      row.layer.borderWidth = 1;
      row.layer.borderColor = [MetalOf(goal).body colorWithAlphaComponent:0.35].CGColor;
      UIImageView* medal = [[UIImageView alloc] initWithImage:MedalImage(goal, 44)];
      medal.frame = CGRectMake(12, 10, 44, 44);
      UILabel* name = Words(15, UIFontWeightBold, UIColor.whiteColor);
      name.text = Str(set.game->title);
      name.frame = CGRectMake(68, 13, box - 82, 20);
      UILabel* what = Words(13, UIFontWeightMedium, MetalOf(goal).light);
      what.text = [NSString stringWithFormat:@"%d more for %@", near[i].first, MetalOf(goal).name];
      what.frame = CGRectMake(68, 34, box - 82, 17);
      for (UIView* view in @[ medal, name, what ]) {
        [row addSubview:view];
      }
      row.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", name.text, what.text];
      [head addSubview:row];
    }
    y += CGFloat((std::min<size_t>(near.size(), 3) + size_t(columns) - 1) / size_t(columns)) * 74 + 18;
  }
  if (_sets.empty()) {
    UILabel* none = Words(16, UIFontWeightRegular, style::Quiet(), 0);
    none.text = @"A game’s achievements appear here after it has been played once.";
    none.frame = CGRectMake(side, y, w - side - right, 60);
    [head addSubview:none];
    y += 70;
  }
  if (_names.count) {
    [self heading:_names[0] at:y in:head];
    y += 36;
  }
  head.frame = CGRectMake(0, 0, w, y);
  _head = head;
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  const CGFloat w = self.view.bounds.size.width;
  const UIEdgeInsets safe = self.view.safeAreaInsets;
  _light.frame = self.view.bounds;
  _list.frame = self.view.bounds;
  _card.frame = self.view.bounds;
  _close.frame = CGRectMake(w - MAX(safe.right, 16) - 38, MAX(safe.top, 16) - 2, 38, 38);
  if (_width == w) {
    return;
  }
  _width = w;
  [self makeHead];
  _list.contentInset = UIEdgeInsetsMake(0, 0, safe.bottom + 24, 0);
  [_flow invalidateLayout];
  [_list reloadData];
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (!_shown) {
    _shown = YES;
    [_ring setShare:_ring.share animated:YES];
    return;
  }
}

- (void)openGame:(const Game&)game {
  [self presentViewController:[[TrophyTrail alloc] initWithGame:game] animated:YES completion:nil];
}
- (void)openLatest:(size_t)index {
  if (_card || index >= _latest.size()) {
    return;
  }
  _card = [[TrophyCard alloc] initWithTrophy:*_latest[index].second points:Points(*_latest[index].first->game)];
  _card.frame = self.view.bounds;
  __weak TrophyRoom* weakSelf = self;
  _card.closed = ^{ [weakSelf cardClosed]; };
  [self.view addSubview:_card];
  [_card appear];
}
- (void)cardClosed { _card = nil; }

- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView*)list { return MAX(1, NSInteger(_groups.size())); }
- (NSInteger)collectionView:(UICollectionView*)list numberOfItemsInSection:(NSInteger)section {
  return size_t(section) < _groups.size() ? NSInteger(_groups[size_t(section)].size()) : 0;
}
- (NSInteger)columns { return MAX(2, NSInteger((_width - [self side] - [self right] + 12) / 190)); }
- (CGSize)collectionView:(UICollectionView*)list layout:(UICollectionViewLayout*)layout sizeForItemAtIndexPath:(NSIndexPath*)path {
  const CGFloat columns = CGFloat([self columns]), w = std::floor((_width - [self side] - [self right] - 12 * (columns - 1)) / columns);
  return CGSizeMake(w, std::round(w * 0.86) + 54);
}
- (UIEdgeInsets)collectionView:(UICollectionView*)list layout:(UICollectionViewLayout*)layout insetForSectionAtIndex:(NSInteger)section {
  return UIEdgeInsetsMake(0, [self side], 26, [self right]);
}
- (CGSize)collectionView:(UICollectionView*)list layout:(UICollectionViewLayout*)layout referenceSizeForHeaderInSection:(NSInteger)section {
  return CGSizeMake(_width, section == 0 ? _head.bounds.size.height : 36);
}
- (UICollectionReusableView*)collectionView:(UICollectionView*)list viewForSupplementaryElementOfKind:(NSString*)kind atIndexPath:(NSIndexPath*)path {
  TrophyHead* view = [list dequeueReusableSupplementaryViewOfKind:kind withReuseIdentifier:@"head" forIndexPath:path];
  if (path.section == 0) {
    view.content = _head;
  } else {
    UIView* box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, _width, 36)];
    [self heading:_names[NSUInteger(path.section)] at:0 in:box];
    view.content = box;
  }
  return view;
}
- (UICollectionViewCell*)collectionView:(UICollectionView*)list cellForItemAtIndexPath:(NSIndexPath*)path {
  TrophyTile* tile = [list dequeueReusableCellWithReuseIdentifier:@"tile" forIndexPath:path];
  [tile show:*_groups[size_t(path.section)][size_t(path.item)]];
  tile.chosen = [path isEqual:_focus];
  return tile;
}
- (void)collectionView:(UICollectionView*)list didSelectItemAtIndexPath:(NSIndexPath*)path {
  [self openGame:*_groups[size_t(path.section)][size_t(path.item)]->game];
}

- (void)press:(PadButton)button {
  if (_card) {
    if (button == PadB || button == PadA) {
      [_card close];
    }
    return;
  }
  if (button == PadB) {
    [self dismissViewControllerAnimated:YES completion:nil];
    return;
  }
  if (_groups.empty()) {
    return;
  }
  if (button == PadA) {
    if (_focus) {
      [self collectionView:_list didSelectItemAtIndexPath:_focus];
    }
    return;
  }
  if (button > PadDown) {
    return;
  }
  NSInteger section = _focus.section, item = _focus.item;
  if (_focus) {
    const NSInteger columns = [self columns], count = NSInteger(_groups[size_t(section)].size());
    const NSInteger last = NSInteger(_groups.size()) - 1;
    if (button == PadLeft || button == PadRight) {
      item = std::clamp<NSInteger>(item + (button == PadRight ? 1 : -1), 0, count - 1);
    } else if (button == PadDown) {
      if (item / columns < (count - 1) / columns) {
        item = MIN(item + columns, count - 1);
      } else if (section < last) {
        ++section;
        item = MIN(item % columns, NSInteger(_groups[size_t(section)].size()) - 1);
      }
    } else if (item >= columns) {
      item -= columns;
    } else if (section > 0) {
      --section;
      const NSInteger before = NSInteger(_groups[size_t(section)].size());
      item = MIN((before - 1) / columns * columns + item, before - 1);
    } else {
      [_list setContentOffset:CGPointZero animated:YES];
      return;
    }
  }
  NSIndexPath* old = _focus;
  _focus = [NSIndexPath indexPathForItem:item inSection:section];
  ((TrophyTile*)[_list cellForItemAtIndexPath:old]).chosen = NO;
  [_list scrollToItemAtIndexPath:_focus atScrollPosition:UICollectionViewScrollPositionCenteredVertically animated:YES];
  ((TrophyTile*)[_list cellForItemAtIndexPath:_focus]).chosen = YES;
}
- (void)showFocus {}
- (void)reload {}
@end
