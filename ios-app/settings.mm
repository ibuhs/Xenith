#import "settings.h"
#import "recap.h"
#import "report_page.h"
#import "updates.h"
#import "outside_jit.h"

#include <algorithm>
#include <functional>
#include <vector>

#import "added_apps.h"
#import "continue_row.h"
#import "rows_view.h"
#import "backup.h"
#import "backup_pages.h"
#import "dialogs.h"
#import "downloads.h"
#import "drive_pages.h"
#import "emulators.h"
#import "gallery.h"
#import "health.h"
#import "host.h"
#import "jit_page.h"
#import "library.h"
#import "linked_folder.h"
#import "save_history.h"
#import "tv_mode.h"
#import "import_page.h"
#import "controls_page.h"
#import "pad_skins.h"
#import "statistics.h"
#import "theme.h"
#import "transfer_pages.h"
#import "trophies.h"
#import "storage.h"
#import "style.h"
#import "switch_games.h"

using xenith::Game;

namespace {

NSString* const kMovingArt = @"MovingArt";
NSString* const kOrder = @"SortByName";  // the name from when there were only two
NSString* const kCoversPerRow = @"CoversPerRow";
NSString* const kUprightPlay = @"UprightPlay";
NSString* const kUprightPicture = @"UprightPicture";
NSString* const kBackgroundShaders = @"Metal.BackgroundShaderCompilation";  // the games' own name

NSInteger Saved(NSString* key, NSInteger otherwise) {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  return [defaults objectForKey:key] ? [defaults integerForKey:key] : otherwise;
}

// A setting of the games themselves, under the name they all read it by. They use it when they start.
struct GameSwitch {
  NSString* key;
  BOOL second;  // the stored value when the second choice is picked
};

// 0 or 1, or no choice when the games differ.
NSInteger Shared(const GameSwitch& item) {
  NSInteger common = UISegmentedControlNoSegment;
  for (const Game& game : xenith::Games()) {
    const NSInteger now = [xenith::GameDefaults(game) boolForKey:item.key] == item.second ? 1 : 0;
    if (common != UISegmentedControlNoSegment && common != now) {
      return UISegmentedControlNoSegment;
    }
    common = now;
  }
  return common;
}

// The same with a first choice "Each game's own", for a setting that games start out with differently.
NSInteger SharedOrOwn(NSString* key) {
  NSInteger common = UISegmentedControlNoSegment;
  for (const Game& game : xenith::Games()) {
    NSDictionary* settings = [NSUserDefaults.standardUserDefaults persistentDomainForName:xenith::GameDefaultsName(game)];
    const NSInteger now = settings[key] ? ([settings[key] boolValue] ? 2 : 1) : 0;
    if (common != UISegmentedControlNoSegment && common != now) {
      return UISegmentedControlNoSegment;
    }
    common = now;
  }
  return common;
}

void ShareOrOwn(NSString* key, NSInteger choice) {
  for (const Game& game : xenith::Games()) {
    NSUserDefaults* defaults = xenith::GameDefaults(game);
    if (choice == 0) {
      [defaults removeObjectForKey:key];
    } else {
      [defaults setBool:choice == 2 forKey:key];
    }
  }
}

void Share(const GameSwitch& item, NSInteger choice) {
  for (const Game& game : xenith::Games()) {
    [xenith::GameDefaults(game) setBool:choice == 1 ? item.second : !item.second forKey:item.key];
  }
}

}  // namespace

namespace xenith {

bool MovingArt() { return Saved(kMovingArt, 1) != 0; }
Order LibraryOrder() { return Order(std::clamp<NSInteger>(Saved(kOrder, 0), 0, 2)); }
void SetLibraryOrder(Order order) { [NSUserDefaults.standardUserDefaults setInteger:NSInteger(order) forKey:kOrder]; }
NSInteger CoversPerRow() { return std::clamp<NSInteger>(Saved(kCoversPerRow, 3), 2, 4); }
NSInteger UprightPicture() { return std::clamp<NSInteger>(Saved(kUprightPicture, TallPhone() ? 0 : 1), 0, 2); }
void SetUprightPicture(NSInteger shape) {
  [NSUserDefaults.standardUserDefaults setInteger:shape forKey:kUprightPicture];
}
bool UprightPlay() { return Saved(kUprightPlay, 1) != 0; }

void OpenDiscord() {
  [UIApplication.sharedApplication openURL:[NSURL URLWithString:@"https://discord.gg/Y5zKSrMETU"] options:@{}
                         completionHandler:nil];
}

void OpenGitHub() {
  [UIApplication.sharedApplication openURL:[NSURL URLWithString:@"https://github.com/ibuhs/Xenith"] options:@{}
                         completionHandler:nil];
}

}  // namespace xenith

