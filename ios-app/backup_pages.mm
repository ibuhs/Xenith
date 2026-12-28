#import "backup_pages.h"

#include <algorithm>

#import "backup.h"
#import "dialogs.h"
#import "drive_pages.h"
#import "emulators.h"
#import "game_facts.h"
#import "host.h"
#import "style.h"

using namespace room;
using xenith::BackupSettings;
using xenith::BackupState;
using xenith::CheckedBackup;
using xenith::Found;

namespace {

constexpr unsigned kBlue = 0x5AB6FF, kGreen = 0x8CFA1A, kOrange = 0xFF8A5B, kGrey = 0x9AA59C, kRed = 0xFF6B6B, kPurple = 0xC58BFF;

NSString* PlaceName(const xenith::BackupPlace& place) {
  const xenith::Drive* drive = xenith::DriveNamed(place.drive);
  return drive ? [NSString stringWithFormat:@"%@, %@", Str(drive->name), Str(place.folder.empty() ? place.share : place.folder)] : nil;
}

NSString* DateText(double when) {
  return when <= 0 ? @"No date" : [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:when] dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle];
}

// A choice that is on or off. It says so, and a controller's A turns it.
RoomCard* Switch(NSString* symbol, unsigned color, NSString* title, NSString* line, bool on, void (^turn)(void)) {
  RoomCard* card = [[RoomCard alloc] initWithSymbol:symbol color:Hex(on ? color : 0x7C877E) title:title line:line value:on ? @"On" : @"Off" action:^{
    [[UISelectionFeedbackGenerator new] selectionChanged];
    turn();
  }];
  card.plain = YES;
  card.accessibilityLabel = title;
  card.accessibilityValue = on ? @"On" : @"Off";
  card.accessibilityHint = line;
  return card;
}

}  // namespace

// ---- Automatic Backup ---

@implementation BackupPage {
  RoomCard* _state;
  NSString* _shape;
  BOOL _consoles;  // they are listed
}

- (instancetype)init {
  self = [super initWithTitle:@"Automatic Backup" color:Hex(kBlue)];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:xenith::BackupsChanged object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:xenith::DownloadsChanged object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(elsewhere) name:xenith::ElsewhereChanged object:nil];
  return self;
}

- (NSString*)shapeOf:(const BackupState&)state {
  return [NSString stringWithFormat:@"%d %@ %@", int(state.kind), state.last, [state.left componentsJoinedByString:@"\n"]];
}

- (void)elsewhere {
  if (self.viewLoaded && self.view.window) {
    [self rebuild];
  }
}

// Only the words, while nothing else is different: a page that is built again takes the place of the finger.
- (void)changed {
  if (!self.viewLoaded) {
    return;
  }
  const BackupState state = xenith::StateOfBackup();
  if (![_shape isEqual:[self shapeOf:state]]) {
    [self rebuild];
    return;
  }
  _state.title.text = state.title;
  _state.line.text = state.line;
  _state.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", state.title, state.line];
  [_state setNeedsLayout];
}

- (void)set:(void (^)(BackupSettings&))change {
  BackupSettings settings = xenith::AutomaticBackup();
  change(settings);
  xenith::SetAutomaticBackup(settings);
  [self rebuild];
}

- (void)choosePlace:(void (^)(void))then {
  __weak BackupPage* weakSelf = self;
  [self presentViewController:[[DrivesPage alloc] initToChoose:^(const xenith::Drive& drive, const std::string& share, const std::string& folder) {
    BackupPage* page = weakSelf;
    BackupSettings settings = xenith::AutomaticBackup();
    settings.place = {drive.id, share, folder};
    xenith::SetAutomaticBackup(settings);
    [page rebuild];
    [page dismissViewControllerAnimated:YES completion:then];
  } title:@"Back Up Where?" here:@"Use This Folder"] animated:YES completion:nil];
}

