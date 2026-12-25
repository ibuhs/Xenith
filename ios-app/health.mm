#import "health.h"

#include <algorithm>
#include <atomic>
#include <map>
#include <memory>

#import "dialogs.h"
#import "downloads.h"
#import "emulators.h"
#include "file_check.h"
#import "game_facts.h"
#import "game_files.h"
#import "host.h"
#import "jit_page.h"
#import "library.h"
#import "linked_folder.h"
#import "play_time.h"
#import "storage.h"
#import "style.h"
#import "switch_games.h"

namespace fs = std::filesystem;
using namespace room;
using xenith::FileState;
using xenith::Game;

namespace {

enum class Fix { None, Import, GetAgain, Setup, JIT, Storage, Downloads, LookAgain, ShowGame };
struct Finding {
  int weight = 0;  // 2 a game cannot be played, 1 worth a look, 0 only good to know
  const Game* game = nullptr;
  NSString *title, *text, *symbol;
  Fix fix = Fix::None;
};

struct Look {
  const Game* game;
  std::vector<std::pair<fs::path, uint64_t>> files;  // with the size it must have, 0 when not known
};

NSString* FixName(Fix fix) {
  return @[ @"", @"Import", @"Get Again", @"Import", @"Set Up", @"Open", @"Open", @"Look Again", @"Show" ][NSUInteger(fix)];
}

// What the lists already say, main thread.
void LookAtLists(std::vector<Finding>& found, std::vector<Look>& looks) {
  const fs::path games = xenith::GamesFolder();
  int offline = 0;
  std::map<std::string, int> emulated;  // games per emulator
  for (const Game* game : xenith::LibraryGames()) {
    if (xenith::IsEmulated(*game)) {
      ++emulated[xenith::PlayingEmulator(*game)];
      Look look{game, {}};
      for (const fs::path& file : xenith::EmulatedGameFiles(*game)) {
        look.files.push_back({file, 0});
      }
      if (look.files.empty() && !game->file.empty()) {
        look.files.push_back({game->file, 0});  // gone: said below
      }
      looks.push_back(std::move(look));
      continue;
    }
    if (xenith::IsSwitch(*game)) {
      Look look{game, {}};
      for (const fs::path& file : xenith::SwitchExportFiles(*game)) {
        look.files.push_back({file, 0});
      }
      if (!look.files.empty()) {
        looks.push_back(std::move(look));
      }
      continue;
    }
    // A native game counts once some of it is here, or it was played before.
    const auto missing = xenith::MissingParts(games, *game);
    const bool some = !xenith::GameFiles(*game).empty() || xenith::PlayTime(*game) >= 60;
    if (!missing.empty() && missing.front().offline) {
      ++offline;
    } else if (!missing.empty() && some) {
      NSString* what = Str(missing.front().what);
      found.push_back({2, game, Str(game->title), [NSString stringWithFormat:@"%@ is not on this phone.", what], @"opticaldisc",
                       xenith::SourceOf(game->id) ? Fix::GetAgain : Fix::Import});
    }
    if (some) {
      Look look{game, {}};
      const fs::path folder = xenith::GameFolder(games, *game);
      std::error_code ec;
      if (fs::exists(folder / game->image, ec)) {
        look.files.push_back({folder / game->image, 0});
      }
      for (const xenith::Package& package : game->packages) {
        if (fs::exists(folder / package.save_as, ec)) {
          look.files.push_back({folder / package.save_as, package.whole ? 0 : package.size});
        }
      }
      looks.push_back(std::move(look));
    }
  }
  if (offline) {
    found.push_back({1, nullptr, @"The linked folder is away",
                     [NSString stringWithFormat:@"%d %@ from it. Connect its drive to play.", offline, offline == 1 ? @"game plays" : @"games play"],
                     @"externaldrive.badge.questionmark", Fix::LookAgain});
  }
  // Keys, firmware and console files the emulators still wait for.
  for (const Game* tile : xenith::EmulatedGames()) {
    if (!tile->setup.empty()) {
      const int count = emulated[xenith::PlayingEmulator(*tile)];
      found.push_back({count ? 2 : 0, tile, Str(tile->title),
                       count ? [NSString stringWithFormat:@"%@ needs it for your %d %@.", xenith::EmulatorName(*tile), count, count == 1 ? @"game" : @"games"]
                             : [NSString stringWithFormat:@"%@ needs it before it can play games.", xenith::EmulatorName(*tile)],
                       @"key.fill", Fix::Setup});
    }
  }
  const xenith::Emulator* ps2 = nullptr;
  for (const xenith::Emulator& emulator : xenith::Emulators()) {
    ps2 = emulator.console == "ps2" ? &emulator : ps2;
  }
  std::error_code ec;
  if (ps2 && emulated["ps2"]) {
    bool here = false;
    for (const auto& file : fs::directory_iterator(xenith::EmulatorFolder(*ps2) / "bios", ec)) {
      here = here || (file.is_regular_file(ec) && file.file_size(ec) >= 1u << 20);
    }
    if (!here) {
      found.push_back({2, nullptr, @"PlayStation 2 system file", @"PlayStation 2 games need the console’s BIOS file. Import the one of your console.",
                       @"memorychip.fill", Fix::Import});
    }
  }
#if !TARGET_OS_SIMULATOR
  // The pairing record of the Xbox 360 part, which turns on JIT for all emulators.
  if (xenith::HasEmulator("xbox360")) {
    NSURL* support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    int needing = 0;
    for (const char* console : {"xbox", "xbox360", "ps2", "wii", "wiiu", "psp", "switch", "vita"}) {
      needing += emulated[console];
    }
    if (![NSFileManager.defaultManager fileExistsAtPath:[support URLByAppendingPathComponent:@"device-pairing.plist"].path]) {
      found.push_back({needing ? 1 : 0, nullptr, @"JIT is not set up",
                       @"Emulators run much faster with it. Set Up leads through it; once is enough for all of them.",
                       @"bolt.slash.fill", Fix::JIT});
    }
  }
#endif
  if (const uint64_t free = fs::space(xenith::DocumentsFolder(), ec).available; !ec && free < 5'000'000'000) {
    found.push_back({free < 1'500'000'000 ? 2 : 1, nullptr, [NSString stringWithFormat:@"Only %@ free", ByteText(free)],
                     @"Games need room for saves and shaders. Storage shows what could go.", @"internaldrive.fill", Fix::Storage});
  }
  const auto failed = std::ranges::count(xenith::Downloads(), xenith::DownloadState::Failed, &xenith::Download::state);
  if (failed) {
    found.push_back({1, nullptr, failed == 1 ? @"A download did not finish" : [NSString stringWithFormat:@"%td downloads did not finish", failed],
                     Str(std::ranges::find(xenith::Downloads(), xenith::DownloadState::Failed, &xenith::Download::state)->problem),
                     @"arrow.down.circle.fill", Fix::Downloads});
  }
}

// One game's files, on any thread.
Finding LookAtFiles(const Look& look) {
  for (const auto& [file, size] : look.files) {
    xenith::FileReport report = xenith::CheckFile(file);
    std::error_code ec;
    if (size && report.state != FileState::Missing && fs::file_size(file, ec) != size) {
      report = {FileState::Short, ""};
    }
    NSString* name = Str(file.filename().string());
    NSString* more = report.detail.empty() ? @"" : [@": " stringByAppendingString:Str(report.detail)];
    NSString* text = nil;
    switch (report.state) {
      case FileState::Missing: text = [NSString stringWithFormat:@"%@ is no longer here.", name]; break;
      case FileState::Empty: text = [NSString stringWithFormat:@"%@ is empty.", name]; break;
      case FileState::InCloud: text = [NSString stringWithFormat:@"%@ is only in iCloud. Download it in the Files app.", name]; break;
      case FileState::Short: text = [NSString stringWithFormat:@"%@ is cut off%@.", name, more]; break;
      case FileState::Broken: text = [NSString stringWithFormat:@"%@ is damaged%@.", name, more]; break;
      case FileState::Parts: text = [NSString stringWithFormat:@"%@ needs %@, which is missing.", name, Str(report.detail)]; break;
      default: continue;
    }
    return {2, look.game, Str(look.game->title), text, @"waveform.path.ecg", Fix::GetAgain};
  }
  return {};
}

}  // namespace

