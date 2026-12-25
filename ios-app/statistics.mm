#import "statistics.h"

#include <algorithm>
#include <map>

#import "dialogs.h"
#import "emulators.h"
#import "host.h"
#include "performance.h"
#import "play_time.h"
#import "style.h"
#import "switch_games.h"
#import "year_review.h"

using xenith::Game;

namespace {

NSString* PlayedText(double seconds) {
  const long minutes = long(seconds / 60);
  return minutes < 60 ? [NSString stringWithFormat:@"%ld min", minutes]
      : minutes % 60 ? [NSString stringWithFormat:@"%ld h %ld min", minutes / 60, minutes % 60]
                     : [NSString stringWithFormat:@"%ld h", minutes / 60];
}

// One bar for each day, the hours above it.
UIView* Bars(NSArray<NSNumber*>* seconds, NSArray<NSString*>* names) {
  const double most = std::max(1.0, [[seconds valueForKeyPath:@"@max.self"] doubleValue]);
  UIStackView* bars = [UIStackView new];
  bars.distribution = UIStackViewDistributionFillEqually;
  bars.alignment = UIStackViewAlignmentBottom;
  bars.spacing = 8;
  [seconds enumerateObjectsUsingBlock:^(NSNumber* amount, NSUInteger index, BOOL*) {
    const double played = amount.doubleValue;
    UILabel* value = style::Label(style::Text(11), UIColor.whiteColor);
    value.textAlignment = NSTextAlignmentCenter;
    value.adjustsFontSizeToFitWidth = YES;
    value.minimumScaleFactor = 0.7;
    value.text = played < 60 ? @" " : played < 3600 ? [NSString stringWithFormat:@"%.0f m", played / 60]
                                                     : [NSString stringWithFormat:@"%.1f h", played / 3600];
    UIView* bar = [UIView new];
    bar.backgroundColor = played >= 60 ? style::Accent() : style::Line();
    bar.layer.cornerRadius = 4;
    [bar.heightAnchor constraintEqualToConstant:std::max(4.0, 90 * played / most)].active = YES;
    UILabel* day = style::Label(style::Text(12), style::Quiet());
    day.textAlignment = NSTextAlignmentCenter;
    day.text = names[index];
    UIStackView* column = [[UIStackView alloc] initWithArrangedSubviews:@[ value, bar, day ]];
    column.axis = UILayoutConstraintAxisVertical;
    column.spacing = 4;
    column.isAccessibilityElement = YES;
    column.accessibilityLabel = [NSString stringWithFormat:@"%@: %@", names[index], PlayedText(played)];
    [bars addArrangedSubview:column];
  }];
  return bars;
}

}  // namespace

@implementation StatisticsPage

- (instancetype)init {
  return [super initWithTitle:@"Statistics"];
}

- (void)most:(const std::map<std::string, double>&)played of:(const std::map<std::string, NSString*>&)titles {
  std::vector<std::pair<std::string, double>> order(played.begin(), played.end());
  std::ranges::sort(order, std::greater{}, &std::pair<std::string, double>::second);
  int shown = 0;
  for (const auto& [id, seconds] : order) {
    const auto title = titles.find(id);
    if (title != titles.end() && seconds >= 60 && shown++ < 5) {
      [self text:[NSString stringWithFormat:@"%d.  %@  ·  %@", shown, title->second, PlayedText(seconds)]];
    }
  }
}