- (void)build {
  __weak BackupPage* weakSelf = self;
  const BackupSettings settings = xenith::AutomaticBackup();
  const BackupState state = xenith::StateOfBackup();
  _shape = [self shapeOf:state];
  [self text:@"Copies new games, changed saves and recorded shaders to a folder on your network drive. It works while Xenith is open and you are not playing. In the background "
             @"iOS gives it time only now and then, often at night, so open Xenith once in a while."];
  NSString* place = PlaceName(settings.place);
  NSMutableArray<RoomCard*>* first = [NSMutableArray array];
  [first addObject:Switch(@"arrow.triangle.2.circlepath", kBlue, @"Back Up Automatically", place ? @"To your drive, by itself" : @"First choose the drive and a folder on it", settings.on, ^{
    if (!settings.on && !place) {
      [weakSelf choosePlace:^{ [weakSelf set:^(BackupSettings& all) { all.on = true; }]; }];
    } else {
      [weakSelf set:^(BackupSettings& all) { all.on = !all.on; }];
    }
  })];
  [first addObject:[[RoomCard alloc] initWithSymbol:@"externaldrive.fill.badge.wifi" color:Hex(kOrange) title:@"Where" line:place ?: @"No folder chosen" value:place ? @"Change" : @"Choose"
                                             action:^{ [weakSelf choosePlace:nil]; }]];
  if (RoomCard* elsewhere = ElsewhereCard(self)) {
    [first addObject:elsewhere];
  }
  [self cards:first];

  if (settings.on) {
    const unsigned color = state.kind == BackupState::Problem ? kOrange : state.kind == BackupState::Done ? kGreen : state.kind == BackupState::Waiting ? kGrey : kBlue;
    NSString* symbol = state.kind == BackupState::Problem ? @"exclamationmark.triangle.fill" : state.kind == BackupState::Done ? @"checkmark" : state.kind == BackupState::Waiting ? @"pause.fill" : @"arrow.up";
    [self heading:@"Now"];
    _state = [[RoomCard alloc] initWithSymbol:symbol color:Hex(color) title:state.title line:state.line value:nil action:nil];
    _state.accessibilityIdentifier = @"BackupState";
    [self cards:@[ _state ]];
    if (state.last) {
      [self text:[@"Last run: " stringByAppendingString:state.last]];
    }
    if (state.left.count) {
      [self text:[state.left componentsJoinedByString:@"\n"]];
    }
  } else {
    _state = nil;
  }
  NSMutableArray<UIButton*>* buttons = [NSMutableArray array];
  if (settings.on) {
    [buttons addObject:style::Button(@"Back Up Now", @"arrow.up", true, ^{ xenith::BackUpNow(); })];
  }
  [buttons addObject:style::Button(@"Check My Backups", @"checkmark.shield", false, ^{ [weakSelf presentViewController:[CheckPage new] animated:YES completion:nil]; })];
  [buttons addObject:style::Button(@"Restore Saves", @"clock.arrow.circlepath", false, ^{ [weakSelf presentViewController:[RestorePage new] animated:YES completion:nil]; })];
  [self buttons:buttons];

  [self heading:@"What"];
  [self cards:@[
    Switch(@"opticaldisc.fill", kBlue, @"Games", @"Every game on this device that is not on the drive yet", settings.games, ^{ [weakSelf set:^(BackupSettings& all) { all.games = !all.games; }]; }),
    Switch(@"doc.on.doc.fill", kGreen, @"Saves", @"One file with a date for each game, made when its saves have changed", settings.saves, ^{ [weakSelf set:^(BackupSettings& all) { all.saves = !all.saves; }]; }),
    Switch(@"sparkles", kPurple, @"Shaders", @"What each game has recorded, so that it runs smoothly from the start when you get it again", settings.shaders, ^{ [weakSelf set:^(BackupSettings& all) { all.shaders = !all.shaders; }]; }),
  ]];
  if (settings.saves) {
    static const int kKeep[] = {3, 5, 10, 20};
    [self text:@"How many save backups to keep of each game. An emulator keeps the saves of its games together, so they are one backup."];
    const auto at = std::ranges::find(kKeep, settings.keep);
    [self choices:@[ @"Keep 3", @"Keep 5", @"Keep 10", @"Keep 20" ] symbols:@[ @"3.circle", @"5.circle", @"10.circle", @"20.circle" ] chosen:at == std::end(kKeep) ? -1 : at - std::begin(kKeep)
           action:^(NSInteger i) { [weakSelf set:^(BackupSettings& all) { all.keep = kKeep[i]; }]; }];
  }

  const auto consoles = xenith::BackupConsoles();
  if (!consoles.empty()) {
    size_t off = 0;
    for (const auto& [id, name] : consoles) {
      off += settings.off.contains(id);
    }
    [self heading:@"Consoles"];
    [self cards:@[ [[RoomCard alloc] initWithSymbol:@"gamecontroller.fill" color:Hex(kGrey) title:@"Which Consoles"
        line:off ? [NSString stringWithFormat:@"%zu of %zu", consoles.size() - off, consoles.size()] : @"All of them" value:_consoles ? @"Hide" : @"Choose" action:^{
          if (BackupPage* page = weakSelf) {
            page->_consoles = !page->_consoles;
            [page rebuild];
          }
        }] ]];
    if (_consoles) {
      NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
      for (const auto& [id, name] : consoles) {
        const std::string console = id;
        const bool on = !settings.off.contains(id);
        [cards addObject:Switch(@"gamecontroller", kBlue, name, on ? @"Backed up" : @"Left out", on, ^{
          [weakSelf set:^(BackupSettings& all) { on ? void(all.off.insert(console)) : void(all.off.erase(console)); }];
        })];
      }
      [self cards:cards];
    }
  }

  [self heading:@"When"];
  [self cards:@[
    Switch(@"bolt.fill", 0xFFD36B, @"While Charging", @"Only with the charger connected", settings.charging, ^{ [weakSelf set:^(BackupSettings& all) { all.charging = !all.charging; }]; }),
    Switch(@"wifi", 0x62E6E8, @"Wi-Fi Only", @"Never over mobile data", settings.wifi, ^{ [weakSelf set:^(BackupSettings& all) { all.wifi = !all.wifi; }]; }),
  ]];
  [self text:@"Back Up Now does not wait for the charger. Games that came from this drive are not sent back to it. Xenith never overwrites a file on the drive, and only deletes save "
             @"backups it made itself, once a newer one is safely there."];
}
@end

