#import "report_page.h"

#import <SafariServices/SafariServices.h>
#include <sys/sysctl.h>

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <vector>

#import "settings.h"
#import "dialogs.h"
#import "edition.h"
#import "emulators.h"
#import "host.h"
#include "report_rules.h"
#import "style.h"
#import "switch_games.h"

using xenith::Game;

namespace {

// GitHub's server takes about 8 KB; the sign-in page has the address encoded a second time.
constexpr size_t kLogRoom = 4500;

std::vector<const Game*> AllGames() {
  std::vector<const Game*> all;
  for (const Game& game : xenith::Games()) {
    all.push_back(&game);
  }
  all.insert(all.end(), xenith::SwitchGames().begin(), xenith::SwitchGames().end());
  all.insert(all.end(), xenith::EmulatedGames().begin(), xenith::EmulatedGames().end());
  return all;
}

std::string ReadLog() {
  std::ifstream file(xenith::DocumentsFolder() / "xenith.log", std::ios::binary | std::ios::ate);
  const std::streamoff size = file ? std::streamoff(file.tellg()) : 0, take = std::min<std::streamoff>(size, 512 << 10);
  std::string text(size_t(take), 0);
  file.seekg(size - take);
  file.read(text.data(), take);
  return text;
}

NSString* Device() {
  char model[64] = {};
  size_t size = sizeof(model) - 1;
  sysctlbyname("hw.machine", model, &size, nullptr, 0);
  return [NSString stringWithFormat:@"%@%s, iOS %@", xenith::IsDuo() ? @"iPhone Duo, " : @"", model, UIDevice.currentDevice.systemVersion];
}

NSString* Version() {
  NSDictionary* info = NSBundle.mainBundle.infoDictionary;
#if XENITH_EMULATORS_ONLY
  NSString* build = [NSString stringWithFormat:@"%@ IPA", info[@"CFBundleDisplayName"] ?: @"Xenith"];
#else
  NSString* build = @"built from source";
#endif
  return [NSString stringWithFormat:@"%@ (%@), %@", info[@"CFBundleShortVersionString"], info[@"CFBundleVersion"], build];
}

}  // namespace

@implementation ReportPage {
  std::vector<const Game*> _games;  // to choose from
  const Game* _game;                // null: Xenith itself
  NSInteger _result;
  BOOL _withLog;
  NSString* _log;
}

- (instancetype)initWithGame:(const Game*)game {
  self = [super initWithTitle:@"Report a Problem"];
  _withLog = YES;
  _games = AllGames();
  std::erase_if(_games, [](const Game* each) { return !xenith::LastPlayed(*each); });
  std::ranges::stable_sort(_games, [](const Game* a, const Game* b) {
    return [xenith::LastPlayed(*a) compare:xenith::LastPlayed(*b)] == NSOrderedDescending;
  });
  if (_games.size() > 4) {
    _games.resize(4);
  }
  if (game) {
    std::erase(_games, game);
    _games.insert(_games.begin(), game);
  }
  _game = game;
  [self readLog];
  return self;
}

- (void)readLog {
  std::vector<std::string> own, others;
  for (const Game* each : AllGames()) {
    std::vector<std::string>& names = each == _game ? own : others;
    names.push_back(each->title);
    names.push_back(each->id);
    names.push_back(std::filesystem::path(each->file).stem().string());
  }
  _log = Str(xenith::ReportLog(ReadLog(), _game ? _game->id : "", own, others, kLogRoom));
}

- (NSArray<NSString*>*)results {
  return @[ @"Playable, with problems", @"Starts, but is not playable", @"Does not start", @"Well" ];  // as in game_report.yml
}

- (NSURL*)address {
  std::string text = "https://github.com/ibuhs/Xenith/issues/new?template=";
  const auto add = [&](const char* field, NSString* value) {
    if (value.length) {
      text += std::string("&") + field + "=" + xenith::Encoded(value.UTF8String);
    }
  };
  if (_game) {
    NSString* title = Str(_game->title);
    text += "game_report.yml";
    add("title", [@"[Game] " stringByAppendingString:title]);
    add("game", xenith::IsEmulated(*_game) ? [NSString stringWithFormat:@"%@ (%@)", title, xenith::EmulatorName(*_game)] : title);
    add("result", self.results[NSUInteger(_result)]);
  } else {
    text += "bug.yml";
  }
  add("phone", Device());
  add("version", Version());
  add("log", _withLog ? _log : nil);
  return [NSURL URLWithString:Str(text)];
}

- (void)send {
  // A page of Safari's in the app: GitHub's own app, if it is there, would open instead and drop what is filled in.
  SFSafariViewController* page = [[SFSafariViewController alloc] initWithURL:self.address];
  page.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  [self presentViewController:page animated:YES completion:nil];
}

- (void)build {
  __weak ReportPage* weakSelf = self;
  [self section:@"What Is It About?" note:nil];
  // By value: a block made in here would keep only a reference to what is captured by one, and outlive it.
  const auto choose = [self, weakSelf](NSString* name, NSString* line, const Game* game) {
    [self item:name line:line value:game == _game ? @"✓" : nil image:nil action:^{
      ReportPage* page = weakSelf;
      if (page) {
        page->_game = game;
        [page readLog];
        [page reload];
      }
    }];
  };
  for (const Game* game : _games) {
    choose(Str(game->title), xenith::IsEmulated(*game) ? xenith::EmulatorName(*game) : nil, game);
  }
  choose(@"Xenith Itself", @"The library, importing, saves, settings or streaming.", nullptr);
  if (_game) {
    [self section:@"How Does It Run?" note:nil];
    for (NSInteger i = 0; i < NSInteger(self.results.count); ++i) {
      [self item:self.results[NSUInteger(i)] line:nil value:i == _result ? @"✓" : nil image:nil action:^{
        ReportPage* page = weakSelf;
        if (page) {
          page->_result = i;
          [page reload];
        }
      }];
    }
  }

  [self section:@"What Is Sent" note:@"The report is public. You need a GitHub account, and you can change everything there before you submit it."];
  [self text:[NSString stringWithFormat:@"%@\nXenith %@", Device(), Version()]];
  if (_log.length) {
    [self row:@"Include the Log" help:_game ? @"The end of this game’s last session, without lines that name other games, drives or folders."
                                            : @"Its last lines, without those that name games, drives or folders."
        choices:@[ @"Off", @"On" ] chosen:_withLog action:^(NSInteger index) {
          ReportPage* page = weakSelf;
          if (page) {
            page->_withLog = index == 1;
            [page reload];
          }
        }];
  } else {
    [self text:@"There is no log to add."];
  }
  [self buttons:@[ style::Button(@"Continue on GitHub", @"arrow.up.right", true, ^{ [weakSelf send]; }),
                   style::Button(@"Ask on Discord", nil, false, ^{ xenith::OpenDiscord(); }) ]];
  [self buttons:@[ style::Button(@"Share Log Files", @"square.and.arrow.up", false, ^{
    ReportPage* page = weakSelf;
    if (page) {
      NSURL* own = [NSURL fileURLWithPath:Str((xenith::DocumentsFolder() / "xenith.log").string())];
      ShareFiles(page, page->_game ? xenith::LogsOf(*page->_game) : @[ own ]);
    }
  }) ]];
  [self text:@"The whole files, for someone who asks for them. They name all your games."];
  if (_withLog && _log.length) {
    [self section:@"The Log" note:nil];
    [self text:_log];
  }
}
@end
