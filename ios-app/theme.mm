#import "theme.h"

#import <PhotosUI/PhotosUI.h>

#include <algorithm>
#include <array>
#include <cmath>

#import "dialogs.h"
#import "host.h"
#import "settings.h"
#import "style.h"

using namespace room;

API_AVAILABLE(ios(17.0)) @interface XenithThemeTrait : NSObject <UINSIntegerTraitDefinition>
@end
@implementation XenithThemeTrait
+ (NSInteger)defaultValue { return 0; }
+ (NSString*)identifier { return @"org.xenith.theme"; }
+ (NSString*)name { return @"Xenith Theme"; }
+ (BOOL)affectsColorAppearance { return YES; }
@end

namespace xenith {

NSNotificationName const BehindChanged = @"XenithBehindChanged";

namespace {

NSString* const kTheme = @"Theme";
NSString* const kBehind = @"ThemeBackground";
NSString* const kCover = @"Cover";

struct Colors {
  UIColor *accent, *ink, *panel, *quiet, *second, *base;
};

UIColor* Hue(CGFloat h, CGFloat s, CGFloat b) { return [UIColor colorWithHue:h saturation:s brightness:b alpha:1]; }

CGFloat Luminance(UIColor* color) {
  CGFloat r = 0, g = 0, b = 0;
  [color getRed:&r green:&g blue:&b alpha:nil];
  const auto linear = [](CGFloat c) { return c <= 0.03928 ? c / 12.92 : std::pow((c + 0.055) / 1.055, 2.4); };
  return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b);
}

Colors Make(UIColor* accent, UIColor* second, UIColor* base) {
  CGFloat h = 0, s = 0, b = 0;
  [accent getHue:&h saturation:&s brightness:&b alpha:nil];
  const CGFloat tint = std::min<CGFloat>(s, 1);
  return {accent, Hue(h, 0.65 * tint, 0.06), Hue(h, 0.24 * tint, 0.085), Hue(h, 0.075 * tint, 0.71), second, base};
}

Colors Of(NSString* key) {
  for (const Theme& theme : Themes()) {
    if ([theme.key isEqualToString:key]) {
      return Make(Hex(theme.accent), Hex(theme.second), Hex(theme.base));
    }
  }
  // Xenith's own green, as it has always been.
  return {[UIColor colorWithRed:0.55 green:0.98 blue:0.10 alpha:1], [UIColor colorWithRed:0.02 green:0.06 blue:0.02 alpha:1],
          [UIColor colorWithRed:0.065 green:0.085 blue:0.07 alpha:1], [UIColor colorWithRed:0.66 green:0.71 blue:0.66 alpha:1],
          Hex(0x3E6BFF), Hex(0x070A08)};
}

Colors& Now() {
  static Colors colors = Of(ThemeKey());
  return colors;
}

void Use(Colors colors) {
  Now() = colors;
  static NSInteger turn = 0;
  ++turn;
  for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
    if ([scene isKindOfClass:UIWindowScene.class]) {
      for (UIWindow* window in ((UIWindowScene*)scene).windows) {
        [window.traitOverrides setNSIntegerValue:turn forTrait:XenithThemeTrait.class];
      }
    }
  }
}

UIColor* Living(UIColor* __strong Colors::*part) {
  return [UIColor colorWithDynamicProvider:^(UITraitCollection*) { return Now().*part; }];
}

