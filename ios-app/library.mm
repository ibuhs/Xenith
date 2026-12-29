#import "library.h"

#if XENITH_PREVIEW
#import <GameController/GameController.h>
#endif
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <copyfile.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <format>
#include <fstream>
#include <memory>
#include <set>

#import "added_apps.h"
#import "app_page.h"
#import "consoles.h"
#import "clip_editor.h"
#import "cloud_games.h"
#import "continue_row.h"
#import "controller_input.h"
#import "cover_cell.h"
#import "cover_search.h"
#import "dialogs.h"
#import "discover.h"
#import "archives.h"
#import "downloads.h"
#import "drive_pages.h"
#import "free_games.h"
#import "game_facts.h"
#import "game_status.h"
#import "health.h"
#import "emulators.h"
#include "game_files.h"
#import "host.h"
#import "linked_folder.h"
#import "play_time.h"
#import "report_page.h"
#import "updates.h"
#import "recap.h"
#import "rows_view.h"
#import "backup.h"
#import "backup_pages.h"
#import "gallery.h"
#include "gallery_store.h"
#import "save_history.h"
#import "tv_mode.h"
#import "collections.h"
#import "import_page.h"
#import "launch_requests.h"
#import "achievements.h"
#import "trophies.h"
#import "controls_page.h"
#import "play_menu.h"
#import "statistics.h"
#import "tab_order.h"
#import "theme.h"
#import "transfer_pages.h"
#import "widget_feed.h"
#import "jit_page.h"
#include "tab_rules.h"
#import "year_review.h"
#include "save_archive.h"
#import "settings.h"
#import "storage.h"
#import "store.h"
#import "style.h"
#import "switch_games.h"
#import "welcome.h"

using xenith::Game;
namespace fs = std::filesystem;

@interface SmallCover : NSObject  // one kept for the rows
@property(nonatomic) UIImage *image, *from;
@end
@implementation SmallCover
@end

namespace {

NSCache<NSString*, UIImage*>* Covers() {
  static NSCache<NSString*, UIImage*>* cache = [] {
    NSCache* made = [NSCache new];
    made.countLimit = 40;
    return made;
  }();
  return cache;
}

// The game's cover: the player's, or its own; nil when it has none.
UIImage* OwnCover(const Game& game) {
  if (const Game* service = xenith::IsCloudGame(game) ? xenith::ServiceOf(game) : nullptr) {
    return OwnCover(*service);
  }
  if (UIImage* custom = [UIImage imageWithContentsOfFile:xenith::CustomCoverFile(game.id)]) {
    return custom;
  }
  if (game.console == "apps") {
    return xenith::AddedAppCover(game);
  }
  return xenith::IsSwitch(game)     ? xenith::SwitchPicture(game, false)
         : xenith::IsEmulated(game) ? xenith::EmulatedPicture(game, false)
                                    : [UIImage imageWithContentsOfFile:[NSBundle.mainBundle.resourcePath
                                                                       stringByAppendingFormat:@"/covers/%@.jpg", Str(game.id)]];
}

// In place of a cover the game does not have: its title on a dark card, with its console below.
UIImage* TitleCard(const Game& game) {
  const CGSize size = CGSizeMake(300, 400);
  UIGraphicsImageRenderer* renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
  return [renderer imageWithActions:^(UIGraphicsImageRendererContext* context) {
    CGContextRef cg = context.CGContext;
    NSArray* colors = @[ (id)[UIColor colorWithWhite:0.2 alpha:1].CGColor, (id)[UIColor colorWithWhite:0.07 alpha:1].CGColor ];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColors(space, (CFArrayRef)colors, nullptr);
    CGContextDrawLinearGradient(cg, gradient, CGPointZero, CGPointMake(0, size.height), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
    NSMutableParagraphStyle* centred = [NSMutableParagraphStyle new];
    centred.alignment = NSTextAlignmentCenter;
    centred.lineBreakMode = NSLineBreakByWordWrapping;
    // The library shows the middle square (y 50 to 350) with a Native or Emulated ribbon over its top quarter: the title
    // stays below the ribbon and inside the square, smaller where a word or the whole would not fit.
    const CGRect box = CGRectMake(24, 132, size.width - 48, 196);
    NSArray<NSString*>* words = [Str(game.title) componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    CGFloat points = 30;
    for (; points > 16; points -= 2) {
      CGFloat widest = 0;
      for (NSString* word in words) {
        widest = MAX(widest, [word sizeWithAttributes:@{NSFontAttributeName : style::Display(points)}].width);
      }
      const CGFloat tall = [Str(game.title) boundingRectWithSize:CGSizeMake(box.size.width, CGFLOAT_MAX)
                                                         options:NSStringDrawingUsesLineFragmentOrigin
                                                      attributes:@{NSFontAttributeName : style::Display(points),
                                                                   NSParagraphStyleAttributeName : centred}
                                                         context:nil].size.height;
      if (widest <= box.size.width && tall <= box.size.height) {
        break;
      }
    }
    NSDictionary* title = @{
      NSFontAttributeName : style::Display(points),
      NSForegroundColorAttributeName : UIColor.whiteColor,
      NSParagraphStyleAttributeName : centred,
    };
    const CGRect fits = [Str(game.title) boundingRectWithSize:CGSizeMake(box.size.width, CGFLOAT_MAX)
                                                      options:NSStringDrawingUsesLineFragmentOrigin
                                                   attributes:title
                                                      context:nil];
    const CGFloat height = std::min(fits.size.height, box.size.height);
    [Str(game.title) drawWithRect:CGRectMake(box.origin.x, box.origin.y + (box.size.height - height) / 2, box.size.width, height)
                          options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
                       attributes:title
                          context:nil];
    NSString* console = Str(game.console_name);
    if (console.length) {
      [console drawInRect:CGRectMake(16, size.height - 52, size.width - 32, 26)
           withAttributes:@{
             NSFontAttributeName : style::Text(17, UIFontWeightSemibold),
             NSForegroundColorAttributeName : [UIColor colorWithWhite:1 alpha:0.55],
             NSParagraphStyleAttributeName : centred,
           }];
    }
  }];
}

}  // namespace

UIImage* Cover(const Game& game) {
  NSString* name = Str(game.id);
  UIImage* image = [Covers() objectForKey:name];
  if (!image) {
    image = OwnCover(game) ?: TitleCard(game);
    image = [image imageByPreparingForDisplay] ?: image;
    if (image) {
      [Covers() setObject:image forKey:name];
    }
  }
  return image;
}

namespace {

// Covers for the Rows home screen, where a hundred can come by in a second: made small and unpacked away from the main
// thread. An emulator's picture is kept with the one it was made from, as another can come later.
NSCache<NSString*, SmallCover*>* SmallCovers() {
  static NSCache<NSString*, SmallCover*>* cache = [] {
    NSCache* made = [NSCache new];
    made.totalCostLimit = 96 << 20;
    return made;
  }();
  return cache;
}

void ForgetCover(NSString* game) {
  [Covers() removeObjectForKey:game];
  [SmallCovers() removeObjectForKey:game];
}

void ForgetCovers() {
  [Covers() removeAllObjects];
  [SmallCovers() removeAllObjects];
  xenith::ForgetPicturesInMemory();
}

NSOperationQueue* CoverReaders() {
  static NSOperationQueue* const queue = [] {
    NSOperationQueue* made = [NSOperationQueue new];
    made.maxConcurrentOperationCount = 3;
    made.qualityOfService = NSQualityOfServiceUserInitiated;
    return made;
  }();
  return queue;
}

// The cover when it is at hand; else nil, and `later` gets it. The operation can be cancelled when nobody waits any more.
UIImage* CoverSoon(const Game& game, NSOperation* __strong* reading, void (^later)(UIImage*)) {
  constexpr CGFloat kSide = 460;  // pixels: a cover of a row on every iPhone
  NSString* name = Str(game.id);
  SmallCover* kept = [SmallCovers() objectForKey:name];
  const bool emulated = xenith::IsEmulated(game);
  UIImage* from = emulated ? xenith::EmulatedPicture(game, false) : nil;
  if (kept && (!emulated || kept.from == from)) {
    return kept.image;
  }
  if (!emulated) {
    from = game.console == "apps" ? xenith::AddedAppCover(game) : xenith::IsSwitch(game) ? xenith::SwitchPicture(game, false) : nil;
  }
  const bool own = !emulated && !from && game.console != "apps" && !xenith::IsSwitch(game);
  NSString* custom = xenith::CustomCoverFile(game.id);
  NSString* bundled = own ? [NSBundle.mainBundle.resourcePath stringByAppendingFormat:@"/covers/%@.jpg", name] : nil;
  const Game one = game;
  NSBlockOperation* work = [NSBlockOperation new];
  __weak NSBlockOperation* weakWork = work;
  [work addExecutionBlock:^{
    if (weakWork.cancelled) {
      return;
    }
    UIImage* image = [UIImage imageWithContentsOfFile:custom] ?: from ?: (bundled ? [UIImage imageWithContentsOfFile:bundled] : nil) ?: TitleCard(one);
    const CGFloat by = std::max(kSide / std::max<CGFloat>(1, image.size.width * image.scale), kSide / std::max<CGFloat>(1, image.size.height * image.scale));
    image = by < 1 ? [image imageByPreparingThumbnailOfSize:CGSizeMake(std::ceil(image.size.width * by), std::ceil(image.size.height * by))] ?: image
                   : [image imageByPreparingForDisplay] ?: image;
    image = [UIImage imageWithCGImage:image.CGImage scale:image.scale orientation:image.imageOrientation] ?: image;  // its own object: marked below
    image.accessibilityIdentifier = name;
    SmallCover* made = [SmallCover new];
    made.image = image;
    made.from = emulated ? from : nil;
    [SmallCovers() setObject:made forKey:name cost:NSUInteger(image.size.width * image.scale * image.size.height * image.scale * 4)];
    dispatch_async(dispatch_get_main_queue(), ^{ later(image); });
  }];
  *reading = work;
  [CoverReaders() addOperation:work];
  return nil;
}

// The wide art behind a game; without any, its cover, and `wide` becomes false.
UIImage* ArtOf(const Game& game, bool& wide) {
  if (const Game* service = xenith::IsCloudGame(game) ? xenith::ServiceOf(game) : nullptr) {
    return ArtOf(*service, wide);
  }
  UIImage* art = xenith::IsSwitch(game) ? xenith::SwitchPicture(game, true)
      : xenith::IsEmulated(game)        ? xenith::EmulatedPicture(game, true)
                                        : [UIImage imageWithContentsOfFile:[NSBundle.mainBundle.resourcePath
                                                                               stringByAppendingFormat:@"/backdrops/%@.jpg", Str(game.id)]];
  // The player's own cover stands in for art the game has only as its cover.
  UIImage* custom = [UIImage imageWithContentsOfFile:xenith::CustomCoverFile(game.id)];
  if (custom && (xenith::IsEmulated(game) || !art)) {
    art = [UIImage imageWithContentsOfFile:xenith::CustomBannerFile(game.id)];
  }
  wide = art != nil;
  return art ?: custom ?: (xenith::IsAddAppTile(game) ? nil : OwnCover(game));  // Add App: dark
}

NSString* Meta(const Game& game) {
  NSMutableArray<NSString*>* parts = [NSMutableArray arrayWithObject:Str(game.genre)];
  if (game.year) {
    [parts addObject:[@(game.year) stringValue]];
  }
  if (NSDate* played = xenith::LastPlayed(game)) {
    NSRelativeDateTimeFormatter* format = [NSRelativeDateTimeFormatter new];
    NSString* when = -played.timeIntervalSinceNow < 60 ? @"just now"
                                                       : [format localizedStringForDate:played relativeToDate:NSDate.date];
    [parts addObject:[@"Played " stringByAppendingString:when]];
  }
  if (NSString* time = xenith::PlayTimeText(game)) {
    [parts addObject:[time stringByAppendingString:@" in total"]];
  }
  return [parts componentsJoinedByString:@"  ·  "];
}

bool Ready(const Game& game) {
  if (xenith::IsEmulated(game)) {
    return true;  // the emulator's library lists only what it can play
  }
  return xenith::IsSwitch(game) ? xenith::SwitchReady(game) : xenith::MissingParts(xenith::GamesFolder(), game).empty();
}

NSString* NeedText(const Game& game) {
  if (xenith::IsEmulated(game)) {
    return @"Ready to play";
  }
  if (xenith::IsSwitch(game)) {
    return xenith::SwitchState(game);
  }
  const auto missing = xenith::MissingParts(xenith::GamesFolder(), game);
  if (missing.empty()) {
    return @"Ready to play";
  }
  if (missing.front().offline) {
    return @"The linked folder is not connected";
  }
  if (missing.size() == 1 && game.discs.size() > 1) {
    return [NSString stringWithFormat:@"Needs disc %d", missing.front().disc];
  }
  return missing.size() > 1 ? [NSString stringWithFormat:@"Needs %zu discs", missing.size()]
                            : @"Needs its disc";
}

bool Offline(const Game& game) {
  if (xenith::IsSwitch(game) || xenith::IsEmulated(game)) {
    return false;
  }
  const auto missing = xenith::MissingParts(xenith::GamesFolder(), game);
  return !missing.empty() && missing.front().offline;
}

#if XENITH_PREVIEW
// --many <number>: that many games over 25 consoles, for a test of a large library.
const std::vector<Game>& MadeUpGames() {
  static const std::vector<Game> games = [] {
    std::vector<Game> made;
    NSArray<NSString*>* arguments = NSProcessInfo.processInfo.arguments;
    const NSUInteger at = [arguments indexOfObject:@"--many"];
    for (int i = 0; at != NSNotFound && i < arguments[at + 1].intValue; ++i) {
      const int console = i % 25 + 1;
      Game game{.id = std::format("made-up-{}", i)};
      game.console = std::format("made-{:02}", console);
      game.emulator = "made-up";
      game.console_name = std::format("Made Up {:02}", console);
      game.title = std::format("Game {} of Console {}", i / 25 + 1, console);
      game.genre = "Made up";
      made.push_back(std::move(game));
    }
    return made;
  }();
  return games;
}
#endif

// The games and the streaming apps.
std::vector<const Game*> Entries() {
  std::vector<const Game*> all;
  for (const auto* list : {&xenith::Apps(), &xenith::Games()}) {
    for (const Game& game : *list) {
      if (!xenith::IsHiddenAppTile(game)) {
        all.push_back(&game);
      }
    }
  }
  all.insert(all.end(), xenith::SwitchGames().begin(), xenith::SwitchGames().end());
  all.insert(all.end(), xenith::EmulatedGames().begin(), xenith::EmulatedGames().end());
  all.insert(all.end(), xenith::AddedApps().begin(), xenith::AddedApps().end());
#if XENITH_PREVIEW
  for (const Game& game : MadeUpGames()) {
    all.push_back(&game);
  }
#endif
  return all;
}

const Game* EntryNamed(NSString* name) {
  for (const Game* entry : Entries()) {
    if ([Str(entry->id) isEqualToString:name]) {
      return entry;
    }
  }
  for (const Game* entry : Entries()) {  // or by its title, for tests
    if ([Str(entry->title) caseInsensitiveCompare:name] == NSOrderedSame) {
      return entry;
    }
  }
  for (const Game* game : xenith::CloudGames()) {  // from a widget
    if ([Str(game->id) isEqualToString:name]) {
      return game;
    }
  }
  return nullptr;
}

NSString* const kFavourites = @"Favourites";

bool IsFavourite(const Game& game) {
  return [[NSUserDefaults.standardUserDefaults stringArrayForKey:kFavourites] containsObject:Str(game.id)];
}

void SetFavourite(const Game& game, bool favourite) {
  NSMutableArray<NSString*>* all = [([NSUserDefaults.standardUserDefaults stringArrayForKey:kFavourites] ?: @[]) mutableCopy];
  [all removeObject:Str(game.id)];
  if (favourite) {
    [all addObject:Str(game.id)];
  }
  [NSUserDefaults.standardUserDefaults setObject:all forKey:kFavourites];
}

// The tabs: all games, the favorites, the player's collections, then the consoles the library has games of.
constexpr std::string_view kFavouritesTab = "favorites";
constexpr std::string_view kCollectionTab = "collection:";  // before a collection's name, in its tab's id

// The collection a tab is for, or nil for a console's tab.
NSString* CollectionOf(const std::string& tab) {
  return tab.starts_with(kCollectionTab) ? Str(tab.substr(kCollectionTab.size())) : nil;
}

// The collection that fills itself a tab is for, or null.
const xenith::SmartShelf* SmartOf(const std::string& tab) {
  constexpr std::string_view kFront = "smart:";
  return tab.starts_with(kFront) ? xenith::SmartShelfNamed(tab.substr(kFront.size())) : nullptr;
}

struct Console {
  std::string id;
  NSString* name;
};
// In the order Xenith gives them.
std::vector<Console> NaturalConsoles() {
  const std::vector<const Game*> entries = Entries();
  std::vector<Console> found{{"", @"All"}, {std::string(kFavouritesTab), @"Favorites"}};
  for (NSString* name in xenith::Collections()) {
    found.push_back({std::string(kCollectionTab) + name.UTF8String, name});
  }
  for (NSString* smart in xenith::SmartTabs()) {
    if (const xenith::SmartShelf* shelf = xenith::SmartShelfNamed(smart.UTF8String)) {
      found.push_back({"smart:" + shelf->id, Str(shelf->name)});
    }
  }
  std::vector<Console> known;
  for (const xenith::ConsoleFacts& console : xenith::PlayableConsoles()) {
    known.push_back({console.id, console.name});
  }
  for (const Console& console : {Console{"switch2", @"Switch 2"}, Console{"pc", @"PC"}, Console{"apps", @"App Store"},
                                 Console{"cloud", @"Cloud Gaming"}, Console{"remoteplay", @"Remote Play"}}) {
    if (std::ranges::none_of(known, [&](const Console& one) { return one.id == console.id; })) {
      known.push_back(console);
    }
  }
  for (const Console& console : known) {
#if XENITH_PREVIEW
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--all-tabs"]) {  // every tab, for a test of them
      found.push_back(console);
      continue;
    }
#endif
    if (std::ranges::any_of(entries, [&](const Game* game) { return game->console == console.id; })) {
      found.push_back(console);
    }
  }
  // Then the consoles of an emulator's that Xenith has no name of its own for, by name.
  std::vector<Console> more;
  for (const Game* game : entries) {
    if (!game->console_name.empty() && !std::ranges::any_of(found, [&](const Console& c) { return c.id == game->console; }) &&
        !std::ranges::any_of(more, [&](const Console& c) { return c.id == game->console; })) {
      more.push_back({game->console, Str(game->console_name)});
    }
  }
  std::ranges::sort(more, [](const Console& a, const Console& b) { return [a.name localizedStandardCompare:b.name] < 0; });
  found.insert(found.end(), more.begin(), more.end());
  return found;
}

// And as the player put them.
std::vector<Console> Consoles() {
  std::vector<Console> natural = NaturalConsoles();
  const std::vector<std::string> order = xenith::TabOrder();
  if (order.empty()) {
    return natural;
  }
  std::vector<std::string> ids;
  for (const Console& console : natural) {
    ids.push_back(console.id);
  }
  std::vector<Console> found;
  for (const std::string& id : xenith::Arranged(ids, order)) {
    found.push_back(*std::ranges::find(natural, id, &Console::id));
  }
  return found;
}

std::set<std::string> EmulatedIds() {
  std::set<std::string> ids;
  for (const Game* game : xenith::EmulatedGames()) {
    ids.insert(game->id);
  }
  return ids;
}

// Which games the library shows.
typedef NS_ENUM(NSInteger, Shelf) { ShelfAll, ShelfInstalled, ShelfFavourites, ShelfUnplayed, ShelfShort, ShelfCount };
NSString* ShelfName(Shelf shelf) { return @[ @"All Games", @"Installed", @"Favorites", @"Unplayed", @"Short Sessions" ][NSUInteger(shelf)]; }

// Whether the player usually plays it for less than half an hour at a time.
bool IsForShortSessions(const Game& game) {
  const double time = xenith::PlayTime(game);
  const long sessions = xenith::PlaySessions(game);
  return sessions > 0 && time >= 60 && time / double(sessions) < 30 * 60;
}

}  // namespace

NSString* ConsoleTitle(const std::string& console) {
  for (const Console& known : Consoles()) {
    if (known.id == console) {
      return known.name;
    }
  }
  return Str(console);
}

#pragma mark - Backdrop

// The selected game's dashboard art over the whole screen, darker where text and covers sit on it.
@interface ArtView : UIView
- (instancetype)initWithImage:(UIImage*)image focus:(CGFloat)focus frame:(CGRect)frame;
@end

@implementation ArtView {
  UIImageView* _image;
  CGFloat _focus;
}

- (instancetype)initWithImage:(UIImage*)image focus:(CGFloat)focus frame:(CGRect)frame {
  self = [super initWithFrame:frame];
  self.clipsToBounds = YES;
  _focus = focus;
  _image = [[UIImageView alloc] initWithImage:image];
  [self addSubview:_image];
  return self;
}

// Fills a lying screen. On an upright one it fills the upper part, around the point worth seeing.
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGSize room = self.bounds.size, art = _image.image.size;
  if (art.width <= 0 || art.height <= 0 || room.width <= 0) {
    return;
  }
  const bool upright = room.height > room.width;
  const CGFloat space = upright ? room.height * 0.56 : room.height;
  const CGFloat scale = std::max(room.width / art.width, space / art.height);
  const CGFloat width = art.width * scale, height = art.height * scale;
  const CGFloat x = std::clamp(room.width / 2 - width * _focus, room.width - width, 0.0);
  _image.frame = CGRectMake(upright ? x : (room.width - width) / 2, (space - height) * 0.3, width, height);
}
@end

@interface Backdrop : UIView
- (void)showGame:(const Game*)game;
- (void)forget;  // shows the game again at the next showGame, as its art may have come
- (void)setMoving:(BOOL)moving;
@end

@implementation Backdrop {
  UIView* _art;
  UIView* _current;
  CAGradientLayer* _side;
  CAGradientLayer* _bottom;
  NSString* _shown;
  ThemeLight* _light;
}

static NSArray* Shades(std::initializer_list<CGFloat> alphas) {
  NSMutableArray* colors = [NSMutableArray array];
  for (const CGFloat alpha : alphas) {
    [colors addObject:(id)[UIColor colorWithWhite:0 alpha:alpha].CGColor];
  }
  return colors;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  self.clipsToBounds = YES;
  self.backgroundColor = UIColor.blackColor;
  self.userInteractionEnabled = NO;
  _art = [[UIView alloc] initWithFrame:self.bounds];
  _art.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self addSubview:_art];
  _side = [CAGradientLayer layer];
  _side.startPoint = CGPointMake(0, 0.5);
  _side.endPoint = CGPointMake(1, 0.5);
  _side.colors = Shades({0.72, 0.45, 0.1, 0});
  _side.locations = @[ @0, @0.3, @0.62, @0.8 ];
  _bottom = [CAGradientLayer layer];
  [self.layer addSublayer:_side];
  [self.layer addSublayer:_bottom];
  return self;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  [CATransaction begin];
  CATransaction.disableActions = YES;
  _side.frame = self.bounds;
  _bottom.frame = self.bounds;
  const bool upright = CGRectGetHeight(self.bounds) > CGRectGetWidth(self.bounds);
  _side.hidden = upright;
  _bottom.colors = upright ? Shades({0.6, 0, 0.12, 0.85, 1}) : Shades({0.35, 0, 0.1, 0.72, 0.94});
  _bottom.locations = upright ? @[ @0, @0.14, @0.26, @0.45, @0.54 ] : @[ @0, @0.22, @0.45, @0.78, @1 ];
  [CATransaction commit];
}

// Slowly comes closer and goes back, unless the phone's own setting asks for less motion.
- (void)setMoving:(BOOL)moving {
  [_light setMoving:moving];
  moving = moving && !UIAccessibilityIsReduceMotionEnabled();
  if (moving == ([_art.layer animationForKey:@"drift"] != nil)) {
    return;
  }
  if (!moving) {
    [_art.layer removeAnimationForKey:@"drift"];
    return;
  }
  CABasicAnimation* drift = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
  drift.fromValue = @1.0;
  drift.toValue = @1.07;
  drift.duration = 26;
  drift.autoreverses = YES;
  drift.repeatCount = HUGE_VALF;
  drift.removedOnCompletion = NO;
  drift.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
  [_art.layer addAnimation:drift forKey:@"drift"];
}

- (void)forget {
  _shown = nil;
}

- (void)showGame:(const Game*)game {
  const xenith::Behind what = xenith::WhatIsBehind();
  _bottom.opacity = _side.opacity = what == xenith::Behind::Light || what == xenith::Behind::Plain ? 0 : 1;
  if (what == xenith::Behind::Light && !_light) {
    _light = [[ThemeLight alloc] initWithFrame:self.bounds];
    _light.autoresizingMask = _art.autoresizingMask;
    [self insertSubview:_light aboveSubview:_art];
    [_light setMoving:xenith::MovingArt()];
  } else if (what != xenith::Behind::Light) {
    [_light removeFromSuperview];
    _light = nil;
  }
  self.backgroundColor = what == xenith::Behind::Plain ? xenith::ThemeBase() : UIColor.blackColor;
  if (what != xenith::Behind::Art && what != xenith::Behind::Picture) {  // the same for every game
    NSString* fixed = [NSString stringWithFormat:@"behind %d", int(what)];
    if (![_shown isEqualToString:fixed]) {
      _shown = fixed;
      [self fadeTo:what == xenith::Behind::Photo ? xenith::BehindPhoto() : nil focus:0.5];
    }
    return;
  }
  NSString* name = game ? Str(game->id) : nil;
  if (name == _shown || [name isEqualToString:_shown]) {
    return;
  }
  _shown = name;
  if (what == xenith::Behind::Picture && game) {
    __weak Backdrop* weakSelf = self;
    const Game chosen = *game;  // its own: the list may be made again meanwhile
    xenith::WholeLastPicture(game->id, ^(UIImage* picture) {
      Backdrop* backdrop = weakSelf;
      if (!backdrop || ![name isEqualToString:backdrop->_shown]) {
        return;  // another game was selected meanwhile
      }
      if (picture) {
        [backdrop fadeTo:picture focus:0.5];
      } else {
        [backdrop showArtOf:&chosen];
      }
    });
    return;
  }
  [self showArtOf:game];
}

- (void)showArtOf:(const Game*)game {
  NSString* name = _shown;
  bool wide = false;
  UIImage* image = game ? ArtOf(*game, wide) : nil;
  const CGFloat focus = game && wide ? game->art_focus : 0.5;
  if (!image) {  // nothing to show: dark, not the art of the game before
    [self fadeTo:nil focus:focus];
    return;
  }
  // A disc without dashboard art: its cover fills the screen in the art's place.
  // Full HD pictures are unpacked off the main thread, so the covers keep scrolling smoothly.
  [image prepareForDisplayWithCompletionHandler:^(UIImage* ready) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if ([name isEqualToString:self->_shown]) {
        [self fadeTo:ready ?: image focus:focus];
        if (!wide) {  // box art, often white: darker, so the title stays readable on it
          UIView* shade = [[UIView alloc] initWithFrame:self->_current.bounds];
          shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
          shade.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
          [self->_current addSubview:shade];
        }
      }
    });
  }];
}

