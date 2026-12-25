#import "discover.h"

#include <algorithm>
#include <random>

#import "backup.h"
#import "backup_pages.h"
#import "dialogs.h"
#import "downloads.h"
#import "drive_pages.h"
#import "game_facts.h"
#import "game_status.h"
#import "gallery.h"
#import "health.h"
#import "host.h"
#import "library.h"
#import "play_time.h"
#import "storage.h"
#import "store.h"
#import "style.h"
#import "year_review.h"

using namespace room;
using xenith::Facts;
using xenith::Game;
using xenith::Mood;
using xenith::SmartShelf;
using xenith::Status;

namespace {

double Now() { return NSDate.date.timeIntervalSince1970; }

// What a tile says of a game, by the collection it is in.
NSString* LineFor(const std::string& shelf, const Facts& facts, const Game& game) {
  if (shelf == "almost") return [NSString stringWithFormat:@"%d of %d achievements", facts.got, facts.all];
  if (shelf == "small") return ByteText(facts.size);
  if (shelf == "again" && facts.last > 0) return Ago(facts.last);
  if (shelf == "quick" && facts.sessions) return [Str(xenith::LengthText(facts.played / double(facts.sessions))) stringByAppendingString:@" at a time"];
  if (shelf == "finished" && facts.stars) return xenith::Stars(facts.stars);
  if (shelf == "never") return Str(game.genre);
  return xenith::PlayTimeText(game) ?: Str(game.genre);
}

NSString* CountText(size_t count) { return count == 1 ? @"1 game" : [NSString stringWithFormat:@"%zu games", count]; }

}  // namespace

// ---- The pick ---

// The game that was picked: its cover large, over the same picture out of focus.
@interface PickCard : UIView
- (instancetype)initWithGame:(const Game*)game reason:(NSString*)reason color:(UIColor*)color;
- (CGFloat)heightFor:(CGFloat)width;
@end

@implementation PickCard {
  UIImageView *_back, *_cover;
  UIView *_shade, *_lit;
  UILabel *_title, *_reason, *_meta;
}
- (instancetype)initWithGame:(const Game*)game reason:(NSString*)reason color:(UIColor*)color {
  self = [super initWithFrame:CGRectZero];
  self.backgroundColor = Hex(0x131814);
  self.layer.cornerRadius = 26;
  self.layer.cornerCurve = kCACornerCurveContinuous;
  self.layer.borderWidth = 1;
  self.layer.borderColor = [color colorWithAlphaComponent:0.4].CGColor;
  self.clipsToBounds = YES;
  UIImage* picture = game ? Cover(*game) : nil;
  _back = [[UIImageView alloc] initWithImage:picture];
  _back.contentMode = UIViewContentModeScaleAspectFill;
  _shade = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
  _lit = [UIView new];
  UIView* dark = [[UIView alloc] initWithFrame:_shade.bounds];  // a white cover would leave its text too little contrast
  dark.backgroundColor = [UIColor colorWithWhite:0 alpha:0.42];
  dark.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [((UIVisualEffectView*)_shade).contentView addSubview:dark];
  Glow(_lit.layer, UIColor.blackColor, 18, 0.6f);
  _cover = [[UIImageView alloc] initWithImage:picture ?: Plate(@"dice.fill", color, 132)];
  _cover.contentMode = UIViewContentModeScaleAspectFill;
  _cover.clipsToBounds = YES;
  _cover.layer.cornerRadius = 18;
  _cover.layer.cornerCurve = kCACornerCurveContinuous;
  _title = Words(21, UIFontWeightHeavy, UIColor.whiteColor, 3);
  _title.text = game ? Str(game->title) : @"Nothing fits";
  _title.accessibilityIdentifier = @"picked";
  _reason = Words(15, UIFontWeightSemibold, Lighter(color, 0.55), 3);
  _reason.text = reason;
  _meta = Words(13, UIFontWeightMedium, [UIColor colorWithWhite:1 alpha:0.6]);
  _meta.text = game ? Str(game->genre) : nil;
  for (UIView* view in @[ _back, _shade, _lit, _cover, _title, _reason, _meta ]) {
    [self addSubview:view];
  }
  return self;
}
- (CGFloat)heightFor:(CGFloat)width {
  const CGFloat text = width - 132 - 16 * 3;
  const CGFloat h = [_title sizeThatFits:CGSizeMake(text, 200)].height + [_reason sizeThatFits:CGSizeMake(text, 200)].height + 40;
  return MAX(164, h + 24);
}
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat w = self.bounds.size.width, h = self.bounds.size.height, text = w - 132 - 48;
  _back.frame = CGRectInset(self.bounds, -20, -20);
  _shade.frame = self.bounds;
  _lit.frame = _cover.frame = CGRectMake(16, (h - 132) / 2, 132, 132);
  _lit.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_lit.bounds cornerRadius:18].CGPath;
  const CGFloat a = std::ceil([_title sizeThatFits:CGSizeMake(text, 200)].height), b = std::ceil([_reason sizeThatFits:CGSizeMake(text, 200)].height);
  CGFloat y = (h - a - b - 30) / 2;
  _title.frame = CGRectMake(164, y, text, a);
  _meta.frame = CGRectMake(164, y + a + 3, text, 17);
  _reason.frame = CGRectMake(164, y + a + 28, text, b);
}
// Out of a small tilt, as a card that is laid down.
- (void)deal {
  if (Still()) {
    return;
  }
  self.transform = CGAffineTransformRotate(CGAffineTransformMakeScale(0.9, 0.9), -0.05);
  self.alpha = 0;
  [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.7 initialSpringVelocity:0.6 options:UIViewAnimationOptionAllowUserInteraction animations:^{
    self.transform = CGAffineTransformIdentity;
    self.alpha = 1;
  } completion:nil];
}
@end

