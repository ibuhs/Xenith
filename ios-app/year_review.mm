#import "year_review.h"

#include <algorithm>
#include <set>

#import "dialogs.h"
#import "emulators.h"
#import "host.h"
#import "library.h"
#import "play_time.h"
#import "style.h"
#import "switch_games.h"
#import "trophies.h"
#include "year_rules.h"

using namespace room;
using xenith::Game;

namespace {

UIColor* Gold() { return Hex(0xFFC857); }

NSString* HoursText(double seconds) {
  const long minutes = long(seconds / 60);
  return minutes < 60 ? [NSString stringWithFormat:@"%ld min", minutes] : [Number((minutes + 30) / 60) stringByAppendingString:minutes < 90 ? @" hour" : @" hours"];
}

NSString* Many(long count, NSString* one, NSString* more) { return [NSString stringWithFormat:@"%@ %@", Number(count), count == 1 ? one : more]; }

NSCalendar* Calendar() { return [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian]; }

NSString* DayText(const std::string& date) {
  NSDateFormatter* write = [NSDateFormatter new];
  [write setLocalizedDateFormatFromTemplate:@"MMMMd"];
  write.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
  return [write stringFromDate:[NSDate dateWithTimeIntervalSince1970:double(xenith::DayNumber(date)) * 86400 + 43200]];
}

struct Review {
  std::string year;
  xenith::YearOfPlay play;
  std::vector<std::pair<const Game*, double>> top;  // five at most
  NSString* console = nil;                          // the most played one
  int unlocked = 0, begun = 0;                      // achievements; games never played before the year
  NSString *month = nil, *weekday = nil;
};

std::vector<const Game*> Everything() {
  std::vector<const Game*> all;
  std::set<std::string> seen;
  const auto add = [&](const Game& game) {
    if (seen.insert(game.id).second) {
      all.push_back(&game);
    }
  };
  for (const Game& game : xenith::Games()) add(game);
  for (const Game* game : xenith::SwitchGames()) add(*game);
  for (const Game* game : xenith::EmulatedGames()) add(*game);
  return all;
}

// The years with play in them, the newest first.
std::vector<std::string> Years() {
  std::set<std::string, std::greater<>> years;
  for (const Game* game : Everything()) {
    for (const auto& [date, seconds] : xenith::PlayDays(game->id)) {
      if (seconds >= 60 && xenith::DayNumber(date) >= 0) {
        years.insert(date.substr(0, 4));
      }
    }
  }
  return {years.begin(), years.end()};
}

Review ReviewOf(const std::string& year) {
  Review review{.year = year};
  std::map<std::string, std::map<std::string, double>> played;
  std::map<std::string, const Game*> named;
  for (const Game* game : Everything()) {
    played[game->id] = xenith::PlayDays(game->id);
    named[game->id] = game;
  }
  review.play = xenith::LookBack(year, played);
  std::map<std::string, double> consoles;
  for (const auto& [id, seconds] : review.play.games) {
    const Game* game = named[id];
    if (review.top.size() < 5) {
      review.top.emplace_back(game, seconds);
    }
    consoles[game->console] += seconds;
    review.begun += std::ranges::none_of(played[id], [&](const auto& day) { return day.first < year; });
  }
  if (!consoles.empty()) {
    review.console = ConsoleTitle(std::ranges::max_element(consoles, {}, &std::pair<const std::string, double>::second)->first);
  }
  NSCalendar* calendar = Calendar();
  for (const xenith::TrophySet& set : xenith::AllTrophies()) {
    for (const xenith::Trophy& trophy : set.all) {
      review.unlocked += trophy.unlocked && trophy.time > 0 &&
          [calendar component:NSCalendarUnitYear fromDate:[NSDate dateWithTimeIntervalSince1970:trophy.time]] == std::atoi(year.c_str());
    }
  }
  const auto& months = review.play.months;
  const auto& days = review.play.weekdays;
  review.month = calendar.standaloneMonthSymbols[NSUInteger(std::ranges::max_element(months) - months.begin())];
  review.weekday = calendar.standaloneWeekdaySymbols[NSUInteger(std::ranges::max_element(days) - days.begin())];
  return review;
}

NSDictionary* Look(CGFloat size, UIFontWeight weight, UIColor* color, NSTextAlignment side = NSTextAlignmentLeft) {
  NSMutableParagraphStyle* lines = [NSMutableParagraphStyle new];
  lines.alignment = side;
  lines.lineBreakMode = NSLineBreakByTruncatingTail;
  return @{NSFontAttributeName : style::Text(size, weight), NSForegroundColorAttributeName : color, NSParagraphStyleAttributeName : lines};
}

// Smaller until it fits its line.
void Fitted(NSString* text, CGRect r, CGFloat size, UIFontWeight weight, UIColor* color, NSTextAlignment side = NSTextAlignmentLeft) {
  while (size > 18 && [text sizeWithAttributes:Look(size, weight, color)].width > r.size.width) {
    size -= 2;
  }
  [text drawInRect:r withAttributes:Look(size, weight, color, side)];
}

// The picture to share, 1080 by 1920.
UIImage* Poster(const Review& review) {
  UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat new];
  format.scale = 1;
  format.opaque = YES;
  UIGraphicsImageRenderer* canvas = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1080, 1920) format:format];
  return [canvas imageWithActions:^(UIGraphicsImageRendererContext* context) {
    CGContextRef to = context.CGContext;
    UIColor* quiet = [UIColor colorWithWhite:1 alpha:0.62];
    Shade(to, [UIBezierPath bezierPathWithRect:CGRectMake(0, 0, 1080, 1920)], @[ Hex(0x2A1F08), Hex(0x0A0D0B), Hex(0x0E1C08) ], CGPointMake(0, 0), CGPointMake(1080, 1920));
    [@"My Year in Games" drawInRect:CGRectMake(80, 96, 920, 60) withAttributes:Look(44, UIFontWeightSemibold, quiet)];
    [Str(review.year) drawInRect:CGRectMake(72, 138, 936, 230) withAttributes:Look(190, UIFontWeightBlack, Gold())];
    // The first game large, the others beside each other below it.
    CGFloat y = 400;
    for (size_t i = 0; i < review.top.size(); ++i) {
      const auto& [game, seconds] = review.top[i];
      const CGRect cover = i == 0 ? CGRectMake(80, y, 400, 400) : CGRectMake(80 + CGFloat(i - 1) * 236, 860, 212, 212);
      const CGFloat round = i == 0 ? 44 : 26;
      CGContextSaveGState(to);
      [[UIBezierPath bezierPathWithRoundedRect:cover cornerRadius:round] addClip];
      if (UIImage* picture = Cover(*game)) {
        const CGFloat k = MAX(cover.size.width / picture.size.width, cover.size.height / picture.size.height);
        const CGSize size = CGSizeMake(picture.size.width * k, picture.size.height * k);
        [picture drawInRect:CGRectMake(CGRectGetMidX(cover) - size.width / 2, CGRectGetMidY(cover) - size.height / 2, size.width, size.height)];
      } else {
        [Hex(0x243028) setFill];
        UIRectFill(cover);
        [Str(game->title) drawInRect:CGRectInset(cover, 16, 40) withAttributes:Look(i ? 26 : 44, UIFontWeightBold, UIColor.whiteColor, NSTextAlignmentCenter)];
      }
      CGContextRestoreGState(to);
      if (i == 0) {
        [@"Most played" drawInRect:CGRectMake(520, y + 60, 480, 50) withAttributes:Look(34, UIFontWeightSemibold, quiet)];
        NSMutableDictionary* look = [Look(56, UIFontWeightHeavy, UIColor.whiteColor) mutableCopy];
        NSMutableParagraphStyle* lines = [NSMutableParagraphStyle new];
        lines.lineBreakMode = NSLineBreakByWordWrapping;
        look[NSParagraphStyleAttributeName] = lines;
        [Str(game->title) drawWithRect:CGRectMake(520, y + 108, 490, 205) options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
                            attributes:look context:nil];
        [HoursText(seconds) drawInRect:CGRectMake(520, y + 326, 480, 60) withAttributes:Look(44, UIFontWeightBold, Gold())];
      } else {
        [HoursText(seconds) drawInRect:CGRectMake(cover.origin.x, 1084, 212, 40) withAttributes:Look(28, UIFontWeightSemibold, quiet, NSTextAlignmentCenter)];
      }
    }
    NSArray<NSArray<NSString*>*>* facts = @[
      @[ HoursText(review.play.seconds), @"played" ], @[ Number(NSInteger(review.play.games.size())), review.play.games.size() == 1 ? @"game" : @"games" ],
      @[ Number(review.play.days), review.play.days == 1 ? @"day" : @"days" ], @[ Number(review.play.streak), @"days in a row at best" ],
      @[ Number(review.unlocked), review.unlocked == 1 ? @"achievement" : @"achievements" ], @[ review.console ?: @"", @"favorite console" ],
    ];
    [facts enumerateObjectsUsingBlock:^(NSArray<NSString*>* fact, NSUInteger index, BOOL*) {
      const CGRect card = CGRectMake(80 + CGFloat(index % 2) * 470, 1170 + CGFloat(index / 2) * 188, 450, 168);
      [[UIColor colorWithWhite:1 alpha:0.08] setFill];
      [[UIBezierPath bezierPathWithRoundedRect:card cornerRadius:34] fill];
      Fitted(fact[0], CGRectMake(card.origin.x + 32, card.origin.y + 26, 386, 74), 58, UIFontWeightHeavy, UIColor.whiteColor);
      Fitted(fact[1], CGRectMake(card.origin.x + 32, card.origin.y + 104, 386, 40), 30, UIFontWeightMedium, quiet);
    }];
    [@"Played with Xenith" drawInRect:CGRectMake(80, 1788, 920, 50) withAttributes:Look(34, UIFontWeightSemibold, quiet, NSTextAlignmentCenter)];
  }];
}

}  // namespace

