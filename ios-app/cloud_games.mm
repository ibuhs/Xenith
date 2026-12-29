#import "cloud_games.h"

#import <UIKit/UIKit.h>

#include <algorithm>
#include <cctype>
#include <map>
#include <string>

#import "app_page.h"
#import "continue_row.h"
#import "dialogs.h"
#import "host.h"

namespace xenith {

namespace {

NSString* const kStored = @"CloudGames";  // {id: {app, title, open}}
constexpr const char* kBegin = "cloud-";
constexpr size_t kMost = 40;

std::map<std::string, Game>& All() {  // entries are never removed, so their addresses hold
  static std::map<std::string, Game> all;
  return all;
}

void Read() {
  NSDictionary<NSString*, NSDictionary*>* stored = [NSUserDefaults.standardUserDefaults dictionaryForKey:kStored];
  for (NSString* name in stored) {
    NSDictionary* one = stored[name];
    if (![one isKindOfClass:NSDictionary.class] || ![one[@"app"] isKindOfClass:NSString.class] || ![one[@"title"] isKindOfClass:NSString.class]) {
      continue;
    }
    Game& game = All()[name.UTF8String];
    game.id = name.UTF8String;
    game.app = [one[@"app"] UTF8String];
    game.console = "cloud";
    game.title = [one[@"title"] UTF8String];
    game.file = [one[@"open"] isKindOfClass:NSString.class] ? [one[@"open"] UTF8String] : "";
    const Game* service = ServiceOf(game);
    game.console_name = service ? service->title : "Cloud Gaming";
    game.genre = "Cloud gaming";
  }
}

std::string IdOf(const std::string& app, const std::string& title) {
  std::string id = kBegin + app + "-";
  for (const char c : title) {
    if (std::isalnum(static_cast<unsigned char>(c))) {
      id += char(std::tolower(static_cast<unsigned char>(c)));
    } else if (id.back() != '-') {
      id += '-';
    }
  }
  while (id.back() == '-') {
    id.pop_back();
  }
  return id;
}

}  // namespace

std::vector<const Game*> CloudGames() {
  static dispatch_once_t once;
  dispatch_once(&once, ^{ Read(); });
  std::vector<const Game*> games;
  for (const auto& [id, game] : All()) {
    if (ServiceOf(game)) {
      games.push_back(&game);
    }
  }
  return games;
}

bool IsCloudGame(const Game& game) { return !game.app.empty() && game.id.starts_with(kBegin); }

const Game* ServiceOf(const Game& game) {
  const auto at = std::ranges::find_if(Apps(), [&](const Game& app) { return app.app == game.app && app.console == "cloud"; });
  return at == Apps().end() ? nullptr : &*at;
}

namespace {

void Keep(std::string title, const std::string& open, UIImage* picture) {
  const std::string app = OpenAppName();
  if (app.empty() || title.empty() || title.size() > 200) {
    return;  // the page is gone already
  }
  std::string id = IdOf(app, title);
  if (!open.empty()) {  // the same address is the same game, whatever the page calls it this time
    for (const Game* game : CloudGames()) {
      if (game->app == app && game->file == open) {
        id = game->id;
        title = game->title;
        break;
      }
    }
  }
  NSMutableDictionary<NSString*, NSDictionary*>* stored = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kStored] mutableCopy] ?: [NSMutableDictionary dictionary];
  NSDictionary* before = stored[Str(id)];
  // An address known before stays when the page did not say it this time.
  NSString* address = open.empty() && [before[@"open"] isKindOfClass:NSString.class] ? before[@"open"] : Str(open);
  NSDictionary* one = @{@"app" : Str(app), @"title" : Str(title), @"open" : address};
  if (![before isEqual:one]) {
    stored[Str(id)] = one;
    while (stored.count > kMost) {  // the one played longest ago
      NSString* oldest = nil;
      double when = 0;
      for (NSString* each in stored) {
        const double played = LastPlayed(Game{.id = each.UTF8String}).timeIntervalSince1970;
        if (![each isEqual:Str(id)] && (!oldest || played < when)) {
          oldest = each;
          when = played;
        }
      }
      [stored removeObjectForKey:oldest];
      ForgetLastPicture(oldest.UTF8String);
    }
    [NSUserDefaults.standardUserDefaults setObject:stored forKey:kStored];
    CloudGames();
    Read();
    Log("cloud game: " + id + (address.length ? "" : ", without an address"));
  }
  NotePlayed(All()[id]);
  KeepLastPicture(id, picture);
}

}  // namespace

}  // namespace xenith

// From a cloud gaming page, found with dlsym(RTLD_DEFAULT). `picture` is a UIImage* or null.
extern "C" __attribute__((visibility("default"), used)) void XenithCloudGame(const char* title, const char* open, const void* picture) {
  UIImage* image = (__bridge UIImage*)picture;
  const std::string name = title ? title : "", address = open ? open : "";
  if (NSThread.isMainThread) {  // at once: the page may be about to close
    xenith::Keep(name, address, image);
  } else {
    dispatch_async(dispatch_get_main_queue(), ^{ xenith::Keep(name, address, image); });
  }
}