// The strongest color of a picture and the strongest one far from it, bright enough for dark writing on it.
std::pair<UIColor*, UIColor*> Strongest(UIImage* picture) {
  constexpr int side = 40, bins = 24;
  std::array<uint8_t, side * side * 4> pixels{};
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef canvas = CGBitmapContextCreate(pixels.data(), side, side, 8, side * 4, space, uint32_t(kCGImageAlphaPremultipliedLast));
  CGContextDrawImage(canvas, CGRectMake(0, 0, side, side), picture.CGImage);
  CGContextRelease(canvas);
  CGColorSpaceRelease(space);
  std::array<double, bins> weight{}, x{}, y{};
  for (size_t i = 0; i < pixels.size(); i += 4) {
    const double r = pixels[i] / 255.0, g = pixels[i + 1] / 255.0, b = pixels[i + 2] / 255.0;
    const double most = std::max({r, g, b}), least = std::min({r, g, b}), span = most - least;
    if (most < 0.2 || span / most < 0.28) {
      continue;
    }
    double hue = most == r ? std::fmod((g - b) / span + 6, 6) : most == g ? (b - r) / span + 2 : (r - g) / span + 4;
    hue /= 6;
    const double count = span * std::sqrt(most);
    const size_t bin = size_t(hue * bins) % bins;
    weight[bin] += count;
    x[bin] += std::cos(hue * 2 * M_PI) * count;
    y[bin] += std::sin(hue * 2 * M_PI) * count;
  }
  const auto around = [&](size_t i) { return weight[i] + 0.6 * (weight[(i + 1) % bins] + weight[(i + bins - 1) % bins]); };
  size_t first = 0, second = bins;
  for (size_t i = 1; i < bins; ++i) {
    first = around(i) > around(first) ? i : first;
  }
  for (size_t i = 0; i < bins; ++i) {
    const size_t away = std::min((i + bins - first) % bins, (first + bins - i) % bins);
    if (away >= 4 && weight[i] > 4 && (second == bins || around(i) > around(second))) {
      second = i;
    }
  }
  if (around(first) < 12) {  // black and white
    return {Hex(0xD5DCE6), Hex(0x5B6B86)};
  }
  const auto bright = [&](size_t bin) {
    const CGFloat hue = std::fmod(std::atan2(y[bin], x[bin]) / (2 * M_PI) + 1, 1.0);
    CGFloat strength = 0.85;
    UIColor* color = Hue(hue, strength, 1);
    while (Luminance(color) < 0.3 && strength > 0.3) {
      color = Hue(hue, strength -= 0.05, 1);
    }
    return color;
  };
  UIColor* one = bright(first);
  if (second < bins) {
    return {one, bright(second)};
  }
  CGFloat h = 0;
  [one getHue:&h saturation:nil brightness:nil alpha:nil];
  return {one, Hue(std::fmod(h + 0.12, 1.0), 0.75, 1)};
}

NSURL* PhotoFile() {
  NSURL* folder = [NSFileManager.defaultManager URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:nil];
  return [folder URLByAppendingPathComponent:@"background.jpg"];
}

}  // namespace

const std::vector<Theme>& Themes() {
  static const std::vector<Theme> themes = {
      {@"", @"Xenith", 0x8CFA1A, 0x3E6BFF, 0x070A08, @""},
      {@"Azure", @"Azure", 0x4DB4FF, 0x2B4DFF, 0x05080E, @"Azure"},
      {@"Ice", @"Ice", 0x9BECFF, 0x5E8BFF, 0x060A0D, @"Ice"},
      {@"Violet", @"Violet", 0xB59BFF, 0x6A3BFF, 0x08060F, @"Violet"},
      {@"Rose", @"Rose", 0xFF8FC4, 0xA03BFF, 0x0D060A, @"Rose"},
      {@"Crimson", @"Crimson", 0xFF6B70, 0xC2185B, 0x0D0506, @"Crimson"},
      {@"Amber", @"Amber", 0xFFC24A, 0xFF5C2B, 0x0D0905, @"Amber"},
      {@"Silver", @"Silver", 0xDCE2EA, 0x64748B, 0x08090B, @"Silver"},
      {@"Sunset", @"Sunset", 0xFF9A62, 0xD63A9C, 0x0D0608, @"Sunset"},
      {@"Aurora", @"Aurora", 0x5CF2C0, 0x8A4DFF, 0x050B0C, @"Aurora"},
      {@"GoldLeaf", @"Gold Leaf", 0xF0D28A, 0x9C6B1E, 0x0B0905, @"GoldLeaf"},
      {@"Copper", @"Copper", 0xF0A27A, 0x7A3E22, 0x0C0806, @"Copper"},
      {@"Synthwave", @"Synthwave", 0xFF7AE0, 0x22C8FF, 0x0A0512, @"Synthwave"},
      {@"Terminal", @"Terminal", 0x4DFF88, 0x0C7A3A, 0x020703, @"Terminal"},
      {@"Blueprint", @"Blueprint", 0xA8D4FF, 0x1F5FBF, 0x050B16, @"Blueprint"},
      {@"Lava", @"Lava", 0xFF8A3D, 0xE01E1E, 0x0C0403, @"Lava"},
      {@"Galaxy", @"Galaxy", 0xC9A6FF, 0x2F6BFF, 0x05040E, @"Galaxy"},
  };
  return themes;
}