- (void)fadeTo:(UIImage*)image focus:(CGFloat)focus {
  UIView* picture = image ? [[ArtView alloc] initWithImage:image focus:focus frame:_art.bounds]
                          : [[UIView alloc] initWithFrame:_art.bounds];
  picture.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  UIView* before = _current;
  _current = picture;
  picture.alpha = before ? 0 : 1;
  [_art addSubview:picture];
  [UIView animateWithDuration:0.55 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
    picture.alpha = 1;
  } completion:^(BOOL) { [before removeFromSuperview]; }];
}
@end

#pragma mark - Covers

#pragma mark - Ribbon

// A bookmark hanging from a cover's top edge that says how the game runs: Native, a port made for the phone, or
// Emulated. Switch games are ports too.
@interface Ribbon : UIView
- (void)showEmulated:(BOOL)emulated;
@end

@implementation Ribbon {
  UILabel* _label;
  CAShapeLayer* _shape;
  BOOL _emulated;
}

static const CGFloat kRibbonNotch = 5;

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  _shape = [CAShapeLayer layer];
  _shape.shadowColor = UIColor.blackColor.CGColor;
  _shape.shadowOpacity = 0.35;
  _shape.shadowRadius = 2;
  _shape.shadowOffset = CGSizeMake(0, 1);
  [self.layer addSublayer:_shape];
  _label = [UILabel new];
  _label.textAlignment = NSTextAlignmentCenter;
  [self addSubview:_label];
  self.userInteractionEnabled = NO;
  self.isAccessibilityElement = NO;
  xenith::OnTheme(self, ^(Ribbon* view) { [view showEmulated:view->_emulated]; });
  return self;
}

- (void)showEmulated:(BOOL)emulated {
  _emulated = emulated;
  UIColor* ink = emulated ? UIColor.whiteColor : style::Ink();
  _label.attributedText = [[NSAttributedString alloc]
      initWithString:emulated ? @"EMULATED" : @"NATIVE"
          attributes:@{NSFontAttributeName : [UIFont systemFontOfSize:8.5 weight:UIFontWeightHeavy],
                       NSForegroundColorAttributeName : ink, NSKernAttributeName : @0.6}];
  _shape.fillColor = (emulated ? [UIColor colorWithRed:0.47 green:0.36 blue:0.98 alpha:1] : style::Accent()).CGColor;
  [self setNeedsLayout];
}

- (CGSize)sizeThatFits:(CGSize)size {
  return CGSizeMake(std::ceil(_label.intrinsicContentSize.width) + 10, 22 + kRibbonNotch);
}

- (void)layoutSubviews {
  [super layoutSubviews];
  const CGRect box = self.bounds;
  const CGFloat w = CGRectGetWidth(box), h = CGRectGetHeight(box);
  UIBezierPath* path = [UIBezierPath bezierPath];
  [path moveToPoint:CGPointZero];
  [path addLineToPoint:CGPointMake(w, 0)];
  [path addLineToPoint:CGPointMake(w, h)];
  [path addLineToPoint:CGPointMake(w / 2, h - kRibbonNotch)];
  [path addLineToPoint:CGPointMake(0, h)];
  [path closePath];
  _shape.path = path.CGPath;
  _label.frame = CGRectMake(0, 2, w, h - kRibbonNotch - 2);
}
@end

@implementation CoverCell {
  UIView* _card;  // scaled in place of the content view, whose frame the collection view sets
  UIImageView* _cover;
  UIView* _shade;
  UIImageView* _badge;
  UIImageView* _star;
  UIImageView* _status;  // up next, playing, finished or dropped
  Ribbon* _ribbon;
  NSString* _shown;
  NSOperation* _reading;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  _ribbon = [Ribbon new];
  _card = [[UIView alloc] initWithFrame:self.contentView.bounds];
  _cover = [[UIImageView alloc] initWithFrame:self.contentView.bounds];
  _cover.contentMode = UIViewContentModeScaleAspectFill;
  _cover.clipsToBounds = YES;
  _cover.layer.cornerRadius = 14;
  _cover.layer.cornerCurve = kCACornerCurveContinuous;
  _cover.layer.borderColor = UIColor.whiteColor.CGColor;
  _shade = [[UIView alloc] initWithFrame:_cover.bounds];
  _shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
  _badge = [[UIImageView alloc] initWithFrame:_cover.bounds];
  _badge.contentMode = UIViewContentModeCenter;
  _badge.tintColor = UIColor.whiteColor;
  _badge.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightSemibold];
  _star = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"star.fill"]];
  _star.contentMode = UIViewContentModeCenter;
  _star.tintColor = style::Ink();
  _star.backgroundColor = style::Accent();
  _star.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightBold];
  _star.frame = CGRectMake(8, 8, 22, 22);
  _star.layer.cornerRadius = 11;
  _status = [[UIImageView alloc] initWithFrame:_star.frame];
  for (UIView* view in @[ _cover, _shade, _badge ]) {
    view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  }
  [self.contentView addSubview:_card];
  [_card addSubview:_cover];
  [_cover addSubview:_shade];
  [_cover addSubview:_badge];
  [_cover addSubview:_star];
  [_cover addSubview:_status];
  [_cover addSubview:_ribbon];
  self.isAccessibilityElement = YES;
  self.accessibilityTraits = UIAccessibilityTraitButton;
  return self;
}

- (void)readCover:(const Game&)game {
  NSString* name = Str(game.id);
  [_reading cancel];
  _reading = nil;
  if (![name isEqual:_shown]) {
    _cover.image = nil;  // a cell used before: never the other game's cover while its own is read
  }
  _shown = name;
  __weak CoverCell* weakSelf = self;
  NSOperation* reading = nil;
  UIImage* now = CoverSoon(game, &reading, ^(UIImage* image) {
    CoverCell* cell = weakSelf;
    if (cell && [cell->_shown isEqual:name]) {
      cell->_cover.image = image;
    }
  });
  _reading = reading;
  if (now) {
    _cover.image = now;
  }
}

- (NSInteger)fault {
  return !_cover.image ? 1 : [_cover.image.accessibilityIdentifier isEqual:_shown] ? 0 : 2;
}

- (void)showGame:(const Game&)game {
  const bool ready = Ready(game);
  if (_soon) {
    _cover.backgroundColor = [UIColor colorWithWhite:0.13 alpha:1];
    [self readCover:game];
  } else {
    _cover.image = Cover(game);
  }
  _shade.hidden = ready;
  _badge.hidden = ready;
  _badge.image = [UIImage systemImageNamed:!ready && Offline(game) ? @"externaldrive.badge.questionmark" : @"arrow.down.to.line"];
  _star.hidden = !IsFavourite(game);
  const xenith::Status status = xenith::JournalOf(game).status;
  _status.image = xenith::StatusBadge(status, 22);
  _status.frame = CGRectMake(_star.hidden ? 8 : 34, 8, 22, 22);
  const bool emulated = xenith::IsEmulated(game);
  // The streaming apps and import tiles are neither; another app that is a native port (the NX 18 ports) is native.
  _ribbon.hidden = (!game.app.empty() && !game.native) || !game.setup.empty();
  [_ribbon showEmulated:emulated];
  [self setNeedsLayout];
  self.accessibilityLabel = [NSString stringWithFormat:@"%@, %@%@%@", Str(game.title), game.app.empty() || game.native ? (emulated ? @"emulated, " : @"native, ") : @"",
                                                       NeedText(game), status == xenith::Status::None ? @"" : [@", " stringByAppendingString:xenith::StatusName(status)]];
}

- (void)layoutSubviews {
  [super layoutSubviews];
  _card.bounds = self.contentView.bounds;
  _card.layer.anchorPoint = CGPointMake(0.5, 1);  // smaller covers keep standing on the same line
  _card.center = CGPointMake(CGRectGetMidX(self.contentView.bounds), CGRectGetMaxY(self.contentView.bounds));
  const CGSize ribbon = [_ribbon sizeThatFits:CGSizeZero];
  _ribbon.frame = CGRectMake(CGRectGetWidth(_card.bounds) - ribbon.width - 10, 0, ribbon.width, ribbon.height);
}

- (void)setFocus:(CGFloat)focus {
  const CGFloat scale = _grid ? 1 : 0.8 + 0.2 * focus;
  _card.transform = CGAffineTransformMakeScale(scale, scale);
  _card.alpha = 0.7 + 0.3 * focus;
  _cover.layer.borderWidth = 2.5 * focus;
}
@end

#pragma mark - Import progress

@interface ImportCard : UIView
@property(nonatomic, copy) void (^stop)(void);
- (void)showTitle:(NSString*)title done:(uint64_t)done total:(uint64_t)total;
@end

@implementation ImportCard {
  UILabel* _title;
  UILabel* _line;
  UIProgressView* _bar;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  self.backgroundColor = style::Panel();
  self.layer.cornerRadius = 20;
  self.layer.cornerCurve = kCACornerCurveContinuous;
  self.layer.borderColor = style::Line().CGColor;
  self.layer.borderWidth = 1;
  _title = style::Label(style::Text(15, UIFontWeightSemibold), UIColor.whiteColor);
  _line = style::Label(style::Text(13), style::Quiet());
  _bar = [UIProgressView new];
  _bar.translatesAutoresizingMaskIntoConstraints = NO;
  _bar.progressTintColor = style::Accent();
  _bar.trackTintColor = style::Line();
  __weak ImportCard* weakSelf = self;
  UIButton* stop = style::Button(@"Stop", nil, false, ^{
    if (weakSelf.stop) {
      weakSelf.stop();
    }
  });
  for (UIView* view in @[ _title, _line, _bar, stop ]) {
    [self addSubview:view];
  }
  [NSLayoutConstraint activateConstraints:@[
    [_title.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:20],
    [_title.topAnchor constraintEqualToAnchor:self.topAnchor constant:14],
    [_title.trailingAnchor constraintLessThanOrEqualToAnchor:stop.leadingAnchor constant:-16],
    [_line.leadingAnchor constraintEqualToAnchor:_title.leadingAnchor],
    [_line.topAnchor constraintEqualToAnchor:_title.bottomAnchor constant:2],
    [_bar.leadingAnchor constraintEqualToAnchor:_title.leadingAnchor],
    [_bar.trailingAnchor constraintEqualToAnchor:stop.leadingAnchor constant:-16],
    [_bar.topAnchor constraintEqualToAnchor:_line.bottomAnchor constant:10],
    [_bar.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-16],
    [stop.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],
    [stop.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
  ]];
  return self;
}

- (void)showTitle:(NSString*)title done:(uint64_t)done total:(uint64_t)total {
  _title.text = title;
  _line.text = total ? [NSString stringWithFormat:@"%@ of %@", ByteText(done), ByteText(total)] : @"Checking the files";
  [_bar setProgress:total ? float(double(done) / double(total)) : 0 animated:total && done];
}
@end

#pragma mark - Consoles

// The tabs of the consoles, with what a controller switches them by at both ends. A row that scrolls sideways when the
// consoles do not fit (seven with GameCube and Wii), as wide as its tabs when they do.
@interface ConsoleTabs : UIScrollView
@property(nonatomic, copy) void (^chosen)(const std::string& console);
@property(nonatomic, copy) UIMenu* (^menu)(const std::string& console);  // for holding a tab; nil for none
- (void)showConsoles:(const std::vector<Console>&)consoles selected:(const std::string&)selected;
@end

@implementation ConsoleTabs {
  UIStackView* _row;
  UIButton* _selected;     // brought into view after the next layout
  bool _reveal;
  std::string _open;       // the chosen tab's console
  bool _shown;             // the tabs have been on screen: later moves are animated
  CGFloat _width;          // at the last layout: a turned screen or a new neighbour brings the chosen tab back too
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  self.translatesAutoresizingMaskIntoConstraints = NO;
  self.showsHorizontalScrollIndicator = NO;
  self.showsVerticalScrollIndicator = NO;
  self.alwaysBounceVertical = NO;
  _row = [UIStackView new];
  _row.translatesAutoresizingMaskIntoConstraints = NO;
  _row.alignment = UIStackViewAlignmentCenter;
  _row.spacing = 2;
  [self addSubview:_row];
  NSLayoutConstraint* fit = [self.widthAnchor constraintEqualToAnchor:_row.widthAnchor];
  fit.priority = UILayoutPriorityDefaultHigh;  // as wide as the tabs, unless the room it is given is narrower
  [NSLayoutConstraint activateConstraints:@[
    [_row.leadingAnchor constraintEqualToAnchor:self.contentLayoutGuide.leadingAnchor],
    [_row.trailingAnchor constraintEqualToAnchor:self.contentLayoutGuide.trailingAnchor],
    [_row.topAnchor constraintEqualToAnchor:self.contentLayoutGuide.topAnchor],
    [_row.bottomAnchor constraintEqualToAnchor:self.contentLayoutGuide.bottomAnchor],
    [_row.heightAnchor constraintEqualToAnchor:self.frameLayoutGuide.heightAnchor],
    fit,
  ]];
  return self;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  if (self.bounds.size.width != _width) {
    _width = self.bounds.size.width;
    _reveal = true;
  }
  if (_reveal && _selected && self.bounds.size.width > 0) {
    _reveal = false;
    // The tabs were just made again: placed first, or the chosen one would be looked for where nothing is yet.
    [_row layoutIfNeeded];
    // The chosen tab with a little of its neighbours, so that a controller's switching stays in view; the first
    // and last tabs with the controller hints beside them.
    CGRect tab = CGRectInset([_selected convertRect:_selected.bounds toView:_row], -40, 0);
    const CGFloat most = MAX(0, _row.frame.size.width - self.bounds.size.width);
    CGFloat x = self.contentOffset.x;
    if (CGRectGetMinX(tab) < x) {
      x = CGRectGetMinX(tab);
    } else if (CGRectGetMaxX(tab) > x + self.bounds.size.width) {
      x = CGRectGetMaxX(tab) - self.bounds.size.width;
    }
    x = MIN(MAX(0, x), most);
    if (x != self.contentOffset.x) {
      [self setContentOffset:CGPointMake(x, 0) animated:_shown];
    }
    _shown = self.window != nil;
  }
}

- (void)addHint:(PadButton)button {
  if (NSString* symbol = [ControllerInput symbolFor:button]) {
    UIImageView* hint = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
    hint.tintColor = style::Quiet();
    hint.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:17];
    [_row addArrangedSubview:hint];
  }
}

- (void)showConsoles:(const std::vector<Console>&)consoles selected:(const std::string&)selected {
  for (UIView* view in _row.arrangedSubviews) {
    [view removeFromSuperview];
  }
  _selected = nil;
  // Only for another tab: the library is shown again whenever something arrives, and must not pull the tabs back.
  _reveal = _reveal || selected != _open;
  _open = selected;
  [self addHint:PadTabPrevious];
  for (const Console& console : consoles) {
    const bool on = console.id == selected;
    const std::string id = console.id;
    __weak ConsoleTabs* weakSelf = self;
    UIButtonConfiguration* look = [UIButtonConfiguration plainButtonConfiguration];
    look.attributedTitle = [[NSAttributedString alloc] initWithString:console.name attributes:@{
      NSFontAttributeName : style::Text(15, on ? UIFontWeightBold : UIFontWeightMedium),
      NSForegroundColorAttributeName : on ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.62]
    }];
    look.titleLineBreakMode = NSLineBreakByClipping;
    look.contentInsets = NSDirectionalEdgeInsetsMake(8, 9, 10, 9);
    UIButton* tab = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction*) {
      if (weakSelf.chosen) {
        weakSelf.chosen(id);
      }
    }]];
    [tab setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    tab.menu = self.menu ? self.menu(id) : nil;
    tab.accessibilityTraits = on ? UIAccessibilityTraitButton | UIAccessibilityTraitSelected : UIAccessibilityTraitButton;
    [_row addArrangedSubview:tab];
    if (on) {
      _selected = tab;
      UIView* line = [UIView new];
      line.translatesAutoresizingMaskIntoConstraints = NO;
      line.backgroundColor = style::Accent();
      line.layer.cornerRadius = 1.5;
      [tab addSubview:line];
      [NSLayoutConstraint activateConstraints:@[
        [line.leadingAnchor constraintEqualToAnchor:tab.leadingAnchor constant:9],
        [line.trailingAnchor constraintEqualToAnchor:tab.trailingAnchor constant:-9],
        [line.bottomAnchor constraintEqualToAnchor:tab.bottomAnchor constant:-3],
        [line.heightAnchor constraintEqualToConstant:3],
      ]];
    }
  }
  [self addHint:PadTabNext];
  [self setNeedsLayout];
}
@end

#pragma mark - Library

@interface LibraryController : UIViewController <UICollectionViewDataSource, UICollectionViewDelegate, UITextFieldDelegate, GameRowsOwner,
                                                 UIGestureRecognizerDelegate>
- (void)recapOf:(const xenith::Game&)game;
- (void)importFolder:(BOOL)folder;
- (void)importURLs:(NSArray<NSURL*>*)urls;
- (void)importSetup:(const Game&)tile;
- (void)play:(const Game&)game;
- (void)refresh;
@end

#pragma mark - Details

@interface DetailController : UIViewController <ControllerPage>
- (instancetype)initWithGame:(const Game&)game library:(LibraryController*)library;
@end

// Exporting a game's files from the menu of its cover to a place in the Files app: a port's discs, a
// Switch game's data, an emulated game's file. One file goes as it is; several go in a folder named after
// the game, made of clones in the app's temporary folder (no extra space) and deleted after the copy.
static fs::path ExportRoot() { return fs::path(NSTemporaryDirectory().UTF8String) / "Export"; }

static std::vector<fs::path> ExportableFiles(const Game& game) {
  if (xenith::IsEmulated(game)) {
    return xenith::EmulatedGameFiles(game);
  }
  if (xenith::IsSwitch(game)) {
    return xenith::SwitchExportFiles(game);
  }
  if (!game.app.empty() || !game.setup.empty() || !game.launch.empty() || !game.shortcut.empty()) {
    return {};
  }
  return xenith::DiscFiles(xenith::GamesFolder(), game);
}

static void ExportGame(UIViewController* from, const Game* game) {
  const std::vector<fs::path> files = ExportableFiles(*game);
  if (files.empty()) {
    ShowText(from, @"Nothing to export", [NSString stringWithFormat:@"Xenith has no files of %@ in its own folder.",
                                                                    Str(game->title)]);
    return;
  }
  std::string name = game->title;
  if (xenith::IsSwitch(*game) && !game->title_id.empty()) {
    name += " [" + game->title_id + "]";
  }
  std::ranges::replace_if(name, [](char c) { return c == '/' || c == ':' || c == '\\'; }, ' ');
  const std::string id = game->id;
  __weak UIViewController* page = from;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    std::error_code ec;
    fs::remove_all(ExportRoot(), ec);
    NSURL* url = nil;
    std::string problem;
    if (files.size() == 1 && fs::is_regular_file(files.front(), ec)) {
      url = [NSURL fileURLWithPath:Str(files.front().string())];
    } else {
      const fs::path folder = ExportRoot() / name;
      fs::create_directories(folder, ec);
      for (const fs::path& file : files) {
        const fs::path copy = folder / file.filename();
        if (copyfile(file.c_str(), copy.c_str(), nullptr, COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE) != 0) {
          problem = file.filename().string() + " could not be prepared.";
          break;
        }
      }
      url = [NSURL fileURLWithPath:Str(folder.string()) isDirectory:YES];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      UIViewController* shown = page;
      if (!shown) {
        return;
      }
      if (!problem.empty()) {
        std::error_code gone;
        fs::remove_all(ExportRoot(), gone);
        ShowText(shown, @"Not exported", Str(problem));
        return;
      }
      xenith::Log("Export: " + id);
      ExportFiles(shown, @[ url ], ^{
        std::error_code gone;
        fs::remove_all(ExportRoot(), gone);
      });
    });
  });
}

// Deleting an emulated game, from its page or the menu of its cover: asks, deletes its file (saves stay with the
// emulator), then `done`.
void AskToDeleteEmulated(UIViewController* from, const Game* game, void (^done)(void)) {
  NSString* file = Str(fs::path(game->file).filename().string());
  NSString* text = [NSString stringWithFormat:@"%@ is deleted from this iPhone. Its saves stay with %@ and are there "
                                              @"again if you import the game again.", file, xenith::EmulatorName(*game)];
  __weak UIViewController* page = from;
  Ask(from, [NSString stringWithFormat:@"Delete %@?", Str(game->title)], WithControllerHint(text, @"Delete", @"Keep"),
      @"Delete", @"Keep", true, ^{
        const std::string error = xenith::DeleteEmulatedGame(*game);
        if (!error.empty()) {
          ShowText(page, @"Not deleted", Str(error));
          return;
        }
        xenith::RemoveCustomCover(game->id);
        xenith::ReloadEmulatedGames();
        done();
      });
}

@implementation DetailController {
  const Game* _game;
  __weak LibraryController* _library;
  UIStackView* _rows;
  UILabel* _title;
  NSMutableArray<UIButton*>* _actions;
  NSInteger _focus;
  NSArray<NSLayoutConstraint*>* _beside;  // cover next to the text
  NSArray<NSLayoutConstraint*>* _above;   // cover over the text, on a narrow page
  UIStackView* _backup;  // how the game's files and saves stand on the drive
  std::optional<xenith::GameBackup> _savesBackup, _shadersBackup;
  NSString* _backupShown;
  BOOL _askingSaves, _askSavesAgain;
}

