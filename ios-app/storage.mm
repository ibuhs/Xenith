#import "storage.h"

#include <algorithm>
#include <vector>

#import "dialogs.h"
#include "game_files.h"
#import "host.h"
#import "linked_folder.h"
#import "style.h"

using xenith::Game;

NSNotificationName const CopyInstallFilesRequested = @"XenithCopyInstallFiles";

#pragma mark - Storage

namespace {
struct Entry {
  const Game* game;
  xenith::Usage usage;
};
}  // namespace

@implementation StoragePage {
  void (^_openGame)(const Game&);
  std::vector<Entry> _entries;
  uint64_t _free;
  BOOL _measured;
}

- (instancetype)initWithOpenGame:(void (^)(const Game&))openGame {
  self = [super initWithTitle:@"Storage"];
  _openGame = openGame;
  return self;
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self measure];
}

- (void)measure {
  __weak StoragePage* weakSelf = self;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    __block std::vector<Entry> entries;
    for (const Game& game : xenith::Games()) {
      const xenith::Usage usage = xenith::MeasureGame(xenith::GamesFolder(), game, xenith::GameCaches(game));
      if (usage.Total() > 0 || usage.linked) {
        entries.push_back({&game, usage});
      }
    }
    std::ranges::stable_sort(entries, std::greater{}, [](const Entry& entry) { return entry.usage.Total(); });
    std::error_code ec;
    const uint64_t free = std::filesystem::space(xenith::DocumentsFolder(), ec).available;
    dispatch_async(dispatch_get_main_queue(), ^{
      StoragePage* page = weakSelf;
      if (page) {
        page->_entries = entries;
        page->_free = free;
        page->_measured = YES;
        [super reload];
      }
    });
  });
}

- (void)reload {
  [super reload];
  if (_measured) {
    [self measure];
  }
}

- (void)build {
  if (!_measured) {
    [self text:@"Measuring"];
    return;
  }
  uint64_t total = 0;
  for (const Entry& entry : _entries) {
    total += entry.usage.Total();
  }
  [self text:[NSString stringWithFormat:@"Games use %@. %@ free on this phone.", ByteText(total), ByteText(_free)]];
  if (_entries.empty()) {
    [self text:@"Import a disc and it shows up here."];
  }
  for (const Entry& entry : _entries) {
    NSMutableArray<NSString*>* parts = [NSMutableArray array];
    if (entry.usage.linked) {
      [parts addObject:@"Plays from the linked folder"];
    }
    const std::pair<NSString*, uint64_t> sizes[] = {{@"Discs", entry.usage.discs}, {@"Install files", entry.usage.installed},
                                                    {@"Shaders", entry.usage.shaders}, {@"Saves and logs", entry.usage.saves}};
    for (const auto& [name, size] : sizes) {
      if (size >= 1'000'000) {
        [parts addObject:[NSString stringWithFormat:@"%@ %@", name, ByteText(size)]];
      }
    }
    const Game* game = entry.game;
    __weak StoragePage* weakSelf = self;
    [self item:Str(game->title) line:parts.count ? [parts componentsJoinedByString:@"  ·  "] : nil
         value:ByteText(entry.usage.Total()) image:Cover(*game) action:^{
           if (StoragePage* page = weakSelf) {
             page->_openGame(*game);
           }
         }];
  }
}
@end

#pragma mark - Linked folder

NSString* LinkedText() {
  const xenith::LinkedFolder& linked = xenith::Linked();
  if (!linked.linked) {
    return @"Play discs from one folder, also on a USB drive, without copying them.";
  }
  if (linked.scanning) {
    return @"Looking for games";
  }
  if (!linked.available) {
    return @"Not connected. Connect its drive to play the games in it.";
  }
  const size_t count = linked.discs.size();
  return count == 1 ? @"1 disc found" : [NSString stringWithFormat:@"%zu discs found", count];
}