// ---- Discover ---

@implementation DiscoverPage {
  std::vector<Facts> _facts;
  std::set<std::string> _seen;  // picked already, since the choices were last changed
  const Game* _game;
  NSString* _reason;
  NSInteger _time, _mood;
  BOOL _picked, _deal;
}

- (instancetype)init {
  self = [super initWithTitle:@"Discover" color:Hex(0xC07BFF)];
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  _time = [defaults objectForKey:@"PickTime"] ? std::clamp<NSInteger>([defaults integerForKey:@"PickTime"], 0, 2) : 1;
  _mood = std::clamp<NSInteger>([defaults integerForKey:@"PickMood"], 0, 2);
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(rebuild) name:xenith::DownloadsChanged object:nil];
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  _facts = xenith::LibraryFacts();
  __weak DiscoverPage* weakSelf = self;
  xenith::MeasureLibrary(^{ [weakSelf reload]; });
}

- (void)reload {
  _facts = xenith::LibraryFacts();
  if (_game && !xenith::LibraryGame(_game->id)) {
    _picked = NO;  // it was removed meanwhile
  }
  [self rebuild];
}

- (void)pick {
  static std::mt19937 random(std::random_device{}());
  const int minutes[] = {15, 60, 180};
  const auto chance = [] { return std::uniform_real_distribution<>(0, 1)(random); };
  xenith::Pick pick = xenith::PickGame(_facts, minutes[_time], Mood(_mood), _seen, xenith::PhoneIsHot(), Now(), chance);
  if (!pick.game && !_seen.empty()) {  // all were shown: from the beginning
    const std::set<std::string> last = _game ? std::set{_game->id} : std::set<std::string>();
    _seen.clear();
    pick = xenith::PickGame(_facts, minutes[_time], Mood(_mood), last, xenith::PhoneIsHot(), Now(), chance);
    if (!pick.game) {
      pick = xenith::PickGame(_facts, minutes[_time], Mood(_mood), {}, xenith::PhoneIsHot(), Now(), chance);
    }
  }
  _game = pick.game ? xenith::LibraryGame(pick.game->id) : nullptr;
  _reason = pick.game ? Str(pick.reason) : _mood == 1 ? @"You have tried every game that is ready. Import another one." : _mood == 2
      ? @"No game is begun yet. Try Something New." : @"No game is ready to play yet. Import one first.";
  if (pick.game) {
    _seen.insert(pick.game->id);
  }
  _picked = _deal = YES;
}

- (void)choose:(NSInteger*)which key:(NSString*)key to:(NSInteger)value {
  *which = value;
  [NSUserDefaults.standardUserDefaults setInteger:value forKey:key];
  _seen.clear();
  [self pick];
  [self rebuild];
}

- (void)show:(const std::string&)shelf {
  [self presentViewController:[[SmartPage alloc] initWithShelf:*xenith::SmartShelfNamed(shelf)] animated:YES completion:nil];
}

