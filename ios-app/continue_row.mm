#import "continue_row.h"

#import <QuartzCore/CAMetalLayer.h>

#include <dispatch/dispatch.h>

#include <algorithm>
#include <cmath>
#include <cstring>

#import "cloud_games.h"
#import "dialogs.h"
#import "emulators.h"
#import "host.h"
#import "play_time.h"
#import "room.h"
#import "style.h"
#import "switch_games.h"

namespace xenith {

NSNotificationName const LastPictureChanged = @"XenithLastPictureChanged";

namespace {

constexpr CGFloat kLongSide = 1920;  // of a kept picture, in pixels: it may fill the screen behind the library
constexpr CGFloat kCardSide = 960;   // of one in memory, for a card
double g_taken = 0;  // when a picture of the running game was last taken
constexpr double kFirstSeconds = 15;  // of a session: logos and loading, not a place to come back to
constexpr size_t kMost = 10;
NSString* const kRemoved = @"ContinueRemoved";  // {game: when}
NSString* const kInTabs = @"ContinueInTabs";

NSString* FileOf(const std::string& game) {
  std::string safe = game;
  std::ranges::replace_if(safe, [](unsigned char c) { return !std::isalnum(c) && c != '-' && c != '_' && c != '.'; }, '_');
  NSString* library = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject;
  return [library stringByAppendingFormat:@"/Continue/%s.jpg", safe.c_str()];
}

// One after the other, so that a picture is never read while it is being written.
dispatch_queue_t Files() {
  static dispatch_queue_t const queue = dispatch_queue_create("org.xenith.continue", dispatch_queue_attr_make_with_qos_class(
      DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
  return queue;
}

NSCache<NSString*, id>* Kept() {  // a UIImage, or NSNull for a game without one
  static NSCache* const cache = [] {
    NSCache* made = [NSCache new];
    made.countLimit = 24;
    return made;
  }();
  return cache;
}

UIImage* Shrunk(UIImage* picture) {
  const CGSize size = CGSizeMake(picture.size.width * picture.scale, picture.size.height * picture.scale);
  const CGFloat by = std::min(1.0, kLongSide / std::max({size.width, size.height, 1.0}));
  UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat defaultFormat];
  format.scale = 1;
  format.opaque = YES;
  const CGSize to = CGSizeMake(std::max(1.0, std::round(size.width * by)), std::max(1.0, std::round(size.height * by)));
  return [[[UIGraphicsImageRenderer alloc] initWithSize:to format:format] imageWithActions:^(UIGraphicsImageRendererContext*) {
    [picture drawInRect:CGRectMake(0, 0, to.width, to.height)];
  }];
}

// One color all over: the system gave no picture of what the graphics chip drew, or the game was between two scenes.
bool Empty(UIImage* picture) {
  constexpr size_t kWide = 32, kHigh = 18;
  uint8_t dots[kWide * kHigh * 4] = {};
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef small = CGBitmapContextCreate(dots, kWide, kHigh, 8, kWide * 4, space, uint32_t(kCGImageAlphaPremultipliedLast));
  CGColorSpaceRelease(space);
  if (!small || !picture.CGImage) {
    CGContextRelease(small);
    return true;
  }
  CGContextSetInterpolationQuality(small, kCGInterpolationMedium);
  CGContextDrawImage(small, CGRectMake(0, 0, kWide, kHigh), picture.CGImage);
  CGContextRelease(small);
  int low = 255, high = 0;
  for (size_t i = 0; i < kWide * kHigh; ++i) {
    const int light = (dots[i * 4] * 3 + dots[i * 4 + 1] * 6 + dots[i * 4 + 2]) / 10;
    low = std::min(low, light);
    high = std::max(high, light);
  }
  return high - low < 10;
}

// Without the black around it: an upright game has its picture in the upper half, a film in a band across the middle.
// What is left has at least a third of each side, or a dark scene with one lamp would become the lamp.
UIImage* WithoutBorders(UIImage* picture) {
  CGImageRef image = picture.CGImage;
  const size_t wide = CGImageGetWidth(image), high = CGImageGetHeight(image);
  std::vector<uint8_t> dots(wide * high * 4);
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef all = dots.empty() ? nullptr
      : CGBitmapContextCreate(dots.data(), wide, high, 8, wide * 4, space, uint32_t(kCGImageAlphaPremultipliedLast));
  CGColorSpaceRelease(space);
  if (!all) {
    return picture;
  }
  CGContextDrawImage(all, CGRectMake(0, 0, wide, high), image);
  CGContextRelease(all);
  size_t left = wide, right = 0, top = high, bottom = 0;
  for (size_t y = 0; y < high; ++y) {
    for (size_t x = 0; x < wide; ++x) {
      const uint8_t* dot = &dots[(y * wide + x) * 4];
      if (std::max({dot[0], dot[1], dot[2]}) > 12) {
        left = std::min(left, x);
        right = std::max(right, x + 1);
        top = std::min(top, y);
        bottom = std::max(bottom, y + 1);
      }
    }
  }
  if (right < left + wide / 3 || bottom < top + high / 3 || (right - left == wide && bottom - top == high)) {
    return picture;
  }
  CGImageRef part = CGImageCreateWithImageInRect(image, CGRectMake(left, top, right - left, bottom - top));
  UIImage* cut = part ? [UIImage imageWithCGImage:part] : picture;
  CGImageRelease(part);
  return cut;
}

// The largest view on the screen that a graphics chip draws into: the game's picture, without the gamepad and menus over it.
UIView* PictureView(UIView* in, UIView* best) {
  if (!in || in.hidden || in.alpha < 0.05) {
    return best;
  }
  const auto area = [](UIView* view) { return view ? view.bounds.size.width * view.bounds.size.height : 0; };
  bool metal = [in.layer isKindOfClass:CAMetalLayer.class];
  for (CALayer* layer in in.layer.sublayers) {
    metal = metal || (!layer.delegate && [layer isKindOfClass:CAMetalLayer.class]);
  }
  if (metal && area(in) > area(best)) {
    best = in;
  }
  for (UIView* view in in.subviews) {
    best = PictureView(view, best);
  }
  return best;
}

const Game* RunningGame() {
  const std::string id = RunningGameId();
  if (id.empty()) {
    return nullptr;
  }
  if (const Game* emulated = RunningEmulatedGame()) {
    return emulated;
  }
  for (const Game& game : Games()) {
    if (game.id == id) {
      return &game;
    }
  }
  for (const Game* game : SwitchGames()) {
    if (game->id == id) {
      return game;
    }
  }
  return nullptr;
}

void Say(const std::string& game) {
  [NSNotificationCenter.defaultCenter postNotificationName:LastPictureChanged object:Str(game)];
}

}  // namespace

void KeepLastPicture(const std::string& game, UIImage* picture) {
  if (game.empty() || !picture) {
    return;
  }
  const std::string id = game;
  NSString* file = FileOf(id);
  // The app may be on its way to the background, where iOS stops it within moments.
  __block UIBackgroundTaskIdentifier task = [UIApplication.sharedApplication beginBackgroundTaskWithExpirationHandler:^{
    [UIApplication.sharedApplication endBackgroundTask:task];
    task = UIBackgroundTaskInvalid;
  }];
  void (^done)() = ^{
    [UIApplication.sharedApplication endBackgroundTask:task];
    task = UIBackgroundTaskInvalid;
  };
  dispatch_async(Files(), ^{
    UIImage* small = WithoutBorders(Shrunk(picture));
    if (Empty(small)) {
      dispatch_async(dispatch_get_main_queue(), ^{
        Log("last picture of " + id + ": empty, not kept");
        done();
      });
      return;
    }
    [NSFileManager.defaultManager createDirectoryAtPath:file.stringByDeletingLastPathComponent withIntermediateDirectories:YES
                                             attributes:nil error:nil];
    const BOOL saved = [UIImageJPEGRepresentation(small, 0.82) writeToFile:file atomically:YES];
    dispatch_async(dispatch_get_main_queue(), ^{
      Log("last picture of " + id + (saved ? ": kept" : ": could not be saved"));
      [Kept() removeObjectForKey:Str(id)];
      Say(id);
      done();
    });
  });
}

void ForgetLastPicture(const std::string& game) {
  const std::string id = game;
  NSString* file = FileOf(id);
  dispatch_async(Files(), ^{
    [NSFileManager.defaultManager removeItemAtPath:file error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{
      [Kept() removeObjectForKey:Str(id)];
      Say(id);
    });
  });
}

UIImage* LastPictureOf(const std::string& game, void (^later)(UIImage*)) {
  NSString* name = Str(game);
  if (const id kept = [Kept() objectForKey:name]) {
    UIImage* picture = [kept isKindOfClass:UIImage.class] ? kept : nil;
    if (!picture && later) {
      dispatch_async(dispatch_get_main_queue(), ^{ later(nil); });
    }
    return picture;
  }
  NSString* file = FileOf(game);
  dispatch_async(Files(), ^{
    UIImage* picture = [UIImage imageWithContentsOfFile:file];
    const CGFloat by = kCardSide / std::max({picture.size.width, picture.size.height, 1.0});
    picture = (by < 1 ? [picture imageByPreparingThumbnailOfSize:CGSizeMake(std::round(picture.size.width * by), std::round(picture.size.height * by))]
                      : [picture imageByPreparingForDisplay]) ?: picture;
    dispatch_async(dispatch_get_main_queue(), ^{
      [Kept() setObject:picture ? (id)picture : (id)NSNull.null forKey:name];
      if (later) {
        later(picture);
      }
    });
  });
  return nil;
}

void WholeLastPicture(const std::string& game, void (^done)(UIImage*)) {
  NSString* file = FileOf(game);
  dispatch_async(Files(), ^{
    UIImage* picture = [UIImage imageWithContentsOfFile:file];
    picture = [picture imageByPreparingForDisplay] ?: picture;
    dispatch_async(dispatch_get_main_queue(), ^{ done(picture); });
  });
}

void FitPicture(UIImage* picture, CGSize room, void (^done)(UIImage*)) {
  const CGSize size = picture.size;
  if (!picture || size.width <= 0 || size.height <= 0 || room.width <= 0) {
    done(picture);
    return;
  }
  const CGFloat by = std::max(room.width / size.width, room.height / size.height);
  if (by >= 1) {
    [picture prepareForDisplayWithCompletionHandler:^(UIImage* ready) {
      dispatch_async(dispatch_get_main_queue(), ^{ done(ready ?: picture); });
    }];
    return;
  }
  [picture prepareThumbnailOfSize:CGSizeMake(std::ceil(size.width * by), std::ceil(size.height * by)) completionHandler:^(UIImage* ready) {
    dispatch_async(dispatch_get_main_queue(), ^{ done(ready ?: picture); });
  }];
}

void ForgetPicturesInMemory() { [Kept() removeAllObjects]; }

namespace {

void KeepPictureFrom(UIView* view, const Game* game, const char* why);

// A part may take its window away before it says that the game ended. What the window showed is still there at that moment.
void WatchTheWindows() {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeHiddenNotification object:nil queue:nil
                                                usingBlock:^(NSNotification* note) {
      UIWindow* window = note.object;
      const Game* game = RunningGame();
      if (!game || SessionSeconds() < kFirstSeconds || CACurrentMediaTime() - g_taken < 2) {
        return;
      }
      if (UIView* view = PictureView(window.rootViewController.viewIfLoaded, nil)) {
        KeepPictureFrom(view, game, "window gone");
      }
    }];
  });
}

}  // namespace