// Twelve bars, one for each month.
@interface MonthBars : UIView
- (instancetype)initWithMonths:(const std::array<double, 12>&)months;
@end

@implementation MonthBars {
  std::array<double, 12> _months;
}
- (instancetype)initWithMonths:(const std::array<double, 12>&)months {
  self = [super initWithFrame:CGRectZero];
  _months = months;
  self.backgroundColor = UIColor.clearColor;
  self.contentMode = UIViewContentModeRedraw;
  self.isAccessibilityElement = YES;
  NSMutableArray<NSString*>* said = [NSMutableArray array];
  for (size_t i = 0; i < 12; ++i) {
    if (months[i] >= 60) {
      [said addObject:[NSString stringWithFormat:@"%@ %@", Calendar().standaloneMonthSymbols[i], HoursText(months[i])]];
    }
  }
  self.accessibilityLabel = [@"Play by month: " stringByAppendingString:[said componentsJoinedByString:@", "]];
  return self;
}
- (void)drawRect:(CGRect)r {
  const double most = std::max(1.0, *std::ranges::max_element(_months));
  const CGFloat gap = 7, w = (r.size.width - gap * 11) / 12, high = r.size.height - 42;
  for (size_t i = 0; i < 12; ++i) {
    const CGFloat x = CGFloat(i) * (w + gap), h = MAX(4, high * _months[i] / most);
    UIBezierPath* bar = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, 20 + high - h, w, h) cornerRadius:MIN(6, w / 2)];
    _months[i] >= 60 ? Shade(UIGraphicsGetCurrentContext(), bar, @[ Gold(), Hex(0xFF8A3D) ], CGPointMake(0, 20 + high - h), CGPointMake(0, 20 + high))
                     : ([[UIColor colorWithWhite:1 alpha:0.12] setFill], [bar fill]);
    if (_months[i] >= 60 && _months[i] == most) {
      const CGRect over = CGRectMake(MIN(MAX(0, x + w / 2 - 50), r.size.width - 100), high - h + 1, 100, 17);
      [HoursText(_months[i]) drawInRect:over withAttributes:Look(12, UIFontWeightSemibold, UIColor.whiteColor, NSTextAlignmentCenter)];
    }
    [Calendar().veryShortStandaloneMonthSymbols[i] drawInRect:CGRectMake(x - 4, r.size.height - 18, w + 8, 16)
                                               withAttributes:Look(12, UIFontWeightMedium, style::Quiet(), NSTextAlignmentCenter)];
  }
}
@end