- (instancetype)initWithGame:(const Game&)game library:(LibraryController*)library {
  self = [super initWithNibName:nil bundle:nil];
  _game = &game;
  _library = library;
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  self.modalPresentationStyle = UIModalPresentationPageSheet;
  return self;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
  return UIInterfaceOrientationMaskAllButUpsideDown;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = style::Panel();
  UIImageView* cover = [[UIImageView alloc] initWithImage:Cover(*_game)];
  cover.translatesAutoresizingMaskIntoConstraints = NO;
  cover.contentMode = UIViewContentModeScaleAspectFill;
  cover.clipsToBounds = YES;
  cover.layer.cornerRadius = 16;
  cover.layer.cornerCurve = kCACornerCurveContinuous;
  UIScrollView* scroll = [UIScrollView new];
  scroll.translatesAutoresizingMaskIntoConstraints = NO;
  _rows = [UIStackView new];
  _rows.translatesAutoresizingMaskIntoConstraints = NO;
  _rows.axis = UILayoutConstraintAxisVertical;
  _rows.spacing = 8;
  __weak DetailController* weakSelf = self;
  UIButton* close = [UIButton buttonWithType:UIButtonTypeClose
                               primaryAction:[UIAction actionWithHandler:^(UIAction*) {
                                 [weakSelf dismissViewControllerAnimated:YES completion:nil];
                               }]];
  close.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:cover];
  [self.view addSubview:scroll];
  [self.view addSubview:close];
  [scroll addSubview:_rows];
  UILayoutGuide* safe = self.view.safeAreaLayoutGuide;
  NSLayoutConstraint* wide = [cover.widthAnchor constraintEqualToAnchor:self.view.widthAnchor multiplier:0.3];
  wide.priority = UILayoutPriorityDefaultHigh;
  _beside = @[
    wide, [cover.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-24],
    [scroll.leadingAnchor constraintEqualToAnchor:cover.trailingAnchor constant:26],
    [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor constant:22],
  ];
  _above = @[
    [cover.widthAnchor constraintEqualToAnchor:self.view.widthAnchor multiplier:0.42],
    [scroll.leadingAnchor constraintEqualToAnchor:cover.leadingAnchor],
    [scroll.topAnchor constraintEqualToAnchor:cover.bottomAnchor constant:22],
  ];
  [NSLayoutConstraint activateConstraints:@[
    [cover.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24],
    [cover.topAnchor constraintEqualToAnchor:safe.topAnchor constant:24],
    [cover.heightAnchor constraintEqualToAnchor:cover.widthAnchor],
    [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-24],
    [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    [_rows.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
    [_rows.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
    [_rows.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
    [_rows.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],
    [_rows.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
    [close.topAnchor constraintEqualToAnchor:safe.topAnchor constant:14],
    [close.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],
  ]];
  [self reload];
  [self askSavesBackup];
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center addObserver:self selector:@selector(showBackup) name:xenith::DownloadsChanged object:nil];
  [center addObserver:self selector:@selector(askSavesBackup) name:xenith::BackupsChanged object:nil];
}

// The saves are read behind the page, one reading at a time.
- (void)askSavesBackup {
  if (!_game->app.empty() || !_game->setup.empty()) {
    return;
  }
  if (_askingSaves) {
    _askSavesAgain = YES;
    return;
  }
  _askingSaves = YES;
  _askSavesAgain = NO;
  __weak DetailController* weakSelf = self;
  xenith::SavesBackup(*_game, ^(std::optional<xenith::GameBackup> state) {
    if (DetailController* page = weakSelf) {
      page->_savesBackup = state;
      xenith::ShadersBackup(*page->_game, ^(std::optional<xenith::GameBackup> shaders) {
        if (DetailController* later = weakSelf) {
          later->_askingSaves = NO;
          later->_shadersBackup = shaders;
          [later showBackup];
          if (later->_askSavesAgain) {
            [later askSavesBackup];
          }
        }
      });
    }
  });
}

// Fills the section anew when what it says has changed; the rest of the page stays, and the controller's place in it.
- (void)showBackup {
  if (!_backup) {
    return;
  }
  std::vector<xenith::GameBackup> states;
  if (const auto files = xenith::FilesBackup(*_game)) {
    states.push_back(*files);
  }
  if (_savesBackup) {
    states.push_back(*_savesBackup);
  }
  if (_shadersBackup) {
    states.push_back(*_shadersBackup);
  }
  NSMutableString* text = [NSMutableString string];
  for (const xenith::GameBackup& one : states) {
    [text appendFormat:@"%d|%@|%@\n", int(one.kind), one.title, one.line];
  }
  if (_backup.arrangedSubviews.count && [text isEqualToString:_backupShown]) {
    return;
  }
  _backupShown = text;
  for (UIView* view in _backup.arrangedSubviews) {
    [view removeFromSuperview];
  }
  for (const xenith::GameBackup& one : states) {
    using Kind = xenith::GameBackup::Kind;
    UIView* row = [self rowWithSymbol:one.kind == Kind::Safe ? @"checkmark.icloud.fill" : one.kind == Kind::Busy ? @"arrow.clockwise.icloud"
                                    : one.kind == Kind::Trouble ? @"exclamationmark.icloud.fill" : @"icloud.slash"
                                color:one.kind == Kind::Safe ? style::Accent() : one.kind == Kind::Trouble ? UIColor.systemOrangeColor : style::Quiet()
                                title:one.title line:one.line];
    row.accessibilityIdentifier = @"GameBackup";
    [_backup addArrangedSubview:row];
  }
  _backup.hidden = states.empty();
}

// The title wraps at the width it really has, which is only known now.
- (void)viewDidLayoutSubviews {
  const BOOL narrow = CGRectGetWidth(self.view.bounds) < 560;
  if (_above.firstObject.active != narrow || _beside.firstObject.active == narrow) {
    [NSLayoutConstraint deactivateConstraints:narrow ? _beside : _above];
    [NSLayoutConstraint activateConstraints:narrow ? _above : _beside];
  }
  [super viewDidLayoutSubviews];
  const CGFloat width = CGRectGetWidth(_rows.bounds) - 40;
  if (width > 0 && _title.preferredMaxLayoutWidth != width) {
    _title.preferredMaxLayoutWidth = width;
  }
}

- (UIView*)rowWithSymbol:(NSString*)symbol color:(UIColor*)color title:(NSString*)title line:(NSString*)line {
  UIImageView* icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
  icon.tintColor = color;
  icon.contentMode = UIViewContentModeCenter;
  [icon.widthAnchor constraintEqualToConstant:26].active = YES;
  UILabel* name = style::Label(style::Text(15, UIFontWeightMedium), UIColor.whiteColor, 0);
  name.text = title;
  UILabel* detail = style::Label(style::Text(13), style::Quiet(), 0);
  detail.text = line;
  UIStackView* text = [[UIStackView alloc] initWithArrangedSubviews:@[ name, detail ]];
  text.axis = UILayoutConstraintAxisVertical;
  text.spacing = 1;
  UIStackView* row = [[UIStackView alloc] initWithArrangedSubviews:@[ icon, text ]];
  row.spacing = 10;
  row.alignment = UIStackViewAlignmentCenter;
  return row;
}

- (void)reload {
  _actions = [NSMutableArray array];
  _backup = nil;
  for (UIView* view in _rows.arrangedSubviews) {
    [view removeFromSuperview];
  }
  const Game& game = *_game;
  const Game* played = _game;
  const bool ofSwitch = xenith::IsSwitch(game), emulated = xenith::IsEmulated(game), ready = Ready(game);
  const fs::path games = xenith::GamesFolder();
  const auto missing = ofSwitch || emulated ? std::vector<xenith::Missing>() : xenith::MissingParts(games, game);
  const xenith::Usage usage = xenith::MeasureGame(games, game, xenith::GameCaches(game));
  __weak DetailController* weakSelf = self;
  __weak LibraryController* library = _library;
  // Starts something in the library, below every page that is open over it.
  const auto leave = ^(void (^then)(void)) { [library dismissViewControllerAnimated:YES completion:then]; };

  UILabel* title = style::Label(style::Display(22), UIColor.whiteColor, 0);
  title.text = Str(game.title);
  _title = title;
  title.accessibilityTraits |= UIAccessibilityTraitHeader;
  UIView* titleBox = [UIView new];  // keeps clear of the close button
  [titleBox addSubview:title];
  [NSLayoutConstraint activateConstraints:@[
    [title.leadingAnchor constraintEqualToAnchor:titleBox.leadingAnchor],
    [title.trailingAnchor constraintEqualToAnchor:titleBox.trailingAnchor constant:-40],
    [title.topAnchor constraintEqualToAnchor:titleBox.topAnchor],
    [title.bottomAnchor constraintEqualToAnchor:titleBox.bottomAnchor],
  ]];
  UILabel* meta = style::Label(style::Text(14), style::Quiet(), 0);
  meta.text = Meta(game);
  for (UIView* view in @[ titleBox, meta ]) {
    [_rows addArrangedSubview:view];
  }
  [_rows setCustomSpacing:16 afterView:meta];

  const auto menu = ^(XenithSwitchMenu which) {
    xenith::OpenSwitchMenu(weakSelf, played, which, ^{ [library refresh]; });
  };
  UIButton* main = ofSwitch && !ready
      ? style::Button(@"Choose Game Data", @"folder", true, ^{ menu(XenithSwitchMenuGame); })
      : !game.setup.empty()
      ? style::Button(@"Import", @"square.and.arrow.down", true, ^{ leave(^{ [library play:*played]; }); })
      : missing.empty()
      ? style::Button(game.app.empty() ? @"Play" : @"Open", @"play.fill", true, ^{ leave(^{ [library play:*played]; }); })
      : missing.front().offline
          ? style::Button(@"Look Again", @"arrow.clockwise", true, ^{ xenith::ScanLinkedFolder(nil); })
          : style::Button(missing.size() > 1 ? @"Import Discs" : @"Import Disc", @"square.and.arrow.down", true,
                          ^{ leave(^{ [library importFolder:NO]; }); });
  const bool favourite = IsFavourite(game);
  UIButton* star = style::Button(nil, favourite ? @"star.fill" : @"star", false, ^{
    SetFavourite(*played, !favourite);
    [library refresh];
  });
  star.accessibilityLabel = favourite ? @"Remove from favorites" : @"Add to favorites";
  UIButton* cover = style::Button(nil, @"photo", false, ^{ [weakSelf changeCover]; });
  cover.accessibilityLabel = @"Change cover";
  if (!game.setup.empty()) {
    [self addButtons:@[ main ]];
    _focus = 0;
    [self showFocus];
    return;
  }
  if (xenith::IsAddAppTile(game)) {
    [self addButtons:@[ style::Button(@"Add App", @"plus", true, ^{ leave(^{ [library play:*played]; }); }) ]];
    _focus = 0;
    [self showFocus];
    return;
  }
  if (xenith::IsRemovableApp(game)) {
    UIButton* remove = style::Button(nil, @"minus.circle", false, ^{
      if (UIViewController* page = weakSelf) {
        xenith::AskToRemoveApp(page, game, ^{ [page dismissViewControllerAnimated:YES completion:^{ [library refresh]; }]; });
      }
    });
    remove.accessibilityLabel = @"Remove from Xenith";
    [self addButtons:@[ main, star, remove ]];
  } else {
    [self addButtons:game.app.empty() ? @[ main, star, cover ] : xenith::IsCloudGame(game) ? @[ main ] : @[ main, star ]];
  }
  [_rows setCustomSpacing:20 afterView:_rows.arrangedSubviews.lastObject];

  if (game.app.empty()) {
    const xenith::Journal journal = xenith::JournalOf(game);
    NSString* stars = journal.stars ? xenith::Stars(journal.stars) : nil;
    NSString* status = journal.status == xenith::Status::None ? (stars ? nil : @"Status and Notes") : xenith::StatusName(journal.status);
    NSMutableArray<UIButton*>* own = [NSMutableArray arrayWithObject:
        style::Button(status && stars ? [NSString stringWithFormat:@"%@  %@", status, stars] : status ?: stars, xenith::StatusSymbol(journal.status), false, ^{
          [weakSelf presentViewController:[[JournalPage alloc] initWithGame:*played changed:^{ [library refresh]; }] animated:YES completion:nil];
        })];
    if (ready && xenith::HasRecap(game)) {
      [own addObject:style::Button(@"Where Was I?", @"clock.arrow.circlepath", false, ^{ leave(^{ [library recapOf:*played]; }); })];
    }
    if (!ready && xenith::SourceOf(game.id)) {
      [own addObject:style::Button(@"Get Again from Drive", @"arrow.down.circle", false, ^{
        xenith::GetAgain(played->id);
        [weakSelf presentViewController:[DownloadsPage new] animated:YES completion:nil];
      })];
    } else if (const auto elsewhere = ready ? std::nullopt : xenith::BackupElsewhere(game.id)) {
      const xenith::ElsewhereBackup backup = *elsewhere;
      [own addObject:style::Button([@"Download from " stringByAppendingString:Str(backup.drive.name)], @"arrow.down.circle", false, ^{
        if (UIViewController* page = weakSelf) {
          GetGameFromDrive(page, backup);
        }
      })];
    }
    [self addButtons:own];
    if (journal.note) {
      [_rows addArrangedSubview:[self rowWithSymbol:@"note.text" color:style::Accent() title:@"Your Note" line:journal.note]];
    }
    [self gap];
  }
  if (game.app.empty()) {
    _backup = [UIStackView new];
    _backup.axis = UILayoutConstraintAxisVertical;
    _backup.spacing = 8;
    [_rows addArrangedSubview:_backup];
    [self showBackup];
    [_rows setCustomSpacing:10 afterView:_backup];
    [self addButtons:@[ style::Button(@"Backups", @"externaldrive", false, ^{
      [weakSelf presentViewController:[BackupPage new] animated:YES completion:nil];
    }) ]];
    [self gap];
  }
  if (ofSwitch || emulated) {
    ofSwitch ? [self addSwitchRows:menu] : [self addEmulatorRows];
    _focus = std::clamp<NSInteger>(_focus, 0, NSInteger(_actions.count) - 1);
    [self showFocus];
    return;
  }
  if (const Game* version = game.app.empty() && missing.empty() ? xenith::EmulatedVersion(game) : nullptr) {
    [self addButtons:@[ style::Button(@"Play with Emulator", @"cpu", false, ^{ leave(^{ [library play:*version]; }); }) ]];
    UILabel* note = style::Label(style::Text(13), style::Quiet(), 0);
    note.text = [NSString stringWithFormat:@"Plays this disc with %@ instead of the native port. Saves are not shared "
                                           @"between the two.", xenith::EmulatorName(*version)];
    [_rows addArrangedSubview:note];
    [self gap];
  }

  for (const xenith::Disc& disc : game.discs) {
    const bool plays = disc.number == game.play_disc, optional = xenith::IsOptional(game, disc.number);
    const bool here = xenith::HasDisc(games, game, disc.number);
    const bool whole = std::ranges::any_of(game.packages, [&](const xenith::Package& package) {
      return package.disc == disc.number && package.whole;
    });
    NSString* name = game.discs.size() > 1 ? [NSString stringWithFormat:@"Disc %d", disc.number] : @"Game disc";
    NSString* role = plays ? (usage.linked ? @"Plays from the linked folder" : @"The game runs from it")
        : whole ? @"The game asks for it later in the story"
        : optional ? @"Extra content, not needed to play" : @"Install files only";
    if (!here) {
      role = [(plays && usage.linked ? @"Not connected. " : @"Not imported. ") stringByAppendingString:role];
    }
    [_rows addArrangedSubview:[self rowWithSymbol:here ? @"checkmark.circle.fill" : @"circle.dashed"
                                            color:here ? style::Accent() : style::Quiet() title:name line:role]];
  }
  // What the linked folder has and the phone could have a copy of.
  NSMutableArray<NSURL*>* copies = [NSMutableArray array];
  for (const xenith::Disc& disc : game.discs) {
    const fs::path linked = xenith::LinkedDiscPath(game, disc.number);
    if (!linked.empty() && (disc.number == game.play_disc ? usage.linked : !xenith::HasDisc(games, game, disc.number))) {
      [copies addObject:[NSURL fileURLWithPath:Str(linked.string())]];
    }
  }
  if (copies.count) {
    [self gap];
    [self addButtons:@[ style::Button(@"Copy to This Phone", @"arrow.down.to.line", false,
                                      ^{ leave(^{ [library importURLs:copies]; }); }) ]];
  }
  if (!missing.empty() && !missing.front().offline) {
    UILabel* note = style::Label(style::Text(13), style::Quiet(), 0);
    note.text = @"Already have this game as its own app? Choose that app's folder under On My iPhone and Xenith "
                @"takes over its discs and saves.";
    [self gap];
    [_rows addArrangedSubview:note];
    [self addButtons:@[ style::Button(@"Bring Over from Its App", @"folder", false,
                                      ^{ leave(^{ [library importFolder:YES]; }); }) ]];
  }

  if (usage.Total() >= 1'000'000 || usage.linked) {
    NSMutableArray<NSString*>* parts = [NSMutableArray array];
    const std::pair<NSString*, uint64_t> sizes[] = {{@"Discs", usage.discs}, {@"Install files", usage.installed},
                                                    {@"Shaders", usage.shaders}, {@"Saves and logs", usage.saves}};
    for (const auto& [name, size] : sizes) {
      if (size >= 1'000'000) {
        [parts addObject:[NSString stringWithFormat:@"%@ %@", name, ByteText(size)]];
      }
    }
    [self gap];
    [_rows addArrangedSubview:[self rowWithSymbol:@"internaldrive" color:style::Quiet() title:ByteText(usage.Total())
                                             line:[parts componentsJoinedByString:@"  ·  "]]];
    NSMutableArray<UIButton*>* remove = [NSMutableArray array];
    if (usage.discs + usage.installed > 0) {
      [remove addObject:style::Button(@"Remove Discs", @"trash", false, ^{
        [weakSelf confirm:@"Remove the discs of %@?" text:@"Your saves and settings stay. Import the discs again to play."
                      yes:@"Remove Discs" action:^{ xenith::RemoveDiscs(xenith::GamesFolder(), *played); }];
      })];
    }
    if (usage.shaders >= 1'000'000) {
      [remove addObject:style::Button(@"Clear Shaders", @"trash", false, ^{
        [weakSelf confirm:@"Clear the shaders of %@?"
                     text:@"The game builds them again at its next start, which takes longer then."
                      yes:@"Clear Shaders" action:^{
                        std::error_code ec;
                        fs::remove_all(xenith::GameCaches(*played), ec);
                      }];
      })];
    }
    if (remove.count) {
      [self addButtons:remove];
    }
  }
  NSMutableArray<UIButton*>* pages = [NSMutableArray arrayWithObject:style::Button(@"Controls", @"gamecontroller", false, ^{
    [weakSelf presentViewController:[[ControlsPage alloc] initWithGame:played changed:nil] animated:YES completion:nil];
  })];
  if (xenith::PlaySessions(game) > 0) {
    [pages addObject:style::Button(@"Performance", @"chart.line.uptrend.xyaxis", false, ^{
      [weakSelf presentViewController:[[PerformancePage alloc] initWithGame:*played] animated:YES completion:nil];
    })];
  }
  if (NSString* line = xenith::AchievementLine(game)) {
    [self gap];
    [_rows addArrangedSubview:[self rowWithSymbol:@"trophy" color:style::Quiet() title:@"Achievements" line:line]];
    [pages addObject:style::Button(@"Achievements", @"trophy", false, ^{
      [weakSelf presentViewController:[[TrophyTrail alloc] initWithGame:*played] animated:YES completion:nil];
    })];
  }
  [self gap];
  [self addButtons:pages];
  if (xenith::HasSaves(games, game)) {
    [self gap];
    [self addButtons:@[
      style::Button(@"Back Up Saves", @"arrow.up.doc", false, ^{ xenith::BackUpSaves(weakSelf, {played}); }),
      style::Button(@"Delete Saves", @"trash", false, ^{
        [weakSelf confirm:@"Delete the saves of %@?" text:@"This cannot be undone. Back them up first if you may want them again."
                      yes:@"Delete Saves" action:^{ xenith::DeleteSaves(xenith::GamesFolder(), *played); }];
      }),
    ]];
  }
  _focus = std::clamp<NSInteger>(_focus, 0, NSInteger(_actions.count) - 1);
  [self showFocus];
}

// A Switch game's settings, cheats and saves are on NX2Apple's own pages.
- (void)addSwitchRows:(void (^)(XenithSwitchMenu))menu {
  const Game& game = *_game;
  const Game* played = _game;
  __weak LibraryController* library = _library;
  __weak __typeof(self) weakSelf = self;
  const bool ready = Ready(game);
  [_rows addArrangedSubview:[self rowWithSymbol:ready ? @"checkmark.circle.fill" : @"circle.dashed"
                                          color:ready ? style::Accent() : style::Quiet() title:@"Game data"
                                           line:ready ? @"The game runs from it" : xenith::SwitchState(game)]];
  [self gap];
  [self addButtons:@[
    style::Button(@"Game Settings", @"slider.horizontal.3", false, ^{ menu(XenithSwitchMenuGame); }),
    style::Button(@"Cheats", @"wand.and.stars", false, ^{ menu(XenithSwitchMenuCheats); }),
  ]];
  UILabel* note = style::Label(style::Text(13), style::Quiet(), 0);
  note.text = ready ? @"Saves, touch controls, players and the log are in the game's settings."
                    : @"Have this game in NX2Apple? Choose that app's folder under On My iPhone and Xenith takes over the "
                      @"data, saves and cheats of all its games.";
  [_rows addArrangedSubview:note];
  if (!ready) {
    [self addButtons:@[ style::Button(@"Bring Over from NX2Apple", @"folder", false, ^{
      [library dismissViewControllerAnimated:YES completion:^{ [library importFolder:YES]; }];
    }) ]];
  }
  std::error_code ec;
  uint64_t size = 0;
  for (const auto& file : fs::recursive_directory_iterator(xenith::SwitchFolder(game), ec)) {
    std::error_code problem;
    size += file.is_regular_file(problem) ? file.file_size(problem) : 0;
  }
  if (size >= 1'000'000) {
    [self gap];
    [_rows addArrangedSubview:[self rowWithSymbol:@"internaldrive" color:style::Quiet() title:ByteText(size) line:@"Game data, saves and cheats"]];
  }
  if (xenith::HasSwitchData(game)) {
    [self addButtons:@[ style::Button(@"Remove Game Data", @"trash", false, ^{
      [weakSelf confirm:@"Remove the game data of %@?"
                   text:@"Its data and compiled shaders are deleted. Saves, cheats and settings stay. Copy the data again to play."
                    yes:@"Remove Data" action:^{
                      xenith::RemoveSwitchData(*played);
                      xenith::ReloadSwitchGames();
                    }];
    }) ]];
  }
}

// An emulated game's settings, patches, content and conversion are on the emulator's own page for it.
- (void)addEmulatorRows {
  const Game& game = *_game;
  const Game* played = _game;
  __weak LibraryController* library = _library;
  const std::string console = xenith::PlayingEmulator(game);
  [_rows addArrangedSubview:[self rowWithSymbol:@"cpu" color:[UIColor colorWithRed:0.47 green:0.36 blue:0.98 alpha:1]
                                          title:[NSString stringWithFormat:@"Emulated by %@", xenith::EmulatorName(game)]
                                           line:Str(fs::path(game.file).filename().string())]];
  [self gap];
  [self addButtons:@[
    style::Button(@"Game Settings", @"slider.horizontal.3", false,
                  ^{ xenith::OpenEmulatedGamePage(*played, ^{ [library refresh]; }); }),
    style::Button(@"Emulator Settings", @"gearshape", false,
                  ^{ xenith::OpenEmulatorSettings(console, ^{ [library refresh]; }); }),
  ]];
  [self gap];
  __weak __typeof(self) weakSelf = self;
  [self addButtons:@[ style::Button(@"Delete Game", @"trash", false, ^{ [weakSelf deleteEmulatedGame]; }) ]];
  if (console == "xbox360") {
    UILabel* note = style::Label(style::Text(13), style::Quiet(), 0);
    note.text = @"Patches, downloadable content, touch controls, compatibility and conversion to ZAR are in the game's "
                @"settings. A disc that a native game in Xenith plays from is never converted or deleted there.";
    [_rows addArrangedSubview:note];
  }
}

// Which emulator plays this GameCube or Wii game: its own choice, or the one set for all of them in Settings.
- (void)changeCover {
  [self presentViewController:[[CoverPage alloc] initWithGame:*_game] animated:YES completion:nil];
}

- (void)gap {
  [_rows setCustomSpacing:20 afterView:_rows.arrangedSubviews.lastObject];
}

- (void)addButtons:(NSArray<UIButton*>*)buttons {
  [_rows addArrangedSubview:[[ButtonRow alloc] initWithButtons:buttons]];
  [_actions addObjectsFromArray:buttons];
}

// An emulated game: its file goes, its saves stay with the emulator; the page closes after.
- (void)deleteEmulatedGame {
  __weak LibraryController* library = _library;
  __weak __typeof(self) page = self;
  AskToDeleteEmulated(self, _game, ^{ [page dismissViewControllerAnimated:YES completion:^{ [library refresh]; }]; });
}

- (void)confirm:(NSString*)question text:(NSString*)text yes:(NSString*)yes action:(void (^)(void))action {
  Ask(self, [NSString stringWithFormat:question, Str(_game->title)], WithControllerHint(text, yes, @"Keep"), yes, @"Keep", true, ^{
    action();
    xenith::Log(std::string(yes.UTF8String) + ": " + self->_game->id);
    [self->_library refresh];
  });
}

// The controller moves between the page's buttons, top to bottom. B closes the page.
- (void)press:(PadButton)button {
  const NSInteger count = NSInteger(_actions.count);
  if (button == PadB) {
    [self dismissViewControllerAnimated:YES completion:nil];
  } else if (button == PadA && _focus < count) {
    [_actions[NSUInteger(_focus)] sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
  } else if (button <= PadDown && count) {
    const NSInteger change = button == PadDown || button == PadRight ? 1 : -1;
    _focus = std::clamp<NSInteger>(_focus + change, 0, count - 1);
    [self showFocus];
  }
}

- (void)showFocus {
  const BOOL shown = ControllerInput.connected;
  [_actions enumerateObjectsUsingBlock:^(UIButton* action, NSUInteger index, BOOL*) {
    const BOOL focused = shown && NSInteger(index) == self->_focus;
    style::Outline(action, focused);
    if (focused) {
      UIScrollView* scroll = (UIScrollView*)self->_rows.superview;
      [scroll scrollRectToVisible:CGRectInset([action convertRect:action.bounds toView:scroll], 0, -24) animated:YES];
    }
  }];
}
@end

#pragma mark - Library implementation

// The grid of an upright screen.
static const CGFloat kGap = 12, kFade = 14;
static const CGFloat kAgainSide = 104;  // the cards of Continue above it

@implementation LibraryController {
  bool _checked, _checking;  // the saves of the game that starts were looked at; are being looked at
  bool _recapped;  // the page before a game after weeks away has been shown
  Backdrop* _backdrop;
  UIView* _top;
  UIStackView* _info;
  UILabel* _title;
  UILabel* _line;
  UIStackView* _buttons;
  UICollectionView* _shelf;
  UICollectionViewFlowLayout* _shelfLayout;
  UIView* _shelfFrame;  // fades covers out at the upper edge of the grid
  CAGradientLayer* _shelfFade;
  NSInteger _columns;
  BOOL _grid;  // an upright screen: rows of covers in its lower half instead of one line
  BOOL _againSeen;  // Continue has been shown over the grid since it was switched on
  BOOL _gridOnly;  // upright, swiped up: the grid fills the screen below the tabs, the game's art and title hidden
  CGFloat _dragStartY;  // where a drag of the grid began
  NSLayoutConstraint* _infoTopLimit;  // below the top line; given up while the grid fills the screen
  NSLayoutConstraint* _shelfHeight;
  NSLayoutConstraint* _shelfBottom;
  NSLayoutConstraint* _infoWidth;
  ImportCard* _card;
  TransferBar* _transfers;  // games on their way from or to a network drive
  NSArray<NSLayoutConstraint*>*_transfersBeside, *_transfersBelow;
  std::vector<const Game*> _games;  // most recently played first, the ones without discs last
  NSInteger _selected;
  std::shared_ptr<std::atomic<bool>> _stop;
  BOOL _importing;
  ControllerInput* _controller;
  UIButton* _importButton;
  UIButton* _settingsButton;
  NSInteger _aim;  // where a scroll started by the controller is going, or -1
  NSMutableArray<NSString*>* _script;  // --run, for tests
  const Game* _next;
  Shelf _filter;
  UIButton* _filterButton;
  UIButton* _orderButton;  // next to it
  UITextField* _searchField;  // in place of the filter while it is open
  UIStackView* _tools;
  BOOL _measuring;  // for the collections that go by size
  ConsoleTabs* _tabs;  // over the covers, once there is more than one console
  std::string _console;  // empty for all
  NSArray<NSLayoutConstraint*>* _filterBeside;
  NSArray<NSLayoutConstraint*>* _filterAbove;
  NSLayoutConstraint* _tabsHeight;
  __weak UIWindow* _window;
  RowsView* _rows;   // the home screen as rows, in place of the shelf and the tabs
  BOOL _rowsOn;      // and shown: not while searching
  GameLine* _again;  // Continue over the shelf of Tabs, when the player wants it there
  xenith::GameRow _againRow;
  NSInteger _againItem;  // where a controller is in it
  BOOL _onAgain;         // the controller is in it
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
  return _next && !xenith::UprightGames() ? UIInterfaceOrientationMaskLandscape : UIInterfaceOrientationMaskAllButUpsideDown;
}
- (BOOL)prefersStatusBarHidden {
  return YES;
}
- (BOOL)prefersHomeIndicatorAutoHidden {
  return YES;
}

- (UIButton*)roundButton:(NSString*)symbol label:(NSString*)label action:(void (^)(void))action {
  UIButton* button = style::Button(nil, symbol, false, action);
  UIButtonConfiguration* look = button.configuration;
  look.contentInsets = NSDirectionalEdgeInsetsZero;
  look.background.visualEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
  button.configuration = look;
  button.accessibilityLabel = label;
  [button.widthAnchor constraintGreaterThanOrEqualToConstant:38].active = YES;  // six of them next to the mark, on the Duo's front
  NSLayoutConstraint* roomy = [button.widthAnchor constraintEqualToConstant:48];
  roomy.priority = UILayoutPriorityDefaultLow;
  roomy.active = YES;
  [button.heightAnchor constraintEqualToConstant:48].active = YES;
  return button;
}

- (UIMenu*)importMenu {
  __weak LibraryController* weakSelf = self;
  return [UIMenu menuWithChildren:@[
    [UIAction actionWithTitle:@"Store" image:[UIImage systemImageNamed:@"bag"] identifier:nil
                      handler:^(UIAction*) { [weakSelf presentViewController:[StorePage new] animated:YES completion:nil]; }],
    [UIAction actionWithTitle:@"Choose Files" image:[UIImage systemImageNamed:@"folder"] identifier:nil
                      handler:^(UIAction*) { [weakSelf importFolder:NO]; }],
    [UIAction actionWithTitle:@"From a Network Drive" image:[UIImage systemImageNamed:@"externaldrive.badge.wifi"] identifier:nil
                      handler:^(UIAction*) { [weakSelf presentViewController:[DrivesPage new] animated:YES completion:nil]; }],
    [UIAction actionWithTitle:@"From a Computer" image:[UIImage systemImageNamed:@"laptopcomputer.and.iphone"] identifier:nil
                      handler:^(UIAction*) { [weakSelf presentViewController:[ComputerPage new] animated:YES completion:nil]; }],
    [UIAction actionWithTitle:@"From Another iPhone" image:[UIImage systemImageNamed:@"iphone.radiowaves.left.and.right"] identifier:nil
                      handler:^(UIAction*) { [weakSelf presentViewController:[ReceivePage new] animated:YES completion:nil]; }],
    [UIAction actionWithTitle:@"Downloads" image:[UIImage systemImageNamed:@"arrow.down.circle"] identifier:nil
                      handler:^(UIAction*) { [weakSelf presentViewController:[DownloadsPage new] animated:YES completion:nil]; }],
  ]];
}

- (void)viewDidLoad {
  [super viewDidLoad];
  // The first text laid out over several lines sets iOS's text engine up, which posts a change of the defaults and waits for
  // the main thread to hear it. On a thread that draws a title card, while the main thread sets its first label, neither
  // went on, and Xenith stood still as it opened. So it happens here, before any cover is read.
  NSMutableParagraphStyle* wrapped = [NSMutableParagraphStyle new];
  wrapped.lineBreakMode = NSLineBreakByWordWrapping;
  [@"Two words" boundingRectWithSize:CGSizeMake(40, CGFLOAT_MAX)
                             options:NSStringDrawingUsesLineFragmentOrigin
                          attributes:@{NSFontAttributeName : style::Display(30), NSParagraphStyleAttributeName : wrapped}
                             context:nil];
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  self.view.backgroundColor = UIColor.blackColor;
  __weak LibraryController* weakSelf = self;

  _backdrop = [[Backdrop alloc] initWithFrame:self.view.bounds];
  _backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

  _top = [UIView new];
  _top.translatesAutoresizingMaskIntoConstraints = NO;
  UIImageView* mark = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"mark.png"]];
  mark.translatesAutoresizingMaskIntoConstraints = NO;
  mark.contentMode = UIViewContentModeScaleAspectFit;
  mark.isAccessibilityElement = YES;
  mark.accessibilityLabel = @"Xenith";
  UIButton* import = [self roundButton:@"plus" label:@"Import a game" action:^{}];
  import.showsMenuAsPrimaryAction = YES;
  import.menu = [self importMenu];
  [_top addSubview:mark];
  _filter = Shelf(std::clamp<NSInteger>([NSUserDefaults.standardUserDefaults integerForKey:@"Shelf"], 0, ShelfCount - 1));
  _filterButton = style::Button(nil, nil, false, ^{});
  _filterButton.showsMenuAsPrimaryAction = YES;
  _orderButton = style::Button(nil, nil, false, ^{});
  _orderButton.showsMenuAsPrimaryAction = YES;
  _searchField = [UITextField new];
  _searchField.translatesAutoresizingMaskIntoConstraints = NO;
  _searchField.hidden = YES;
  _searchField.delegate = self;
  _searchField.font = style::Text(16);
  _searchField.textColor = UIColor.whiteColor;
  _searchField.tintColor = style::Accent();
  _searchField.backgroundColor = [UIColor colorWithWhite:0.12 alpha:0.92];
  _searchField.layer.cornerRadius = 24;
  _searchField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Search games"
      attributes:@{NSForegroundColorAttributeName : style::Quiet()}];
  _searchField.autocorrectionType = UITextAutocorrectionTypeNo;
  _searchField.returnKeyType = UIReturnKeySearch;
  _searchField.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 20, 48)];
  _searchField.leftViewMode = UITextFieldViewModeAlways;
  UIButton* closeSearch = [UIButton buttonWithType:UIButtonTypeClose
                                     primaryAction:[UIAction actionWithHandler:^(UIAction*) { [weakSelf endSearch]; }]];
  closeSearch.frame = CGRectMake(4, 9, 30, 30);
  closeSearch.accessibilityLabel = @"End search";
  _searchField.rightView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 43, 48)];
  [_searchField.rightView addSubview:closeSearch];
  _searchField.rightViewMode = UITextFieldViewModeAlways;
  [_searchField addAction:[UIAction actionWithHandler:^(UIAction*) { [weakSelf searchChanged]; }]
         forControlEvents:UIControlEventEditingChanged];
  [_top addSubview:_searchField];
  _importButton = import;
  _tabs = [ConsoleTabs new];
  _tabs.chosen = ^(const std::string& console) { [weakSelf showConsole:console]; };
  UIAction* reorder = [UIAction actionWithTitle:@"Reorder Tabs" image:[UIImage systemImageNamed:@"arrow.up.arrow.down"] identifier:nil
                                        handler:^(UIAction*) { [weakSelf presentViewController:[weakSelf orderPage] animated:YES completion:nil]; }];
  _tabs.menu = ^UIMenu*(const std::string& console) {
    if (const xenith::SmartShelf* smart = SmartOf(console)) {
      return [UIMenu menuWithTitle:Str(smart->about) children:@[
        [UIAction actionWithTitle:@"Remove Tab" image:[UIImage systemImageNamed:@"minus.circle"] identifier:nil handler:^(UIAction*) {
          xenith::SetSmartTab(smart->id, false);
          [weakSelf refresh];
        }], reorder ]];
    }
    NSString* name = CollectionOf(console);
    return name ? [UIMenu menuWithTitle:name children:[[weakSelf changesTo:name] arrayByAddingObject:reorder]] : [UIMenu menuWithChildren:@[ reorder ]];
  };
  _console = [NSUserDefaults.standardUserDefaults stringForKey:@"Console"].UTF8String ?: "";
  _settingsButton = [self roundButton:@"gearshape.fill" label:@"Settings" action:^{ [weakSelf showSettings]; }];
  UIButton* trophies = [self roundButton:@"trophy.fill" label:@"Achievements" action:^{ [weakSelf showTrophies]; }];
  UIButton* discord = [self roundButton:nil label:@"Discord" action:^{ xenith::OpenDiscord(); }];
  UIButtonConfiguration* look = discord.configuration;
  look.image = style::DiscordMark(22);
  discord.configuration = look;
  UIButton* github = [self roundButton:nil label:@"GitHub" action:^{ xenith::OpenGitHub(); }];
  look = github.configuration;
  look.image = style::GitHubMark(22);
  github.configuration = look;
  UIButton* discover = [self roundButton:@"sparkles" label:@"Discover" action:^{ [weakSelf showDiscover]; }];
  UIStackView* tools = [[UIStackView alloc] initWithArrangedSubviews:@[ discover, trophies, discord, github, _settingsButton, import ]];
  tools.translatesAutoresizingMaskIntoConstraints = NO;
  tools.spacing = 6;
  tools.distribution = UIStackViewDistributionFillEqually;
  _tools = tools;
  [_top addSubview:tools];

  _title = style::Label(style::Display(38), UIColor.whiteColor, 2);
  _title.adjustsFontSizeToFitWidth = YES;
  _title.minimumScaleFactor = 0.6;
  _title.accessibilityTraits |= UIAccessibilityTraitHeader;
  _line = style::Label(style::Text(15, UIFontWeightMedium), [UIColor colorWithWhite:1 alpha:0.78]);
  _buttons = [UIStackView new];
  _buttons.spacing = 12;
  _info = [[UIStackView alloc] initWithArrangedSubviews:@[ _title, _line, _buttons ]];
  _info.translatesAutoresizingMaskIntoConstraints = NO;
  _info.axis = UILayoutConstraintAxisVertical;
  _info.alignment = UIStackViewAlignmentLeading;
  _info.spacing = 5;
  [_info setCustomSpacing:16 afterView:_line];
  // Where a two-line title leaves too little height (an upright screen with a short top), the title's font shrinks;
  // the line under it and the buttons keep theirs.
  [_title setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh - 10 forAxis:UILayoutConstraintAxisVertical];
  [_line setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
  [_buttons setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];

  _shelfLayout = [UICollectionViewFlowLayout new];
  _shelfLayout.scrollDirection = UICollectionViewScrollDirectionHorizontal;
  _shelfLayout.minimumLineSpacing = 2;
  _shelf = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:_shelfLayout];
  _shelf.translatesAutoresizingMaskIntoConstraints = NO;
  _shelf.backgroundColor = UIColor.clearColor;
  _shelf.dataSource = self;
  _shelf.delegate = self;
  _shelf.showsHorizontalScrollIndicator = NO;
  _shelf.showsVerticalScrollIndicator = NO;
  _shelf.alwaysBounceHorizontal = YES;
  _shelf.clipsToBounds = NO;
  _shelf.decelerationRate = UIScrollViewDecelerationRateFast;
  _shelf.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  [_shelf registerClass:CoverCell.class forCellWithReuseIdentifier:@"cover"];

  _shelfFrame = [UIView new];
  _shelfFrame.translatesAutoresizingMaskIntoConstraints = NO;
  [_shelfFrame addSubview:_shelf];
  _shelfFade = [CAGradientLayer layer];
  _shelfFade.colors = Shades({0, 1});
  _rows = [[RowsView alloc] initWithFrame:_shelfFrame.bounds];
  _rows.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _rows.owner = self;
  _rows.hidden = YES;
  [_shelfFrame addSubview:_rows];
  _again = [GameLine new];
  _again.owner = self;
  _again.hidden = YES;
  _again.tapped = ^(NSInteger item) { [weakSelf playAgain:item]; };
  [_shelf registerClass:UICollectionReusableView.class forSupplementaryViewOfKind:UICollectionElementKindSectionHeader withReuseIdentifier:@"again"];

  _card = [ImportCard new];
  _card.translatesAutoresizingMaskIntoConstraints = NO;
  _card.hidden = YES;
  _card.stop = ^{ [weakSelf stopImport]; };
  _transfers = [TransferBar new];
  _transfers.translatesAutoresizingMaskIntoConstraints = NO;
  _transfers.alpha = 0;
  _transfers.neededChanged = ^{ [weakSelf showTransfers]; };
  [_transfers addAction:[UIAction actionWithHandler:^(UIAction*) {
    LibraryController* library = weakSelf;
    [library->_transfers seen];
    [library presentViewController:[DownloadsPage new] animated:YES completion:nil];
  }] forControlEvents:UIControlEventTouchUpInside];

  for (UIView* view in @[ _backdrop, _info, _shelfFrame, _top, _filterButton, _orderButton, _tabs, _transfers, _card ]) {
    [self.view addSubview:view];
  }
  UILayoutGuide* safe = self.view.safeAreaLayoutGuide;
  // Under the buttons at the top right, or floating at the foot of an upright screen's grid.
  _transfersBeside = @[
    [_transfers.trailingAnchor constraintEqualToAnchor:_top.trailingAnchor],
    [_transfers.topAnchor constraintEqualToAnchor:_top.bottomAnchor constant:12],
  ];
  _transfersBelow = @[
    [_transfers.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],  // as the grid: the camera is above it
    [_transfers.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8],
  ];
  NSLayoutConstraint* barWidth = [_transfers.widthAnchor constraintEqualToConstant:320];
  barWidth.priority = UILayoutPriorityDefaultHigh;
  [NSLayoutConstraint activateConstraints:_transfersBeside];
  [NSLayoutConstraint activateConstraints:@[
    barWidth, [_transfers.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-48],
    [_transfers.heightAnchor constraintEqualToConstant:56],
  ]];
  _shelfHeight = [_shelfFrame.heightAnchor constraintEqualToConstant:100];
  _shelfBottom = [_shelfFrame.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
  _infoWidth = [_info.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-48];
  // Next to the mark, or above the grid of an upright screen, whose top line has no room for it.
  _filterBeside = @[
    [_filterButton.leadingAnchor constraintEqualToAnchor:mark.trailingAnchor constant:10],
    [_filterButton.centerYAnchor constraintEqualToAnchor:_top.centerYAnchor],
    [tools.leadingAnchor constraintGreaterThanOrEqualToAnchor:_orderButton.trailingAnchor constant:8],  // the round buttons get narrower first
    [_info.bottomAnchor constraintEqualToAnchor:_shelfFrame.topAnchor constant:-22],
    [_tabs.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-15],
    [_tabs.bottomAnchor constraintEqualToAnchor:_shelfFrame.topAnchor constant:-22],
    [_tabs.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor multiplier:0.5],  // beside the game's title
    [_tabs.leadingAnchor constraintGreaterThanOrEqualToAnchor:_buttons.trailingAnchor constant:16],  // and its buttons: it scrolls
  ];
  _filterAbove = @[
    [_filterButton.leadingAnchor constraintEqualToAnchor:_info.leadingAnchor],
    [_filterButton.bottomAnchor constraintEqualToAnchor:_shelfFrame.topAnchor constant:-2],
    [_tabs.leadingAnchor constraintEqualToAnchor:_info.leadingAnchor constant:-9],
    [_tabs.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-6],
    [_tabs.bottomAnchor constraintEqualToAnchor:_filterButton.topAnchor constant:-8],
    [_info.bottomAnchor constraintEqualToAnchor:_tabs.topAnchor constant:-10],
  ];
  _tabsHeight = [_tabs.heightAnchor constraintEqualToConstant:0];
  _infoTopLimit = [_info.topAnchor constraintGreaterThanOrEqualToAnchor:_top.bottomAnchor constant:8];
  _infoTopLimit.priority = UILayoutPriorityRequired - 1;
  _gridOnly = [NSUserDefaults.standardUserDefaults boolForKey:@"UprightGridOnly"];
  for (UISwipeGestureRecognizerDirection direction : {UISwipeGestureRecognizerDirectionUp, UISwipeGestureRecognizerDirectionDown}) {
    UISwipeGestureRecognizer* swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
    swipe.direction = direction;
    swipe.delegate = self;
    [self.view addGestureRecognizer:swipe];
  }
  [NSLayoutConstraint activateConstraints:_filterBeside];
  NSLayoutConstraint* cardWidth = [_card.widthAnchor constraintEqualToConstant:440];
  cardWidth.priority = UILayoutPriorityDefaultHigh;
  [NSLayoutConstraint activateConstraints:@[
    [_top.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24],
    [_top.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-24],
    [_top.topAnchor constraintEqualToAnchor:safe.topAnchor constant:18],
    [_top.heightAnchor constraintEqualToConstant:48],
    [mark.leadingAnchor constraintEqualToAnchor:_top.leadingAnchor],
    [mark.centerYAnchor constraintEqualToAnchor:_top.centerYAnchor],
    [mark.widthAnchor constraintEqualToConstant:52],
    [mark.heightAnchor constraintEqualToConstant:52],
    _tabsHeight,
    [_filterButton.heightAnchor constraintEqualToConstant:38],
    [_orderButton.heightAnchor constraintEqualToConstant:38],
    [_orderButton.leadingAnchor constraintEqualToAnchor:_filterButton.trailingAnchor constant:8],
    [_orderButton.centerYAnchor constraintEqualToAnchor:_filterButton.centerYAnchor],
    [_searchField.leadingAnchor constraintEqualToAnchor:mark.trailingAnchor constant:8],
    [_searchField.trailingAnchor constraintEqualToAnchor:_top.trailingAnchor],
    [_searchField.centerYAnchor constraintEqualToAnchor:_top.centerYAnchor],
    [_searchField.heightAnchor constraintEqualToConstant:48],
    [tools.trailingAnchor constraintEqualToAnchor:_top.trailingAnchor],
    [tools.centerYAnchor constraintEqualToAnchor:_top.centerYAnchor],
    [tools.leadingAnchor constraintGreaterThanOrEqualToAnchor:mark.trailingAnchor constant:4],
    [_info.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24],
    _infoWidth,
    _infoTopLimit,
    [_shelfFrame.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
    [_shelfFrame.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor], _shelfBottom, _shelfHeight,
    [_shelf.leadingAnchor constraintEqualToAnchor:_shelfFrame.leadingAnchor],
    [_shelf.trailingAnchor constraintEqualToAnchor:_shelfFrame.trailingAnchor],
    [_shelf.topAnchor constraintEqualToAnchor:_shelfFrame.topAnchor],
    [_shelf.bottomAnchor constraintEqualToAnchor:_shelfFrame.bottomAnchor],
    [_card.centerXAnchor constraintEqualToAnchor:_top.centerXAnchor],
    [_card.topAnchor constraintEqualToAnchor:_top.topAnchor constant:-6],
    [_card.widthAnchor constraintLessThanOrEqualToAnchor:_top.widthAnchor], cardWidth,
  ]];

  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification*) {
    LibraryController* library = weakSelf;
    if (library && !library.view.window.hidden) {
      [library refresh];
      xenith::ReopenLinkedFolder();  // its drive may have come or gone
      [library syncSaves];
      [library offerDroppedFiles];
    }
  }];
  [center addObserverForName:ImportFilesRequested object:nil queue:nil usingBlock:^(NSNotification* note) {
    NSArray<NSURL*>* files = note.object;
    [weakSelf dismissViewControllerAnimated:YES completion:^{ [weakSelf importOpened:files]; }];
  }];
  [center addObserverForName:xenith::UpdateLookedFor object:nil queue:nil usingBlock:^(NSNotification*) { [weakSelf tellOfUpdate]; }];
  [center addObserverForName:xenith::LaunchRequested object:nil queue:nil usingBlock:^(NSNotification*) { [weakSelf takeRequests]; }];
  [center addObserverForName:xenith::LinkedFolderChanged object:nil queue:nil usingBlock:^(NSNotification*) {
    LibraryController* library = weakSelf;
    if (library && !library->_next) {
      [library refresh];
    }
  }];
  [center addObserverForName:xenith::SwitchGamesChanged object:nil queue:nil usingBlock:^(NSNotification* note) {
    LibraryController* library = weakSelf;
    if (library && !library->_next) {
      for (NSString* game in (NSSet<NSString*>*)note.object) {
        ForgetCover(game);  // it has another picture
      }
      [library refresh];
    }
  }];
  [center addObserverForName:xenith::CoverChanged object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification* note) {
    LibraryController* library = weakSelf;
    if (library) {
      ForgetCover(note.object);
      [library->_backdrop forget];
      [library refresh];
    }
  }];
  [center addObserverForName:xenith::BehindChanged object:nil queue:nil usingBlock:^(NSNotification*) {
    LibraryController* library = weakSelf;
    if (library) {
      [library->_backdrop forget];
      [library->_backdrop showGame:[library selectedGame]];
    }
  }];
  [center addObserverForName:xenith::LastPictureChanged object:nil queue:nil usingBlock:^(NSNotification*) {
    LibraryController* library = weakSelf;
    if (library && !library->_next) {
      [library->_rows refreshCards];
      [library showAgain];
      if (xenith::WhatIsBehind() == xenith::Behind::Picture) {
        [library->_backdrop forget];
        [library->_backdrop showGame:[library selectedGame]];
      }
    }
  }];
  [center addObserverForName:xenith::EmulatorGamesChanged object:nil queue:nil usingBlock:^(NSNotification*) {
    LibraryController* library = weakSelf;
    if (library && !library->_next) {
      for (const Game* game : xenith::EmulatedGames()) {
        [Covers() removeObjectForKey:Str(game->id)];  // its art may have come
      }
      [library->_backdrop forget];
      [library refresh];
    }
  }];
  xenith::SetEmulatorEvents({
      .starts = [weakSelf](const Game& game) { [weakSelf switchGameStarts:game]; },
      .ended = [weakSelf](const Game& game) {
        [weakSelf gameEnded:game problem:""];
        [weakSelf offerJITSetup];
      },
      .attention = [weakSelf](const Game* game, NSString* text) { [weakSelf switchGame:game says:text]; },
  });
  xenith::SetSwitchEvents({
      .starts = [weakSelf](const Game& game) { [weakSelf switchGameStarts:game]; },
      .ended = [weakSelf](const Game& game) { [weakSelf gameEnded:game problem:""]; },
      .attention = [weakSelf](const Game* game, NSString* text) { [weakSelf switchGame:game says:text]; },
  });
  [center addObserverForName:CopyInstallFilesRequested object:nil queue:nil usingBlock:^(NSNotification* note) {
    LibraryController* library = weakSelf;
    [library dismissViewControllerAnimated:YES completion:nil];
    [library importURLs:note.object];
  }];
  [center addObserverForName:UIWindowDidBecomeVisibleNotification object:nil queue:nil usingBlock:^(NSNotification* note) {
    [weakSelf windowAppeared:note.object];
  }];

  _aim = -1;
  _controller = [ControllerInput new];
  _controller.pressed = ^(PadButton button) { [weakSelf press:button]; };
  _controller.connectionChanged = ^{ [weakSelf controllerChanged]; };

  [self refresh];
  [self controllerChanged];
  [self readTestScript];
}