@implementation HealthPage {
  std::vector<Finding> _found;
  size_t _checked, _all;
  BOOL _done;
  std::shared_ptr<std::atomic<bool>> _stop;
  TrophyRing* _ring;
  UILabel *_middle, *_line;
}

- (instancetype)init {
  self = [super initWithTitle:@"Health Check" color:Hex(0x8CFA1A)];
  return self;
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (!_stop) {
    [self check];
  }
}
- (void)dealloc {
  if (_stop) {
    _stop->store(true);
  }
}
- (void)reload {}  // the library refreshed below: what was found stays until the next look

- (void)check {
  if (_stop) {
    _stop->store(true);
  }
  _stop = std::make_shared<std::atomic<bool>>(false);
  const auto stop = _stop;
  auto looks = std::make_shared<std::vector<Look>>();
  _found.clear();
  _checked = 0;
  _done = NO;
  LookAtLists(_found, *looks);
  _all = looks->size();
  [self rebuild];
  __weak HealthPage* weakSelf = self;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    CFTimeInterval shown = 0;
    for (size_t i = 0; i < looks->size() && !stop->load(); ++i) {
      const Finding finding = LookAtFiles((*looks)[i]);
      const CFTimeInterval now = CACurrentMediaTime();
      if (finding.game || now - shown > 0.05) {
        shown = now;
        dispatch_async(dispatch_get_main_queue(), ^{
          HealthPage* page = weakSelf;
          if (page && !stop->load()) {
            page->_checked = i + 1;
            if (finding.game) {
              page->_found.push_back(finding);
            }
            [page showProgress];
          }
        });
      }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      HealthPage* page = weakSelf;
      if (page && !stop->load()) {
        page->_checked = page->_all;
        page->_done = YES;
        std::ranges::stable_sort(page->_found, std::greater{}, &Finding::weight);
        xenith::Log("health check: " + std::to_string(page->_all) + " games, " + std::to_string(page->_found.size()) + " findings");
        [page rebuild];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
      }
    });
  });
}