void WatchWindows() { WatchTheWindows(); }

void KeepPictureOfRunningGame(const char* why) {
  const Game* game = RunningGame();
  if (!game || SessionSeconds() < kFirstSeconds) {
    return;
  }
  // Once the game has ended its view may be gone or show something else: only when there is no picture from just before.
  if (!std::strcmp(why, "ended") && CACurrentMediaTime() - g_taken < std::min(60.0, SessionSeconds())) {
    return;
  }
  UIView* view = nil;
  for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
    if ([scene isKindOfClass:UIWindowScene.class]) {
      for (UIWindow* window in ((UIWindowScene*)scene).windows) {
        view = PictureView(window, view);
      }
    }
  }
  KeepPictureFrom(view, game, why);
}

namespace {

void KeepPictureFrom(UIView* view, const Game* game, const char* why) {
  const CGSize size = view.bounds.size;
  if (size.width < 40 || size.height < 40) {
    Log(std::string("last picture (") + why + "): no view to take it from");
    return;
  }
  const CGFloat by = kLongSide / std::max(size.width, size.height);
  UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat defaultFormat];
  format.scale = 1;
  format.opaque = YES;
  __block BOOL whole = NO;
  const CGRect room = CGRectMake(0, 0, std::round(size.width * by), std::round(size.height * by));
  UIImage* picture = [[[UIGraphicsImageRenderer alloc] initWithSize:room.size format:format] imageWithActions:^(UIGraphicsImageRendererContext*) {
    whole = [view drawViewHierarchyInRect:room afterScreenUpdates:NO];
  }];
  if (!whole) {
    Log(std::string("last picture (") + why + "): the system gave none");
    return;
  }
  if (Empty(picture)) {
    Log(std::string("last picture (") + why + "): empty");
    return;
  }
  g_taken = CACurrentMediaTime();
  KeepLastPicture(game->id, picture);
}

}  // namespace