#pragma mark Controller

- (void)controllerChanged {
  UIButtonConfiguration* look = _importButton.configuration;
  look.image = [UIImage systemImageNamed:[ControllerInput symbolFor:PadX] ?: @"plus"];
  _importButton.configuration = look;
  look = _settingsButton.configuration;
  look.image = [UIImage systemImageNamed:[ControllerInput symbolFor:PadMenu] ?: @"gearshape.fill"];
  _settingsButton.configuration = look;
  [self showSelected];
  [self showFilter];
  [_rows showHints];
  for (UIViewController* page = self.presentedViewController; page; page = page.presentedViewController) {
    if ([page conformsToProtocol:@protocol(ControllerPage)]) {
      [(id<ControllerPage>)page showFocus];
    }
  }
}

- (void)press:(PadButton)button {
  if (button == PadLeave) {
    if (AppIsOpen()) {
      xenith::Log("left with the controller");
      CloseApp();
    }
    return;
  }
  if (_next || AppIsOpen() || xenith::SwitchMenuIsOpen() || xenith::EmulatorPageIsOpen()) {  // the Switch pages read the controller themselves
    return;
  }
  UIViewController* top = self;
  while (top.presentedViewController) {
    top = top.presentedViewController;
  }
  if (top.beingPresented || top.beingDismissed) {
    return;
  }
  if ([top isKindOfClass:UIAlertController.class]) {
    AnswerWithController((UIAlertController*)top, button);
  } else if ([top conformsToProtocol:@protocol(ControllerPage)]) {
    [(id<ControllerPage>)top press:button];
  } else if (top != self) {
    if (button == PadB) {  // the file browser, which takes touch only
      [top dismissViewControllerAnimated:YES completion:nil];
    }
  } else {
    [self pressOnShelf:button];
  }
}

- (void)pressOnShelf:(PadButton)button {
  const NSInteger count = NSInteger(_games.size());
  if (button == PadNext) {
    [self showShelf:Shelf((_filter + 1) % ShelfCount)];
    return;
  }
  if (button == PadPrevious) {
    [self sortBy:xenith::Order((int(xenith::LibraryOrder()) + 1) % 3)];
    return;
  }
  if (_rowsOn && [_rows selected] && button != PadX && button != PadMenu) {
    [_rows press:button];
    return;
  }
  if (_rowsOn && _rows.pageOpen && (button == PadB || button == PadTabNext || button == PadTabPrevious)) {  // a page the filter left empty
    [_rows press:button];
    return;
  }
  if (_onAgain && button != PadX && button != PadMenu) {
    [self pressAgain:button];
    return;
  }
  if ((button == PadTabNext || button == PadTabPrevious) && _searchField.hidden && !_rowsOn) {
    [self nextConsole:button == PadTabNext ? 1 : -1];
    return;
  }
  if (button == PadB && !_searchField.hidden) {
    [self endSearch];
    return;
  }
  if (count == 0 && !(_rowsOn && [_rows selected])) {
    if (button == PadMenu) {
      [self showSettings];
    } else if (button == PadX) {
      [self importFolder:NO];
    } else if (button == PadA) {
      [self showShelf:ShelfAll];
    }
    return;
  }
  const NSInteger at = _aim >= 0 ? _aim : _selected;
  const Game& game = _rowsOn ? *[_rows selected] : *_games[size_t(at)];
  switch (button) {
    case PadUp:
    case PadDown:
      if (button == PadUp && !_again.hidden && (!_grid || at < _columns)) {  // Continue is above the first covers
        [self stepOntoAgain:YES];
        break;
      }
      if (!_grid) {
        break;
      }
      [[fallthrough]];
    case PadLeft:
    case PadRight: {
      const NSInteger by = button == PadRight ? 1 : button == PadLeft ? -1 : button == PadDown ? _columns : -_columns;
      // Up from the first row stays; down reaches the last game even when the row below is shorter.
      const NSInteger next = at + by < 0 ? (by == -1 ? 0 : at)
          : at + by < count ? at + by : at / _columns < (count - 1) / _columns ? count - 1 : at;
      if (next != at) {
        [[UISelectionFeedbackGenerator new] selectionChanged];
        [self selectGame:_games[size_t(next)] animated:YES];
      }
      break;
    }
    case PadA:
      if (Ready(game)) {
        [self play:game];
      } else {
        [self showDetails:game];
      }
      break;
    case PadY:
      [self showDetails:game];
      break;
    case PadX:
      [self importFolder:NO];
      break;
    case PadMenu:
      [self showSettings];
      break;
    default:
      break;
  }
}

- (void)scrollViewDidEndScrollingAnimation:(UIScrollView*)scroll {
  if (_aim >= 0 && std::abs(scroll.contentOffset.x - [self offsetFor:_aim].x) < 1) {
    _aim = -1;
  }
}
- (void)scrollViewWillBeginDragging:(UIScrollView*)scroll {
  _aim = -1;
  _dragStartY = scroll.contentOffset.y;
  if (_onAgain) {
    [self stepOntoAgain:NO];
  }
}

// Once, and not in the way of a test.
- (BOOL)welcomes {
  NSArray<NSString*>* arguments = NSProcessInfo.processInfo.arguments;
#if XENITH_PREVIEW
  return !xenith::WelcomeSeen() && [arguments containsObject:@"--welcome"];
#else
  return !xenith::WelcomeSeen() && ![arguments containsObject:@"--run"];
#endif
}

- (void)showWelcome {
  __weak LibraryController* weakSelf = self;
  [self presentViewController:[[WelcomePage alloc] initWithImport:^{ [weakSelf importFolder:NO]; }] animated:YES completion:nil];
}

// Once for each new version, and only over the bare library.
- (void)tellOfUpdate {
  if (_next || _importing || self.presentedViewController || !self.view.window || self.view.window.hidden || xenith::GameIsRunning() ||
      AppIsOpen() || [NSProcessInfo.processInfo.arguments containsObject:@"--run"] || !xenith::TakeUpdateNews()) {
    return;
  }
  __weak LibraryController* weakSelf = self;
  Ask(self, [NSString stringWithFormat:@"Xenith %@ Is Out", xenith::NewVersion()->version], @"Your games and saves stay when you update.", @"See What’s New",
      @"Not Now", false, ^{ [weakSelf presentViewController:[UpdatePage new] animated:YES completion:nil]; });
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    xenith::ReopenLinkedFolder();
    if (const Game* game = xenith::TakeCrashedGame()) {
      xenith::SavesMayHaveChanged(*game);
      [self offerLogOf:*game title:[NSString stringWithFormat:@"%@ closed unexpectedly", Str(game->title)]
                  text:@"The game ended by itself the last time you played."];
    } else if ([self welcomes]) {
      [self showWelcome];
    }
  });
  [self offerDroppedFiles];
  [self takeRequests];
  xenith::LookForUpdate(false);
  [self tellOfUpdate];
  [self nextTestStep];
}

