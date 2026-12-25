#import "storage.h"

#include <algorithm>
#include <map>
#include <memory>
#include <set>
#include <vector>

#import "backup.h"
#import "dialogs.h"
#import "downloads.h"
#import "emulators.h"
#import "game_facts.h"
#include "game_files.h"
#import "host.h"
#import "library.h"
#import "linked_folder.h"
#import "style.h"
#import "switch_games.h"

using namespace room;

using xenith::Game;

NSNotificationName const CopyInstallFilesRequested = @"XenithCopyInstallFiles";

#pragma mark - Storage

namespace {
struct Entry {
  const Game* game;
  uint64_t discs = 0, shaders = 0, saves = 0;
  bool linked = false;
  uint64_t Total() const { return discs + shaders + saves; }
};
}  // namespace

@implementation StoragePage {
  void (^_openGame)(const Game&);
  std::vector<Entry> _entries;
  std::vector<xenith::Facts> _facts;
  std::set<std::string> _chosen;  // of the idle games
  uint64_t _free, _capacity;
  BOOL _measured, _chose, _checking;
}

- (instancetype)initWithOpenGame:(void (^)(const Game&))openGame {
  self = [super initWithTitle:@"Storage" color:Hex(0x62E6E8)];
  _openGame = openGame;
  return self;
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self measure];
}

- (void)measure {
  __weak StoragePage* weakSelf = self;
  xenith::MeasureLibrary(^{
    auto entries = std::make_shared<std::vector<Entry>>();
    std::map<std::string, uint64_t> sizes;
    const std::vector<xenith::Facts> facts = xenith::LibraryFacts();
    for (const xenith::Facts& one : facts) {
      sizes[one.id] = one.size;
    }
    for (const Game* game : xenith::LibraryGames()) {
      entries->push_back({.game = game, .discs = sizes[game->id]});
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      for (Entry& entry : *entries) {
        if (!xenith::IsEmulated(*entry.game) && !xenith::IsSwitch(*entry.game)) {
          const xenith::Usage usage = xenith::MeasureGame(xenith::GamesFolder(), *entry.game, xenith::GameCaches(*entry.game));
          entry = {entry.game, usage.discs + usage.installed, usage.shaders, usage.saves, usage.linked};
        }
      }
      std::erase_if(*entries, [](const Entry& entry) { return entry.Total() < 1'000'000 && !entry.linked; });
      std::ranges::stable_sort(*entries, std::greater{}, &Entry::Total);
      std::error_code ec;
      const auto space = std::filesystem::space(xenith::DocumentsFolder(), ec);
      dispatch_async(dispatch_get_main_queue(), ^{
        if (StoragePage* page = weakSelf) {
          page->_entries = *entries;
          page->_facts = facts;
          page->_free = space.available;
          page->_capacity = space.capacity;
          page->_measured = YES;
          [page rebuild];
        }
      });
    });
  });
}

- (void)reload {
  if (_measured) {
    [self measure];
  }
}

