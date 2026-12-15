#import "play_time.h"

#import <UIKit/UIKit.h>

#include <chrono>
#include <fstream>
#include <mutex>
#include <regex>
#include <string>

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

void Add(const std::string& id, double seconds) {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  [defaults setDouble:[defaults doubleForKey:Key(id)] + seconds forKey:Key(id)];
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

void StartPlayClock(const Game& game) {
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

NSTimeInterval PlayTime(const Game& game) { return [NSUserDefaults.standardUserDefaults doubleForKey:Key(game.id)]; }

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
  if ([defaults boolForKey:@"PlayTimeFromLog"]) {
    return;
  }
  [defaults setBool:YES forKey:@"PlayTimeFromLog"];
  static const std::regex session(R"( end ([a-z0-9-]+) after (\d+) s, code )");
  std::ifstream log(DocumentsFolder() / "xenith.log");
  std::smatch found;
  for (std::string line; std::getline(log, line);) {
    if (std::regex_search(line, found, session)) {
      Add(found[1], std::stod(found[2]));
    }
  }
}

}  // namespace xenith