- (void)build {
  std::map<std::string, NSString*> titles;
  double total = 0;
  const auto add = [&](const Game& game) {
    if (titles.emplace(game.id, Str(game.title)).second) {
      total += xenith::PlayTime(game);
    }
  };
  for (const Game& game : xenith::Games()) add(game);
  for (const Game* game : xenith::SwitchGames()) add(*game);
  for (const Game* game : xenith::EmulatedGames()) add(*game);

  NSCalendar* calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
  NSDate* today = [calendar startOfDayForDate:NSDate.date];
  const auto day = [&](NSInteger back) {
    return xenith::DayName([calendar dateByAddingUnit:NSCalendarUnitDay value:-back toDate:today options:0]);
  };
  std::map<std::string, double> days, week, year;  // by day, and by game
  const std::string first = day(6), year_start = xenith::DayName(NSDate.date).substr(0, 4);
  for (const auto& [id, title] : titles) {
    for (const auto& [date, seconds] : xenith::PlayDays(id)) {
      days[date] += seconds;
      if (date >= first) week[id] += seconds;
      if (date.starts_with(year_start)) year[id] += seconds;
    }
  }

  NSMutableArray<NSNumber*>* amounts = [NSMutableArray array];
  NSMutableArray<NSString*>* names = [NSMutableArray array];
  double this_week = 0;
  for (NSInteger back = 6; back >= 0; --back) {
    const double seconds = days[day(back)];
    this_week += seconds;
    [amounts addObject:@(seconds)];
    NSDate* date = [calendar dateByAddingUnit:NSCalendarUnitDay value:-back toDate:today options:0];
    [names addObject:calendar.shortWeekdaySymbols[NSUInteger([calendar component:NSCalendarUnitWeekday fromDate:date] - 1)]];
  }
  const auto played_on = [&](const std::string& date) { return days.contains(date) && days[date] >= 60; };
  int streak = 0, best = 0, run = 0;
  for (NSInteger back = played_on(day(0)) ? 0 : 1; played_on(day(back)); ++back) {
    ++streak;  // a day that has only begun does not end one
  }
  NSDate* before = nil;
  NSDateFormatter* read = [NSDateFormatter new];
  read.calendar = calendar;
  read.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  read.dateFormat = @"yyyy-MM-dd";
  int year_days = 0;
  double year_seconds = 0;
  for (const auto& [date, seconds] : days) {
    if (seconds < 60) continue;
    NSDate* now = [read dateFromString:Str(date)];
    run = before && [calendar isDate:[calendar dateByAddingUnit:NSCalendarUnitDay value:1 toDate:before options:0] inSameDayAsDate:now] ? run + 1 : 1;
    best = std::max(best, run);
    before = now;
    if (date.starts_with(year_start)) {
      ++year_days;
      year_seconds += seconds;
    }
  }

  [self section:@"Last 7 Days" note:[PlayedText(this_week) stringByAppendingString:@" played"]];
  [self view:Bars(amounts, names)];
  [self most:week of:titles];
  [self section:@"Days in a Row" note:[NSString stringWithFormat:@"%d now, %d at best", streak, best]];
  [self section:Str(year_start) note:[NSString stringWithFormat:@"%@ on %d %@, in %zu %@", PlayedText(year_seconds), year_days,
                                      year_days == 1 ? @"day" : @"days", year.size(), year.size() == 1 ? @"game" : @"games"]];
  [self most:year of:titles];
  __weak StatisticsPage* weakSelf = self;
  [self item:@"Year in Review" line:@"Your games, months and records, as a picture to share." value:nil image:nil
      action:^{ [weakSelf presentViewController:[YearPage new] animated:YES completion:nil]; }];
  [self section:@"All Time" note:PlayedText(total)];
}
@end

@implementation PerformancePage {
  const Game* _game;
  std::vector<xenith::Performance> _sessions;
  bool _read;
}

- (instancetype)initWithGame:(const Game&)game {
  self = [super initWithTitle:@"Performance"];
  _game = &game;
  const std::filesystem::path logs = xenith::GameFolder(xenith::GamesFolder(), game) / "logs";
  __weak PerformancePage* weakSelf = self;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    const auto sessions = xenith::ReadPerformance(logs);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (PerformancePage* page = weakSelf) {
        page->_sessions = sessions;
        page->_read = true;
        [page reload];
      }
    });
  });
  return self;
}

- (void)build {
  if (!_read) {
    [self text:@"Reading the game's logs"];
    return;
  }
  if (_sessions.empty()) {
    [self text:@"No session with frame rates in this game's logs yet. Play it for a while first."];
    return;
  }
  [self text:[NSString stringWithFormat:@"%@, newest first. The average includes menus and loading.", Str(_game->title)]];
  for (const xenith::Performance& one : _sessions) {
    NSString* heat = @[ @"cool", @"warm", @"hot", @"very hot" ][NSUInteger(std::clamp(one.heat, 0, 3))];
    [self section:Str(one.start) note:[NSString stringWithFormat:@"%.1f FPS on average over %@, lowest 300 frames %.1f\n"
        @"Longest frame %d ms  ·  GPU up to %d%%  ·  phone %@", one.frame_rate, PlayedText(one.seconds), one.lowest, one.longest, one.gpu, heat]];
  }
}
@end