// Lying, the selected cover stands at the left margin, so the last one needs room to get there too.
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  const CGSize room = self.view.bounds.size;
  const bool upright = room.height > room.width;
  const UIEdgeInsets safe = self.view.safeAreaInsets;
  if (_filterAbove.firstObject.active != upright) {
    [NSLayoutConstraint deactivateConstraints:upright ? _filterBeside : _filterAbove];
    [NSLayoutConstraint activateConstraints:upright ? _filterAbove : _filterBeside];
    [self controllerChanged];
  }
  if (const bool below = upright || (_rowsOn && _rows.fills); _transfersBelow.firstObject.active != below) {
    [NSLayoutConstraint deactivateConstraints:below ? _transfersBeside : _transfersBelow];
    [NSLayoutConstraint activateConstraints:below ? _transfersBelow : _transfersBeside];
  }
  _title.numberOfLines = _rowsOn && !upright && room.height < 500 ? 1 : 2;  // a phone lying has no room for two over the rows
  if (_rowsOn) {
    [self placeRows:upright];
    return;
  }
  _infoWidth.constant = upright ? -48 : -room.width * 0.34;
  const CGFloat margin = (upright ? 0 : safe.left) + 24;  // the camera is above the grid
  const CGFloat side = upright
      ? std::floor((room.width - 2 * margin - (_columns - 1) * kGap) / _columns)
      : std::round(std::clamp(room.height * 0.235, 84.0, 150.0));
  // Upright the grid takes the lower half, or, swiped up, everything below the top line, the tabs and the
  // filter, which stay over it.
  const bool atTop = !_againSeen || (_grid && _shelf.contentOffset.y <= 1);  // read here: laying out below comes back in here
  const bool full = upright && _gridOnly && !(xenith::HomeInRows() && ![self selectedGame]);  // or nothing says why it is empty
  const CGFloat above = safe.top + 18 + 48 + 8 + _tabsHeight.constant + 8 + 38 + 2;
  const CGFloat height = upright ? std::round(full ? room.height - above : room.height / 2) : side;
  _info.alpha = full ? 0 : 1;
  _backdrop.alpha = full ? 0.3 : 1;
  const UIEdgeInsets insets = upright ? UIEdgeInsetsMake(kFade, margin, safe.bottom + 16, margin)
                                      : UIEdgeInsetsMake(0, margin, 0, std::max(margin, room.width - margin - side));
  const CGSize header = CGSizeMake(0, upright && !_again.hidden ? kFade + [GameLine heightFor:kAgainSide] : 0);
  _shelfBottom.constant = upright ? 0 : -safe.bottom - 6;
  if (_shelfLayout.itemSize.width != side || _shelfHeight.constant != height || _grid != upright ||
      !UIEdgeInsetsEqualToEdgeInsets(_shelfLayout.sectionInset, insets) || !CGSizeEqualToSize(_shelfLayout.headerReferenceSize, header)) {
    _grid = upright;
    _shelfLayout.headerReferenceSize = header;
    _shelfHeight.constant = height;
    _shelfLayout.scrollDirection = upright ? UICollectionViewScrollDirectionVertical : UICollectionViewScrollDirectionHorizontal;
    _shelfLayout.minimumLineSpacing = upright ? kGap : 2;
    _shelfLayout.minimumInteritemSpacing = upright ? kGap : 0;
    _shelfLayout.itemSize = CGSizeMake(side, side);
    _shelfLayout.sectionInset = insets;
    _shelf.alwaysBounceHorizontal = !upright;
    _shelf.alwaysBounceVertical = upright;
    _shelf.decelerationRate = upright ? UIScrollViewDecelerationRateNormal : UIScrollViewDecelerationRateFast;
    _aim = -1;
    [self.view layoutIfNeeded];
    [_shelf layoutIfNeeded];
    // Continue is above the first row: seen when it comes, wherever the selected game is.
    [_shelf setContentOffset:header.height > 0 && atTop ? CGPointZero : [self offsetFor:_selected] animated:NO];
    [self updateFocus];
  }
  _againSeen = !_again.hidden && (upright ? header.height > 0 : _againSeen);
  [CATransaction begin];
  CATransaction.disableActions = YES;
  _shelfFade.frame = CGRectMake(0, 0, room.width, height);
  _shelfFade.locations = @[ @0, @(kFade / std::max<CGFloat>(height, 1)) ];
  _shelfFrame.layer.mask = upright ? _shelfFade : nil;
  [CATransaction commit];
  [self showTransfers];
  [self placeAgain:upright];
}

// The rows take the shelf's place: under the game's title, or, swiped up and with a row's page open, everything below
// the top line.
- (void)placeRows:(bool)upright {
  const CGSize room = self.view.bounds.size;
  const UIEdgeInsets safe = self.view.safeAreaInsets;
  const bool full = _rows.fills && [self selectedGame];  // with nothing to show, the title says why
  const CGFloat side = std::round(std::clamp(std::min(room.width, room.height) * 0.27, 96.0, 150.0));
  const CGFloat above = safe.top + 18 + 48 + 8 + (upright ? 8 + 38 + 2 : 0);
  // Lying on a phone one row and the title of the next, on a larger screen half of it.
  const CGFloat one = kFade + [GameLine heightFor:side] + 16 + std::max(16.0, safe.bottom);
  const CGFloat height = std::round(full ? room.height - above : std::max(one, room.height / 2 - (upright ? 0 : 24)));
  _infoWidth.constant = upright ? -48 : -room.width * 0.34;
  _info.alpha = full ? 0 : 1;
  _backdrop.alpha = full ? 0.3 : 1;
  _shelfBottom.constant = 0;
  if (_shelfHeight.constant != height) {
    _shelfHeight.constant = height;
    [self.view layoutIfNeeded];
  }
  _grid = upright;
  _rows.reach = room.height - above;
  const CGFloat under = _transfers.needed && _top.alpha > 0 && (upright || full) ? 68 : 0;
  [_rows placeWithSide:side left:(upright ? 0 : safe.left) + 24 right:(upright ? 0 : safe.right) + 24 bottom:safe.bottom + 16 + under
               columns:upright ? _columns : 0];
  [CATransaction begin];
  CATransaction.disableActions = YES;
  _shelfFade.frame = CGRectMake(0, 0, room.width, height);
  _shelfFade.locations = @[ @0, @(8 / std::max<CGFloat>(height, 1)) ];
  _shelfFrame.layer.mask = _shelfFade;
  [CATransaction commit];
  [self showTransfers];
}

// Where the covers have to be for this one to be the selected one. In the grid only as far as it
// takes to see its whole row.
- (CGPoint)offsetFor:(NSInteger)item {
  if (!_grid) {
    return CGPointMake(CGFloat(item) * [self step], 0);
  }
  const CGFloat side = _shelfLayout.itemSize.height, room = CGRectGetHeight(_shelf.bounds) - _shelf.contentInset.bottom;
  const UIEdgeInsets insets = _shelfLayout.sectionInset;
  const CGFloat rows = CGFloat((NSInteger(_games.size()) + _columns - 1) / _columns);
  const CGFloat header = _shelfLayout.headerReferenceSize.height;
  const CGFloat end = std::max(0.0, header + insets.top + rows * side + (rows - 1) * kGap + insets.bottom - room);
  const CGFloat y = CGFloat(item / _columns) * (side + kGap) + (item < _columns ? 0 : header);  // scrolled so far, the row is the first
  const CGFloat lowest = y + header + insets.top + side + insets.bottom - room;
  return CGPointMake(0, std::clamp(std::clamp(_shelf.contentOffset.y, std::min(lowest, y), y), 0.0, end));
}

- (void)setGridOnly:(BOOL)on {
  if (_gridOnly == on) {
    return;
  }
  _gridOnly = on;
  [NSUserDefaults.standardUserDefaults setBool:on forKey:@"UprightGridOnly"];
  [[UIImpactFeedbackGenerator feedbackGeneratorWithStyle:UIImpactFeedbackStyleLight forView:self.view] impactOccurred];
  [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0
                      options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                   animations:^{
                     [self.view setNeedsLayout];
                     [self.view layoutIfNeeded];
                   } completion:nil];
}

// Upright, a swipe over the art: up for the grid alone, down for the art again.
- (void)swiped:(UISwipeGestureRecognizer*)swipe {
  const CGSize room = self.view.bounds.size;
  if (_rowsOn) {
    [_rows setFull:swipe.direction == UISwipeGestureRecognizerDirectionUp];
  } else if (room.height > room.width) {
    [self setGridOnly:swipe.direction == UISwipeGestureRecognizerDirectionUp];
  }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer*)recognizer shouldReceiveTouch:(UITouch*)touch {
  UIView* view = touch.view;
  return !([view isDescendantOfView:_shelf] || [view isDescendantOfView:_rows] || [view isDescendantOfView:_again] || [view isDescendantOfView:_tabs] || [view isKindOfClass:UIControl.class] ||
           !_card.hidden || !_searchField.hidden);
}

- (CGFloat)step {
  return _shelfLayout.itemSize.width + _shelfLayout.minimumLineSpacing;
}

- (const Game*)selectedGame {
  if (_rowsOn) {
    return [_rows selected];
  }
  if (_onAgain) {
    return _againRow.games[size_t(_againItem)];
  }
  return _selected < NSInteger(_games.size()) ? _games[size_t(_selected)] : nullptr;
}

- (void)refresh {
  const Game* before = [self selectedGame];
  [_backdrop setMoving:xenith::MovingArt()];
  if (_columns != xenith::CoversPerRow()) {
    _columns = xenith::CoversPerRow();
    [self.view setNeedsLayout];
  }
  struct Place {
    const Game* game;
    bool ready;
    double played;
  };
  std::vector<Place> places;
  const std::vector<Console> consoles = Consoles();
  if (std::ranges::none_of(consoles, [&](const Console& console) { return console.id == _console; })) {
    _console.clear();
  }
  const bool rows = xenith::HomeInRows() && _searchField.hidden;
  if (rows != _rowsOn) {
    _rowsOn = rows;
    _shelf.hidden = rows;
    _rows.hidden = !rows;
    _onAgain = NO;
    [_shelfLayout invalidateLayout];
    [self.view setNeedsLayout];
  }
  const bool tabs = consoles.size() > 2 && _searchField.hidden && !rows;  // a search looks everywhere
  [_tabs showConsoles:tabs ? consoles : std::vector<Console>() selected:_console];
  _tabs.hidden = !tabs;
  _tabsHeight.constant = tabs ? 40 : 0;
  NSString* collection = CollectionOf(_console);
  const xenith::SmartShelf* smart = SmartOf(_console);
  std::set<std::string> on_smart;
  if (smart) {
    const auto facts = xenith::LibraryFacts();
    for (const xenith::Facts* one : xenith::ShelfGames(smart->id, facts, NSDate.date.timeIntervalSince1970)) {
      on_smart.insert(one->id);
    }
    [self measure];
  }
  NSString* wanted = _searchField.hidden ? @"" : [_searchField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  for (const Game* entry : Entries()) {
    const Game& game = *entry;
    const bool ready = Ready(game);
    const bool shown = !_searchField.hidden
        ? wanted.length == 0 || [Str(game.title) rangeOfString:wanted options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location != NSNotFound
        : (rows ? true : collection ? xenith::InCollection(collection, game)
           : smart ? on_smart.contains(game.id)
           : _console == kFavouritesTab ? IsFavourite(game)
           : _console.empty() ? !xenith::IsAddAppTile(game) : game.console == _console) &&
              [&] {
                switch (_filter) {
                  case ShelfInstalled: return ready || Offline(game);
                  case ShelfFavourites: return IsFavourite(game);
                  case ShelfUnplayed: return (ready || Offline(game)) && game.app.empty() && game.setup.empty() && xenith::PlayTime(game) < 60;
                  case ShelfShort: return IsForShortSessions(game);
                  default: return true;
                }
              }();
    if (shown) {
      places.push_back({&game, ready, xenith::LastPlayed(game).timeIntervalSince1970});
    }
  }
  std::ranges::stable_sort(places, std::greater{}, [](const Place& place) { return std::pair(place.ready, place.played); });
  if (xenith::LibraryOrder() == xenith::Order::PlayTime) {
    std::ranges::stable_sort(places, std::greater{}, [](const Place& place) { return xenith::PlayTime(*place.game); });
  } else if (xenith::LibraryOrder() == xenith::Order::Name) {
    std::ranges::stable_sort(places, [](const Place& a, const Place& b) {
      const auto name = [](const Place& place) {
        NSString* title = Str(place.game->title);
        return [title hasPrefix:@"The "] ? [title substringFromIndex:4] : title;
      };
      return [name(a) localizedStandardCompare:name(b)] == NSOrderedAscending;
    });
  }
  // Whatever the order, games with their data come first and the ones still waiting for it after them,
  // so the two never mix. A game in the linked folder while its drive is away counts as having its data.
  std::ranges::stable_partition(places, [](const Place& place) { return place.ready || Offline(*place.game); });
  std::ranges::stable_partition(places, [](const Place& place) {  // import tiles and Add App first
    return !place.game->setup.empty() || xenith::IsAddAppTile(*place.game);
  });
  _games.clear();
  for (const Place& place : places) {
    _games.push_back(place.game);
  }
  std::vector<const Game*> again;  // for Continue: what can be played now
  if (rows || (xenith::ContinueInTabs() && _console.empty() && _searchField.hidden)) {
    for (const Place& place : places) {
      if (place.ready) {
        again.push_back(place.game);
      }
    }
    for (const Game& native : xenith::Games()) {  // a port that was played with the emulator
      if (_filter == ShelfAll && xenith::LastPlayed(Game{.id = "emu-" + native.id})) {
        if (const Game* version = xenith::EmulatedVersion(native); version && Ready(native)) {
          again.push_back(version);
        }
      }
    }
  }
  if ((rows || (xenith::ContinueInTabs() && _console.empty() && _searchField.hidden)) && _filter == ShelfAll) {
    const auto cloud = xenith::CloudGames();  // only here: the shelf has their services
    again.insert(again.end(), cloud.begin(), cloud.end());
  }
  [self continueWith:xenith::GamesToContinue(again) consoles:consoles];
  if (rows) {
    [self fillRows:consoles];
    [self offerPlayable];
    return;
  }
  const auto at = std::find(_games.begin(), _games.end(), before);
  const NSInteger was = _selected;
  _selected = at == _games.end() ? 0 : at - _games.begin();
  [_shelf reloadData];
  [_shelf layoutIfNeeded];
  // A refresh with the selected game where it was (a cover that came late, which happens while the
  // grid is scrolled to covers not seen before) leaves the shelf where the player has it: the grid
  // may be scrolled away from the selected game, and a fling is not stopped.
  const bool moving = _shelf.tracking || _shelf.dragging || _shelf.decelerating;
  if ((_grid || moving) && _selected == was && at != _games.end()) {
    const CGSize content = _shelf.collectionViewLayout.collectionViewContentSize, room = _shelf.bounds.size;
    const CGPoint kept = _shelf.contentOffset;
    const CGPoint fits = CGPointMake(std::clamp(kept.x, 0.0, std::max(0.0, content.width - room.width)),
                                     std::clamp(kept.y, 0.0, std::max(0.0, content.height - room.height)));
    if (!moving && !CGPointEqualToPoint(fits, kept)) {
      [_shelf setContentOffset:fits animated:NO];
    }
  } else if (!_grid || _again.hidden || _shelf.contentOffset.y > 1 || at == _games.end()) {
    [_shelf setContentOffset:[self offsetFor:_selected] animated:NO];
  }  // else Continue stays in sight while games come in above the selected one, as they do after the start
  [self updateFocus];
  [self showSelected];
  [self showFilter];
  [self offerPlayable];
}

// To Spotlight and Siri; and the pages over the library show the games as they are now.
- (void)offerPlayable {
  std::vector<const Game*> playable;
  for (const Game* entry : Entries()) {
    if (entry->app.empty() && entry->setup.empty() && entry->launch.empty() && entry->shortcut.empty() && Ready(*entry)) {
      playable.push_back(entry);
    }
  }
  xenith::OfferGames(playable);
  const auto cloud = xenith::CloudGames();
  playable.insert(playable.end(), cloud.begin(), cloud.end());
  xenith::FeedWidgets(xenith::GamesToContinue(playable));
  for (UIViewController* page = self.presentedViewController; page; page = page.presentedViewController) {
    if ([page isKindOfClass:DetailController.class] || [page isKindOfClass:StoragePage.class] || [page isKindOfClass:DiscoverPage.class] ||
        [page isKindOfClass:SmartPage.class] || [page isKindOfClass:SendPage.class]) {
      [(id<ControllerPage>)page reload];
    }
  }
}

#pragma mark Rows and Continue

- (void)continueWith:(const std::vector<const Game*>&)games consoles:(const std::vector<Console>&)consoles {
  const std::string was = _onAgain ? _againRow.games[size_t(_againItem)]->id : "";
  _againRow = {.id = xenith::kContinueRow, .name = @"Continue", .games = games};
  for (const Game* game : games) {
    const auto at = std::ranges::find(consoles, game->console, &Console::id);
    _againRow.consoles.push_back(!xenith::IsCloudGame(*game) && at != consoles.end() ? at->name.UTF8String : game->console_name);
  }
  const bool shown = !_rowsOn && !games.empty();
  if (_onAgain) {
    const auto at = std::ranges::find(games, was, &Game::id);
    _onAgain = shown && at != games.end();
    _againItem = _onAgain ? at - games.begin() : 0;
  }
  if (_again.hidden == shown) {
    _again.hidden = !shown;
    [self.view setNeedsLayout];
  }
  [self showAgain];
}

- (void)showAgain {
  if (_again.hidden || _again.bounds.size.width <= 0) {
    return;
  }
  const CGFloat left = _grid ? 24 : 0;
  _again.focus = _onAgain ? _againItem : -1;
  [_again showRow:_againRow side:CGRectGetHeight(_again.bounds) - [GameLine heightFor:0] left:left right:left place:_again.place];
}

// Upright Continue scrolls with the grid, above its first covers. Lying it stands over the tabs, beside the game's title,
// as large as the room there; a phone has none for it while the bar of a download is there too.
- (void)placeAgain:(bool)upright {
  if (_again.hidden) {
    return;
  }
  if (upright) {
    _again.alpha = 1;
    if (_again.superview == self.view) {  // else it is in the grid's header already
      [_again removeFromSuperview];
      [_shelf reloadData];
    }
    return;
  }
  if (_again.superview != self.view) {
    _again.autoresizingMask = UIViewAutoresizingNone;
    [self.view insertSubview:_again belowSubview:_top];
  }
  const UIEdgeInsets safe = self.view.safeAreaInsets;
  const CGSize room = self.view.bounds.size;
  const bool bar = _transfers.needed && _top.alpha > 0;
  const CGFloat top = CGRectGetMaxY(_top.frame) + (bar ? 12 + 56 : 0) + 8;
  const CGFloat end = CGRectGetMinY(_shelfFrame.frame) - 22 - _tabsHeight.constant - 6;
  const CGFloat side = std::min<CGFloat>(150, end - top - [GameLine heightFor:0]);
  const CGFloat wide = std::round((room.width - safe.left - safe.right) * 0.5);
  _again.alpha = side < 52 || _top.alpha == 0 ? 0 : 1;
  _infoWidth.constant = -(wide + 24 + 24 + 20);  // the game's title stays beside it
  const CGFloat height = [GameLine heightFor:std::max<CGFloat>(side, 52)];
  const CGRect frame = CGRectMake(room.width - safe.right - 24 - wide, end - height, wide, height);
  _again.clipsToBounds = YES;
  if (!CGRectEqualToRect(_again.frame, frame)) {
    _again.frame = frame;
    [self showAgain];
  }
}

- (UICollectionReusableView*)collectionView:(UICollectionView*)view viewForSupplementaryElementOfKind:(NSString*)kind
                                atIndexPath:(NSIndexPath*)path {
  UICollectionReusableView* header = [view dequeueReusableSupplementaryViewOfKind:kind withReuseIdentifier:@"again" forIndexPath:path];
  if (!_again.hidden && _grid) {
    _again.clipsToBounds = NO;
    _again.frame = CGRectMake(0, kFade, view.bounds.size.width, [GameLine heightFor:kAgainSide]);
    _again.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:_again];
    [self showAgain];
  }
  return header;
}

- (void)playAgain:(NSInteger)item {
  if (size_t(item) < _againRow.games.size()) {
    [self rowsPlay:*_againRow.games[size_t(item)]];
  }
}

- (void)stepOntoAgain:(BOOL)on {
  _onAgain = on;
  _againItem = on ? [_again firstInView] : 0;
  [[UISelectionFeedbackGenerator new] selectionChanged];
  [self moveAgain];
  if (_grid) {
    [_shelf setContentOffset:CGPointZero animated:YES];
  }
}

- (void)moveAgain {
  _again.focus = _onAgain ? _againItem : -1;
  if (_onAgain) {
    [_again reveal:_againItem animated:YES];
  }
  [self updateFocus];
  [UIView transitionWithView:_info duration:0.22 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                  animations:^{ [self showSelected]; } completion:nil];
}

- (void)pressAgain:(PadButton)button {
  const Game& game = *_againRow.games[size_t(_againItem)];
  if (button == PadLeft || button == PadRight) {
    const NSInteger next = std::clamp<NSInteger>(_againItem + (button == PadRight ? 1 : -1), 0, NSInteger(_againRow.games.size()) - 1);
    if (next != _againItem) {
      _againItem = next;
      [[UISelectionFeedbackGenerator new] selectionChanged];
      [self moveAgain];
    }
  } else if (button == PadDown || button == PadB) {
    [self stepOntoAgain:NO];
  } else if (button == PadA) {
    [self rowsPlay:game];
  } else if (button == PadY) {
    [self showDetails:game];
  } else if (button == PadTabNext || button == PadTabPrevious) {
    [self stepOntoAgain:NO];
    [self nextConsole:button == PadTabNext ? 1 : -1];
  }
}

// The rows in the order of the tabs; `_games` has every game that passes the filter, sorted.
- (void)fillRows:(const std::vector<Console>&)consoles {
  std::vector<xenith::GameRow> rows;
  if (!_againRow.games.empty()) {
    rows.push_back(_againRow);
  }
  std::vector<xenith::Facts> facts;
  const std::set<std::string> favourites = [] {
    std::set<std::string> all;
    for (NSString* game in [NSUserDefaults.standardUserDefaults stringArrayForKey:kFavourites]) {
      all.insert(game.UTF8String);
    }
    return all;
  }();
  for (const Console& console : consoles) {
    if (console.id.empty()) {
      continue;  // All: every game is in a row below
    }
    NSString* collection = CollectionOf(console.id);
    const xenith::SmartShelf* smart = SmartOf(console.id);
    const bool listed = collection || smart || console.id == kFavouritesTab;
    std::set<std::string> in = collection ? xenith::GamesIn(collection) : listed && !smart ? favourites : std::set<std::string>();
    if (smart) {
      facts = facts.empty() ? xenith::LibraryFacts() : std::move(facts);
      for (const xenith::Facts* one : xenith::ShelfGames(smart->id, facts, NSDate.date.timeIntervalSince1970)) {
        in.insert(one->id);
      }
      [self measure];
    }
    xenith::GameRow row{.id = console.id, .name = console.name};
    for (const Game* game : _games) {
      if (listed ? in.contains(game->id) : game->console == console.id) {
        row.games.push_back(game);
      }
    }
    if (row.games.empty()) {
      if (!(collection || smart) || _filter != ShelfAll) {
        continue;
      }
      row.hint = smart ? smart->of_status ? @"Hold a cover and choose Status to add it." : @"Fills by itself as you play."
                       : @"Hold a cover and choose Collections to add it.";
    }
    rows.push_back(std::move(row));
  }
  if (_filter == ShelfAll) {  // then the consoles that wait for their first game
    for (const xenith::ConsoleFacts& console : xenith::PlayableConsoles()) {
      if (std::ranges::none_of(rows, [&](const xenith::GameRow& row) { return row.id == console.id; })) {
        rows.push_back({.id = console.id, .name = console.name, .hint = @"No games yet", .photo = xenith::ConsolePhoto(console.id), .takes_games = true});
      }
    }
  }
  if (_rows.pageOpen && std::ranges::none_of(consoles, [&](const Console& console) { return console.id == _rows.page; })) {
    [_rows closePage];  // the collection was deleted
  }
  [_rows showRows:std::move(rows)];
  [self showSelected];
  [self showFilter];
}

- (void)rowsSelected:(BOOL)animated {
  [UIView transitionWithView:_info duration:animated ? 0.22 : 0
                     options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                  animations:^{ [self showSelected]; } completion:nil];
  [self showFilter];
}

- (void)rowsPlay:(const Game&)game {
  xenith::IsEmulated(game) || Ready(game) ? [self play:game] : [self showDetails:game];
}

- (void)rowsDetails:(const Game&)game {
  [self showDetails:game];
}

- (UIContextMenuConfiguration*)rowsMenuOf:(const Game&)game continuing:(BOOL)continuing {
  return [self menuOf:&game continuing:continuing];
}

- (UIMenu*)rowsMenuOfTitle:(const std::string&)row {
  return _tabs.menu(row);
}

- (UIMenu*)rowsMenuToAdd {
  return [self importMenu];
}

- (UIImage*)rowsArtOf:(const Game&)game {
  bool wide = false;
  return ArtOf(game, wide);
}

- (void)rowsFill {
  [[UIImpactFeedbackGenerator feedbackGeneratorWithStyle:UIImpactFeedbackStyleLight forView:self.view] impactOccurred];
  [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0
                      options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                   animations:^{
                     [self.view setNeedsLayout];
                     [self.view layoutIfNeeded];
                   } completion:nil];
}

- (void)measure {
  if (!xenith::LibraryMeasured() && !_measuring) {  // some go by size
    _measuring = YES;
    __weak LibraryController* weakSelf = self;
    xenith::MeasureLibrary(^{ [weakSelf refresh]; });
  }
}

- (UIViewController*)orderPage {
  std::vector<std::pair<std::string, NSString*>> tabs;
  std::vector<std::string> natural;
  for (const Console& console : Consoles()) {
    tabs.emplace_back(console.id, console.name);
  }
  for (const Console& console : NaturalConsoles()) {
    natural.push_back(console.id);
  }
  __weak LibraryController* weakSelf = self;
  return [[TabOrderPage alloc] initWithTabs:std::move(tabs) natural:std::move(natural) changed:^{ [weakSelf refresh]; }];
}

- (void)showHomeIn:(BOOL)rows {
  xenith::SetHomeInRows(rows);
  _aim = -1;
  [self refresh];
}

#pragma mark Finding games

// A button that names the choice made and offers the others.
- (void)showChoice:(NSString*)title button:(UIButton*)button pad:(PadButton)pad {
  UIButtonConfiguration* look = button.configuration;
  look.title = title;
  look.image = [UIImage systemImageNamed:[ControllerInput symbolFor:pad] ?: @"chevron.down"];
  look.imagePlacement = NSDirectionalRectEdgeTrailing;
  look.preferredSymbolConfigurationForImage =
      [UIImageSymbolConfiguration configurationWithPointSize:ControllerInput.connected ? 16 : 10 weight:UIImageSymbolWeightBold];
  look.imagePadding = 6;
  look.contentInsets = NSDirectionalEdgeInsetsMake(0, 14, 0, 12);
  look.titleLineBreakMode = NSLineBreakByTruncatingTail;
  look.background.visualEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
  button.configuration = look;
}

- (void)showFilter {
  [self showChoice:ShelfName(_filter) button:_filterButton pad:PadNext];
  __weak LibraryController* weakSelf = self;
  NSMutableArray<UIMenuElement*>* choices = [NSMutableArray array];
  for (NSInteger shelf = 0; shelf < ShelfCount; ++shelf) {
    NSString* symbol = @[ @"square.grid.2x2", @"checkmark.circle", @"star", @"sparkles", @"timer" ][NSUInteger(shelf)];
    UIAction* choice = [UIAction actionWithTitle:ShelfName(Shelf(shelf)) image:[UIImage systemImageNamed:symbol] identifier:nil
                                         handler:^(UIAction*) { [weakSelf showShelf:Shelf(shelf)]; }];
    choice.state = shelf == _filter ? UIMenuElementStateOn : UIMenuElementStateOff;
    [choices addObject:choice];
  }
  UIAction* in_tabs = [UIAction actionWithTitle:@"Tabs" image:[UIImage systemImageNamed:@"menubar.rectangle"] identifier:nil
                                        handler:^(UIAction*) { [weakSelf showHomeIn:NO]; }];
  UIAction* in_rows = [UIAction actionWithTitle:@"Rows" image:[UIImage systemImageNamed:@"rectangle.grid.1x2"] identifier:nil
                                        handler:^(UIAction*) { [weakSelf showHomeIn:YES]; }];
  const bool home_rows = xenith::HomeInRows();
  (home_rows ? in_rows : in_tabs).state = UIMenuElementStateOn;
  NSMutableArray<UIMenuElement*>* homes = [NSMutableArray arrayWithObjects:in_tabs, in_rows, nil];
  if (!home_rows) {  // Rows always have it
    UIAction* again = [UIAction actionWithTitle:@"Continue Playing" image:[UIImage systemImageNamed:@"play.rectangle"] identifier:nil
                                        handler:^(UIAction*) {
      xenith::SetContinueInTabs(!xenith::ContinueInTabs());
      [weakSelf refresh];
    }];
    again.state = xenith::ContinueInTabs() ? UIMenuElementStateOn : UIMenuElementStateOff;
    [homes addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ again ]]];
  }
  UIMenu* home = [UIMenu menuWithTitle:@"Home Screen" image:[UIImage systemImageNamed:@"rectangle.3.group"] identifier:nil options:0 children:homes];
  NSString* collection = CollectionOf(_rowsOn ? _rows.page : _console);
  UIAction* search = [UIAction actionWithTitle:@"Search" image:[UIImage systemImageNamed:@"magnifyingglass"] identifier:nil
                                       handler:^(UIAction*) { [weakSelf startSearch]; }];
  _filterButton.menu = [UIMenu menuWithChildren:@[
    [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:choices],
    [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:collection ? [self changesTo:collection] : @[]], home, search
  ]];

  NSArray<NSString*>* names = @[ @"Recent", @"A–Z", @"Most Played" ];
  const NSInteger order = NSInteger(xenith::LibraryOrder());
  [self showChoice:names[NSUInteger(order)] button:_orderButton pad:PadPrevious];
  _orderButton.accessibilityLabel = [@"Sorted by: " stringByAppendingString:names[NSUInteger(order)]];
  NSMutableArray<UIMenuElement*>* orders = [NSMutableArray array];
  for (NSInteger i = 0; i < NSInteger(names.count); ++i) {
    NSString* symbol = @[ @"clock", @"textformat", @"hourglass" ][NSUInteger(i)];
    UIAction* choice = [UIAction actionWithTitle:names[NSUInteger(i)] image:[UIImage systemImageNamed:symbol] identifier:nil
                                         handler:^(UIAction*) { [weakSelf sortBy:xenith::Order(i)]; }];
    choice.state = i == order ? UIMenuElementStateOn : UIMenuElementStateOff;
    [orders addObject:choice];
  }
  _orderButton.menu = [UIMenu menuWithTitle:@"Sort By" children:orders];
}