// ---- Check My Backups ---

@implementation CheckPage {
  NSString* _shape;
  RoomCard* _progress;
}

- (instancetype)init {
  self = [super initWithTitle:@"Check My Backups" color:Hex(kGreen)];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:xenith::BackupsChanged object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:xenith::DownloadsChanged object:nil];
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  __weak CheckPage* weakSelf = self;
  xenith::MeasureLibrary(^{ [weakSelf changed]; });  // which games can be sent again
}

- (NSString*)shapeNow {
  std::string shape = xenith::ProgressOfCheck().running ? "running" : "";
  if (shape.empty()) {
    for (const CheckedBackup& one : xenith::CheckedBackups()) {
      shape += one.id + char('0' + int(one.found)) + (one.can_send ? "s" : "") + std::to_string(int64_t(one.checked));
    }
  }
  return Str(shape);
}

- (void)changed {
  if (!self.viewLoaded) {
    return;
  }
  if (![_shape isEqual:[self shapeNow]]) {
    [self rebuild];
    return;
  }
  [self showProgress];
}

- (void)showProgress {
  const xenith::CheckProgress now = xenith::ProgressOfCheck();
  if (!now.running) {
    return;
  }
  _progress.title.text = now.now ?: @"Connecting";
  _progress.line.text = [NSString stringWithFormat:@"%zu of %zu%@", now.done, now.all, now.thorough && now.read ? [NSString stringWithFormat:@"  ·  %@ read", ByteText(now.read)] : @""];
  _progress.progress = now.all ? CGFloat(now.done) / CGFloat(now.all) : 0;
  [_progress setNeedsLayout];
}

- (void)ask:(const CheckedBackup&)row {
  const CheckedBackup one = row;
  NSMutableArray<NSString*>* lines = [NSMutableArray arrayWithObject:one.place];
  if (one.when > 0) {
    [lines addObject:[(one.saves ? @"Made " : @"Sent ") stringByAppendingString:DateText(one.when)]];
  }
  if (one.detail.length) {
    [lines addObject:one.detail];
  }
  [lines addObject:one.checked > 0 ? [@"Last looked at " stringByAppendingString:DateText(one.checked)] : @"Not checked yet"];
  const bool bad = one.found == Found::Missing || one.found == Found::Different;
  if (bad && !one.can_send) {
    [lines addObject:one.saves ? @"Turn on Automatic Backup for this folder to send the saves again." : @"The game is not on this device any more, so it cannot be sent again."];
  }
  if (one.found == Found::Different) {
    [lines addObject:@"The file there is left as it is. Sending again uses a new folder."];
  }
  UIAlertController* sheet = [UIAlertController alertControllerWithTitle:one.title message:[lines componentsJoinedByString:@"\n\n"] preferredStyle:UIAlertControllerStyleAlert];
  sheet.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  if (bad && one.can_send) {
    [sheet addAction:[UIAlertAction actionWithTitle:@"Send Again" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) { [self send:{one}]; }]];
  }
  [sheet addAction:[UIAlertAction actionWithTitle:one.saves ? @"Take Off This List" : @"Forget This Backup" style:UIAlertActionStyleDestructive handler:^(UIAlertAction*) { [self forget:{one}]; }]];
  [sheet addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:sheet animated:YES completion:nil];
}