- (void)build {
  __weak DiscoverPage* weakSelf = self;
  if (!_picked) {
    [self pick];
  }
  [self heading:@"What Should I Play?"];
  self.y += 2;
  [self choices:@[ @"15 Minutes", @"An Hour", @"All Evening" ] symbols:@[ @"timer", @"clock.fill", @"moon.stars.fill" ] chosen:_time action:^(NSInteger index) {
    DiscoverPage* page = weakSelf;
    [page choose:&page->_time key:@"PickTime" to:index];
  }];
  self.y -= 8;
  [self choices:@[ @"Surprise Me", @"Something New", @"Carry On" ] symbols:@[ @"dice.fill", @"sparkles", @"arrow.uturn.forward" ] chosen:_mood
         action:^(NSInteger index) {
           DiscoverPage* page = weakSelf;
           [page choose:&page->_mood key:@"PickMood" to:index];
         }];
  PickCard* card = [[PickCard alloc] initWithGame:_game reason:_reason color:self.color];
  [self put:card height:[card heightFor:[self wide]] gap:14];
  if (_deal) {
    [card deal];
    _deal = NO;
  }
  const Game* game = _game;
  if (game) {
    [self buttons:@[
      style::Button(@"Play", @"play.fill", true, ^{ LibraryPlay(*game); }),
      style::Button(@"Another", @"dice", false, ^{
        [[UIImpactFeedbackGenerator new] impactOccurred];
        [weakSelf pick];
        [weakSelf rebuild];
      }),
      style::Button(@"Details", @"info.circle", false, ^{ LibraryShowGame(*game); }),
    ]];
  } else {
    [self buttons:@[ style::Button(@"Import Games", @"square.and.arrow.down", true, ^{ LibraryImport(); }) ]];
  }

  const double now = Now();
  const auto count = [&](const std::string& shelf) { return xenith::ShelfGames(shelf, self->_facts, now).size(); };
  [self heading:@"Your Games"];
  NSMutableArray *figures = [NSMutableArray array], *names = [NSMutableArray array], *symbols = [NSMutableArray array], *colors = [NSMutableArray array];
  std::vector<std::string> ids;
  for (const SmartShelf& shelf : xenith::SmartShelves()) {
    if (shelf.of_status) {
      [figures addObject:[@(count(shelf.id)) stringValue]];
      [names addObject:Str(shelf.name)];
      [symbols addObject:Str(shelf.symbol)];
      [colors addObject:Hex(shelf.color)];
      ids.push_back(shelf.id);
    }
  }
  [self figures:figures names:names symbols:symbols colors:colors action:^(NSInteger index) { [weakSelf show:ids[size_t(index)]]; }];

  [self heading:@"More Games"];
  [self cards:@[ [[RoomCard alloc] initWithSymbol:@"bag.fill" color:Hex(0x3DDC97) title:@"Store" line:@"Free games from their makers, and your own collection on your drive."
                                             value:nil action:^{ [weakSelf presentViewController:[StorePage new] animated:YES completion:nil]; }] ]];

  [self heading:@"Collections That Fill Themselves"];
  NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
  for (const SmartShelf& shelf : xenith::SmartShelves()) {
    if (shelf.of_status) {
      continue;
    }
    const std::string id = shelf.id;
    const size_t games = count(id);
    RoomCard* one = [[RoomCard alloc] initWithSymbol:Str(shelf.symbol) color:Hex(shelf.color) title:Str(shelf.name) line:Str(shelf.about)
                                               value:[@(games) stringValue] action:^{ [weakSelf show:id]; }];
    one.alpha = games ? 1 : 0.6;
    [cards addObject:one];
  }
  [self cards:cards];

  [self cards:@[ [[RoomCard alloc] initWithSymbol:@"calendar" color:Hex(0xFFC857) title:@"Year in Review" line:@"Your games, months and records, as a picture to share."
                                             value:nil action:^{ [weakSelf presentViewController:[YearPage new] animated:YES completion:nil]; }] ]];

  [self heading:@"Look After Your Library"];
  const size_t active = xenith::ActiveDownloads();
  uint64_t idle = 0;
  for (const Facts* one : xenith::IdleGames(_facts, now)) {
    idle += one->size;
  }
  [self cards:@[
    [[RoomCard alloc] initWithSymbol:@"externaldrive.fill.badge.wifi" color:Hex(0xFF8A5B) title:@"Network Drives" line:@"Copy games from a drive in your home, or to it."
                               value:nil action:^{ [weakSelf presentViewController:[DrivesPage new] animated:YES completion:nil]; }],
    [[RoomCard alloc] initWithSymbol:@"arrow.down" color:Hex(0x5AB6FF) title:@"Downloads" line:active ? @"Copying now." : @"What is on its way to this phone."
                               value:active ? [@(active) stringValue] : nil action:^{ [weakSelf presentViewController:[DownloadsPage new] animated:YES completion:nil]; }],
    [[RoomCard alloc] initWithSymbol:@"checkmark.shield" color:Hex(0x5AB6FF) title:@"Backups" line:@"New games and changed saves to your drive, and whether they are still there."
                               value:nil action:^{ [weakSelf presentViewController:[BackupPage new] animated:YES completion:nil]; }],
    [[RoomCard alloc] initWithSymbol:@"photo.on.rectangle.angled" color:Hex(0xB98CFF) title:@"Gallery" line:@"Screenshots and clips from your games."
                               value:nil action:^{ xenith::OpenGallery(weakSelf); }],
    [[RoomCard alloc] initWithSymbol:@"stethoscope" color:Hex(0x8CFA1A) title:@"Health Check" line:@"Are all games whole and ready?"
                               value:nil action:^{ [weakSelf presentViewController:[HealthPage new] animated:YES completion:nil]; }],
    [[RoomCard alloc] initWithSymbol:@"internaldrive.fill" color:Hex(0x62E6E8) title:@"Storage"
                                line:idle ? [ByteText(idle) stringByAppendingString:@" in games you have not touched in months."] : @"What each game takes."
                               value:nil action:^{
                                 [weakSelf presentViewController:[[StoragePage alloc] initWithOpenGame:^(const Game& one) { LibraryShowGame(one); }]
                                                        animated:YES completion:nil];
                               }],
  ]];
}
@end