bool CanContinue(const Game& game) {
  if (!game.setup.empty()) {
    return false;
  }
  return game.app.empty() || IsCloudGame(game) || game.native || game.console == "pc";  // the last two: games that are apps of their own
}

std::vector<const Game*> GamesToContinue(const std::vector<const Game*>& from) {
  NSDictionary<NSString*, NSDate*>* removed = [NSUserDefaults.standardUserDefaults dictionaryForKey:kRemoved];
  std::vector<std::pair<double, const Game*>> played;
  for (const Game* game : from) {
    if (!CanContinue(*game)) {
      continue;
    }
    NSDate* when = LastPlayed(*game);
    NSDate* gone = when ? removed[Str(game->id)] : nil;
    if (when && !([gone isKindOfClass:NSDate.class] && [gone compare:when] != NSOrderedAscending)) {
      played.push_back({when.timeIntervalSince1970, game});
    }
  }
  std::ranges::stable_sort(played, std::greater{}, [](const auto& one) { return one.first; });
  std::vector<const Game*> games;
  for (const auto& [when, game] : played) {
    if (games.size() < kMost) {
      games.push_back(game);
    }
  }
  return games;
}

void RemoveFromContinue(const Game& game) {
  NSMutableDictionary* removed = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kRemoved] mutableCopy] ?: [NSMutableDictionary dictionary];
  removed[Str(game.id)] = NSDate.date;
  [NSUserDefaults.standardUserDefaults setObject:removed forKey:kRemoved];
}