NSString* ThemeKey() { return [NSUserDefaults.standardUserDefaults stringForKey:kTheme] ?: @""; }
bool ThemeFollowsCover() { return [ThemeKey() isEqualToString:kCover]; }

void SetTheme(NSString* key) {
  [NSUserDefaults.standardUserDefaults setObject:key forKey:kTheme];
  Use(Of(key));
}

void ShowThemeOf(const Game* game) {
  if (!ThemeFollowsCover() || !game) {
    return;
  }
  static NSCache<NSString*, NSArray<UIColor*>*>* const known = [NSCache new];
  static NSString* wanted = nil;
  NSString* name = Str(game->id);
  UIImage* cover = Cover(*game);
  // Another picture is another color, so the picture is the key.
  NSString* key = [NSString stringWithFormat:@"%@ %p", name, cover];
  wanted = key;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{
    if (wanted != key || !cover) {  // gone on to another game
      return;
    }
    NSArray<UIColor*>* colors = [known objectForKey:key];
    if (!colors) {
      const auto [one, two] = Strongest(cover);
      colors = @[ one, two ];
      [known setObject:colors forKey:key];
    }
    if (![colors[0] isEqual:Now().accent] || ![colors[1] isEqual:Now().second]) {
      CGFloat h = 0, s = 0;
      [colors[0] getHue:&h saturation:&s brightness:nil alpha:nil];
      Use(Make(colors[0], colors[1], Hue(h, 0.5 * s, 0.05)));
    }
  });
}

Behind WhatIsBehind() {
  NSNumber* const kept = [NSUserDefaults.standardUserDefaults objectForKey:kBehind];  // never chosen: the last picture
  const Behind what = Behind(std::clamp<NSInteger>(kept ? kept.integerValue : NSInteger(Behind::Picture), 0, 4));
  return what == Behind::Photo && ![PhotoFile() checkResourceIsReachableAndReturnError:nil] ? Behind::Art : what;
}
void SetBehind(Behind what) {
  [NSUserDefaults.standardUserDefaults setInteger:NSInteger(what) forKey:kBehind];
  [NSNotificationCenter.defaultCenter postNotificationName:BehindChanged object:nil];
}
UIImage* BehindPhoto() { return [UIImage imageWithContentsOfFile:PhotoFile().path]; }
bool SetBehindPhoto(UIImage* photo) {
  const CGFloat most = std::max(photo.size.width, photo.size.height), scale = std::min<CGFloat>(1, 2800 / std::max<CGFloat>(most, 1));
  const CGSize size = CGSizeMake(std::round(photo.size.width * scale), std::round(photo.size.height * scale));
  UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat new];
  format.scale = 1;
  format.opaque = YES;
  UIImage* small = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format]
      imageWithActions:^(UIGraphicsImageRendererContext*) { [photo drawInRect:CGRectMake(0, 0, size.width, size.height)]; }];
  return [UIImageJPEGRepresentation(small, 0.88) writeToURL:PhotoFile() atomically:YES];
}

UIColor* ThemeSecond() {
  static UIColor* const color = Living(&Colors::second);
  return color;
}
UIColor* ThemeBase() {
  static UIColor* const color = Living(&Colors::base);
  return color;
}

void OnTheme(UIView* view, void (^change)(__kindof UIView*)) {
  [view registerForTraitChanges:@[ XenithThemeTrait.class ] withHandler:^(id<UITraitEnvironment> changed, UITraitCollection*) { change((UIView*)changed); }];
}

}  // namespace xenith