- (void)send:(const std::vector<CheckedBackup>&)rows {
  size_t games = 0;
  bool saves = false;
  NSString* problem = nil;
  for (const CheckedBackup& one : rows) {
    if (one.saves && saves) {
      continue;  // one run sends them all
    }
    NSString* why = xenith::SendBackupAgain(one.id);
    problem = why ?: problem;
    games += !why && !one.saves;
    saves = saves || (!why && one.saves);
  }
  if (problem && !games && !saves) {
    ShowText(self, @"Not sent", problem);
  } else if (games) {
    [self presentViewController:[DownloadsPage new] animated:YES completion:nil];
  } else {
    ShowText(self, @"On its way", @"The saves are being sent again now. Automatic Backup shows how far it is.");
  }
}

- (void)forget:(const std::vector<CheckedBackup>&)rows {
  const std::vector<CheckedBackup> all = rows;
  NSString* title = all.size() == 1 ? [NSString stringWithFormat:@"Forget the backup of %@?", all.front().title] : [NSString stringWithFormat:@"Forget %zu backups?", all.size()];
  Ask(self, title, WithControllerHint(all.size() == 1 ? @"Xenith no longer counts it as backed up, and Send Games offers a game again. Nothing on the drive is deleted."
                                                                   : @"Xenith no longer counts them as backed up, and Send Games offers the games again. Nothing on the drive is deleted.", @"Forget", @"Keep"), @"Forget", @"Keep", true, ^{
    for (const CheckedBackup& one : all) {
      xenith::ForgetBackup(one.id);
    }
    [self rebuild];
  });
}