// Starts at the top again: the game that was selected may now be far down.
- (void)sortBy:(xenith::Order)order {
  xenith::SetLibraryOrder(order);
  _aim = -1;
  if (_rowsOn) {
    [_rows toTop];
    [self refresh];
    return;
  }
  [self refresh];
  if (!_games.empty()) {
    [self selectGame:_games.front() animated:NO];
  }
}

// Renaming and deleting a collection, for its tab's menu and, while it is shown, the filter's.
- (NSArray<UIMenuElement*>*)changesTo:(NSString*)name {
  __weak LibraryController* weakSelf = self;
  UIAction* rename = [UIAction actionWithTitle:@"Rename Collection" image:[UIImage systemImageNamed:@"pencil"] identifier:nil
                                       handler:^(UIAction*) {
    LibraryController* library = weakSelf;
    if (!library) {
      return;
    }
    xenith::AskForCollectionName(library, @"Rename Collection", nil, name, @"Rename", ^(NSString* now) {
      if (!xenith::RenameCollection(name, now)) {
        ShowText(weakSelf, @"Not renamed", [NSString stringWithFormat:@"There is already a collection called %@.", now]);
        return;
      }
      [weakSelf collection:name isNow:now];
    });
  }];
  UIAction* remove = [UIAction actionWithTitle:@"Delete Collection" image:[UIImage systemImageNamed:@"trash"] identifier:nil
                                       handler:^(UIAction*) {
    Ask(weakSelf, [NSString stringWithFormat:@"Delete the collection %@?", name], @"Its games stay in the library.", @"Delete", @"Cancel", true, ^{
      xenith::DeleteCollection(name);
      [weakSelf refresh];  // to All, when its tab was open
    });
  }];
  remove.attributes = UIMenuElementAttributesDestructive;
  return @[ rename, remove ];
}

- (void)collection:(NSString*)name isNow:(NSString*)now {
  if ([CollectionOf(_rowsOn ? _rows.page : _console) isEqual:name]) {
    [self showConsole:std::string(kCollectionTab) + now.UTF8String];
  } else {
    [self refresh];
  }
}

- (void)showShelf:(Shelf)shelf {
  _filter = shelf;
  [NSUserDefaults.standardUserDefaults setInteger:shelf forKey:@"Shelf"];
  _searchField.text = nil;
  _searchField.hidden = YES;
  _tools.hidden = _filterButton.hidden = _orderButton.hidden = NO;
  _aim = -1;
  [self refresh];
}

- (void)showConsole:(const std::string&)console {
  if (xenith::HomeInRows()) {
    [self refresh];  // a collection may just have been renamed
    if (console.empty() || ![_rows openPage:console]) {
      [_rows closePage];
    }
    return;
  }
  _onAgain = NO;
  _console = console;
  [NSUserDefaults.standardUserDefaults setObject:Str(console) forKey:@"Console"];
  _aim = -1;
  [self refresh];
}

- (void)nextConsole:(NSInteger)by {
  const std::vector<Console> consoles = Consoles();
  const NSInteger count = NSInteger(consoles.size());
  const NSInteger now = std::ranges::find(consoles, _console, &Console::id) - consoles.begin();
  if (count > 2) {
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self showConsole:consoles[size_t((now + by + count) % count)].id];
  }
}

- (void)startSearch {
  _searchField.hidden = NO;
  _tools.hidden = _filterButton.hidden = _orderButton.hidden = YES;
  [_searchField becomeFirstResponder];
  [self refresh];
}

// Keeps the game that was found selected.
- (void)endSearch {
  const Game* found = [self selectedGame];
  [_searchField resignFirstResponder];
  [self showShelf:_filter];
  if (found) {
    [self selectGame:found animated:NO];
  }
}

- (void)searchChanged {
  _selected = NSInteger(_games.size());  // the first match, not the game selected before
  _aim = -1;
  [self refresh];
}

- (BOOL)textFieldShouldReturn:(UITextField*)field {
  [field resignFirstResponder];
  return YES;
}

- (void)selectGame:(const Game*)game animated:(BOOL)animated {
  if (_rowsOn) {
    [_rows selectGame:game animated:animated];
    return;
  }
  const auto found = std::find(_games.begin(), _games.end(), game);
  if (found == _games.end()) {
    return;
  }
  const NSInteger at = found - _games.begin();
  const CGPoint target = [self offsetFor:at];
  if (_grid) {
    _selected = at;
    [_shelf setContentOffset:target animated:animated];
    [UIView animateWithDuration:animated ? 0.2 : 0 animations:^{ [self updateFocus]; }];
    [UIView transitionWithView:_info duration:animated ? 0.22 : 0
                       options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                    animations:^{ [self showSelected]; } completion:nil];
    return;
  }
  if (animated && std::abs(_shelf.contentOffset.x - target.x) > 1) {
    _aim = at;
    [_shelf setContentOffset:target animated:YES];
    return;
  }
  _aim = -1;
  _selected = at;
  [_shelf setContentOffset:target animated:NO];
  [self updateFocus];
  [self showSelected];
}

// Title, state and buttons of the selected game, and its art behind everything.
- (void)showSelected {
  const Game* game = [self selectedGame];
  [_backdrop showGame:game];
  xenith::ShowThemeOf(game);
  __weak LibraryController* weakSelf = self;
  for (UIView* view in _buttons.arrangedSubviews) {
    [view removeFromSuperview];
  }
  if (!game) {
    const bool searching = !_searchField.hidden;
    const bool collection = !searching && CollectionOf(_console) && _filter == ShelfAll;  // one without games
    const bool favourites = !searching && (_filter == ShelfFavourites || (_filter == ShelfAll && _console == kFavouritesTab));
    const xenith::SmartShelf* smart = !searching && _filter == ShelfAll ? SmartOf(_console) : nullptr;
    _title.text = searching ? @"No match" : smart ? Str(smart->name) : collection ? CollectionOf(_console) : _filter == ShelfInstalled ? @"Nothing installed"
        : favourites ? @"No favorites" : @"Nothing here";
    _line.text = searching ? @"Try another word from the title."
        : smart ? smart->of_status ? @"Hold a cover and choose Status to add it." : @"Fills by itself as you play."
        : collection ? @"Hold a cover in another tab to add it."
        : _filter == ShelfInstalled ? @"Import a disc, or link a folder with your discs."
                                    : @"Press the star next to Play to keep a game here.";
    if (!searching) {
      const bool empty_tab = _filter == ShelfAll && !_console.empty();
      UIButton* all = style::Button(@"Show All Games", [ControllerInput symbolFor:PadA], true, ^{
        empty_tab ? [weakSelf showConsole:""] : [weakSelf showShelf:ShelfAll];
      });
      [all.heightAnchor constraintEqualToConstant:48].active = YES;
      [_buttons addArrangedSubview:all];
      if (_filter == ShelfInstalled && !xenith::Linked().linked) {
        UIButton* link = style::Button(@"Link Folder", @"folder", false, ^{ ChooseLinkedFolder(weakSelf); });
        [_buttons addArrangedSubview:link];
      }
    }
    return;
  }
  const bool ready = Ready(*game), offline = !ready && Offline(*game);
  _title.text = Str(game->title);
  _line.text = ready ? Meta(*game) : NeedText(*game);
  UIButton* main = ready ? style::Button(!game->setup.empty() ? @"Import" : xenith::IsAddAppTile(*game) ? @"Add App" : game->app.empty() ? @"Play" : @"Open",
                                         [ControllerInput symbolFor:PadA] ?: (xenith::IsAddAppTile(*game) ? @"plus" : game->setup.empty() ? @"play.fill" : @"square.and.arrow.down"), true,
                                         ^{ [weakSelf play:*game]; })
      : xenith::IsSwitch(*game) ? style::Button(@"Set Up", @"arrow.down.to.line", true, ^{ [weakSelf showDetails:*game]; })
      : offline ? style::Button(@"Look Again", @"arrow.clockwise", true, ^{ xenith::ScanLinkedFolder(nil); })
                : style::Button(@"Import", @"arrow.down.to.line", true, ^{ [weakSelf importFolder:NO]; });
  [main.heightAnchor constraintEqualToConstant:48].active = YES;
  [main.widthAnchor constraintGreaterThanOrEqualToConstant:150].active = YES;
  [_buttons addArrangedSubview:main];
  [_buttons addArrangedSubview:[self roundButton:[ControllerInput symbolFor:PadY] ?: @"ellipsis" label:@"Details" action:^{ [weakSelf showDetails:*game]; }]];
  if (xenith::IsCloudGame(*game)) {
    return;  // only in Continue: no tab of favorites has it
  }
  const bool favourite = IsFavourite(*game);
  [_buttons addArrangedSubview:[self roundButton:favourite ? @"star.fill" : @"star"
                                           label:favourite ? @"Remove from favorites" : @"Add to favorites" action:^{
    SetFavourite(*game, !favourite);
    [weakSelf refresh];
  }]];
}

#pragma mark Shelf

- (NSInteger)collectionView:(UICollectionView*)view numberOfItemsInSection:(NSInteger)section {
  return NSInteger(_games.size());
}

- (UICollectionViewCell*)collectionView:(UICollectionView*)view cellForItemAtIndexPath:(NSIndexPath*)path {
  CoverCell* cell = [view dequeueReusableCellWithReuseIdentifier:@"cover" forIndexPath:path];
  [cell showGame:*_games[size_t(path.item)]];
  cell.grid = _grid;
  [cell setFocus:[self focusOf:path.item]];
  return cell;
}

- (CGFloat)focusOf:(NSInteger)item {
  if (_onAgain) {
    return 0;
  }
  if (_grid) {
    return item == _selected ? 1 : 0;
  }
  return std::max(0.0, 1 - std::abs(CGFloat(item) - _shelf.contentOffset.x / [self step]));
}

- (void)updateFocus {
  for (CoverCell* cell in _shelf.visibleCells) {
    cell.grid = _grid;
    [cell setFocus:[self focusOf:[_shelf indexPathForCell:cell].item]];
  }
}

- (void)scrollViewDidScroll:(UIScrollView*)scroll {
  if (_grid) {
    return;  // scrolling only looks around; a tap selects
  }
  [self updateFocus];
  if (!scroll.dragging && !scroll.decelerating && _aim < 0) {
    return;  // moved by a change of layout, such as turning the phone
  }
  const NSInteger last = NSInteger(_games.size()) - 1;
  const NSInteger now = std::clamp<NSInteger>(std::lround(scroll.contentOffset.x / [self step]), 0, std::max<NSInteger>(last, 0));
  if (now == _selected) {
    return;
  }
  _selected = now;
  if (scroll.dragging || scroll.decelerating) {
    [[UISelectionFeedbackGenerator new] selectionChanged];
  }
  [UIView transitionWithView:_info duration:0.22
                     options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                  animations:^{ [self showSelected]; } completion:nil];
}

- (void)scrollViewWillEndDragging:(UIScrollView*)scroll withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint*)target {
  if (_grid) {
    // From the top of the grid, a swipe up makes it fill the screen and a pull down gives the art back;
    // otherwise the grid scrolls.
    if (_dragStartY <= 1 && ((!_gridOnly && velocity.y > 0.3) || (_gridOnly && velocity.y < -0.3))) {
      target->y = 0;
      [self setGridOnly:!_gridOnly];
    }
    return;
  }
  const CGFloat step = [self step];
  CGFloat item = std::round(target->x / step);
  if (std::abs(velocity.x) > 0.2 && item == CGFloat(_selected)) {
    item += velocity.x > 0 ? 1 : -1;  // a short flick moves on by one
  }
  target->x = std::clamp(item, 0.0, std::max(0.0, CGFloat(_games.size()) - 1)) * step;
}

- (void)collectionView:(UICollectionView*)view didSelectItemAtIndexPath:(NSIndexPath*)path {
  if (_onAgain) {
    [self stepOntoAgain:NO];
  }
  if (_grid && _gridOnly && path.item != _selected) {  // no title or Play button to show: the game's page at once
    [self selectGame:_games[size_t(path.item)] animated:NO];
    [self showDetails:*_games[size_t(path.item)]];
  } else if (path.item == _selected) {
    [self showDetails:*_games[size_t(path.item)]];
  } else {
    [self selectGame:_games[size_t(path.item)] animated:YES];
  }
}

// Holding a cover: its page, and deleting it (an emulated game), its data (a Switch game) or its discs (a port).
- (UIContextMenuConfiguration*)collectionView:(UICollectionView*)view
    contextMenuConfigurationForItemAtIndexPath:(NSIndexPath*)path
                                         point:(CGPoint)point {
  return size_t(path.item) < _games.size() ? [self menuOf:_games[size_t(path.item)] continuing:NO] : nil;
}

- (UIContextMenuConfiguration*)menuOf:(const Game*)game continuing:(BOOL)continuing {
  if (_next) {
    return nil;
  }
  __weak LibraryController* weakLibrary = self;
  UIAction* past = !continuing ? nil : [UIAction actionWithTitle:@"Remove from Continue" image:[UIImage systemImageNamed:@"rectangle.badge.minus"]
                                                      identifier:nil handler:^(UIAction*) {
    xenith::RemoveFromContinue(*game);
    [weakLibrary refresh];
  }];
  if (xenith::IsRemovableApp(*game)) {
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu*(NSArray*) {
      UIAction* remove = [UIAction actionWithTitle:@"Remove from Xenith" image:[UIImage systemImageNamed:@"minus.circle"]
                                        identifier:nil handler:^(UIAction*) {
                                          if (LibraryController* library = weakLibrary) {
                                            xenith::AskToRemoveApp(library, *game, ^{ [weakLibrary refresh]; });
                                          }
                                        }];
      remove.attributes = UIMenuElementAttributesDestructive;
      return [UIMenu menuWithChildren:past ? @[ past, remove ] : @[ remove ]];
    }];
  }
  if (!game->app.empty() || !game->setup.empty()) {
    return !past ? nil : [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu*(NSArray*) {
      return [UIMenu menuWithChildren:@[ past ]];
    }];
  }
  __weak LibraryController* weakSelf = self;
  NSMutableArray<UIMenuElement*>* items = [NSMutableArray array];
  if (past) {
    [items addObject:past];
  }
  [items addObject:[UIAction actionWithTitle:@"Details" image:[UIImage systemImageNamed:@"ellipsis.circle"] identifier:nil
                                     handler:^(UIAction*) { [weakSelf showDetails:*game]; }]];
  [items addObject:[UIAction actionWithTitle:@"Change Cover" image:[UIImage systemImageNamed:@"photo"] identifier:nil
                                     handler:^(UIAction*) {
                                       if (LibraryController* library = weakSelf) {
                                         [TopPage(library) presentViewController:[[CoverPage alloc] initWithGame:*game]
                                                                        animated:YES completion:nil];
                                       }
                                     }]];
  const size_t kept = xenith::GalleryCount(game->id);
  [items addObject:[UIAction actionWithTitle:kept ? [NSString stringWithFormat:@"Gallery (%zu)", kept] : @"Gallery"
                                       image:[UIImage systemImageNamed:@"photo.on.rectangle.angled"] identifier:nil handler:^(UIAction*) {
                                         if (LibraryController* library = weakSelf) {
                                           xenith::OpenGameGallery(library, game->id, game->title);
                                         }
                                       }]];
  UIAction* remove = nil;
  UIImage* trash = [UIImage systemImageNamed:@"trash"];
  if (xenith::IsEmulated(*game)) {
    remove = [UIAction actionWithTitle:@"Delete Game" image:trash identifier:nil handler:^(UIAction*) {
      LibraryController* library = weakSelf;
      if (library) {
        AskToDeleteEmulated(library, game, ^{ [weakSelf refresh]; });
      }
    }];
  } else if (xenith::IsSwitch(*game) && xenith::HasSwitchData(*game)) {
    remove = [UIAction actionWithTitle:@"Remove Game Data" image:trash identifier:nil handler:^(UIAction*) {
      LibraryController* library = weakSelf;
      Ask(library, [NSString stringWithFormat:@"Remove the game data of %@?", Str(game->title)],
          WithControllerHint(@"Its data and compiled shaders are deleted. Saves, cheats and settings stay. Copy the data again to play.",
                             @"Remove Data", @"Keep"),
          @"Remove Data", @"Keep", true, ^{
            xenith::RemoveSwitchData(*game);
            xenith::Log("Remove Data: " + game->id);
            xenith::ReloadSwitchGames();
            [weakSelf refresh];
          });
    }];
  } else if (!game->image.empty() && fs::exists(xenith::GameFolder(xenith::GamesFolder(), *game) / game->image)) {
    remove = [UIAction actionWithTitle:@"Remove Discs" image:trash identifier:nil handler:^(UIAction*) {
      LibraryController* library = weakSelf;
      Ask(library, [NSString stringWithFormat:@"Remove the discs of %@?", Str(game->title)],
          WithControllerHint(@"Your saves and settings stay. Import the discs again to play.", @"Remove Discs", @"Keep"),
          @"Remove Discs", @"Keep", true, ^{
            xenith::RemoveDiscs(xenith::GamesFolder(), *game);
            xenith::Log("Remove Discs: " + game->id);
            [weakSelf refresh];
          });
    }];
  }
  [items addObject:xenith::StatusMenu(*game, ^{ [weakSelf refresh]; })];
  [items addObject:xenith::CollectionsMenu(self, *game, ^{ [weakSelf refresh]; })];
  if (!ExportableFiles(*game).empty()) {
    [items addObject:[UIAction actionWithTitle:@"Export Game Data" image:[UIImage systemImageNamed:@"square.and.arrow.up"]
                                    identifier:nil handler:^(UIAction*) {
                                      if (LibraryController* library = weakSelf) {
                                        ExportGame(library, game);
                                      }
                                    }]];
  }
  if (!xenith::GameFiles(*game).empty()) {
    [items addObject:[UIAction actionWithTitle:@"Send to Network Drive" image:[UIImage systemImageNamed:@"externaldrive.badge.wifi"] identifier:nil
                                       handler:^(UIAction*) {
                                         if (LibraryController* library = weakSelf) {
                                           SendToDrive(library, *game);
                                         }
                                       }]];
    [items addObject:[UIAction actionWithTitle:@"Send to Another iPhone" image:[UIImage systemImageNamed:@"iphone.radiowaves.left.and.right"] identifier:nil
                                       handler:^(UIAction*) {
                                         [weakSelf presentViewController:[[SendToPhonePage alloc] initWithGame:*game] animated:YES completion:nil];
                                       }]];
  }
  if (remove) {
    remove.attributes = UIMenuElementAttributesDestructive;
    [items addObject:remove];
  }
  return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil
                                                  actionProvider:^UIMenu*(NSArray<UIMenuElement*>*) {
                                                    return [UIMenu menuWithChildren:items];
                                                  }];
}

- (void)showDetails:(const Game&)game {
  [_searchField resignFirstResponder];
  [TopPage(self) presentViewController:[[DetailController alloc] initWithGame:game library:self] animated:YES completion:nil];
}

- (void)showTrophies {
  [_searchField resignFirstResponder];
  [self presentViewController:[TrophyRoom new] animated:YES completion:nil];
}

- (void)showDiscover {
  [_searchField resignFirstResponder];
  [self presentViewController:[DiscoverPage new] animated:YES completion:nil];
}

- (void)showSettings {
  __weak LibraryController* weakSelf = self;
  [self presentViewController:[[SettingsController alloc] initWithChanged:^{ [weakSelf refresh]; }
                                                                 openGame:^(const Game& game) { [weakSelf showDetails:game]; }]
                     animated:YES completion:nil];
}

#pragma mark Playing

- (void)play:(const Game&)game {
  if (xenith::IsAddAppTile(game)) {
    __weak LibraryController* weakSelf = self;
    xenith::AddApp(self, ^{ [weakSelf refresh]; });
    return;
  }
  if (!game.setup.empty()) {
    [self importSetup:game];
    return;
  }
  if (!game.app.empty()) {
    __weak LibraryController* weakSelf = self;
    OpenApp(self, game, ^{ [weakSelf refresh]; });
    return;
  }
  if (_importing) {
    ShowText(self, @"Still importing", @"Games start once the import has finished.");
    return;
  }
  if (_next) {
    return;
  }
  [_searchField resignFirstResponder];
  // After weeks away, first where the player stopped. Once: Continue starts the game.
  const bool told = std::exchange(_recapped, false);
  if (!told && !xenith::PlaysFromMoment() && xenith::NeedsRecap(game) && xenith::GameIsReady(game) && !self.presentedViewController &&
      ![NSProcessInfo.processInfo.arguments containsObject:@"--run"]) {
    [self recapOf:game];
    return;
  }
  // The save that was played last may be on another device.
  if (!_checked && xenith::GameIsReady(game)) {
    if (_checking) {
      return;
    }
    _checking = true;
    const Game* one = &game;
    __weak LibraryController* weakSelf = self;
    xenith::BeforePlaying(self, game, ^{
      if (LibraryController* library = weakSelf) {
        library->_line.text = @"Checking for a newer save";
      }
    }, ^(bool play) {
      LibraryController* library = weakSelf;
      if (!library) {
        return;
      }
      library->_checking = false;
      if (play) {
        library->_checked = library->_recapped = true;
        [library play:*one];
        library->_checked = library->_recapped = false;
      } else {
        [library showSelected];
      }
    });
    return;
  }
  xenith::DonateGame(self, game);
  if (xenith::IsSwitch(game)) {
    [self selectGame:&game animated:NO];
    _line.text = @"Starting";
    xenith::PlaySwitchGame(game);  // checks its data first, then switchGameStarts
    return;
  }
  if (xenith::IsEmulated(game)) {
    if (xenith::EmulatorPageIsOpen() || xenith::EmulatedGameRunning()) {
      return;
    }
    if (std::ranges::find(_games, &game) != _games.end()) {
      [self selectGame:&game animated:NO];  // a native port's emulated version is not on the shelf
    }
    _line.text = @"Starting";
    xenith::PlayEmulatedGame(game);  // the emulator's window comes up, then switchGameStarts
    return;
  }
  _next = &game;
  _aim = -1;
  _controller.paused = YES;
  [self selectGame:&game animated:NO];
  // Only the art and the title stay until the game draws.
  self.view.userInteractionEnabled = NO;
  _line.text = @"Starting";
  [UIView animateWithDuration:0.3 animations:^{ [self setChromeHidden:YES]; }];
  // Games are made for a lying screen: turn first, so that a game finds its window the right way round.
  // Not on an iPhone Duo, where a game starts the way the phone is held.
  const bool turns = !xenith::UprightGames();
  const bool upright = turns && CGRectGetHeight(self.view.bounds) > CGRectGetWidth(self.view.bounds);
  [self setNeedsUpdateOfSupportedInterfaceOrientations];
  if (turns) {
    [self.view.window.windowScene
      requestGeometryUpdateWithPreferences:[[UIWindowSceneGeometryPreferencesIOS alloc]
                                               initWithInterfaceOrientations:UIInterfaceOrientationMaskLandscape]
                                errorHandler:^(NSError* error) {
                                  xenith::Log(std::string("turning failed: ") + error.localizedDescription.UTF8String);
                                }];
  }
  // The game runs inside this call until it is quit. A block on the main queue would hold up every
  // other block for as long.
  [self performSelector:@selector(runGame) withObject:nil afterDelay:upright ? 1.0 : 0.4];
}