NSArray<NSURL*>* InstallDiscsToCopy(uint64_t* size) {
  NSMutableArray<NSURL*>* files = [NSMutableArray array];
  *size = 0;
  for (const xenith::LinkedDisc& linked : xenith::Linked().discs) {
    const Game& game = *linked.game;
    if (linked.disc == game.play_disc || xenith::IsOptional(game, linked.disc) ||
        xenith::HasDisc(xenith::GamesFolder(), game, linked.disc)) {
      continue;
    }
    for (const xenith::Package& package : game.packages) {
      *size += package.disc == linked.disc ? package.size : 0;
    }
    [files addObject:[NSURL fileURLWithPath:Str(linked.path.string())]];
  }
  return files;
}

// Games an Xbox 360 read from a drive that gave at most about 16 MB a second and took a tenth of a
// second to reach another place.
static NSString* SpeedText(const xenith::ReadSpeed& speed) {
  if (speed.in_a_row <= 0) {
    return nil;
  }
  NSString* figures = [NSString stringWithFormat:@"It reads %.0f MB a second.", speed.in_a_row / 1e6];
  const bool enough = speed.in_a_row > 32e6 && speed.jump < 0.05;
  return [figures stringByAppendingString:enough ? @" That is faster than the console's own disc drive."
                                                 : @" That is slow. Loading can take longer and games may stutter."];
}

static void SayWhatWasFound(UIViewController* from) {
  const xenith::LinkedFolder& linked = xenith::Linked();
  NSMutableArray<NSString*>* lines = [NSMutableArray array];
  std::vector<const Game*> games;
  for (const xenith::LinkedDisc& disc : linked.discs) {
    if (std::ranges::find(games, disc.game) == games.end()) {
      games.push_back(disc.game);
    }
  }
  const auto ready = std::ranges::count_if(
      games, [](const Game* game) { return xenith::MissingParts(xenith::GamesFolder(), *game).empty(); });
  if (!games.empty()) {
    [lines addObject:[NSString stringWithFormat:@"%td ready to play. Leave the drive connected while you play.", ready]];
  }
  if (NSString* speed = SpeedText(linked.speed)) {
    [lines addObject:speed];
  }
  uint64_t size = 0;
  NSArray<NSURL*>* copies = InstallDiscsToCopy(&size);
  if (copies.count) {
    NSMutableOrderedSet<NSString*>* names = [NSMutableOrderedSet orderedSet];
    for (const xenith::LinkedDisc& disc : linked.discs) {
      if ([copies containsObject:[NSURL fileURLWithPath:Str(disc.path.string())]]) {
        [names addObject:Str(disc.game->title)];
      }
    }
    [lines addObject:[NSString stringWithFormat:@"Some games also need install files on this phone (%@): %@.", ByteText(size),
                                                [names.array componentsJoinedByString:@", "]]];
  }
  if (linked.archives) {
    [lines addObject:[NSString stringWithFormat:@"%d compressed archives were skipped. Unpack them to play: games only "
                                                @"run from .iso files.", linked.archives]];
  }
  if (linked.not_downloaded) {
    [lines addObject:[NSString stringWithFormat:@"%d images are only in the cloud. Download them in Files first.", linked.not_downloaded]];
  }
  if (linked.other_games) {
    [lines addObject:linked.other_games == 1 ? @"1 image is of a game Xenith does not have."
                                             : [NSString stringWithFormat:@"%d images are of games Xenith does not have.", linked.other_games]];
  }
  for (size_t i = 0; i < std::min<size_t>(linked.notes.size(), 4); ++i) {
    [lines addObject:Str(linked.notes[i])];
  }
  if (linked.notes.size() > 4) {
    [lines addObject:[NSString stringWithFormat:@"And %zu more images cannot be used.", linked.notes.size() - 4]];
  }
  NSString* title = games.empty() ? @"No games found" : games.size() == 1 ? @"1 game found"
                                                      : [NSString stringWithFormat:@"%zu games found", games.size()];
  NSString* text = lines.count ? [lines componentsJoinedByString:@"\n\n"] : @"The folder has no Xbox 360 disc images.";
  if (copies.count) {
    Ask(from, title, text, @"Copy Install Files", @"Not Now", false, ^{
      [NSNotificationCenter.defaultCenter postNotificationName:CopyInstallFilesRequested object:copies];
    });
  } else {
    ShowText(from, title, text);
  }
}