namespace style {
UIColor* Accent() {
  static UIColor* const color = xenith::Living(&xenith::Colors::accent);
  return color;
}
UIColor* Ink() {
  static UIColor* const color = xenith::Living(&xenith::Colors::ink);
  return color;
}
UIColor* Panel() {
  static UIColor* const color = xenith::Living(&xenith::Colors::panel);
  return color;
}
UIColor* Quiet() {
  static UIColor* const color = xenith::Living(&xenith::Colors::quiet);
  return color;
}
}  // namespace style

@implementation ThemeLight {
  NSArray<CAGradientLayer*>* _lights;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  self.userInteractionEnabled = NO;
  self.clipsToBounds = YES;
  self.backgroundColor = xenith::ThemeBase();
  NSMutableArray* lights = [NSMutableArray array];
  for (int i = 0; i < 3; ++i) {
    CAGradientLayer* light = [CAGradientLayer layer];
    light.type = kCAGradientLayerRadial;
    light.startPoint = CGPointMake(0.5, 0.5);
    light.endPoint = CGPointMake(1, 1);
    [self.layer addSublayer:light];
    [lights addObject:light];
  }
  _lights = lights;
  [self color];
  xenith::OnTheme(self, ^(ThemeLight* view) { [view color]; });
  return self;
}

- (void)color {
  NSArray<UIColor*>* colors = @[ [style::Accent() colorWithAlphaComponent:0.32], [xenith::ThemeSecond() colorWithAlphaComponent:0.36],
                                 [style::Accent() colorWithAlphaComponent:0.12] ];
  for (NSUInteger i = 0; i < 3; ++i) {
    _lights[i].colors = @[ (id)colors[i].CGColor, (id)[colors[i] colorWithAlphaComponent:0].CGColor ];
  }
}

- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat w = self.bounds.size.width, h = self.bounds.size.height, d = MAX(w, h);
  _lights[0].frame = CGRectMake(-d * 0.4, -d * 0.5, d * 1.2, d * 1.2);
  _lights[1].frame = CGRectMake(w - d * 0.75, h * 0.35 - d * 0.35, d * 1.2, d * 1.2);
  _lights[2].frame = CGRectMake(w * 0.2 - d * 0.5, h - d * 0.45, d, d);
}

- (void)setMoving:(BOOL)moving {
  moving = moving && !Still();
  static const CGFloat ways[3][2] = {{70, 50}, {-80, 60}, {60, -40}};
  for (NSUInteger i = 0; i < 3; ++i) {
    if (moving == ([_lights[i] animationForKey:@"drift"] != nil)) {
      continue;
    }
    if (!moving) {
      [_lights[i] removeAnimationForKey:@"drift"];
      continue;
    }
    CABasicAnimation* drift = [CABasicAnimation animationWithKeyPath:@"transform.translation"];
    drift.toValue = [NSValue valueWithCGSize:CGSizeMake(ways[i][0], ways[i][1])];
    drift.duration = 17 + 5 * double(i);
    drift.autoreverses = YES;
    drift.repeatCount = HUGE_VALF;
    drift.removedOnCompletion = NO;
    drift.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [_lights[i] addAnimation:drift forKey:@"drift"];
  }
}
@end

