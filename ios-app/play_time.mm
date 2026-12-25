#import "play_time.h"

#import <UIKit/UIKit.h>

#include <chrono>
#include <fstream>
#include <mutex>
#include <regex>
#include <string>
#include <vector>

#import "host.h"

namespace xenith {

namespace {

using Clock = std::chrono::steady_clock;
constexpr int kSaveEvery = 10;  // seconds

std::mutex g_lock;
std::string g_playing;  // empty when nothing is played
bool g_in_front = true;
Clock::time_point g_counted;  // up to here

NSString* Key(const std::string& id) { return [NSString stringWithFormat:@"PlayTime.%s", id.c_str()]; }

NSString* const kElsewhere = @"PlayElsewhere";  // {device: {game: {seconds, sessions, days}}}

// One game's numbers from the other devices.
std::vector<NSDictionary*> Elsewhere(const std::string& id) {
  std::vector<NSDictionary*> all;
  NSDictionary* devices = [NSUserDefaults.standardUserDefaults dictionaryForKey:kElsewhere];
  for (NSString* device in devices) {
    NSDictionary* games = devices[device];
    NSDictionary* one = [games isKindOfClass:NSDictionary.class] ? games[@(id.c_str())] : nil;
    if ([one isKindOfClass:NSDictionary.class]) {
      all.push_back(one);
    }
  }
  return all;
}

double Number(id value) { return [value isKindOfClass:NSNumber.class] ? [value doubleValue] : 0; }

NSString* DaysKey(const std::string& id) { return [NSString stringWithFormat:@"PlayDays.%s", id.c_str()]; }
NSString* SessionsKey(const std::string& id) { return [NSString stringWithFormat:@"PlaySessions.%s", id.c_str()]; }

NSString* HeatKey(const std::string& id) { return [NSString stringWithFormat:@"PlayHeat.%s", id.c_str()]; }

void AddDay(const std::string& id, const std::string& day, double seconds) {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  NSMutableDictionary<NSString*, NSNumber*>* days = [[defaults dictionaryForKey:DaysKey(id)] mutableCopy] ?: [NSMutableDictionary dictionary];
  NSString* name = @(day.c_str());
  days[name] = @(days[name].doubleValue + seconds);
  [defaults setObject:days forKey:DaysKey(id)];
}

void Add(const std::string& id, double seconds) {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  AddDay(id, DayName(NSDate.date), seconds);
  [defaults setDouble:[defaults doubleForKey:Key(id)] + seconds forKey:Key(id)];
  // How warm the phone was meanwhile, for "Runs Cool": [seconds counted, of those with a hot phone].
  NSArray<NSNumber*>* heat = [defaults arrayForKey:HeatKey(id)];
  const bool hot = NSProcessInfo.processInfo.thermalState >= NSProcessInfoThermalStateSerious;
  const double before = heat.count == 2 ? Number(heat[0]) : 0, hot_before = heat.count == 2 ? Number(heat[1]) : 0;
  // The last hours count: a newer version may run cooler.
  const double keep = before > 4 * 3600 ? 0.5 : 1;
  [defaults setObject:@[ @(before * keep + seconds), @(hot_before * keep + (hot ? seconds : 0)) ] forKey:HeatKey(id)];
}

// Time played since the last count, to be added once g_lock is let go: saving it tells every
// listener for changed settings, and one on the main thread (X360iOS's) makes the save wait for that
// thread, which may itself be waiting for g_lock.
struct Played {
  std::string id;
  double seconds = 0;
  ~Played() {
    if (!id.empty()) {
      Add(id, seconds);
    }
  }
};

// With g_lock held.
void Count(Played& played) {
  const auto now = Clock::now();
  if (!g_playing.empty() && g_in_front) {
    played.id = g_playing;
    played.seconds += std::chrono::duration<double>(now - g_counted).count();
  }
  g_counted = now;
}

void SetInFront(bool in_front) {
  Played played;
  const std::lock_guard lock(g_lock);
  Count(played);
  g_in_front = in_front;
}

}  // namespace

std::string DayName(NSDate* date) {
  NSDateComponents* day = [[NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian]
      components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:date];
  return [NSString stringWithFormat:@"%04ld-%02ld-%02ld", long(day.year), long(day.month), long(day.day)].UTF8String;
}

std::map<std::string, double> PlayDays(const std::string& id) {
  std::map<std::string, double> days;
  NSDictionary<NSString*, NSNumber*>* stored = [NSUserDefaults.standardUserDefaults dictionaryForKey:DaysKey(id)];
  for (NSString* day in stored) {
    days[day.UTF8String] = stored[day].doubleValue;
  }
  for (NSDictionary* one : Elsewhere(id)) {
    NSDictionary* other = [one[@"days"] isKindOfClass:NSDictionary.class] ? one[@"days"] : nil;
    for (NSString* day in other) {
      days[day.UTF8String] += Number(other[day]);
    }
  }
  return days;
}

int RunsCool(const std::string& id) {
  NSArray<NSNumber*>* heat = [NSUserDefaults.standardUserDefaults arrayForKey:HeatKey(id)];
  if (heat.count != 2 || Number(heat[0]) < 600) {
    return -1;
  }
  return Number(heat[1]) < Number(heat[0]) * 0.2;
}

long PlaySessions(const Game& game) {
  long all = long([NSUserDefaults.standardUserDefaults integerForKey:SessionsKey(game.id)]);
  for (NSDictionary* one : Elsewhere(game.id)) {
    all += long(Number(one[@"sessions"]));
  }
  return all;
}

NSDictionary* PlayHere() {
  NSMutableDictionary* games = [NSMutableDictionary dictionary];
  NSDictionary* all = [NSUserDefaults.standardUserDefaults persistentDomainForName:NSBundle.mainBundle.bundleIdentifier];
  for (NSString* key in all) {
    if ([key hasPrefix:@"PlayTime."]) {
      NSString* id = [key substringFromIndex:9];
      games[id] = @{@"seconds" : all[key], @"sessions" : all[SessionsKey(id.UTF8String)] ?: @0, @"days" : all[DaysKey(id.UTF8String)] ?: @{}};
    }
  }
  return games;
}

void SetPlayElsewhere(NSString* device, NSDictionary* play) {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  NSMutableDictionary* devices = [[defaults dictionaryForKey:kElsewhere] mutableCopy] ?: [NSMutableDictionary dictionary];
  if (![devices[device] isEqual:play]) {
    devices[device] = play;
    [defaults setObject:devices forKey:kElsewhere];
  }
}

void StartPlayClock(const Game& game) {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  [defaults setInteger:[defaults integerForKey:SessionsKey(game.id)] + 1 forKey:SessionsKey(game.id)];
  static dispatch_source_t timer;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil
                    usingBlock:^(NSNotification*) { SetInFront(false); }];
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                    usingBlock:^(NSNotification*) { SetInFront(true); }];
    // Not on the main queue, which a running game holds up.
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, kSaveEvery * NSEC_PER_SEC), kSaveEvery * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(timer, ^{
      Played played;
      const std::lock_guard lock(g_lock);
      Count(played);
    });
    dispatch_resume(timer);
  });
  Played played;
  const std::lock_guard lock(g_lock);
  Count(played);
  g_playing = game.id;
  g_in_front = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
}