- (size_t)serious {
  return size_t(std::ranges::count_if(_found, [](const Finding& finding) { return finding.weight > 0; }));
}

- (void)showProgress {
  [_ring setShare:_all ? CGFloat(_checked) / CGFloat(_all) : 1 animated:NO];
  _middle.text = [NSString stringWithFormat:@"%zu", _checked];
}

- (void)fix:(const Finding&)finding {
  const Game* game = finding.game;
  switch (finding.fix) {
    case Fix::Import: LibraryImport(); break;
    case Fix::Setup: LibraryPlay(*game); break;
    case Fix::Storage: [self presentViewController:[[StoragePage alloc] initWithOpenGame:^(const Game& one) { LibraryShowGame(one); }] animated:YES completion:nil]; break;
    case Fix::Downloads: [self presentViewController:[DownloadsPage new] animated:YES completion:nil]; break;
    case Fix::JIT: [self presentViewController:[JITPage new] animated:YES completion:nil]; break;
    case Fix::ShowGame: LibraryShowGame(*game); break;
    case Fix::LookAgain: {
      __weak HealthPage* weakSelf = self;
      xenith::ScanLinkedFolder(^{ [weakSelf check]; });
      break;
    }
    case Fix::GetAgain: {
      if (!xenith::SourceOf(game->id)) {
        LibraryShowGame(*game);
        break;
      }
      const bool damaged = [finding.symbol isEqualToString:@"waveform.path.ecg"];
      Ask(self, [NSString stringWithFormat:@"Get %@ again?", Str(game->title)],
          damaged ? @"The damaged file is deleted and copied from your network drive again. Your saves stay."
                  : @"It is copied from your network drive again.", @"Get Again", @"Cancel", false, ^{
            if (damaged) {
              xenith::RemoveGameFiles(*game);
            }
            xenith::GetAgain(game->id);
            LibraryRefresh();
            [self presentViewController:[DownloadsPage new] animated:YES completion:nil];
          });
      break;
    }
    case Fix::None: break;
  }
}