@implementation YearPage {
  std::vector<std::string> _years;
  NSInteger _chosen;
}

- (instancetype)init {
  self = [super initWithTitle:@"Year in Review" color:Gold()];
  _years = Years();
  return self;
}

- (void)reload {
  _years = Years();
  _chosen = std::clamp<NSInteger>(_chosen, 0, std::max<NSInteger>(0, NSInteger(_years.size()) - 1));
  [self rebuild];
}

- (void)share:(const std::string&)year {
  NSData* data = UIImageJPEGRepresentation(Poster(ReviewOf(year)), 0.92);
  NSURL* file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"My Year in Games %s.jpg", year.c_str()]]];
  if ([data writeToURL:file atomically:YES]) {
    ShareFiles(self, @[ file ]);
  }
}

- (void)build {
  __weak YearPage* weakSelf = self;
  if (_years.empty()) {
    [self text:@"Play a game for a minute, and your year begins here."];
    return;
  }
  if (_years.size() > 1) {
    NSMutableArray *names = [NSMutableArray array], *symbols = [NSMutableArray array];
    for (size_t i = 0; i < std::min<size_t>(4, _years.size()); ++i) {
      [names addObject:Str(_years[i])];
      [symbols addObject:@"calendar"];
    }
    [self choices:names symbols:symbols chosen:_chosen action:^(NSInteger index) {
      if (YearPage* page = weakSelf) {
        page->_chosen = index;
        [page rebuild];
      }
    }];
  }
  const std::string year = _years[size_t(_chosen)];
  const Review review = ReviewOf(year);
  UILabel* large = Words(76, UIFontWeightBlack, Gold());
  large.text = Str(year);
  Glow(large.layer, Gold(), 24, 0.5f);
  [self put:large height:82 gap:2];
  [self text:[NSString stringWithFormat:@"You played %@ on %@, in %@.", HoursText(review.play.seconds), Many(review.play.days, @"day", @"days"),
                                        Many(long(review.play.games.size()), @"game", @"games")]];
  [self figures:@[ Number(review.play.days), Number(review.play.streak), Number(review.unlocked), Number(review.begun) ]
          names:@[ @"Days", @"In a Row", @"Achievements", @"New Games" ]
        symbols:@[ @"calendar", @"flame.fill", @"trophy.fill", @"sparkles" ]
         colors:@[ Hex(0x5AB6FF), Hex(0xFF8A5B), Gold(), Hex(0x8CFA1A) ] action:nil];

  [self heading:@"Your Games of the Year"];
  NSMutableArray<RoomTile*>* tiles = [NSMutableArray array];
  for (size_t i = 0; i < review.top.size(); ++i) {
    const Game* game = review.top[i].first;
    [tiles addObject:[[RoomTile alloc] initWithGame:*game line:[NSString stringWithFormat:@"%zu.  %@", i + 1, HoursText(review.top[i].second)]
                                             action:^{ LibraryShowGame(*game); }]];
  }
  [self tiles:tiles];

  [self heading:@"Through the Year"];
  [self put:[[MonthBars alloc] initWithMonths:review.play.months] height:170 gap:16];
  NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
  const auto fact = [&](NSString* symbol, unsigned color, NSString* title, NSString* line) {
    RoomCard* card = [[RoomCard alloc] initWithSymbol:symbol color:Hex(color) title:title line:line value:nil action:nil];
    card.plain = YES;
    [cards addObject:card];
  };
  if (review.console) {
    fact(@"gamecontroller.fill", 0x8CFA1A, review.console, @"Your console of the year.");
  }
  if (!review.play.longest.empty()) {
    fact(@"moon.stars.fill", 0xB98CFF, DayText(review.play.longest), [NSString stringWithFormat:@"Your longest day: %@.", HoursText(review.play.longest_seconds)]);
  }
  fact(@"chart.bar.fill", 0xFF8A5B, review.month, @"Your busiest month.");
  fact(@"calendar", 0x5AB6FF, review.weekday, @"The day of the week you play most.");
  [self cards:cards];
  [self buttons:@[ style::Button(@"Share My Year", @"square.and.arrow.up", true, ^{ [weakSelf share:year]; }) ]];
#if XENITH_PREVIEW
  if ([NSProcessInfo.processInfo.arguments containsObject:@"--poster"]) {
    [UIImagePNGRepresentation(Poster(review)) writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:@"poster.png"] atomically:YES];
  }
#endif
}
@end