- (void)build {
  __weak CheckPage* weakSelf = self;
  _shape = [self shapeNow];
  _progress = nil;
  const xenith::CheckProgress now = xenith::ProgressOfCheck();
  if (now.running) {
    [self text:now.thorough ? @"Reading everything back and comparing it. This takes about as long as sending it did. You can close this page."
                            : @"Looking whether every file is there, with the right size."];
    _progress = [[RoomCard alloc] initWithSymbol:@"magnifyingglass" color:Hex(kGreen) title:@" " line:@" " value:nil action:nil];
    _progress.progress = 0;
    [self cards:@[ _progress ]];
    [self showProgress];
    [self buttons:@[ style::Button(@"Stop", @"stop.fill", false, ^{ xenith::StopCheck(); }) ]];
    return;
  }
  const std::vector<CheckedBackup> all = xenith::CheckedBackups();
  if (all.empty()) {
    [self text:@"Nothing has been sent to a drive yet. Send games, or turn on Automatic Backup, and look here whether everything is still there."];
    [self buttons:@[ style::Button(@"Send Games", @"arrow.up", true, ^{ [weakSelf presentViewController:[[SendPage alloc] initWithPlace:nil] animated:YES completion:nil]; }) ]];
    return;
  }
  size_t fine = 0, away = 0, unknown = 0;
  std::vector<CheckedBackup> bad, sendable;
  double checked = 0;
  for (const CheckedBackup& one : all) {
    fine += one.found == Found::Fine;
    away += one.found == Found::Unreachable;
    unknown += one.found == Found::Unknown;
    checked = std::max(checked, one.checked);
    if (one.found == Found::Missing || one.found == Found::Different) {
      bad.push_back(one);
      if (one.can_send) {
        sendable.push_back(one);
      }
    }
  }
  [self figures:@[ Number(NSInteger(fine)), Number(NSInteger(bad.size())), Number(NSInteger(away)), Number(NSInteger(unknown)) ] names:@[ @"Fine", @"Need a look", @"Not reachable", @"Not checked" ]
        symbols:@[ @"checkmark", @"exclamationmark.triangle.fill", @"wifi.slash", @"questionmark" ] colors:@[ Hex(kGreen), Hex(kOrange), Hex(kGrey), Hex(kBlue) ] action:nil];
  if (now.note) {
    [self text:now.note];
  }
  [self text:@"Fast looks whether every file is on the drive with the right size. Thorough reads the files back and compares what is in them, which takes about as long as sending them did."];
  [self buttons:@[
    style::Button(@"Fast Check", @"bolt.fill", true, ^{ xenith::CheckBackups(false); }),
    style::Button(@"Thorough Check", @"checkmark.shield", false, ^{ xenith::CheckBackups(true); }),
  ]];
  const auto group = [&](NSString* title, auto&& belongs) {
    NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
    __weak CheckPage* page = self;
    for (const CheckedBackup& row : all) {
      if (!belongs(row)) {
        continue;
      }
      const CheckedBackup one = row;
      static NSString* const kNames[] = {@"Not checked", @"Fine", @"Missing", @"Different", @"Not reachable"};
      static NSString* const kSymbols[] = {@"questionmark", @"checkmark", @"xmark", @"exclamationmark.triangle.fill", @"wifi.slash"};
      const unsigned colors[] = {kBlue, kGreen, kRed, kOrange, kGrey};
      const size_t is = size_t(one.found);
      NSString* line = one.saves ? [NSString stringWithFormat:one.shaders ? @"Shaders from %@" : @"Saves from %@", DateText(one.when)] : one.place;
      if (is >= size_t(Found::Missing) && one.detail.length) {
        line = one.detail;
      }
      RoomCard* card = [[RoomCard alloc] initWithSymbol:kSymbols[is] color:Hex(colors[is]) title:one.title line:line value:kNames[is] action:^{ [page ask:one]; }];
      card.accessibilityLabel = [NSString stringWithFormat:@"%@, %@, %@", one.title, kNames[is], line];
      [cards addObject:card];
    }
    if (cards.count) {
      [self heading:title];
      [self cards:cards];
    }
  };
  group(@"Need a Look", [](const CheckedBackup& one) { return one.found == Found::Missing || one.found == Found::Different; });
  if (!bad.empty()) {
    NSMutableArray<UIButton*>* buttons = [NSMutableArray array];
    if (!sendable.empty()) {
      [buttons addObject:style::Button(sendable.size() == 1 ? @"Send Again" : [NSString stringWithFormat:sendable.size() == bad.size() ? @"Send All %zu Again" : @"Send %zu Again", sendable.size()], @"arrow.up", true, ^{ [weakSelf send:sendable]; })];
    }
    [buttons addObject:style::Button(bad.size() == 1 ? @"Forget" : [NSString stringWithFormat:@"Forget All %zu", bad.size()], @"xmark", false, ^{ [weakSelf forget:bad]; })];
    [self buttons:buttons];
  }
  group(@"Not Reachable", [](const CheckedBackup& one) { return one.found == Found::Unreachable; });
  group(@"Not Checked Yet", [](const CheckedBackup& one) { return one.found == Found::Unknown; });
  group(@"Games", [](const CheckedBackup& one) { return one.found == Found::Fine && !one.saves; });
  group(@"Saves", [](const CheckedBackup& one) { return one.found == Found::Fine && one.saves && !one.shaders; });
  group(@"Shaders", [](const CheckedBackup& one) { return one.found == Found::Fine && one.shaders; });
}
@end

// ---- Restore From Backup ---

@implementation RestorePage {
  xenith::BackupPlace _place;
  std::vector<xenith::SavedGame> _games;
  NSString* _problem;
  BOOL _loading, _busy;
  NSInteger _open;  // the game whose backups are listed
}

- (instancetype)init {
  self = [super initWithTitle:@"Restore Saves" color:Hex(kGreen)];
  _place = xenith::AutomaticBackup().place;
  _open = -1;
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  if (PlaceName(_place)) {
    [self load];
  }
}

- (void)load {
  _loading = YES;
  _problem = nil;
  _open = -1;
  [self rebuild];
  __weak RestorePage* weakSelf = self;
  xenith::ListBackups(_place, ^(std::vector<xenith::SavedGame> games, NSString* problem) {
    if (RestorePage* page = weakSelf) {
      page->_loading = NO;
      page->_games = games;
      page->_problem = problem;
      [page rebuild];
    }
  });
}

- (void)choose {
  __weak RestorePage* weakSelf = self;
  [self presentViewController:[[DrivesPage alloc] initToChoose:^(const xenith::Drive& drive, const std::string& share, const std::string& folder) {
    if (RestorePage* page = weakSelf) {
      page->_place = {drive.id, share, folder};
      [page dismissViewControllerAnimated:YES completion:^{ [weakSelf load]; }];
    }
  } title:@"Restore From Where?" here:@"Use This Folder"] animated:YES completion:nil];
}