- (void)share {
  NSMutableString* text = [NSMutableString stringWithFormat:@"Xenith %@, iOS %@, %@\n%zu games checked\n",
      NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"], UIDevice.currentDevice.systemVersion, UIDevice.currentDevice.model, _all];
  for (const Finding& finding : _found) {
    [text appendFormat:@"\n%@: %@", finding.title, finding.text];
  }
  NSURL* file = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"Xenith Health.txt"];
  if ([text writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil]) {
    ShareFiles(self, @[ file ]);
  }
}

- (void)build {
  const size_t serious = [self serious];
  const bool good = _done && !serious;
  UIView* head = [UIView new];
  const CGFloat ring = 150;
  _ring = [[TrophyRing alloc] initWithFrame:CGRectMake(([self wide] - ring) / 2, 6, ring, ring)];
  _ring.thickness = 14;
  _ring.from = Hex(_done && serious ? 0xFFB937 : 0x8CFA1A);
  _ring.to = Hex(_done && serious ? 0xFF8A5B : 0x62E6E8);
  Glow(_ring.layer, _ring.from, 18, 0.5f);
  [head addSubview:_ring];
  if (_done) {
    UIImageView* sign = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:good ? @"checkmark" : @"stethoscope"
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:48 weight:UIImageSymbolWeightBold]]];
    sign.tintColor = _ring.from;
    sign.contentMode = UIViewContentModeCenter;
    sign.frame = _ring.frame;
    [head addSubview:sign];
  }
  _middle = Words(38, UIFontWeightHeavy, UIColor.whiteColor);
  _middle.textAlignment = NSTextAlignmentCenter;
  _middle.frame = _ring.frame;
  _middle.hidden = _done;
  UILabel* big = Words(22, UIFontWeightHeavy, UIColor.whiteColor);
  big.text = !_done ? @"Looking at your games" : good ? @"Everything looks good"
      : serious == 1 ? @"1 thing needs a look" : [NSString stringWithFormat:@"%zu things need a look", serious];
  _line = Words(14, UIFontWeightMedium, style::Quiet());
  _line.text = _all == 1 ? @"1 game" : [NSString stringWithFormat:@"%zu games%@", _all, _done ? @" checked" : @""];
  big.frame = CGRectMake(0, ring + 20, [self wide], 28);
  _line.frame = CGRectMake(0, ring + 50, [self wide], 18);
  for (UILabel* label in @[ big, _line ]) {
    label.textAlignment = NSTextAlignmentCenter;
    label.adjustsFontSizeToFitWidth = YES;
  }
  for (UIView* view in @[ _middle, big, _line ]) {
    [head addSubview:view];
  }
  [self put:head height:ring + 70 gap:18];
  [self showProgress];
  if (!_done) {
    return;
  }
  __weak HealthPage* weakSelf = self;
  for (const bool now : {true, false}) {
    NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
    for (const Finding& finding : _found) {
      if ((finding.weight > 0) != now) {
        continue;
      }
      const Finding one = finding;
      // Without its drive a damaged game can only be shown: its page has the buttons for it.
      const Fix fix = finding.fix == Fix::GetAgain && !xenith::SourceOf(finding.game->id) ? Fix::ShowGame : finding.fix;
      RoomCard* card = [[RoomCard alloc] initWithSymbol:finding.symbol color:Hex(finding.weight == 2 ? 0xFF6B6B : finding.weight ? 0xFFB937 : 0x5AB6FF)
                                                  title:finding.title line:finding.text value:FixName(fix) action:^{ [weakSelf fix:one]; }];
      [cards addObject:card];
    }
    if (cards.count) {
      [self heading:now ? @"To Fix" : @"Good to Know"];
      [self cards:cards];
    }
  }
  if (good) {
    [self text:@"Every game’s files are here and as long as they should be. A file can still have a mistake inside that only shows while playing."];
  }
  [self buttons:@[ style::Button(@"Check Again", @"arrow.clockwise", false, ^{ [weakSelf check]; }),
                   style::Button(@"Share Report", @"square.and.arrow.up", false, ^{ [weakSelf share]; }) ]];
}
@end