// One license, as written.
@interface LicensePage : RowsPage
- (instancetype)initWithEntry:(NSDictionary*)entry;
@end

@implementation LicensePage {
  NSDictionary* _entry;
}

- (instancetype)initWithEntry:(NSDictionary*)entry {
  self = [super initWithTitle:entry[@"name"]];
  _entry = entry;
  return self;
}

- (void)build {
  NSString* url = _entry[@"url"];
  if (url.length) {
    [self item:@"Source" line:url value:nil image:nil action:^{
      [UIApplication.sharedApplication openURL:[NSURL URLWithString:url] options:@{} completionHandler:nil];
    }];
  }
  // Paragraph by paragraph: one label of 50,000 characters lays out slowly.
  for (NSString* part in [_entry[@"text"] componentsSeparatedByString:@"\n\n"]) {
    if (part.length) {
      [self text:part];
    }
  }
}
@end

@implementation LicensesPage

- (instancetype)init {
  return [super initWithTitle:@"Licenses and Credits"];
}

- (void)build {
  [self section:@"Credits" note:nil];
  for (NSString* line in @[
         @"XeniOS (xenios.jp), the Xbox 360 emulator, and Xenia by Ben Vanik and the Xenia contributors, on which "
         @"XeniOS, ReXGlue and the native games' Metal renderer are based.",
         @"ReXGlue by Tom Clay, which translates and runs the native Xbox 360 games.",
         @"LocalDevVPN by the SideStore Team, Stossy11 and Magesh K, StikJIT by StephenDev0 and idevice by jkcoxson, "
         @"which turn on JIT on the device for the emulators.",
         @"ARMSX2 by the ARMSX2 team, the PlayStation 2 emulator, and PCSX2 by the PCSX2 team, on which it is "
         @"based.",
         @"EspressU (https://espressu.dev), the Wii U emulator, and Crema touch controls by EspressU "
         @"(https://espressu.dev); Cemu by the Cemu team, on which EspressU is built, and MuffinEMU, on which it was "
         @"first based. Xenith's source, EspressU's included: https://github.com/ibuhs/Xenith",
         @"DolphiniOS by OatmealDome and the DolphiniOS contributors, with its fork by bward-dev1, the GameCube and "
         @"Wii emulator, and Dolphin by the Dolphin Emulator Project, on which it is based.",
         @"NX2Apple by LNPANDY, seedds, jhaizhou and the NX2Apple contributors, and nxnative by seedds, for the "
         @"Nintendo Switch games.",
         @"Chiaki, through Pylux by ForWard Technologies, for PlayStation Remote Play.",
         @"Covers looked up online: GameTDB (gametdb.com), the libretro thumbnail collection, Steam and Wikipedia.",
       ]) {
    [self text:line];
  }
  // The photos of the consoles, whose licenses ask for their authors' names.
  NSData* listed = [NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"credits" ofType:@"json" inDirectory:@"consoles"]];
  NSDictionary<NSString*, NSDictionary*>* photos = listed ? [NSJSONSerialization JSONObjectWithData:listed options:0 error:nil] : nil;
  if (photos.count) {
    [self section:@"Console Photos" note:@"From Wikimedia Commons, made smaller and cut out of their backgrounds. The changed photos have the same licenses."];
    NSMutableDictionary<NSString*, NSMutableArray<NSString*>*>* by = [NSMutableDictionary dictionary];
    for (NSString* console in [photos.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
      NSDictionary* photo = photos[console];
      NSString* who = [NSString stringWithFormat:@"%@ (%@%@)", photo[@"artist"], photo[@"license"],
                                                 [photo[@"license_url"] length] ? [@", " stringByAppendingString:photo[@"license_url"]] : @""];
      by[who] = by[who] ?: [NSMutableArray array];
      [by[who] addObject:[photo[@"file"] stringByDeletingPathExtension]];
    }
    for (NSString* who in [by.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
      [self text:[NSString stringWithFormat:@"%@: %@", who, [by[who] componentsJoinedByString:@", "]]];
    }
  }
  NSData* data = [NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"Licenses" ofType:@"json"]];
  NSArray* entries = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  NSString* group = nil;
  for (NSDictionary* entry in [entries isKindOfClass:NSArray.class] ? entries : @[]) {
    if (![entry[@"group"] isEqual:group]) {
      group = entry[@"group"];
      [self section:group note:nil];
    }
    __weak LicensesPage* weakSelf = self;
    NSString* usage = entry[@"usage"];
    [self item:entry[@"name"] line:usage.length ? usage : nil value:nil image:nil action:^{
      [weakSelf presentViewController:[[LicensePage alloc] initWithEntry:entry] animated:YES completion:nil];
    }];
  }
}
@end