// ---- One collection ---

@implementation SmartPage {
  const SmartShelf* _shelf;
}

- (instancetype)initWithShelf:(const SmartShelf&)shelf {
  self = [super initWithTitle:Str(shelf.name) color:Hex(shelf.color)];
  _shelf = &shelf;
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  if (!xenith::LibraryMeasured()) {
    __weak SmartPage* weakSelf = self;
    xenith::MeasureLibrary(^{ [weakSelf rebuild]; });
  }
}

- (void)build {
  const std::vector<Facts> facts = xenith::LibraryFacts();
  const auto games = xenith::ShelfGames(_shelf->id, facts, Now());
  const bool kept = [xenith::SmartTabs() containsObject:Str(_shelf->id)];
  __weak SmartPage* weakSelf = self;

  UIView* head = [UIView new];
  UIImageView* plate = [[UIImageView alloc] initWithImage:Plate(Str(_shelf->symbol), self.color, 76)];
  plate.frame = CGRectMake(0, 0, 76, 76);
  Glow(plate.layer, self.color, 20, 0.6f);
  UILabel* count = Words(22, UIFontWeightHeavy, UIColor.whiteColor);
  count.text = CountText(games.size());
  count.frame = CGRectMake(94, 6, [self wide] - 94, 28);
  UILabel* about = Words(14, UIFontWeightMedium, style::Quiet(), 2);
  about.text = Str(_shelf->about);
  about.frame = CGRectMake(94, 36, [self wide] - 94, 38);
  for (UIView* view in @[ plate, count, about ]) {
    [head addSubview:view];
  }
  [self put:head height:76 gap:18];
  const std::string id = _shelf->id;
  NSMutableArray<UIButton*>* buttons = [NSMutableArray arrayWithObject:
      style::Button(kept ? @"Remove Tab" : @"Keep as a Tab", kept ? @"minus" : @"pin.fill", !kept && !games.empty(), ^{
        xenith::SetSmartTab(id, !kept);
        LibraryRefresh();
        [weakSelf rebuild];
      })];
  if (kept) {
    [buttons addObject:style::Button(@"Open Tab", @"arrow.up.right", true, ^{ LibraryShowTab(Str("smart:" + id)); })];
  }
  [self buttons:buttons];
  NSMutableArray<RoomTile*>* tiles = [NSMutableArray array];
  for (const Facts* one : games) {
    const Game* game = xenith::LibraryGame(one->id);
    RoomTile* tile = [[RoomTile alloc] initWithGame:*game line:LineFor(id, *one, *game) action:^{ LibraryShowGame(*game); }];
    tile.tint = Lighter(self.color, 0.35);
    if (!_shelf->of_status) {
      tile.badge = xenith::StatusBadge(one->status, 34);
    }
    [tiles addObject:tile];
  }
  if (tiles.count) {
    [self tiles:tiles];
  } else {
    [self text:_shelf->of_status ? @"Open a game’s page, or hold its cover, and choose Status." : @"Nothing here yet. It fills by itself as you play."];
  }
}
@end