- (void)recapOf:(const Game&)game {
  const Game* one = &game;
  __weak LibraryController* weakSelf = self;
  [TopPage(self) presentViewController:[[RecapPage alloc] initWithGame:game play:^{
    if (LibraryController* library = weakSelf) {
      library->_recapped = true;
      [library play:*one];
      library->_recapped = false;
    }
  }] animated:YES completion:nil];
}

- (void)showTransfers {
  const bool shown = _transfers.needed && _top.alpha > 0;
  const CGFloat under = shown && _grid && !_rowsOn ? 68 : 0, before = _shelf.contentInset.bottom;
  if (under != before) {
    _shelf.contentInset = UIEdgeInsetsMake(0, 0, under, 0);  // the last row can be scrolled clear of it
    UICollectionViewLayoutAttributes* chosen = _selected < NSInteger(_games.size()) && !_games.empty()
        ? [_shelf layoutAttributesForItemAtIndexPath:[NSIndexPath indexPathForItem:_selected inSection:0]] : nil;
    if (under > before && chosen && !_shelf.dragging && !_shelf.decelerating && CGRectIntersectsRect(chosen.frame, _shelf.bounds)) {
      [_shelf setContentOffset:[self offsetFor:_selected] animated:YES];  // the chosen game stays in sight
    }
  }
  [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                   animations:^{ self->_transfers.alpha = shown ? 1 : 0; } completion:nil];
}

- (void)setChromeHidden:(BOOL)hidden {
  _top.alpha = _tabs.alpha = _filterButton.alpha = _orderButton.alpha = _shelf.alpha = _rows.alpha = _buttons.alpha = hidden ? 0 : 1;
  _again.alpha = hidden ? 0 : 1;
  if (!hidden) {
    [self.view setNeedsLayout];
  }
  _transfers.alpha = hidden || !_transfers.needed ? 0 : 1;
}

- (void)runGame {
  const Game* played = _next;
  ForgetCovers();  // the memory is the game's now
  const std::string problem = xenith::PlayGame(*_next);
  [self gameEnded:*played problem:problem];
}

// JIT did not come up for the game that just ended: once each time Xenith runs, where to put that right.
- (void)offerJITSetup {
  static bool offered = false;
  NSString* problem = xenith::TakeJITProblem();
  if (!problem || std::exchange(offered, true)) {
    return;
  }
  __weak LibraryController* weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    LibraryController* library = weakSelf;
    if (!library || library.presentedViewController || xenith::EmulatedGameRunning() || xenith::GameIsRunning()) {
      return;
    }
    Ask(library, @"JIT did not start", WithControllerHint([NSString stringWithFormat:@"%@\n\nThe game ran without it. JIT Setup goes through each step and tests it.", problem], @"JIT Setup", @"Not Now"),
        @"JIT Setup", @"Not Now", false, ^{ [weakSelf presentViewController:[JITPage new] animated:YES completion:nil]; });
  });
}

// A Switch game runs beside the library rather than inside a call from it, and has its window already.
- (void)switchGameStarts:(const Game&)game {
  _next = &game;
  _controller.paused = YES;
  ForgetCovers();
}

- (void)switchGame:(const Game*)game says:(NSString*)text {
  [self refresh];
  if (text) {
    ShowText(self, game ? [NSString stringWithFormat:@"%@ did not start", Str(game->title)]
                        : xenith::EmulatorPageIsOpen() ? @"Emulator" : @"Nintendo Switch", text);
  } else if (game) {
    __weak LibraryController* weakSelf = self;
    xenith::OpenSwitchMenu(TopPage(self), game, XenithSwitchMenuGame, ^{ [weakSelf refresh]; });
  }
}

// Black over the library while its covers are read again after a game, then it fades in whole.
- (void)curtainOver:(UIWindow*)window {
  UIView* curtain = [[UIView alloc] initWithFrame:window.bounds];
  curtain.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  curtain.backgroundColor = UIColor.blackColor;
  [window addSubview:curtain];
  [self raise:curtain since:CACurrentMediaTime()];
}

- (void)raise:(UIView*)curtain since:(CFTimeInterval)since {
  const CFTimeInterval waited = CACurrentMediaTime() - since;
  if (waited < 1.2 && (waited < 0.3 || CoverReaders().operationCount > 0)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20), dispatch_get_main_queue(), ^{ [self raise:curtain since:since]; });
    return;
  }
  [UIView animateWithDuration:0.35 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{ curtain.alpha = 0; }
                   completion:^(BOOL) { [curtain removeFromSuperview]; }];
}

- (void)gameEnded:(const Game&)game problem:(const std::string&)problem {
  const Game* played = &game;
  UIWindow* window = self.view.window ?: _window;
  _next = nullptr;
  window.hidden = NO;
  [window makeKeyAndVisible];
  [self curtainOver:window];
  [self setNeedsUpdateOfSupportedInterfaceOrientations];
  self.view.userInteractionEnabled = YES;
  [self refresh];
  xenith::SavesMayHaveChanged(game);
  [self syncSaves];
  [self takeRequests];
  _controller.paused = NO;
  [self setChromeHidden:NO];
  if (!problem.empty()) {
    [self offerLogOf:*played title:[NSString stringWithFormat:@"%@ stopped", Str(played->title)] text:Str(problem)];
  }
  [self performSelector:@selector(nextTestStep) withObject:nil afterDelay:2];
}

// Files opened with Xenith, and games asked for from the app's icon, Spotlight or Siri. While a game runs or an import
// goes on they wait.
- (void)takeRequests {
  if (_next || _importing || !self.viewLoaded || !self.view.window || self.view.window.hidden || xenith::GameIsRunning() ||
      xenith::EmulatedGameRunning()) {
    return;
  }
  NSMutableArray<NSURL*>* files = [xenith::TakeOpenedFiles() mutableCopy];
  if (xenith::TakeRequestedPage() == "downloads" && files.count == 0) {
    [self dismissViewControllerAnimated:NO completion:nil];
    [self presentViewController:[DownloadsPage new] animated:YES completion:nil];
    return;
  }
  const std::string wanted = xenith::TakeRequestedGame();
  const Game* game = wanted.empty() ? nullptr : EntryNamed(Str(wanted));
  if (files.count == 0 && !game) {
    return;
  }
  __weak LibraryController* weakSelf = self;
  void (^act)(void) = ^{
    LibraryController* library = weakSelf;
    if (files.count) {
      [library importOpened:files];
    } else if (Ready(*game)) {
      [library play:*game];
    } else {
      [library showDetails:*game];
    }
  };
  self.presentedViewController ? [self dismissViewControllerAnimated:NO completion:act] : act();
}

- (bool)importDownload:(NSArray<NSURL*>*)files done:(xenith::ImportFinished)done {
  if (_importing || _next) {
    return false;
  }
  [self importURLs:files quietly:done];
  return true;
}

// Files that did not come from the Import button: a saves backup among them is restored.
- (void)importOpened:(NSArray<NSURL*>*)files {
  for (NSURL* file in files) {
    const BOOL scoped = [file startAccessingSecurityScopedResource];
    const bool backup = files.count == 1 && xenith::IsSavesBackup(file);
    if (scoped) {
      [file stopAccessingSecurityScopedResource];
    }
    if (backup) {
      __weak LibraryController* weakSelf = self;
      xenith::RestoreSavesFrom(self, file, ^{ [weakSelf refresh]; });
      return;
    }
  }
  [self importURLs:files];
}

- (void)showImportPage {
  __weak LibraryController* weakSelf = self;
  [TopPage(self) presentViewController:[[ImportPage alloc] initWithImport:^(NSArray<NSURL*>* files) { [weakSelf importOpened:files]; }]
                              animated:YES completion:nil];
}

// The system's page can stay blank on some phones. Nothing tells an app that it did, so whoever closes it without a
// choice is shown the other way, the first times.
- (void)pickerClosed {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  const NSInteger shown = [defaults integerForKey:@"ImportHelpShown"];
  if (shown >= 3 || self.presentedViewController || _next) {
    return;
  }
  [defaults setInteger:shown + 1 forKey:@"ImportHelpShown"];
  __weak LibraryController* weakSelf = self;
  Ask(self, @"Was the Files page blank?", @"You can import without it. This is also in Settings, under Files.", @"Show Me", @"No", false,
      ^{ [weakSelf showImportPage]; });
}

- (void)syncSaves {
  xenith::LookForBackups();
  xenith::SyncSaves();
}

- (void)offerLogOf:(const Game&)game title:(NSString*)title text:(NSString*)text {
  const Game* subject = &game;
  __weak LibraryController* weakSelf = self;
  Ask(self, title, [text stringByAppendingString:@"\n\nA report helps to find out why. You see what is in it before it is sent."],
      @"Report It", @"Not Now", false, ^{
        [TopPage(weakSelf) presentViewController:[[ReportPage alloc] initWithGame:subject] animated:YES completion:nil];
      });
}

// The game's own window is up: nothing behind it needs drawing.
- (void)windowAppeared:(UIWindow*)window {
  UIWindow* mine = self.view.window;
  _window = mine ?: _window;
  if (_next && mine && window != mine && window.windowLevel == UIWindowLevelNormal &&
      CGRectGetWidth(window.bounds) >= CGRectGetWidth(mine.bounds)) {
    mine.hidden = YES;
  }
}

#pragma mark Importing

- (void)findNewSince:(std::set<std::string>)before files:(NSArray<NSString*>*)files games:(std::vector<std::string>)games tries:(int)tries
                then:(void (^)(std::vector<std::string>))then {
  for (const Game* game : xenith::EmulatedGames()) {  // new, or there before under the same name
    if (!before.contains(game->id) || [files containsObject:Str(fs::path(game->file).filename().string())]) {
      games.push_back(game->id);
    }
  }
  if (!games.empty() || tries == 0) {
    then(games);
    return;
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
    [self findNewSince:before files:files games:games tries:tries - 1 then:then];
  });
}

- (void)importFolder:(BOOL)folder {
  if (_importing) {
    ShowText(self, @"Still importing", @"Wait until the current import has finished.");
    return;
  }
  UTType* iso = [UTType typeWithFilenameExtension:@"iso"];
  NSArray<UTType*>* types = folder ? @[ UTTypeFolder ] : iso ? @[ iso, UTTypeDiskImage, UTTypeData ] : @[ UTTypeData ];
  __weak LibraryController* weakSelf = self;
  PickFiles(self, types, !folder, ^(NSArray<NSURL*>* urls) { [weakSelf importURLs:urls]; },
            ^{ [weakSelf pickerClosed]; });
}

// Files put into Xenith's folder with the Files app or from a computer.
- (NSArray<NSURL*>*)droppedFiles {
  NSMutableArray<NSURL*>* found = [NSMutableArray array];
  std::error_code ec;
  for (const auto& file : fs::directory_iterator(xenith::DocumentsFolder(), ec)) {
    if (!file.is_regular_file(ec)) {
      continue;
    }
    // A disc is large; a cartridge, also in a .zip, is known by its ending and what is in it.
    std::string ending = file.path().extension().string();
    std::ranges::transform(ending, ending.begin(), [](unsigned char c) { return char(std::tolower(c)); });
    const bool cartridge = std::ranges::contains(std::array<std::string_view, 29>{
        ".keys", ".nsp", ".xci", ".nro", ".nes", ".sfc", ".smc", ".gb", ".gbc", ".gba", ".nds", ".3dsx", ".zip", ".7z", ".md", ".gen", ".smd", ".sms", ".sg", ".gg",
        ".pce", ".sgx", ".cue", ".ccd", ".m3u", ".chd", ".pbp", ".bin", ".rom"}, ending);
    if (file.file_size(ec) > (64u << 20) || (cartridge && xenith::EmulatorFor(file.path()))) {
      [found addObject:[NSURL fileURLWithPath:Str(file.path().string())]];
    }
  }
  return found;
}

// Up to version 135 a firmware .zip was unpacked, and each of its files came to MeloNX as a game.
- (BOOL)offerMisplacedFirmware {
  static BOOL asked = NO;
  const auto& emulators = xenith::Emulators();
  const auto melonx = std::ranges::find(emulators, "switch", &xenith::Emulator::console);
  if (asked || melonx == emulators.end()) {
    return NO;
  }
  const fs::path roms = xenith::EmulatorFolder(*melonx) / "roms";
  if (!xenith::IsFirmwareFolder(roms)) {
    return NO;
  }
  asked = YES;  // once each time Xenith opens
  Ask(self, @"Install the firmware?", @"The files of your Switch's firmware are among the Switch games. Xenith can install them as firmware and take them off the list.",
      @"Install", @"Not Now", false, ^{ [self installMisplacedFirmware:roms]; });
  return YES;
}

- (void)installMisplacedFirmware:(const fs::path&)folder {
  if (_importing) {
    return;
  }
  _importing = YES;
  [_card showTitle:@"Installing the firmware" done:0 total:0];
  _card.hidden = NO;
  const fs::path roms = folder, aside = roms.parent_path() / "firmware-files";
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    // In a folder of their own, as MeloNX takes a whole folder. They come back when it does not work.
    std::error_code ec;
    fs::create_directories(aside, ec);
    for (const fs::path& file : xenith::FirmwareFiles(roms)) {
      fs::rename(file, aside / file.filename(), ec);
    }
    const std::string problem = xenith::InstallFirmware(aside, [](double) {});
    if (!problem.empty()) {
      for (const fs::path& file : xenith::FirmwareFiles(aside)) {
        fs::rename(file, roms / file.filename(), ec);
      }
      fs::remove(aside, ec);
    } else {
      fs::remove_all(aside, ec);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      self->_importing = NO;
      self->_card.hidden = YES;
      xenith::ReloadEmulatedGames();
      [self refresh];
      ShowText(self, problem.empty() ? @"Firmware installed" : @"The firmware was not installed",
               problem.empty() ? @"MeloNX has it now, and its files are no longer among the games." : Str(problem));
    });
  });
}

- (void)offerDroppedFiles {
  if (_importing || _next || self.presentedViewController || [self offerMisplacedFirmware]) {
    return;
  }
  NSArray<NSString*>* asked = [NSUserDefaults.standardUserDefaults stringArrayForKey:@"OfferedFiles"];
  NSMutableArray<NSURL*>* found = [NSMutableArray array];
  for (NSURL* file in [self droppedFiles]) {
    if (![asked containsObject:file.lastPathComponent]) {
      [found addObject:file];
    }
  }
  if (found.count == 0) {
    return;
  }
  // Once per file: an install disc stays where it is after its files were taken from it.
  [NSUserDefaults.standardUserDefaults
      setObject:[asked ?: @[] arrayByAddingObjectsFromArray:[found valueForKey:@"lastPathComponent"]]
         forKey:@"OfferedFiles"];
  Ask(self, found.count == 1 ? @"Import this file?" : [NSString stringWithFormat:@"Import these %tu files?", found.count],
      [[found valueForKey:@"lastPathComponent"] componentsJoinedByString:@"\n"], @"Import", @"Not Now", false,
      ^{ [self importURLs:found]; });
}

// An emulator's import tile (keys, firmware): the picker for its types, then each file to the emulator as that.
- (void)importSetup:(const Game&)tile {
  if (_importing) {
    ShowText(self, @"Still importing", @"Wait until the current import has finished.");
    return;
  }
  const xenith::Emulator* emulator = xenith::EmulatorOf(tile);
  if (!emulator) {
    return;
  }
  NSMutableArray<UTType*>* types = [NSMutableArray array];
  for (const std::string& name : tile.setup) {
    if (UTType* type = [UTType typeWithIdentifier:Str(name)]) {
      [types addObject:type];
    }
  }
  const xenith::Emulator owner = *emulator;
  const std::string item = tile.file;
  NSString* title = Str(tile.title);
  __weak LibraryController* weakSelf = self;
  PickFiles(self, types.count ? types : @[ UTTypeData ], true, ^(NSArray<NSURL*>* urls) {
    LibraryController* library = weakSelf;
    if (!library || urls.count == 0 || library->_importing) {
      return;
    }
    library->_importing = YES;
    [library->_card showTitle:title done:0 total:0];
    library->_card.hidden = NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      NSMutableArray<NSString*>* lines = [NSMutableArray array];
      for (NSURL* url in urls) {
        const BOOL scoped = [url startAccessingSecurityScopedResource];
        NSError* problem = nil;
        [[NSFileCoordinator new] coordinateReadingItemAtURL:url options:0 error:&problem byAccessor:^(NSURL* ready) {
          NSString* name = ready.lastPathComponent;
          const std::string error = xenith::AddToEmulator(owner, ready.fileSystemRepresentation, [library, name](double share) {
            dispatch_async(dispatch_get_main_queue(), ^{ [library->_card showTitle:name done:uint64_t(share * 1000) total:1000]; });
          }, item);
          [lines addObject:error.empty() ? [NSString stringWithFormat:@"%@ was imported.", name]
                                         : [NSString stringWithFormat:@"%@: %@", name, Str(error)]];
        }];
        if (problem) {
          [lines addObject:[NSString stringWithFormat:@"%@ could not be read: %@", url.lastPathComponent, problem.localizedDescription]];
        }
        if (scoped) {
          [url stopAccessingSecurityScopedResource];
        }
        if (IsPickedCopy(url)) {
          [NSFileManager.defaultManager removeItemAtURL:url error:nil];
        }
      }
      dispatch_async(dispatch_get_main_queue(), ^{
        library->_importing = NO;
        library->_card.hidden = YES;
        xenith::ReloadEmulatedGames();
        [library refresh];
        ShowText(library, title, [lines componentsJoinedByString:@"\n\n"]);
      });
    });
  }, ^{ [weakSelf pickerClosed]; });
}

- (void)stopImport {
  if (_stop) {
    _stop->store(true);
  }
}

- (void)importURLs:(NSArray<NSURL*>*)urls { [self importURLs:urls quietly:nil]; }

// Archives among what is imported are unpacked into `folder`, and what is in them takes their place. What was picked stays.
- (NSArray<NSURL*>*)unpacked:(NSArray<NSURL*>*)urls into:(NSURL*)folder stop:(std::shared_ptr<std::atomic<bool>>)stop notes:(NSMutableArray<NSString*>*)notes {
  NSMutableArray<NSURL*>* files = [NSMutableArray array];
  NSMutableSet<NSString*>* done = [NSMutableSet set];
  int number = 0;
  for (NSURL* url in urls) {
    const fs::path file = url.fileSystemRepresentation;
    if ([done containsObject:url.path] || url.hasDirectoryPath || !xenith::IsArchiveName(file.filename().string())) {
      if (![done containsObject:url.path]) {
        [files addObject:url];
      }
      continue;
    }
    std::vector<std::string> names;  // of what was picked in the same folder
    for (NSURL* other in urls) {
      if (fs::path(other.fileSystemRepresentation).parent_path() == file.parent_path()) {
        names.push_back(other.lastPathComponent.precomposedStringWithCanonicalMapping.UTF8String);
      }
    }
    const xenith::ArchiveSet set = xenith::PartsOf(url.lastPathComponent.precomposedStringWithCanonicalMapping.UTF8String, names);
    std::vector<fs::path> parts;
    for (const std::string& name : set.parts) {
      for (NSURL* other in urls) {
        if (fs::path(other.fileSystemRepresentation).parent_path() == file.parent_path() &&
            [other.lastPathComponent.precomposedStringWithCanonicalMapping isEqualToString:Str(name)]) {
          [done addObject:other.path];
          // Fetched first when it is in iCloud or another provider's storage.
          [[NSFileCoordinator new] coordinateReadingItemAtURL:other options:0 error:nil byAccessor:^(NSURL*) {}];
          parts.push_back(other.fileSystemRepresentation);
          break;
        }
      }
    }
    if (!set.missing.empty()) {
      [notes addObject:[NSString stringWithFormat:@"%@: %@ is missing. Pick all parts of the archive together.", url.lastPathComponent, Str(set.missing)]];
      xenith::NoteImportProblem();
      continue;
    }
    if (parts.size() == 1 && !xenith::HasToBeUnpacked(parts.front())) {
      [files addObject:url];
      continue;
    }
    NSString* title = [@"Unpacking " stringByAppendingString:Str(xenith::ArchiveTitle(url.lastPathComponent.UTF8String))];
    LibraryController* library = self;
    CFTimeInterval shown = 0;
    const xenith::UnpackedGames games = xenith::UnpackGames(parts, fs::path(folder.fileSystemRepresentation) / std::to_string(++number), [&, library, title](uint64_t now, uint64_t whole) {
      if (const CFTimeInterval time = CACurrentMediaTime(); time - shown > 0.1) {
        shown = time;
        NSString* its = title;
        dispatch_async(dispatch_get_main_queue(), ^{ [library->_card showTitle:its done:now total:whole]; });
      }
      return !stop->load();
    });
    for (const fs::path& one : games.files) {
      [files addObject:[NSURL fileURLWithPath:Str(one.string())]];
    }
    if (!games.result && games.result.problem != xenith::UnpackProblem::Stopped) {
      [notes addObject:[NSString stringWithFormat:@"%@: %@", url.lastPathComponent, Str(games.result.text)]];
      xenith::NoteImportProblem();
    }
  }
  return files;
}