- (void)build {
  if (!_measured) {
    [self text:@"Measuring"];
    return;
  }
  uint64_t discs = 0, shaders = 0, saves = 0;
  for (const Entry& entry : _entries) {
    discs += entry.discs;
    shaders += entry.shaders;
    saves += entry.saves;
  }
  const uint64_t total = discs + shaders + saves;
  __weak StoragePage* weakSelf = self;

  UIView* head = [UIView new];
  const CGFloat side = 124;
  TrophyRing* ring = [[TrophyRing alloc] initWithFrame:CGRectMake(0, 0, side, side)];
  ring.thickness = 13;
  ring.from = Hex(0x62E6E8);
  ring.to = Hex(0x5AB6FF);
  [head addSubview:ring];
  [ring setShare:_capacity ? CGFloat(double(total) / double(_capacity)) : 0 animated:!self.shown];
  UILabel* size = Words(19, UIFontWeightHeavy, UIColor.whiteColor);
  size.text = ByteText(total);
  size.frame = CGRectMake(18, side / 2 - 20, side - 36, 24);
  UILabel* what = Words(11, UIFontWeightSemibold, style::Quiet());
  what.text = @"games";
  what.frame = CGRectMake(18, side / 2 + 4, side - 36, 15);
  for (UILabel* label in @[ size, what ]) {
    label.textAlignment = NSTextAlignmentCenter;
    label.adjustsFontSizeToFitWidth = YES;
    [head addSubview:label];
  }
  const std::pair<NSString*, uint64_t> parts[] = {{@"Free on this phone", _free}, {@"Discs and game data", discs}, {@"Shaders", shaders}, {@"Saves and logs", saves}};
  const unsigned colors[] = {0x7C877E, 0x5AB6FF, 0xC07BFF, 0x8CFA1A};
  for (size_t i = 0; i < 4; ++i) {
    const CGFloat y = 8 + CGFloat(i) * 28, x = side + 20, w = [self wide] - x;
    UIView* dot = [[UIView alloc] initWithFrame:CGRectMake(x, y + 6, 9, 9)];
    dot.layer.cornerRadius = 4.5;
    dot.backgroundColor = Hex(colors[i]);
    UILabel* name = Words(14, UIFontWeightMedium, style::Quiet());
    name.text = parts[i].first;
    name.adjustsFontSizeToFitWidth = YES;
    name.frame = CGRectMake(x + 17, y, w - 17 - 78, 20);
    UILabel* amount = Words(14, UIFontWeightHeavy, UIColor.whiteColor);
    amount.text = ByteText(parts[i].second);
    amount.textAlignment = NSTextAlignmentRight;
    amount.frame = CGRectMake([self wide] - 76, y, 76, 20);
    amount.adjustsFontSizeToFitWidth = YES;
    for (UIView* view in @[ dot, name, amount ]) {
      [head addSubview:view];
    }
  }
  [self put:head height:side gap:18];

  const double now = NSDate.date.timeIntervalSince1970;
  const auto idle = xenith::IdleGames(_facts, now);
  if (!idle.empty()) {
    if (!_chose) {  // all of them, until the player takes one out
      for (const xenith::Facts* one : idle) {
        _chosen.insert(one->id);
      }
    }
    [self heading:@"Not Touched in Months"];
    [self text:@"Their discs can leave this phone. Saves, settings and achievements stay, and the game goes on where you left it once its disc is back."];
    NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
    std::vector<std::string> leave;
    uint64_t freed = 0;
    for (const xenith::Facts* one : idle) {
      const Game* game = xenith::LibraryGame(one->id);
      const std::string id = one->id;
      const bool on = _chosen.contains(id);
      if (on) {
        leave.push_back(id);
        freed += one->size;
      }
      const auto places = xenith::BackupsOf(id);
      NSString* when = one->last > 0 ? [@"Played " stringByAppendingString:Ago(one->last)] : @"Never played";
      RoomCard* card = [[RoomCard alloc] initWithSymbol:nil color:on ? Hex(0x62E6E8) : Hex(0x7C877E) title:Str(game->title)
          line:places.empty() ? when : [when stringByAppendingString:places.front().Lost() ? @"  ·  Missing on your drive" : @"  ·  On your drive"] value:ByteText(one->size) action:^{
            StoragePage* page = weakSelf;
            page->_chose = YES;
            on ? void(page->_chosen.erase(id)) : void(page->_chosen.insert(id));
            [[UISelectionFeedbackGenerator new] selectionChanged];
            [page rebuild];
          }];
      card.plain = YES;
      card.picture = Cover(*game);
      card.alpha = on ? 1 : 0.6;
      card.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
      [cards addObject:card];
    }
    [self cards:cards];
    if (!leave.empty()) {
      UIButton* free = style::Button(_checking ? @"Looking at Your Drive" : [@"Free Up " stringByAppendingString:ByteText(freed)], @"arrow.up.bin.fill", true, ^{ [weakSelf offload:leave size:freed]; });
      free.enabled = !_checking;
      [self buttons:@[ free ]];
    }
  }

  // Taken off earlier; those whose drive is known come back with one tap.
  NSMutableArray<RoomCard*>* away = [NSMutableArray array];
  for (const xenith::Facts& one : _facts) {
    if (one.size == 0 && !one.ready && one.played >= 60) {
      const Game* game = xenith::LibraryGame(one.id);
      const std::string id = one.id;
      const bool known = bool(xenith::SourceOf(id));
      RoomCard* card = [[RoomCard alloc] initWithSymbol:nil color:Hex(0x5AB6FF) title:Str(game->title)
          line:known ? @"Your saves are here. Its disc is on your drive." : @"Your saves are here. Import its disc to play on."
          value:known ? @"Get Again" : nil action:^{
            if (known) {
              xenith::GetAgain(id);
              [weakSelf presentViewController:[DownloadsPage new] animated:YES completion:nil];
            } else {
              [weakSelf open:*game];
            }
          }];
      card.picture = Cover(*game);
      [away addObject:card];
    }
  }
  for (const auto& [title, id] : [self offloaded]) {
    const std::string one = id;
    [away addObject:[[RoomCard alloc] initWithSymbol:@"arrow.down" color:Hex(0x5AB6FF) title:title line:@"Your saves are here. Its file is on your drive."
                                               value:@"Get Again" action:^{
                                                 xenith::GetAgain(one);
                                                 [weakSelf presentViewController:[DownloadsPage new] animated:YES completion:nil];
                                               }]];
  }
  if (away.count) {
    [self heading:@"Saves Waiting for Their Game"];
    [self cards:away];
  }

  [self heading:@"All Games"];
  if (_entries.empty()) {
    [self text:@"Import a disc and it shows up here."];
  }
  NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
  for (const Entry& entry : _entries) {
    NSMutableArray<NSString*>* lines = [NSMutableArray array];
    if (entry.linked) {
      [lines addObject:@"Plays from the linked folder"];
    }
    const std::pair<NSString*, uint64_t> sizes[] = {{@"Discs", entry.discs}, {@"Shaders", entry.shaders}, {@"Saves and logs", entry.saves}};
    for (const auto& [name, amount] : sizes) {
      if (amount >= 1'000'000) {
        [lines addObject:[NSString stringWithFormat:@"%@ %@", name, ByteText(amount)]];
      }
    }
    const Game* game = entry.game;
    RoomCard* card = [[RoomCard alloc] initWithSymbol:nil color:Hex(0x62E6E8) title:Str(game->title) line:[lines componentsJoinedByString:@"  ·  "]
                                                value:ByteText(entry.Total()) action:^{ [weakSelf open:*game]; }];
    card.picture = Cover(*game);
    card.progress = CGFloat(double(entry.Total()) / double(std::max<uint64_t>(1, _entries.front().Total())));
    [cards addObject:card];
  }
  [self cards:cards];
}