static void Link(UIViewController* from, NSURL* folder) {
  const std::string problem = xenith::LinkFolder(folder, ^{ SayWhatWasFound(from); });
  if (!problem.empty()) {
    ShowText(from, @"The folder was not linked", Str(problem));
  }
}

void ChooseLinkedFolder(UIViewController* from) {
  PickFiles(from, @[ UTTypeFolder ], false, ^(NSArray<NSURL*>* urls) { Link(from, urls.firstObject); });
}

#if XENITH_PREVIEW
void LinkForTest(UIViewController* from, NSString* folder) { Link(from, [NSURL fileURLWithPath:folder]); }
#endif

@implementation LinkedFolderPage

- (instancetype)init {
  self = [super initWithTitle:@"Linked Folder"];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reload) name:xenith::LinkedFolderChanged object:nil];
  return self;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)build {
  const xenith::LinkedFolder& linked = xenith::Linked();
  __weak LinkedFolderPage* weakSelf = self;
  UIButton* choose = style::Button(linked.linked ? @"Choose Another" : @"Choose Folder", @"folder", !linked.linked,
                                   ^{ ChooseLinkedFolder(weakSelf); });
  if (!linked.linked) {
    [self text:@"Put the .iso files of your discs in one folder, on this phone or on a USB drive, and choose it here. Xenith "
               @"finds the games in it and in the folders inside it. They play from there and are not copied."];
    [self buttons:@[ choose ]];
    return;
  }
  [self section:Str(linked.name) note:LinkedText()];
  if (NSString* speed = SpeedText(linked.speed)) {
    [self text:speed];
  }
  UIButton* scan = style::Button(@"Look Again", @"arrow.clockwise", true, ^{
    xenith::ScanLinkedFolder(^{
      if (xenith::Linked().available) {
        SayWhatWasFound(weakSelf);
      }
    });
  });
  UIButton* unlink = style::Button(@"Unlink", @"xmark", false, ^{
    Ask(weakSelf, @"Unlink this folder?", WithControllerHint(@"Its games can no longer be played until they are imported or the folder is linked again. The "
                                          @"files in it and your saves stay.", @"Unlink", @"Keep"),
        @"Unlink", @"Keep", true, ^{ xenith::UnlinkFolder(); });
  });
  scan.enabled = !linked.scanning;
  [self buttons:@[ scan, choose, unlink ]];
  uint64_t size = 0;
  NSArray<NSURL*>* copies = linked.scanning ? @[] : InstallDiscsToCopy(&size);
  if (copies.count) {
    [self text:[NSString stringWithFormat:@"Some games also need install files on this phone (%@).", ByteText(size)]];
    [self buttons:@[ style::Button(@"Copy Install Files", @"arrow.down.to.line", false, ^{
      [weakSelf.presentingViewController.presentingViewController dismissViewControllerAnimated:YES completion:nil];
      [NSNotificationCenter.defaultCenter postNotificationName:CopyInstallFilesRequested object:copies];
    }) ]];
  }
  if (!linked.discs.empty()) {
    [self section:@"Found" note:nil];
    std::vector<xenith::LinkedDisc> discs = linked.discs;
    std::ranges::stable_sort(discs, {}, [](const xenith::LinkedDisc& disc) { return std::pair(disc.game->title, disc.disc); });
    for (const xenith::LinkedDisc& disc : discs) {
      const bool several = disc.game->discs.size() > 1;
      [self text:several ? [NSString stringWithFormat:@"%@, disc %d", Str(disc.game->title), disc.disc] : Str(disc.game->title)];
    }
  }
}
@end