bool ContinueInTabs() { return [NSUserDefaults.standardUserDefaults boolForKey:kInTabs]; }
void SetContinueInTabs(bool on) { [NSUserDefaults.standardUserDefaults setBool:on forKey:kInTabs]; }

}  // namespace xenith

extern "C" __attribute__((visibility("default"), used)) void XenithKeepLastPicture(const char* file, const void* image) {
  UIImage* picture = (__bridge UIImage*)image;
  const std::string wanted = file ? file : "";
  dispatch_async(dispatch_get_main_queue(), ^{
    const xenith::Game* game = wanted.empty() ? xenith::RunningGame() : nullptr;
    for (const xenith::Game* each : xenith::EmulatedGames()) {
      game = !wanted.empty() && each->file == wanted ? each : game;
    }
    if (game) {
      xenith::KeepLastPicture(game->id, picture);
    }
  });
}

@implementation ContinueCard {
  UIView* _box;
  UIView* _dim;  // over a card that is not selected; not see-through, as the game's art is behind it
  UIImageView* _picture;
  UIImageView* _none;  // for a game without any art
  CAGradientLayer* _shade;
  UILabel *_title, *_line;
  UIImageView* _play;
  NSString* _shown;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  _box = [[UIView alloc] initWithFrame:self.contentView.bounds];
  _box.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _box.clipsToBounds = YES;
  _box.backgroundColor = [UIColor colorWithWhite:0.13 alpha:1];
  _box.layer.cornerRadius = 14;
  _box.layer.cornerCurve = kCACornerCurveContinuous;
  _box.layer.borderColor = UIColor.whiteColor.CGColor;
  _picture = [[UIImageView alloc] initWithFrame:_box.bounds];
  _picture.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _picture.contentMode = UIViewContentModeScaleAspectFill;
  _picture.clipsToBounds = YES;
  _none = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"gamecontroller.fill"]];
  _none.tintColor = [UIColor colorWithWhite:1 alpha:0.22];
  _none.contentMode = UIViewContentModeCenter;
  _none.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:26 weight:UIImageSymbolWeightRegular];
  _none.hidden = YES;
  _shade = [CAGradientLayer layer];
  _shade.colors = @[ (id)[UIColor colorWithWhite:0 alpha:0].CGColor, (id)[UIColor colorWithWhite:0 alpha:0.55].CGColor, (id)[UIColor colorWithWhite:0 alpha:0.88].CGColor ];
  _shade.locations = @[ @0, @0.45, @1 ];
  _title = [UILabel new];
  _title.font = style::Text(15, UIFontWeightBold);
  _title.textColor = UIColor.whiteColor;
  _line = [UILabel new];
  _line.font = style::Text(12, UIFontWeightMedium);
  _line.textColor = [UIColor colorWithWhite:1 alpha:0.8];
  _play = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"play.fill"]];
  _play.tintColor = style::Ink();
  _play.backgroundColor = style::Accent();
  _play.contentMode = UIViewContentModeCenter;
  _play.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightBold];
  _play.layer.cornerRadius = 13;
  [self.contentView addSubview:_box];
  [_box addSubview:_none];
  [_box addSubview:_picture];
  [_box.layer addSublayer:_shade];
  for (UIView* view in @[ _title, _line, _play ]) {
    [_box addSubview:view];
  }
  _dim = [[UIView alloc] initWithFrame:_box.bounds];
  _dim.autoresizingMask = _picture.autoresizingMask;
  _dim.backgroundColor = UIColor.blackColor;
  _dim.alpha = 0.2;
  [_box addSubview:_dim];
  self.isAccessibilityElement = YES;
  self.accessibilityTraits = UIAccessibilityTraitButton;
  return self;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  const CGSize room = self.contentView.bounds.size;
  _box.frame = self.contentView.bounds;
  const CGFloat line = std::ceil(_line.font.lineHeight), title = std::ceil(_title.font.lineHeight), wide = room.width - 24;
  _line.frame = CGRectMake(12, room.height - 10 - line, wide, line);
  _title.frame = CGRectMake(12, CGRectGetMinY(_line.frame) - title - 1, wide, title);
  _none.frame = CGRectMake(0, 0, room.width, CGRectGetMinY(_title.frame));
  _play.frame = CGRectMake(room.width - 36, 10, 26, 26);
  [CATransaction begin];
  CATransaction.disableActions = YES;
  _shade.frame = CGRectMake(0, room.height * 0.25, room.width, room.height * 0.75);
  [CATransaction commit];
}