void StopPlayClock() {
  Played played;
  const std::lock_guard lock(g_lock);
  Count(played);
  g_playing.clear();
}

NSTimeInterval PlayTime(const Game& game) {
  NSTimeInterval all = [NSUserDefaults.standardUserDefaults doubleForKey:Key(game.id)];
  for (NSDictionary* one : Elsewhere(game.id)) {
    all += Number(one[@"seconds"]);
  }
  return all;
}

NSString* PlayTimeText(const Game& game) {
  const long minutes = long(PlayTime(game) / 60);
  if (minutes < 1) {
    return nil;
  }
  if (minutes < 60) {
    return [NSString stringWithFormat:@"%ld min", minutes];
  }
  return minutes % 60 ? [NSString stringWithFormat:@"%ld h %ld min", minutes / 60, minutes % 60]
                      : [NSString stringWithFormat:@"%ld h", minutes / 60];
}

void CountSessionsInLog() {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  // Twice added to later: first the time alone, then the days and the number of sessions.
  const bool time = ![defaults boolForKey:@"PlayTimeFromLog"], days = ![defaults boolForKey:@"PlayDaysFromLog"];
  if (!time && !days) {
    return;
  }
  [defaults setBool:YES forKey:@"PlayTimeFromLog"];
  [defaults setBool:YES forKey:@"PlayDaysFromLog"];
  static const std::regex session(R"(^(\d{4}-\d\d-\d\d) .* end ([A-Za-z0-9-]+) after (\d+) s)");
  std::ifstream log(DocumentsFolder() / "xenith.log");
  std::smatch found;
  for (std::string line; std::getline(log, line);) {
    if (std::regex_search(line, found, session)) {
      const std::string id = found[2];
      const double seconds = std::stod(found[3]);
      if (time) {
        [defaults setDouble:[defaults doubleForKey:Key(id)] + seconds forKey:Key(id)];
      }
      if (days) {
        AddDay(id, found[1], seconds);
        [defaults setInteger:[defaults integerForKey:SessionsKey(id)] + 1 forKey:SessionsKey(id)];
      }
    }
  }
}

}  // namespace xenith