// A small library in the theme's colors.
static UIImage* Sample(const xenith::Theme* theme, CGSize size) {
  return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext* to) {
    CGContextRef c = to.CGContext;
    const CGFloat w = size.width, h = size.height;
    NSArray<UIColor*>* const all = @[ Hex(0xFF5D73), Hex(0xFFB03A), Hex(0x4BE08A), Hex(0x3FA9FF), Hex(0xB06BFF) ];
    UIColor *one = theme ? Hex(theme->accent) : UIColor.whiteColor, *two = theme ? Hex(theme->second) : nil;
    [(theme ? Hex(theme->base) : Hex(0x08080C)) setFill];
    UIRectFill(CGRectMake(0, 0, w, h));
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    const auto light = [&](UIColor* color, CGPoint at, CGFloat radius, CGFloat strength) {
      NSArray* colors = @[ (id)[color colorWithAlphaComponent:strength].CGColor, (id)[color colorWithAlphaComponent:0].CGColor ];
      CGGradientRef gradient = CGGradientCreateWithColors(space, (CFArrayRef)colors, nullptr);
      CGContextDrawRadialGradient(c, gradient, at, 0, at, radius, 0);
      CGGradientRelease(gradient);
    };
    if (theme) {
      light(one, CGPointMake(0, 0), w * 0.8, 0.55);
      light(two, CGPointMake(w, h), w * 0.85, 0.6);
    } else {
      for (NSUInteger i = 0; i < all.count; ++i) {
        light(all[i], CGPointMake(w * CGFloat(i) / 4, i % 2 ? h : 0), w * 0.5, 0.6);
      }
    }
    CGColorSpaceRelease(space);
    const CGFloat edge = w * 0.09, tile = (w - edge * 2 - 10) / 3;
    [[UIColor colorWithWhite:1 alpha:0.9] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(edge, h * 0.2, w * 0.42, 5) cornerRadius:2.5] fill];
    [one setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(edge, h * 0.2 + 11, w * 0.26, 9) cornerRadius:4.5] fill];
    for (NSUInteger i = 0; i < 3; ++i) {
      const CGRect r = CGRectMake(edge + CGFloat(i) * (tile + 5), h - tile - edge, tile, tile);
      [(theme ? [UIColor colorWithWhite:1 alpha:i == 0 ? 0.32 : 0.14] : all[i + 1]) setFill];
      UIBezierPath* path = [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:5];
      [path fill];
      if (i == 0) {
        [one setStroke];
        path.lineWidth = 2;
        [path stroke];
      }
    }
  }];
}

@interface ThemePage () <PHPickerViewControllerDelegate>
@end

@implementation ThemePage {
  void (^_changed)(void);
}

- (instancetype)initWithChanged:(void (^)(void))changed {
  self = [super initWithTitle:@"Theme" color:style::Accent()];
  _changed = changed;
  return self;
}

- (void)told {
  [self rebuild];
  if (_changed) {
    _changed();
  }
}

- (void)choose:(NSString*)key {
  [[UISelectionFeedbackGenerator new] selectionChanged];
  xenith::SetTheme(key);
  [self told];
}

- (void)samples {
  const auto& themes = xenith::Themes();
  const CGFloat gap = 12;
  const NSInteger across = MAX(3, NSInteger((self.wide + gap) / 150));
  const CGFloat w = std::floor((self.wide - gap * CGFloat(across - 1)) / CGFloat(across)), h = std::round(w * 0.82);
  const NSInteger count = NSInteger(themes.size()) + 1;
  UIView* all = [UIView new];
  __weak ThemePage* weakSelf = self;
  for (NSInteger i = 0; i < count; ++i) {
    // Follow the Cover comes second, right after Xenith's own.
    const xenith::Theme* theme = i == 1 ? nullptr : &themes[size_t(i == 0 ? 0 : i - 1)];
    NSString *key = theme ? theme->key : @"Cover", *title = theme ? theme->title : @"Follow the Cover";
    const bool on = [xenith::ThemeKey() isEqualToString:key];
    RoomCard* card = [[RoomCard alloc] initWithSymbol:nil color:style::Accent() title:nil line:nil value:nil action:^{ [weakSelf choose:key]; }];
    card.plain = YES;
    card.backgroundColor = UIColor.clearColor;
    card.layer.borderWidth = 0;
    card.frame = CGRectMake(CGFloat(i % across) * (w + gap), CGFloat(i / across) * (h + 34), w, h + 26);
    UIImageView* picture = [[UIImageView alloc] initWithImage:Sample(theme, CGSizeMake(w, h))];
    picture.frame = CGRectMake(0, 0, w, h);
    picture.clipsToBounds = YES;
    picture.layer.cornerRadius = 18;
    picture.layer.cornerCurve = kCACornerCurveContinuous;
    picture.layer.borderWidth = on ? 3 : 1;
    picture.layer.borderColor = (on ? theme ? Hex(theme->accent) : UIColor.whiteColor : style::Line()).CGColor;
    UILabel* name = Words(13, on ? UIFontWeightBold : UIFontWeightMedium, on ? UIColor.whiteColor : style::Quiet());
    name.text = title;
    name.textAlignment = NSTextAlignmentCenter;
    name.adjustsFontSizeToFitWidth = YES;
    name.minimumScaleFactor = 0.7;
    name.frame = CGRectMake(0, h + 6, w, 18);
    [card addSubview:picture];
    [card addSubview:name];
    card.accessibilityLabel = title;
    card.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
    [all addSubview:card];
  }
  [self put:all height:CGFloat((count + across - 1) / across) * (h + 34) gap:4];
}