- (void)open:(const Game&)game { _openGame(game); }

// An emulator's game leaves its list with its file, so its name is kept here while the drive still has it.
- (std::vector<std::pair<NSString*, std::string>>)offloaded {
  std::vector<std::pair<NSString*, std::string>> all;
  NSDictionary<NSString*, NSString*>* kept = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"OffloadedGames"];
  for (NSString* id in [kept.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    if (!xenith::LibraryGame(id.UTF8String) && xenith::SourceOf(id.UTF8String)) {
      all.push_back({kept[id], id.UTF8String});
    }
  }
  return all;
}

// Asks the drives first: a mark that a game was sent once is no proof that it is there today.
- (void)offload:(const std::vector<std::string>&)games size:(uint64_t)size {
  if (_checking) {
    return;
  }
  const std::vector<std::string> all = games;
  _checking = YES;
  [self rebuild];
  __weak StoragePage* weakSelf = self;
  xenith::ConfirmBackups(all, ^(std::map<std::string, xenith::Confirmed> found) {
    if (StoragePage* page = weakSelf) {
      page->_checking = NO;
      [page rebuild];
      [page offload:all size:size found:found];
    }
  });
}

- (void)offload:(const std::vector<std::string>&)games size:(uint64_t)size found:(const std::map<std::string, xenith::Confirmed>&)found {
  const std::vector<std::string> all = games;
  std::vector<std::string> safe;  // on a drive now, or never on one: those the player keeps copies of
  std::set<std::string> confirmed;
  size_t unknown = 0;
  uint64_t safe_size = 0;
  NSMutableArray<NSString*>* lost = [NSMutableArray array];
  for (const std::string& id : all) {
    const Game* game = xenith::LibraryGame(id);
    const auto at = found.find(id);
    const bool there = at != found.end() && at->second.there, marked = !xenith::BackupsOf(id).empty();
    if (there) {
      confirmed.insert(id);
    } else if (marked) {
      [lost addObject:[NSString stringWithFormat:@"%@: %@", game ? Str(game->title) : @"A game", at != found.end() ? at->second.why : @"It could not be checked."]];
      continue;
    }
    unknown += !there;
    safe.push_back(id);
    for (const xenith::Facts& facts : _facts) {
      safe_size += facts.id == id ? facts.size : 0;
    }
  }
  if (lost.count) {
    UIAlertController* sheet = [UIAlertController alertControllerWithTitle:lost.count == 1 ? @"1 game has no backup that can be confirmed"
                                                                                           : [NSString stringWithFormat:@"%lu games have no backup that can be confirmed", (unsigned long)lost.count]
        message:[[lost componentsJoinedByString:@"\n\n"] stringByAppendingString:@"\n\nTaken off this phone, they may be gone for good."] preferredStyle:UIAlertControllerStyleAlert];
    sheet.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIAlertAction* keep = [UIAlertAction actionWithTitle:@"Keep Them" style:UIAlertActionStyleCancel handler:nil];
    [sheet addAction:keep];
    if (!safe.empty()) {
      [sheet addAction:[UIAlertAction actionWithTitle:safe.size() == 1 ? @"Free Up Only the Other One" : [NSString stringWithFormat:@"Free Up Only the Other %zu", safe.size()] style:UIAlertActionStyleDefault
                                              handler:^(UIAlertAction*) { [self askFor:safe confirmed:confirmed unknown:unknown size:safe_size]; }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Delete Anyway" style:UIAlertActionStyleDestructive handler:^(UIAlertAction*) { [self leave:all]; }]];
    sheet.preferredAction = keep;
    [self presentViewController:sheet animated:YES completion:nil];
    return;
  }
  [self askFor:safe confirmed:confirmed unknown:unknown size:size];
}

- (void)askFor:(const std::vector<std::string>&)games confirmed:(const std::set<std::string>&)confirmed unknown:(size_t)unknown size:(uint64_t)size {
  const std::vector<std::string> all = games;
  const std::set<std::string> there = confirmed;
  NSString* text = [NSString stringWithFormat:@"%@%@", @"Their discs and game files are deleted from this phone. Saves, settings and achievements stay.",
      unknown ? unknown == all.size() ? @" To play them again you import the discs again, so keep your own copies."
                                      : [NSString stringWithFormat:@" %zu of them are not on a network drive: keep your own copies of those. The others were just found on your drive.", unknown]
              : @" They were just found on your drive, and Xenith can copy them from it again."];
  Ask(self, [NSString stringWithFormat:@"Take %zu %@ off this phone?", all.size(), all.size() == 1 ? @"game" : @"games"],
      WithControllerHint(text, @"Free Up", @"Keep"), [@"Free Up " stringByAppendingString:ByteText(size)], @"Keep", true, ^{
        // The question may have been open for long: once more, right before the files go.
        self->_checking = YES;
        [self rebuild];
        xenith::ConfirmBackups(std::vector<std::string>(there.begin(), there.end()), ^(std::map<std::string, xenith::Confirmed> now) {
          self->_checking = NO;
          std::vector<std::string> go;
          NSMutableArray<NSString*>* stay = [NSMutableArray array];
          for (const std::string& id : all) {
            const auto at = now.find(id);
            if (at == now.end() || at->second.there) {
              go.push_back(id);
            } else if (const Game* game = xenith::LibraryGame(id)) {
              [stay addObject:[NSString stringWithFormat:@"%@: %@", Str(game->title), at->second.why]];
            }
          }
          [self leave:go];
          if (stay.count) {
            ShowText(self, @"Some stayed", [stay componentsJoinedByString:@"\n\n"]);
          }
        });
      });
}

- (void)leave:(const std::vector<std::string>&)games {
  NSMutableArray<NSString*>* problems = [NSMutableArray array];
  NSMutableDictionary* names = [[NSUserDefaults.standardUserDefaults dictionaryForKey:@"OffloadedGames"] mutableCopy] ?: [NSMutableDictionary dictionary];
  for (const std::string& id : games) {
    const Game* game = xenith::LibraryGame(id);
    if (!game) {
      continue;
    }
    NSString* title = Str(game->title);
    if (xenith::IsEmulated(*game)) {
      names[Str(id)] = title;
    }
    if (const std::string problem = xenith::RemoveGameFiles(*game); !problem.empty()) {
      [problems addObject:[NSString stringWithFormat:@"%@: %@", title, Str(problem)]];
    }
  }
  [NSUserDefaults.standardUserDefaults setObject:names forKey:@"OffloadedGames"];
  _chosen.clear();
  _chose = NO;
  LibraryRefresh();
  [self measure];
  if (problems.count) {
    ShowText(self, @"Some stayed", [problems componentsJoinedByString:@"\n\n"]);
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