// `quietly`: a finished download. It tells its own page how it went, and the library stays where the player has it.
- (void)importURLs:(NSArray<NSURL*>*)picked quietly:(xenith::ImportFinished)quietly {
  if (_importing) {
    ShowText(self, @"Still importing", @"Wait until the current import has finished.");
    return;
  }
  _importing = YES;
  _stop = std::make_shared<std::atomic<bool>>(false);
  const auto stop = _stop;
  [_card showTitle:picked.count == 1 ? [@"Importing " stringByAppendingString:picked.firstObject.lastPathComponent] : @"Importing" done:0 total:0];
  _card.hidden = NO;
  UIApplication* app = UIApplication.sharedApplication;
  app.idleTimerDisabled = YES;
  const UIBackgroundTaskIdentifier task = [app beginBackgroundTaskWithName:@"Import" expirationHandler:^{ stop->store(true); }];

  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    const fs::path own = xenith::DocumentsFolder(), games = xenith::GamesFolder();
    NSMutableArray<NSString*>* notes = [NSMutableArray array];
    NSMutableOrderedSet<NSString*>* imported = [NSMutableOrderedSet orderedSet];
    __block BOOL fromSwitch = NO;
    NSMutableArray<NSString*>* emulated = [NSMutableArray array];  // lines about what went to an emulator
    __block BOOL taken = NO;                                       // an emulator took one
    // A disc can be several files: all may be read from the start, and those that name the others come first.
    NSMutableArray<NSURL*>* opened = [NSMutableArray array];
    for (NSURL* url in picked) {
      if ([url startAccessingSecurityScopedResource]) {
        [opened addObject:url];
      }
    }
    // Inside Documents, so that the importer moves what was unpacked; OpenDownloads clears one that was left behind.
    NSURL* const unpacking = [NSURL fileURLWithPath:Str((own / "Downloads" / NSUUID.UUID.UUIDString.UTF8String).string()) isDirectory:YES];
    // Copies that the Files page made for Xenith go there too, so that they are moved on rather than copied once more.
    NSMutableArray<NSURL*>* const here = [NSMutableArray array];
    for (NSURL* url in picked) {
      NSURL* const place = [unpacking URLByAppendingPathComponent:@"Picked" isDirectory:YES];
      NSURL* const file = [place URLByAppendingPathComponent:url.lastPathComponent];
      const bool moved = IsPickedCopy(url) && [NSFileManager.defaultManager createDirectoryAtURL:place withIntermediateDirectories:YES attributes:nil error:nil] &&
                         [NSFileManager.defaultManager moveItemAtURL:url toURL:file error:nil];
      [here addObject:moved ? file : url];
    }
    NSArray<NSURL*>* const urls = [self unpacked:here into:unpacking stop:stop notes:notes];
    NSArray<NSString*>* const naming = @[ @"m3u", @"cue", @"ccd" ];
    NSArray<NSURL*>* const ordered = [urls sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSURL* a, NSURL* b) {
      return [@([naming indexOfObject:a.pathExtension.lowercaseString]) compare:@([naming indexOfObject:b.pathExtension.lowercaseString])];
    }];
    for (NSURL* url in ordered) {
      if (stop->load()) {
        break;
      }
      std::error_code gone;
      if (urls.count > 1 && !url.hasDirectoryPath && !fs::exists(url.fileSystemRepresentation, gone) &&
          (quietly || fs::path(url.fileSystemRepresentation).parent_path() == own || [url.path hasPrefix:unpacking.path])) {
        continue;  // it came in with the disc it belongs to
      }
      NSError* problem = nil;
      // Fetches the file first when it is in iCloud or another provider's storage.
      [[NSFileCoordinator new] coordinateReadingItemAtURL:url options:0 error:&problem byAccessor:^(NSURL* ready) {
        if (xenith::HoldsFirmware(ready.fileSystemRepresentation)) {
          LibraryController* library = self;
          const std::string error = xenith::InstallFirmware(ready.fileSystemRepresentation, [library](double share) {
            dispatch_async(dispatch_get_main_queue(), ^{ [library->_card showTitle:@"Installing the firmware" done:uint64_t(share * 1000) total:1000]; });
          });
          taken = taken || error.empty();
          if (!error.empty()) {
            xenith::NoteImportProblem();
          }
          [emulated addObject:error.empty() ? [NSString stringWithFormat:@"The Switch firmware in %@ was installed for MeloNX.", ready.lastPathComponent]
                                            : [NSString stringWithFormat:@"%@: %@", ready.lastPathComponent, Str(error)]];
          return;
        }
        if (xenith::HasSwitchPart() && xenith::IsSwitchFolder(ready.fileSystemRepresentation)) {
          xenith::ImportSwitchFolder(ready.fileSystemRepresentation, notes, [&] { return stop->load(); });
          fromSwitch = YES;
          return;
        }
        const CFTimeInterval began = CACurrentMediaTime();
        const auto took = [&](const char* what) {  // a step that hangs shows as the last line
          xenith::Log(std::format("import {}: {} after {:.1f} s", ready.lastPathComponent.UTF8String, what, CACurrentMediaTime() - began));
        };
        took("open");
        xenith::Plan plan = xenith::PlanImport(xenith::Games(), games, ready.fileSystemRepresentation, own);
        // Nothing a native port is made from: an emulator's, if one takes it.
        if (plan.steps.empty()) {
          if (const xenith::Emulator* emulator = xenith::EmulatorFor(ready.fileSystemRepresentation)) {
            took(emulator->console.c_str());
            NSString* name = ready.lastPathComponent;
            NSString* title = [NSString stringWithFormat:@"%@ for %@", name, emulator->maker];
            // The update is queued: it keeps its own copies, as a block made in a C++ lambda reaches the lambda's
            // references through the lambda, which is gone when the update runs (a crash when an emulator's last
            // progress came as its import ended).
            LibraryController* library = self;
            const std::string error = xenith::AddToEmulator(*emulator, ready.fileSystemRepresentation, [library, title](double share) {
              dispatch_async(dispatch_get_main_queue(), ^{
                [library->_card showTitle:title done:uint64_t(share * 1000) total:1000];
              });
            });
            taken = taken || error.empty();
            if (!error.empty()) {
              xenith::NoteImportProblem();
            }
            [emulated addObject:error.empty()
                ? [NSString stringWithFormat:@"%@ was added to the %@ games, played by %@.", name, emulator->name, emulator->maker]
                : [NSString stringWithFormat:@"%@: %@", name, Str(error)]];
            return;
          }
        }
        for (const std::string& note : plan.notes) {
          [notes addObject:Str(note)];
        }
        const uint64_t total = plan.Bytes();
        uint64_t before = 0;
        for (const xenith::Step& step : plan.steps) {
          NSString* title = [NSString stringWithFormat:@"%@: %@", Str(step.game->title), Str(step.label).lowercaseString];
          CFTimeInterval shown = 0;
          LibraryController* library = self;
          const std::string error = xenith::RunStep(step, [&, library, title](uint64_t done) {
            if (const CFTimeInterval now = CACurrentMediaTime(); now - shown > 0.1) {
              shown = now;
              const uint64_t sum = before + done, all = total;
              NSString* shownTitle = title;
              dispatch_async(dispatch_get_main_queue(), ^{ [library->_card showTitle:shownTitle done:sum total:all]; });
            }
            return !stop->load();
          });
          before += step.size;
          xenith::Log(std::format("import {} {} ({} bytes{}): {}", step.game->id, step.target.filename().string(),
                                  step.size, step.move ? ", moved" : "", error.empty() ? "done" : error));
          if (error == xenith::kStopped) {
            break;
          }
          if (error.empty()) {
            [imported addObject:Str(step.game->title)];
          } else {
            [notes addObject:[NSString stringWithFormat:@"%@: %@", Str(step.game->title), Str(error)]];
            xenith::NoteImportProblem();
          }
        }
      }];
      if (problem) {
        [notes addObject:[NSString stringWithFormat:@"%@ could not be read: %@", url.lastPathComponent, problem.localizedDescription]];
        xenith::NoteImportProblem();
      }
    }
    for (NSURL* url in opened) {
      [url stopAccessingSecurityScopedResource];
    }
    [NSFileManager.defaultManager removeItemAtURL:unpacking error:nil];  // what nothing had a use for
    dispatch_async(dispatch_get_main_queue(), ^{
      self->_importing = NO;
      self->_card.hidden = YES;
      app.idleTimerDisabled = NO;
      if (fromSwitch) {
        xenith::ReloadSwitchGames();
      }
      const std::set<std::string> before = EmulatedIds();
      if (emulated.count) {
        xenith::ReloadEmulatedGames();
      }
      [self refresh];
      for (const Game& game : xenith::Games()) {
        if (!quietly && [imported containsObject:Str(game.title)]) {
          [self selectGame:&game animated:YES];
          break;
        }
      }
      NSMutableArray<NSString*>* lines = [NSMutableArray array];
      for (const Game& game : xenith::Games()) {
        if ([imported containsObject:Str(game.title)]) {
          const auto missing = xenith::MissingParts(games, game);
          [lines addObject:missing.empty()
              ? [NSString stringWithFormat:@"%@ is ready to play.", Str(game.title)]
              : [NSString stringWithFormat:@"%@ still needs %@.", Str(game.title), Str(missing.front().what).lowercaseString]];
        }
      }
      [lines addObjectsFromArray:emulated];
      [lines addObjectsFromArray:notes];
      // Discs that were copied from rather than moved.
      for (NSURL* file in [self droppedFiles]) {
        if (imported.count && [[urls valueForKey:@"lastPathComponent"] containsObject:file.lastPathComponent]) {
          [lines addObject:[NSString stringWithFormat:@"Xenith no longer uses %@. You can delete it in Files.", file.lastPathComponent]];
        }
      }
      [app endBackgroundTask:task];
      if (quietly) {
        std::vector<std::string> games;
        for (const Game& game : xenith::Games()) {
          if ([imported containsObject:Str(game.title)]) {
            games.push_back(game.id);
          }
        }
        NSString* text = stop->load() ? @"The import was stopped." : lines.count ? [lines componentsJoinedByString:@" "] : @"Xenith found no game in it.";
        const bool worked = !stop->load() && (imported.count || taken || fromSwitch);
        if (!worked && [text containsString:@"not an Xbox 360 disc image"]) {
          text = @"Neither Xenith’s games nor its emulators know this file.";
        }
        if (!taken) {
          quietly(games, text, worked);
          return;
        }
        // The emulator reads its folder again in its own time; the new game is the one that was not there before.
        [self findNewSince:before files:[urls valueForKey:@"lastPathComponent"] games:games tries:12 then:^(std::vector<std::string> all) { quietly(all, text, worked); }];
        return;
      }
      // What came through the Files page: its shaders may be on a drive that Xenith knows.
      for (const Game& game : xenith::Games()) {
        if ([imported containsObject:Str(game.title)] || (fromSwitch && IsSwitch(game) && xenith::HasSwitchData(game))) {
          xenith::FetchShaders(game.id, "", "", {}, ^(bool) {});
        }
      }
      if (stop->load()) {
        [lines insertObject:@"The import was stopped. What had finished is kept." atIndex:0];
      }
      if (lines.count) {
        ShowText(self, imported.count || fromSwitch || emulated.count ? @"Import finished" : @"Nothing was imported", [lines componentsJoinedByString:@"\n\n"]);
      }
    });
  });
}

#pragma mark Tests

// --run <id>:<seconds>,<id>:<seconds>: plays the games one after the other and quits each.
- (void)readTestScript {
  NSArray<NSString*>* arguments = NSProcessInfo.processInfo.arguments;
  const NSUInteger at = [arguments indexOfObject:@"--run"];
  if (const NSUInteger page = [arguments indexOfObject:@"--details"]; page != NSNotFound && page + 1 < arguments.count) {
    [self performSelector:@selector(openPage:) withObject:arguments[page + 1] afterDelay:0.5];
  }
  if (const NSUInteger pick = [arguments indexOfObject:@"--select"]; pick != NSNotFound && pick + 1 < arguments.count) {
    [self performSelector:@selector(selectNamed:) withObject:arguments[pick + 1] afterDelay:0.5];
  }
#if XENITH_PREVIEW
  if (const NSUInteger free = [arguments indexOfObject:@"--getfree"]; free != NSNotFound) {  // --getfree <id,...>: of the Store
    for (NSString* one in [arguments[free + 1] componentsSeparatedByString:@","]) {
      if (const xenith::FreeGame* game = xenith::FreeGameNamed(one.UTF8String)) {
        xenith::GetFreeGame(*game);
      } else {
        xenith::Log("store: not in the list: " + std::string(one.UTF8String));
      }
    }
  }
  if (const NSUInteger trophies = [arguments indexOfObject:@"--trophies"]; trophies != NSNotFound) {
    // --trophies <share,...>: the first games of the list with that many per cent of theirs, written as the runtime does
    size_t at = 0;
    for (NSString* share in [arguments[trophies + 1] componentsSeparatedByString:@","]) {
      const Game& game = xenith::Games()[at++];
      const fs::path folder = xenith::GameFolder(xenith::GamesFolder(), game) / "user/achievements";
      fs::create_directories(folder);
      const xenith::TrophySet set = xenith::TrophiesOf(game);
      std::ofstream file(folder / (game.title_id + ".toml"));
      for (size_t i = 0; i < set.all.size() * size_t(share.integerValue) / 100; ++i) {
        const double when = NSDate.date.timeIntervalSince1970 - 86400.0 * double(at + i * 3);
        file << "[unlocked." << set.all[(i * 7) % set.all.size()].id << "]\nfiletime = " << uint64_t((when + 11644473600.0) * 1e7) << "\n";
      }
    }
  }
  // --again <game,...>: played one hour ago, two hours ago..., every second one with a picture. Until the app ends.
  if (const NSUInteger again = [arguments indexOfObject:@"--again"]; again != NSNotFound && again + 1 < arguments.count) {
    double hours = 0;
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"ContinueRemoved"];
    for (NSString* game in [arguments[again + 1] componentsSeparatedByString:@","]) {
      hours += 1;
      [NSUserDefaults.standardUserDefaults registerDefaults:@{[@"LastPlayed." stringByAppendingString:game] : [NSDate dateWithTimeIntervalSinceNow:-3600 * hours]}];
      if (int(hours) % 2) {
        UIGraphicsImageRenderer* paper = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(960, 540)];
        xenith::KeepLastPicture(game.UTF8String, [paper imageWithActions:^(UIGraphicsImageRendererContext* to) {
          for (int i = 0; i < 12; ++i) {
            [[UIColor colorWithHue:std::fmod(hours * 0.13 + i * 0.02, 1.0) saturation:0.6 brightness:0.25 + i * 0.05 alpha:1] setFill];
            [to fillRect:CGRectMake(i * 80, 0, 80, 540)];
          }
          [@"where it stopped" drawAtPoint:CGPointMake(60, 180) withAttributes:@{NSFontAttributeName : [UIFont boldSystemFontOfSize:90], NSForegroundColorAttributeName : UIColor.whiteColor}];
        }]);
      }
    }
    [self refresh];
  }
#if XENITH_PREVIEW
  if (const NSUInteger fetch = [arguments indexOfObject:@"--fetchagain"]; fetch != NSNotFound && fetch + 1 < arguments.count) {  // a game from its drive
    const std::string id = arguments[fetch + 1].UTF8String;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ xenith::Log(std::format("fetch again {}: {}", id, xenith::GetAgain(id))); });
  }
#endif
  if ([arguments containsObject:@"--bar"]) {  // the bar of a download, without one
    [_transfers setValue:@YES forKey:@"needed"];
    _transfers.alpha = 1;
    [self showTransfers];
    [self.view setNeedsLayout];
  }
  // --measure: once a second the longest frame, and whether every cover in view is its game's
  if ([arguments containsObject:@"--measure"]) {
    [[CADisplayLink displayLinkWithTarget:self selector:@selector(measureFrame:)] addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  }
  if ([arguments containsObject:@"--settings"]) {
    [self performSelector:@selector(showSettings) withObject:nil afterDelay:2.5];
  }
  // --sync <folder of the Mac>, --played <game id>: as after a session
  if (const NSUInteger sync = [arguments indexOfObject:@"--sync"]; sync != NSNotFound && sync + 1 < arguments.count) {
    xenith::SyncWithForTest(arguments[sync + 1]);
  }
  if (const NSUInteger played = [arguments indexOfObject:@"--played"]; played != NSNotFound && played + 1 < arguments.count) {
    if (const Game* game = EntryNamed(arguments[played + 1])) {
      xenith::SavesMayHaveChanged(*game);
    }
  }
  // --page storage|linked|licenses, --shelf <number>, --search <text>, --link <folder of the Mac>
  // The menu over a running game, which the simulator does not have, with two achievements.
  if (const NSUInteger menu = [arguments indexOfObject:@"--menu"]; menu != NSNotFound && menu + 1 < arguments.count) {
    if (const Game* game = EntryNamed(arguments[menu + 1])) {
      [xenith::GameDefaults(*game) setObject:@[
        @{@"id" : @1, @"image" : @1, @"score" : @10, @"name" : @"First Steps", @"done" : @"Finished the first mission", @"todo" : @"Finish the first mission",
          @"unlocked" : @YES, @"time" : @1766400000.0},
        @{@"id" : @2, @"image" : @2, @"score" : @40, @"name" : @"Long Way", @"done" : @"", @"todo" : @"Finish the story", @"unlocked" : @NO, @"time" : @0.0},
      ] forKey:@"XenithAchievements"];
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        std::vector<std::string> none;
        xenith::StartPlay(*game, @"", none);
        xenith::OpenPlayMenu();
      });
    }
  }
  if (const NSUInteger page = [arguments indexOfObject:@"--page"]; page != NSNotFound && page + 1 < arguments.count) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      NSString* name = arguments[page + 1];
      UIViewController* shown = [name isEqualToString:@"storage"]
          ? [[StoragePage alloc] initWithOpenGame:^(const Game& game) { [self showDetails:game]; }]
          : [name isEqualToString:@"licenses"] ? [LicensesPage new]
          : [name isEqualToString:@"saves"] ? [[SavesPage alloc] initWithChanged:^{}]
          : [name isEqualToString:@"discover"] ? [DiscoverPage new]
          : [name isEqualToString:@"health"] ? [HealthPage new]
          : [name isEqualToString:@"gallery"] ? [GalleryPage new]
          : [name isEqualToString:@"tv"] ? [TvPage new]
          : [name isEqualToString:@"backup"] ? [BackupPage new]
          : [name isEqualToString:@"checkbackups"] ? [CheckPage new]
          : [name isEqualToString:@"drives"] ? [DrivesPage new]
          : [name isEqualToString:@"store"] ? [StorePage new]
          : [name isEqualToString:@"collection"] ? [[StorePage alloc] initWithCollection]
          : [name isEqualToString:@"downloads"] ? [DownloadsPage new]
          : [name isEqualToString:@"elsewhere"] ? [ElsewherePage new]
          : [name isEqualToString:@"send"] ? [[SendPage alloc] initWithPlace:nil]
          : [name hasPrefix:@"smart:"] ? [[SmartPage alloc] initWithShelf:*SmartOf(name.UTF8String)]
          : [name hasPrefix:@"game:"] ? [[DetailController alloc] initWithGame:*xenith::LibraryGame([name substringFromIndex:5].UTF8String) library:self]
          : [name hasPrefix:@"journal:"] ? [[JournalPage alloc] initWithGame:*EntryNamed([name substringFromIndex:8]) changed:^{ [self refresh]; }]
          : [name isEqualToString:@"statistics"] ? [StatisticsPage new]
          : [name hasPrefix:@"recap:"] ? [[RecapPage alloc] initWithGame:*xenith::LibraryGame([name substringFromIndex:6].UTF8String) play:nil]
          : [name isEqualToString:@"year"] ? [YearPage new]
          : [name isEqualToString:@"jit"] ? [JITPage new]
          : [name isEqualToString:@"order"] ? [self orderPage]
          : [name isEqualToString:@"theme"] ? [[ThemePage alloc] initWithChanged:nil]
          : [name hasPrefix:@"clip:"] ? [&] {  // clip:<file in the gallery>
              const fs::path file = [xenith::GalleryFolder().path stringByAppendingPathComponent:[name substringFromIndex:5]].UTF8String;
              return [[ClipEditor alloc] initWithClip:file game:"" title:file.parent_path().filename().string()];
            }()
          : [name isEqualToString:@"computer"] ? [ComputerPage new]
          : [name isEqualToString:@"receive"] ? [ReceivePage new]
          : [name hasPrefix:@"sendphone:"] ? [[SendToPhonePage alloc] initWithGame:*EntryNamed([name substringFromIndex:10])]
          : [name isEqualToString:@"controls"] ? [[ControlsPage alloc] initWithGame:nullptr changed:nil]
          : [name isEqualToString:@"import"] ? [[ImportPage alloc] initWithImport:^(NSArray<NSURL*>* files) { [self importOpened:files]; }]
          : [LinkedFolderPage new];
      [self presentViewController:shown animated:NO completion:nil];
    });
  }
  if (const NSUInteger shelf = [arguments indexOfObject:@"--shelf"]; shelf != NSNotFound && shelf + 1 < arguments.count) {
    [self showShelf:Shelf(arguments[shelf + 1].integerValue)];
  }
  if (const NSUInteger search = [arguments indexOfObject:@"--search"]; search != NSNotFound && search + 1 < arguments.count) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      [self startSearch];
      self->_searchField.text = arguments[search + 1];
      [self searchChanged];
    });
  }
  // --recapgame <game's id>: taps Play on it; --page shots:<game's id> opens its pictures
  if (const NSUInteger pick = [arguments indexOfObject:@"--recapgame"]; pick != NSNotFound && pick + 1 < arguments.count) {
    const std::string id = arguments[pick + 1].UTF8String;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      if (const Game* game = xenith::LibraryGame(id)) {
        [self play:*game];
      }
    });
  }
  if (const NSUInteger pick = [arguments indexOfObject:@"--page"]; pick != NSNotFound && pick + 1 < arguments.count && [arguments[pick + 1] hasPrefix:@"shots:"]) {
    const std::string id = [arguments[pick + 1] substringFromIndex:6].UTF8String;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      if (const Game* game = xenith::LibraryGame(id)) {
        xenith::OpenGameGallery(self, id, game->title);
      }
    });
  }
  // --from <game's id> <clip in the gallery> <seconds>: plays on from there
  if (const NSUInteger pick = [arguments indexOfObject:@"--from"]; pick != NSNotFound && pick + 3 < arguments.count) {
    const fs::path clip = [xenith::GalleryFolder().path stringByAppendingPathComponent:arguments[pick + 2]].UTF8String;
    const std::string id = arguments[pick + 1].UTF8String;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      if (const Game* game = xenith::LibraryGame(id)) {
        xenith::PlayFromMoment(*game, Str(xenith::MomentsOf(clip).string()), arguments[pick + 3].doubleValue);
      }
    });
  }
  if (const NSUInteger app = [arguments indexOfObject:@"--open"]; app != NSNotFound && app + 1 < arguments.count) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 2), dispatch_get_main_queue(), ^{
      if (const Game* entry = EntryNamed(arguments[app + 1])) {
        [self play:*entry];
        if (app + 2 < arguments.count && arguments[app + 2].doubleValue > 0) {  // closes it again
          dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(arguments[app + 2].doubleValue * NSEC_PER_SEC)),
                         dispatch_get_main_queue(), ^{ CloseApp(); });
        }
      }
    });
  }
  // --import <folder or file of the Mac>
  if (const NSUInteger import = [arguments indexOfObject:@"--import"]; import != NSNotFound && import + 1 < arguments.count) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      [self importURLs:@[ [NSURL fileURLWithPath:arguments[import + 1]] ]];
    });
  }
  // --menu <0 game|1 cheats|2 app|3 controllers> <game>, --console <name>
  if (const NSUInteger menu = [arguments indexOfObject:@"--menu"]; menu != NSNotFound && menu + 1 < arguments.count) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      const Game* game = menu + 2 < arguments.count ? EntryNamed(arguments[menu + 2]) : nullptr;
      xenith::OpenSwitchMenu(self, game, XenithSwitchMenu(arguments[menu + 1].integerValue), ^{
        xenith::Log("switch menu closed");
        [self refresh];
      });
    });
  }
  if (const NSUInteger console = [arguments indexOfObject:@"--console"]; console != NSNotFound && console + 1 < arguments.count) {
    [self showConsole:arguments[console + 1].UTF8String];
  }
  if (const NSUInteger link = [arguments indexOfObject:@"--link"]; link != NSNotFound && link + 1 < arguments.count) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ LinkForTest(self, arguments[link + 1]); });
  }
  if ([arguments containsObject:@"--lying"]) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      [self.view.window.windowScene
          requestGeometryUpdateWithPreferences:[[UIWindowSceneGeometryPreferencesIOS alloc]
                                                   initWithInterfaceOrientations:UIInterfaceOrientationMaskLandscapeRight]
                                  errorHandler:nil];
    });
  }
  if (const NSUInteger pad = [arguments indexOfObject:@"--pad"]; pad != NSNotFound && pad + 1 < arguments.count) {
    [self performSelector:@selector(playPad:)
               withObject:[[arguments[pad + 1] componentsSeparatedByString:@","] mutableCopy] afterDelay:0.5];
  }
#endif
  if ([arguments containsObject:@"--import-dropped"]) {
    [self performSelector:@selector(importDropped) withObject:nil afterDelay:0.5];
  }
  if (at != NSNotFound && at + 1 < arguments.count) {
    _script = [[arguments[at + 1] componentsSeparatedByString:@","] mutableCopy];
  }
}

#if XENITH_PREVIEW
- (void)measureFrame:(CADisplayLink*)link {
  static CFTimeInterval last = 0, longest = 0, since = 0;
  static int late = 0, all = 0;
  const CFTimeInterval now = CACurrentMediaTime();
  if (last > 0) {
    longest = std::max(longest, now - last);
    late += now - last > 0.034;
    ++all;
  }
  last = now;
  if (now - since > 1) {
    xenith::Log(std::format("measure: {} frames, longest {:.0f} ms, {} over 34 ms; {}", all, longest * 1000, late, _rowsOn ? [_rows check].UTF8String : "tabs"));
    since = now;
    longest = 0;
    late = all = 0;
  }
}

// --pad right,right,a,...: presses them on a virtual controller, one a second.
- (void)playPad:(NSMutableArray<NSString*>*)steps {
  static GCVirtualController* pad;
  if (!pad) {
    GCVirtualControllerConfiguration* setup = [GCVirtualControllerConfiguration new];
    setup.elements = [NSSet setWithArray:@[ GCInputButtonMenu, GCInputDirectionPad, GCInputButtonA, GCInputButtonB, GCInputButtonX, GCInputButtonY,
                                           GCInputLeftShoulder, GCInputRightShoulder, GCInputLeftTrigger, GCInputRightTrigger ]];
    setup.hidden = YES;
    pad = [[GCVirtualController alloc] initWithConfiguration:setup];
    [pad connectWithReplyHandler:^(NSError* error) { NSLog(@"virtual pad: %@", error); }];
    [self performSelector:@selector(playPad:) withObject:steps afterDelay:2];
    return;
  }
  if (steps.count == 0) {
    return;
  }
  NSString* step = steps.firstObject;
  [steps removeObjectAtIndex:0];
  NSDictionary* moves = @{@"left" : @[ @-1, @0 ], @"right" : @[ @1, @0 ], @"up" : @[ @0, @1 ], @"down" : @[ @0, @-1 ]};
  NSDictionary* buttons = @{@"a" : GCInputButtonA, @"b" : GCInputButtonB, @"x" : GCInputButtonX, @"y" : GCInputButtonY, @"menu" : GCInputButtonMenu,
                            @"l1" : GCInputLeftShoulder, @"r1" : GCInputRightShoulder,
                            @"l2" : GCInputLeftTrigger, @"r2" : GCInputRightTrigger};
  NSArray<NSNumber*>* move = moves[step];
  const auto push = ^(BOOL down) {
    if (move) {
      [pad setPosition:down ? CGPointMake(move[0].doubleValue, move[1].doubleValue) : CGPointZero
          forDirectionPadElement:GCInputDirectionPad];
    } else {
      [pad setValue:down ? 1 : 0 forButtonElement:buttons[step]];
    }
  };
  if ([step isEqualToString:@"wait"] || [step isEqualToString:@"leave"]) {  // leave: the held buttons
    NSArray<NSString*>* held = [step isEqualToString:@"leave"] ? @[ GCInputLeftShoulder, GCInputRightShoulder, GCInputButtonMenu ] : @[];
    for (NSString* name in held) {
      [pad setValue:1 forButtonElement:name];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      for (NSString* name in held) {
        [pad setValue:0 forButtonElement:name];
      }
    });
    [self performSelector:@selector(playPad:) withObject:steps afterDelay:3];
    return;
  }
  push(YES);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ push(NO); });
  [self performSelector:@selector(playPad:) withObject:steps afterDelay:1];
}
#endif

- (void)selectNamed:(NSString*)name {
  if (const Game* game = EntryNamed(name)) {
    [self selectGame:game animated:YES];
  }
}

- (void)importDropped {
  [self dismissViewControllerAnimated:NO completion:nil];
  [self importURLs:[self droppedFiles]];
}

- (void)openPage:(NSString*)name {
  if (const Game* game = EntryNamed(name)) {
    [self showDetails:*game];
  }
}

- (void)nextTestStep {
  if (_script.count == 0 || _next) {
    return;
  }
  NSArray<NSString*>* step = [_script.firstObject componentsSeparatedByString:@":"];
  [_script removeObjectAtIndex:0];
  const Game* game = EntryNamed(step.firstObject);
  if (!game && [step.firstObject hasPrefix:@"emu-"]) {  // a native port, played with the emulator
    if (const Game* native = EntryNamed([step.firstObject substringFromIndex:4])) {
      game = xenith::EmulatedVersion(*native);
    }
  }
  if (game && game->app.empty()) {
    if (step.count > 1) {
      [NSClassFromString(@"XenithHost") performSelector:@selector(quitGame) withObject:nil
                                             afterDelay:step[1].doubleValue];
    }
    [self play:*game];
  }
}
@end

static __weak LibraryController* g_library;

static void OverLibrary(void (^then)(LibraryController*)) {
  LibraryController* library = g_library;
  library.presentedViewController ? [library dismissViewControllerAnimated:YES completion:^{ then(library); }] : then(library);
}
void LibraryPlay(const Game& game) {
  const Game* one = &game;
  OverLibrary(^(LibraryController* library) { [library play:*one]; });
}
void LibraryImport() { OverLibrary(^(LibraryController* library) { [library importFolder:NO]; }); }
void LibraryShowTab(NSString* tab) { OverLibrary(^(LibraryController* library) { [library showConsole:tab.UTF8String]; }); }
void LibraryShowGame(const Game& game) { [g_library showDetails:game]; }
void LibraryRefresh() { [g_library refresh]; }
UIViewController* LibraryOrderPage() { return [g_library orderPage]; }

void ShowLibrary(UIWindowScene* scene) {
  static UIWindow* window;
  std::error_code ec;
  fs::create_directories(xenith::GamesFolder(), ec);
  xenith::Log("library opened");
  xenith::CountSessionsInLog();
  xenith::OpenSwitchPart();
  xenith::OpenEmulators();
  xenith::FollowEmulatorAchievements();
  window = [[UIWindow alloc] initWithWindowScene:scene];
  window.tintColor = style::Accent();
  window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  LibraryController* library = [LibraryController new];
  g_library = library;
  window.rootViewController = library;
  [window makeKeyAndVisible];
  xenith::SetDownloadImporter(^bool(NSArray<NSURL*>* files, xenith::ImportFinished done) { return [g_library importDownload:files done:done]; });
  xenith::OpenDownloads();
  xenith::ShowCopiesOutside();
}