- (void)build {
  [self text:@"Colors for the library, its pages and the settings."];
  [self samples];
  [self heading:@"Behind the Library"];
  __weak ThemePage* weakSelf = self;
  const auto behind = xenith::WhatIsBehind();
  using xenith::Behind;
  static constexpr std::array kOrder = {Behind::Picture, Behind::Art, Behind::Light, Behind::Plain, Behind::Photo};
  [self choices:@[ @"Last Picture", @"Game Art", @"Theme Light", @"Plain", @"Photo" ]
         symbols:@[ @"play.rectangle.fill", @"gamecontroller.fill", @"sun.haze.fill", @"moon.fill", @"photo.fill" ]
          chosen:std::ranges::find(kOrder, behind) - kOrder.begin() action:^(NSInteger index) { [weakSelf behind:NSInteger(kOrder[size_t(index)])]; }];
  if (behind == Behind::Picture) {
    [self text:@"Where you stopped in the selected game. A game without a picture shows its art or its cover."];
  }
  if (behind == xenith::Behind::Photo) {
    [self buttons:@[ style::Button(@"Another Photo", @"photo.on.rectangle", false, ^{ [weakSelf pick]; }) ]];
  }
  for (const xenith::Theme& theme : xenith::Themes()) {
    if (![theme.key isEqualToString:xenith::ThemeKey()] || [AppIconNow()[@"id"] isEqualToString:theme.icon] ||
        !UIApplication.sharedApplication.supportsAlternateIcons) {
      continue;
    }
    for (NSDictionary* icon in AppIcons()) {
      if ([icon[@"id"] isEqualToString:theme.icon]) {
        RoomCard* card = [[RoomCard alloc] initWithSymbol:@"app.fill" color:style::Accent() title:@"Use the Matching App Icon"
                                                     line:@"The icon on your Home Screen in the same colors." value:nil action:^{ [weakSelf useIcon:icon]; }];
        card.picture = AppIconPicture(icon);
        [self heading:@"App Icon"];
        [self cards:@[ card ]];
      }
    }
  }
}

- (void)useIcon:(NSDictionary*)icon {
  __weak ThemePage* weakSelf = self;
  [UIApplication.sharedApplication setAlternateIconName:[icon[@"id"] length] ? icon[@"id"] : nil completionHandler:^(NSError*) {
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf told]; });
  }];
}

- (void)behind:(NSInteger)index {
  if (index == NSInteger(xenith::Behind::Photo) && !xenith::BehindPhoto()) {
    [self pick];
    return;
  }
  xenith::SetBehind(xenith::Behind(index));
  [self told];
}

- (void)pick {
  PHPickerConfiguration* configuration = [PHPickerConfiguration new];
  configuration.filter = PHPickerFilter.imagesFilter;
  configuration.selectionLimit = 1;
  PHPickerViewController* picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
  picker.delegate = self;
  [self presentViewController:picker animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController*)picker didFinishPicking:(NSArray<PHPickerResult*>*)results {
  [picker dismissViewControllerAnimated:YES completion:nil];
  NSItemProvider* item = results.firstObject.itemProvider;
  if (![item canLoadObjectOfClass:UIImage.class]) {
    return;
  }
  __weak ThemePage* weakSelf = self;
  [item loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> object, NSError*) {
    const bool good = [(NSObject*)object isKindOfClass:UIImage.class] && xenith::SetBehindPhoto((UIImage*)object);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (good) {
        xenith::SetBehind(xenith::Behind::Photo);
      } else if (weakSelf) {
        ShowText(weakSelf, @"Not This Photo", @"The photo could not be read.");
      }
      [weakSelf told];
    });
  }];
}
@end