// The icons Xenith can have on the Home Screen (tools/app_icons.swift draws them).
NSArray<NSDictionary*>* AppIcons() {
  static NSArray* const icons = [] {
    NSData* data = [NSData dataWithContentsOfURL:[NSBundle.mainBundle URLForResource:@"icons" withExtension:@"json" subdirectory:@"icons"]];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  }();
  return icons;
}

UIImage* AppIconPicture(NSDictionary* icon) {
  return [UIImage imageWithContentsOfFile:[NSBundle.mainBundle pathForResource:icon[@"file"] ofType:@"jpg" inDirectory:@"icons"]];
}

NSDictionary* AppIconNow() {
  NSString* now = UIApplication.sharedApplication.alternateIconName ?: @"";
  for (NSDictionary* icon in AppIcons()) {
    if ([icon[@"id"] isEqualToString:now]) {
      return icon;
    }
  }
  return AppIcons().firstObject;
}

@interface AppIconsPage : RowsPage
- (instancetype)initWithChanged:(void (^)(void))changed;
@end

@implementation AppIconsPage {
  void (^_changed)(void);
}

- (instancetype)initWithChanged:(void (^)(void))changed {
  self = [super initWithTitle:@"App Icon"];
  _changed = changed;
  return self;
}

- (void)build {
  NSDictionary* now = AppIconNow();
  NSMutableArray<NSString*>* groups = [NSMutableArray array];
  for (NSDictionary* icon in AppIcons()) {
    if (![groups containsObject:icon[@"group"]]) {
      [groups addObject:icon[@"group"]];
    }
  }
  __weak AppIconsPage* weakSelf = self;
  for (NSString* group in groups) {
    NSArray<NSDictionary*>* icons = [AppIcons() filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"group == %@", group]];
    NSMutableArray<UIImage*>* pictures = [NSMutableArray array];
    for (NSDictionary* icon in icons) {
      [pictures addObject:AppIconPicture(icon) ?: [UIImage new]];
    }
    [self section:group note:nil];
    [self pictures:pictures names:[icons valueForKey:@"title"] chosen:now ? NSInteger([icons indexOfObject:now]) : -1
            action:^(NSInteger index) { [weakSelf choose:icons[NSUInteger(index)]]; }];
  }
}

- (void)choose:(NSDictionary*)icon {
  if (icon == AppIconNow()) {
    return;
  }
  NSString* name = [icon[@"id"] length] ? icon[@"id"] : nil;  // none: the app's own
  __weak AppIconsPage* weakSelf = self;
  [UIApplication.sharedApplication setAlternateIconName:name completionHandler:^(NSError* error) {
    dispatch_async(dispatch_get_main_queue(), ^{
      // Leaving Xenith while iOS says that the icon has changed gives an error too.
      NSString* now = UIApplication.sharedApplication.alternateIconName;
      if (error && now != name && ![now isEqualToString:name]) {
        xenith::Log("app icon " + std::string([icon[@"title"] UTF8String]) + ": " + error.localizedDescription.UTF8String);
        if (weakSelf) {
          ShowText(weakSelf, @"The icon was not changed", error.localizedDescription);
        }
        return;
      }
      xenith::Log("app icon: " + std::string([icon[@"title"] UTF8String]));
      [weakSelf changed];
    });
  }];
}

- (void)changed {
  [self reload];
  _changed();
}
@end

// The app tiles taken off the library, each to be brought back by a tap.
@interface RemovedAppsPage : RowsPage
- (instancetype)initWithChanged:(void (^)(void))changed;
@end