- (void)restore:(const xenith::SavedVersion&)version of:(const xenith::SavedGame&)game {
  const xenith::SavedVersion one = version;
  const xenith::SavedGame from = game;
  if (!xenith::CanRestore(game, version)) {
    ShowText(self, @"No place for these saves", @"This device does not have that game. Add it first, then restore its saves.");
    return;
  }
  __weak RestorePage* weakSelf = self;
  Ask(self, [NSString stringWithFormat:@"Restore %@?", Str(game.title)],
      WithControllerHint([NSString stringWithFormat:@"The saves from %@ take the place of the ones on this device. Those are kept in the history on the Saves page first.", DateText(version.when)], @"Restore", @"Cancel"),
      @"Restore", @"Cancel", false, ^{
        RestorePage* page = weakSelf;
        if (!page || page->_busy) {
          return;
        }
        page->_busy = YES;
        [page rebuild];
        xenith::RestoreBackup(page->_place, from, one, ^(NSString* problem) {
          RestorePage* after = weakSelf;
          if (!after) {
            return;
          }
          after->_busy = NO;
          [after rebuild];
          ShowText(after, problem ? @"Not restored" : @"Saves restored",
                   problem ?: @"Close Xenith and open it again before you play, in case an emulator has the old saves open.");
        });
      });
}

- (void)build {
  __weak RestorePage* weakSelf = self;
  NSString* place = PlaceName(_place);
  UIButton* choose = style::Button(place ? @"Choose Another Folder" : @"Choose Folder", @"folder", !place, ^{ [weakSelf choose]; });
  if (!place) {
    [self text:@"Choose the folder on your drive that Automatic Backup used, also from another device."];
    [self buttons:@[ choose ]];
    return;
  }
  [self text:[NSString stringWithFormat:@"The save backups in %@.", place]];
  if (_loading || _busy) {
    RoomCard* busy = [[RoomCard alloc] initWithSymbol:@"arrow.down" color:Hex(kGreen) title:_busy ? @"Restoring" : @"Looking for backups" line:@"Asking the drive" value:nil action:nil];
    [self cards:@[ busy ]];
    return;
  }
  if (_problem) {
    [self cards:@[ [[RoomCard alloc] initWithSymbol:@"exclamationmark.triangle.fill" color:Hex(kOrange) title:@"The backups could not be read" line:_problem value:nil action:nil] ]];
    [self buttons:@[ style::Button(@"Try Again", @"arrow.clockwise", true, ^{ [weakSelf load]; }), choose ]];
    return;
  }
  if (_games.empty()) {
    [self cards:@[ [[RoomCard alloc] initWithSymbol:@"tray" color:Hex(kGrey) title:@"No save backups here" line:@"Automatic Backup puts them into the folder Saves." value:nil action:nil] ]];
    [self buttons:@[ choose ]];
    return;
  }
  std::string console;
  NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
  for (size_t i = 0; i < _games.size(); ++i) {
    const xenith::SavedGame game = _games[i];
    if (game.console != console) {
      if (cards.count) {
        [self cards:cards];
        cards = [NSMutableArray array];
      }
      console = game.console;
      [self heading:Str(console)];
    }
    const bool open = _open == NSInteger(i);
    const NSInteger at = NSInteger(i);
    [cards addObject:[[RoomCard alloc] initWithSymbol:open ? @"chevron.down" : @"doc.on.doc.fill" color:Hex(kGreen) title:Str(game.title)
        line:[NSString stringWithFormat:@"%zu %@  ·  newest %@", game.versions.size(), game.versions.size() == 1 ? @"backup" : @"backups", Ago(game.versions.front().when)]
        value:open ? @"Hide" : @"Show" action:^{
          if (RestorePage* page = weakSelf) {
            page->_open = open ? -1 : at;
            [page rebuild];
          }
        }]];
    if (open) {
      [self cards:cards];
      cards = [NSMutableArray array];
      NSMutableArray<RoomCard*>* versions = [NSMutableArray array];
      for (const xenith::SavedVersion& each : game.versions) {
        const xenith::SavedVersion version = each;
        [versions addObject:[[RoomCard alloc] initWithSymbol:@"clock.arrow.circlepath" color:Hex(kBlue) title:DateText(version.when)
            line:[NSString stringWithFormat:@"%@  ·  %@", ByteText(version.size), version.own ? @"From this device" : version.unit.empty() ? @"Not on any list" : @"From another device"]
            value:@"Restore" action:^{ [weakSelf restore:version of:game]; }]];
      }
      [self cards:versions];
    }
  }
  if (cards.count) {
    [self cards:cards];
  }
  [self buttons:@[ choose ]];
}
@end