- (void)showGame:(const xenith::Game&)game console:(NSString*)console art:(UIImage* (^)(void))art {
  NSString* name = Str(game.id);
  if (![name isEqual:_shown]) {
    _none.hidden = YES;
    _picture.image = nil;  // never another game's while its own is read
  }
  _shown = name;
  NSDate* when = xenith::LastPlayed(game);
  NSString* ago = when ? room::Ago(when.timeIntervalSince1970) : @"";
  _title.text = Str(game.title);
  _line.text = console.length ? [NSString stringWithFormat:@"%@  ·  %@", console, ago] : ago;
  self.accessibilityLabel = [NSString stringWithFormat:@"Continue %@, %@, %@", _title.text, console, ago];
  __weak ContinueCard* weakSelf = self;
  UIImage* now = xenith::LastPictureOf(game.id, ^(UIImage* picture) {
    ContinueCard* card = weakSelf;
    if (!card || ![card->_shown isEqual:name]) {
      return;
    }
    if (picture) {
      card->_picture.image = picture;
      return;
    }
    const CGFloat scale = card.traitCollection.displayScale;
    const CGSize room = card.contentView.bounds.size;
    UIImage* other = art();
    card->_none.hidden = other != nil;
    if (!other) {
      card->_picture.image = nil;
      return;
    }
    // A picture's size is in points of its own scale, and a file's scale is 1.
    xenith::FitPicture(other, CGSizeMake(room.width * scale / other.scale, room.height * scale / other.scale), ^(UIImage* ready) {
      ContinueCard* same = weakSelf;
      if (same && [same->_shown isEqual:name]) {
        same->_picture.image = ready;
      }
    });
  });
  if (now) {
    _picture.image = now;
  }
}

- (void)setFocus:(CGFloat)focus {
  _box.layer.borderWidth = 2.5 * focus;
  _dim.alpha = 0.2 * (1 - focus);
}
@end