@implementation RemovedAppsPage {
  void (^_changed)(void);
}

- (instancetype)initWithChanged:(void (^)(void))changed {
  self = [super initWithTitle:@"Removed Apps"];
  _changed = changed;
  return self;
}

- (void)build {
  const std::vector<const Game*> hidden = xenith::HiddenAppTiles();
  if (hidden.empty()) {
    [self text:@"Every app is in your library."];
    return;
  }
  __weak RemovedAppsPage* weakSelf = self;
  [self text:@"Tap an app to put it back in your library."];
  for (const Game* game : hidden) {
    [self item:Str(game->title) line:nil value:@"Bring Back" image:Cover(*game) action:^{
      xenith::RestoreAppTile(*game);
      [weakSelf restored];
    }];
  }
  if (hidden.size() > 1) {
    [self buttons:@[ style::Button(@"Bring All Back", nil, false, ^{
      xenith::RestoreAppTiles();
      [weakSelf restored];
    }) ]];
  }
}

- (void)restored {
  _changed();
  [self reload];
}
@end

@implementation SettingsController {
  void (^_changed)(void);
  void (^_openGame)(const Game&);
}

- (instancetype)initWithChanged:(void (^)(void))changed openGame:(void (^)(const Game&))openGame {
  self = [super initWithTitle:@"Settings"];
  _changed = changed;
  _openGame = openGame;
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reload) name:xenith::LinkedFolderChanged object:nil];
  return self;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)build {
  __weak SettingsController* weakSelf = self;
  [self section:@"Files" note:nil];
  const xenith::LinkedFolder& linked = xenith::Linked();
  [self item:@"TV Mode" line:@"The game on a television, and the iPhone as its controller." value:nil image:nil action:^{ [weakSelf open:[TvPage new]]; }];
  [self item:@"Gallery" line:@"Screenshots and clips from your games." value:nil image:nil action:^{ [weakSelf open:[GalleryPage new]]; }];
  [self item:@"Screenshots and Clips" line:@"How they are taken, and whether they also go to Photos." value:nil image:nil action:^{ [weakSelf open:[CapturePage new]]; }];
  [self item:@"Linked Folder" line:LinkedText() value:linked.linked ? Str(linked.name) : nil image:nil
      action:^{ [weakSelf open:[LinkedFolderPage new]]; }];
  [self item:@"Storage" line:@"What each game takes, and what can be removed." value:nil image:nil
      action:^{ [weakSelf open:[[StoragePage alloc] initWithOpenGame:self->_openGame]]; }];
  [self item:@"Network Drives" line:@"Copy games from a shared folder in your home, or to it." value:nil image:nil action:^{ [weakSelf open:[DrivesPage new]]; }];
  [self item:@"Downloads" line:@"Games on their way from a network drive or to it." value:xenith::ActiveDownloads() ? [@(xenith::ActiveDownloads()) stringValue] : nil
      image:nil action:^{ [weakSelf open:[DownloadsPage new]]; }];
  const xenith::BackupState backup = xenith::StateOfBackup();
  [self item:@"Automatic Backup" line:@"New games and changed saves go to your network drive by themselves." value:backup.kind == xenith::BackupState::Off ? @"Off" : @"On" image:nil
      action:^{ [weakSelf open:[BackupPage new]]; }];
  [self item:@"Check My Backups" line:@"Looks whether everything you sent to a drive is still there." value:nil image:nil action:^{ [weakSelf open:[CheckPage new]]; }];
  [self item:@"Health Check" line:@"Looks for missing or damaged files and what else keeps a game from starting." value:nil image:nil
      action:^{ [weakSelf open:[HealthPage new]]; }];
  [self item:@"Saves" line:@"Export or restore all games’ saves, automatic backups and sync between devices." value:nil image:nil
      action:^{ [weakSelf open:[[SavesPage alloc] initWithChanged:^{ [weakSelf changed]; }]]; }];

  [self item:@"From a Computer" line:@"Drop games into a page in your computer’s browser." value:nil image:nil action:^{ [weakSelf open:[ComputerPage new]]; }];
  [self item:@"From Another iPhone" line:@"Take a game and its saves straight from your other phone." value:nil image:nil action:^{ [weakSelf open:[ReceivePage new]]; }];
  [self item:@"Import Without the Files Page" line:@"When choosing files shows a blank page, or for files already in Xenith’s folder." value:nil
      image:nil action:^{
        [weakSelf open:[[ImportPage alloc] initWithImport:^(NSArray<NSURL*>* files) {
          [NSNotificationCenter.defaultCenter postNotificationName:ImportFilesRequested object:files];
        }]];
      }];
  if (!xenith::Games().empty()) {
    [self item:@"Export Recorded Shaders" line:@"All Xbox 360 games’ in one file, for your own builds. They hold code of the games: do not share them."
        value:nil image:nil action:^{ xenith::ExportRecordedShaders(weakSelf); }];
  }

  if (xenith::HasSwitchPart()) {
    [self section:@"Nintendo Switch" note:nil];
    [self item:@"Settings for Switch Games" line:@"Graphics, controllers, players, cloud saves and the activity log." value:nil image:nil
        action:^{ xenith::OpenSwitchMenu(weakSelf, nullptr, XenithSwitchMenuApp, ^{ [weakSelf changed]; }); }];
    [self text:@"Cheats, saves and touch controls are in each game's own settings."];
  }

  [self section:@"Skins" note:nil];
  [self item:@"Upright Skins" line:@"The gamepad below the picture: Xbox 360, PlayStation 2, PSP, GameCube, Wii, Wii U and Switch." value:nil image:nil
      action:^{ [weakSelf open:[PadSkinsPage new]]; }];

  if (!xenith::Emulators().empty()) {
    [self section:@"JIT" note:@"Many emulators need it: Xbox 360, PlayStation 2, GameCube, Wii, Wii U, Switch, Nintendo 3DS and Dreamcast."];
    [self item:@"JIT Setup" line:@"Step by step, with a test that says what is wrong." value:xenith::JITNeedsSetup() ? @"Not Set Up" : nil image:nil
        action:^{ [weakSelf open:[JITPage new]]; }];
  }

  for (const xenith::Emulator& emulator : xenith::Emulators()) {
    const std::string console = emulator.console;
    [self section:[NSString stringWithFormat:@"%@ Emulator", emulator.name] note:nil];
    [self item:[NSString stringWithFormat:@"%@ Settings", emulator.maker]
          line:console == "xbox360" ? @"Graphics, controls, profiles, JIT and the on-device VPN, storage and conversion to ZAR."
                                    : @"Graphics, controls and the emulator's other options." value:nil image:nil
        action:^{ xenith::OpenEmulatorSettings(console, ^{ [weakSelf changed]; }); }];
    if (console == "psp" || console == "wii" || console == "wiiu" || console == "xbox") {
      // Read by the part (its Picture setting): the part of GameCube and Wii is "wii".
      NSUserDefaults* part = [[NSUserDefaults alloc] initWithSuiteName:Str("org.xenith.emulator." + console)];
      [self row:@"Picture"
           help:@"On its side. Fill stretches the picture over the whole screen. Zoom keeps its shape and cuts off the "
                @"edges, where some games have their map, score or money."
        choices:@[ @"Fit", @"Fill", @"Zoom" ] chosen:std::clamp<NSInteger>([part integerForKey:@"XenithPicture"], 0, 2)
         action:^(NSInteger index) { [part setInteger:index forKey:@"XenithPicture"]; }];
    }
    [self text:[NSString stringWithFormat:@"For the games %@ plays. The native games keep their own settings.", emulator.maker]];
  }

  [self section:@"All Xbox 360 Games"
           note:@"A change here is made in every Xbox 360 game. Each game's own settings can still differ; then nothing is marked."];
  __weak __typeof(self) weakPage = self;
  [self item:@"Controls" line:@"Buttons, sticks, aiming by turning the phone, and tap feedback." value:nil image:nil action:^{
    [weakPage presentViewController:[[ControlsPage alloc] initWithGame:nullptr changed:nil] animated:YES completion:nil];
  }];
  [self row:@"Upright Play" help:@"Held upright, the game is above and the gamepad below it. Off: games are always on their side."
      choices:@[ @"Off", @"On" ] chosen:xenith::UprightPlay() action:^(NSInteger index) {
        [NSUserDefaults.standardUserDefaults setInteger:index forKey:kUprightPlay];
      }];
  [self row:@"Upright Picture"
       help:@"Fill uses the whole space above the gamepad and makes the picture taller. Zoom keeps its shape and cuts off the sides."
      choices:@[ @"Fit", @"Fill", @"Zoom" ] chosen:xenith::UprightPicture() action:^(NSInteger index) {
        xenith::SetUprightPicture(index);
      }];
  [self row:@"Landscape Picture" help:@"Fill stretches the picture over the whole screen when the phone is on its side."
      choices:@[ @"Fit", @"Fill" ] game:{@"FillDisplay", YES}];
  [self row:@"Performance Figures" help:@"Frame rate, load, memory and heat during play."
      choices:@[ @"Off", @"On" ] game:{@"HidePerformanceHUD", NO}];
  [self row:@"Background Shader Compilation"
       help:@"Can reduce pauses in new areas. Some effects may briefly appear late or look wrong. Auto is what each game "
            @"was tested with."
      choices:@[ @"Auto", @"Off", @"On" ] chosen:SharedOrOwn(kBackgroundShaders)
       action:^(NSInteger index) { ShareOrOwn(kBackgroundShaders, index); }];

  if (std::ranges::any_of(xenith::Games(), [](const xenith::Game& game) { return game.console == "cloud"; })) {
    // Read by the cloud gaming pages (apps/cloud/CloudPicture.swift), which follow it while they are open.
    [self section:@"Cloud Gaming" note:nil];
    [self row:@"Picture"
         help:@"The services send a 16:9 picture. Fit shows all of it with black bars, Fill stretches it over the whole "
              @"screen, Zoom keeps its shape and cuts off its edges. Also beside the Library tab during play."
      choices:@[ @"Fit", @"Fill", @"Zoom" ] chosen:std::clamp<NSInteger>([NSUserDefaults.standardUserDefaults integerForKey:@"XenithCloudPicture"], 0, 2)
       action:^(NSInteger index) { [NSUserDefaults.standardUserDefaults setInteger:index forKey:@"XenithCloudPicture"]; }];
    // apps/cloud/CloudPad.swift
    [self row:@"Touch Controls"
         help:@"An Xbox gamepad on the screen for the streamed games: below the picture when the phone is upright, with the skin "
              @"for Cloud Gaming, and see-through over it on its side. Auto shows it while a game runs and no controller is "
              @"connected. Off for games that bring touch controls of their own. Also beside the Library tab during play."
      choices:@[ @"Auto", @"On", @"Off" ] chosen:std::clamp<NSInteger>([NSUserDefaults.standardUserDefaults integerForKey:@"XenithCloudPad"], 0, 2)
       action:^(NSInteger index) { [NSUserDefaults.standardUserDefaults setInteger:index forKey:@"XenithCloudPad"]; }];
  }

  [self section:@"Library" note:nil];
  [self item:@"Achievements" line:@"Every game’s trail, your medals and your level." value:nil image:nil
      action:^{ [weakSelf open:[TrophyRoom new]]; }];
  [self item:@"Statistics" line:@"What you played this week, your streak and your year." value:nil image:nil
      action:^{ [weakSelf open:[StatisticsPage new]]; }];
  [self row:@"Home Screen" help:@"Rows puts every console, collection and your last games in a row of its own, below each other."
      choices:@[ @"Tabs", @"Rows" ] chosen:xenith::HomeInRows() action:^(NSInteger index) {
        xenith::SetHomeInRows(index == 1);
        [weakSelf changed];
      }];
  [self item:@"Order of Tabs" line:@"Which console comes first. Also for the rows." value:nil image:nil action:^{ [weakSelf open:LibraryOrderPage()]; }];
  [self row:@"Continue Playing" help:@"Your last games above the others in Tabs, each with a picture of where you stopped. Rows always have it."
      choices:@[ @"Off", @"On" ] chosen:xenith::ContinueInTabs() action:^(NSInteger index) {
        xenith::SetContinueInTabs(index == 1);
        [weakSelf changed];
      }];
  [self row:@"Where Was I?" help:@"When you start a game after three weeks or more: your last picture, note and achievements first."
      choices:@[ @"Off", @"On" ] chosen:xenith::RecapOn() action:^(NSInteger index) { xenith::SetRecapOn(index == 1); }];
  [self row:@"Covers per Row" help:@"When the phone is upright." choices:@[ @"2", @"3", @"4" ]
      chosen:xenith::CoversPerRow() - 2 action:^(NSInteger index) {
        [NSUserDefaults.standardUserDefaults setInteger:index + 2 forKey:kCoversPerRow];
        [weakSelf changed];
      }];
  NSString* theme = xenith::ThemeFollowsCover() ? @"Follow the Cover" : @"Xenith";
  for (const xenith::Theme& each : xenith::Themes()) {
    theme = [each.key isEqualToString:xenith::ThemeKey()] ? each.title : theme;
  }
  [self item:@"Theme" line:@"Colors, and what is behind the library." value:theme image:nil
      action:^{ [weakSelf open:[[ThemePage alloc] initWithChanged:^{ [weakSelf reload]; }]]; }];
  if (AppIcons().count > 1 && UIApplication.sharedApplication.supportsAlternateIcons) {
    NSDictionary* icon = AppIconNow();
    [self item:@"App Icon" line:@"How Xenith looks on the Home Screen." value:icon[@"title"] image:AppIconPicture(icon) action:^{
      [weakSelf open:[[AppIconsPage alloc] initWithChanged:^{ [weakSelf reload]; }]];
    }];
  }
  [self row:@"Moving Background" help:nil choices:@[ @"Off", @"On" ] chosen:xenith::MovingArt() action:^(NSInteger index) {
    [NSUserDefaults.standardUserDefaults setInteger:index forKey:kMovingArt];
    [weakSelf changed];
  }];
  if (const size_t hidden = xenith::HiddenAppTiles().size()) {
    [self item:@"Removed Apps"
          line:[NSString stringWithFormat:@"%zu app tile%s taken off the library. Choose which to bring back.", hidden,
                                          hidden == 1 ? "" : "s"]
         value:nil image:nil action:^{
           [weakSelf open:[[RemovedAppsPage alloc] initWithChanged:^{
             [weakSelf changed];
             [weakSelf reload];
           }]];
         }];
  }

  [self section:@"Help" note:nil];
  UIButton* discord = style::Button(@"Discord", nil, false, ^{ xenith::OpenDiscord(); });
  UIButtonConfiguration* look = discord.configuration;
  look.image = style::DiscordMark(20);
  discord.configuration = look;
  [self buttons:@[ discord, style::Button(@"Share Log", @"square.and.arrow.up", false, ^{
    ShareFiles(weakSelf, @[ [NSURL fileURLWithPath:Str((xenith::DocumentsFolder() / "xenith.log").string())] ]);
  }) ]];
  [self item:@"Report a Problem" line:@"With a game or with Xenith, filled in for GitHub. You see it before it is sent." value:nil image:nil
      action:^{ [weakSelf open:[[ReportPage alloc] initWithGame:nullptr]]; }];
  if (xenith::HasUpdates()) {
    const xenith::Update* update = xenith::NewVersion();
    [self item:@"Updates" line:@"New versions, and Xenith’s source for AltStore and SideStore." value:update ? [update->version stringByAppendingString:@" Is Out"] : nil
        image:nil action:^{ [weakSelf open:[UpdatePage new]]; }];
  }
  [self item:@"Welcome Tour" line:@"The four pages from the first start, with every console Xenith plays." value:nil image:nil action:^{
    SettingsController* page = weakSelf;
    UIViewController* library = page.presentingViewController;
    [page dismissViewControllerAnimated:YES completion:^{ [library performSelector:@selector(showWelcome)]; }];
  }];
  [self item:@"Licenses and Credits" line:@"The projects Xenith is built on, and their licenses." value:nil image:nil
      action:^{ [weakSelf open:[LicensesPage new]]; }];
  NSDictionary* info = NSBundle.mainBundle.infoDictionary;
  [self text:[NSString stringWithFormat:@"Xenith %@ (%@)", info[@"CFBundleShortVersionString"], info[@"CFBundleVersion"]]];
}

- (void)changed {
  _changed();
}

- (void)open:(UIViewController*)page {
  [self presentViewController:page animated:YES completion:nil];
}

- (void)row:(NSString*)name help:(NSString*)help choices:(NSArray<NSString*>*)choices game:(GameSwitch)item {
  [self row:name help:help choices:choices chosen:Shared(item) action:^(NSInteger index) { Share(item, index); }];
}
@end
