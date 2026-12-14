#import "settings.h"

#include <algorithm>
#include <functional>
#include <vector>

#import "dialogs.h"
#import "host.h"
#import "linked_folder.h"
#import "save_backup.h"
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
NSInteger UprightPicture() { return std::clamp<NSInteger>(Saved(kUprightPicture, 1), 0, 2); }
void SetUprightPicture(NSInteger shape) {
  [NSUserDefaults.standardUserDefaults setInteger:shape forKey:kUprightPicture];
}
bool UprightPlay() { return Saved(kUprightPlay, 1) != 0; }

void OpenDiscord() {
  [UIApplication.sharedApplication openURL:[NSURL URLWithString:@"https://discord.gg/Y5zKSrMETU"] options:@{}
                         completionHandler:nil];
}

}  // namespace xenith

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
  [self item:@"Linked Folder" line:LinkedText() value:linked.linked ? Str(linked.name) : nil image:nil
      action:^{ [weakSelf open:[LinkedFolderPage new]]; }];
  [self item:@"Storage" line:@"What each game takes, and what can be removed." value:nil image:nil
      action:^{ [weakSelf open:[[StoragePage alloc] initWithOpenGame:self->_openGame]]; }];
  [self text:@"A backup is one file with the saves and settings of all Xbox 360 games. Keep it in Files, iCloud Drive or on a drive."];
  [self buttons:@[
    style::Button(@"Back Up Saves", @"arrow.up.doc", false, ^{
      std::vector<const Game*> all;
      for (const Game& game : xenith::Games()) {
        all.push_back(&game);
      }
      xenith::BackUpSaves(weakSelf, all);
    }),
    style::Button(@"Restore Saves", @"arrow.down.doc", false, ^{ xenith::RestoreSaves(weakSelf, ^{ [weakSelf changed]; }); }),
  ]];

  if (xenith::HasSwitchPart()) {
    [self section:@"Nintendo Switch" note:nil];
    [self item:@"Settings for Switch Games" line:@"Graphics, controllers, players, cloud saves and the activity log." value:nil image:nil
        action:^{ xenith::OpenSwitchMenu(weakSelf, nullptr, XenithSwitchMenuApp, ^{ [weakSelf changed]; }); }];
    [self text:@"Cheats, saves and touch controls are in each game's own settings."];
  }

  [self section:@"All Xbox 360 Games"
           note:@"A change here is made in every Xbox 360 game. Each game's own settings can still differ; then nothing is marked."];
  if (xenith::IsDuo()) {
    [self row:@"Upright Play" help:@"Held upright, the game is in the upper half and the gamepad in the lower half."
        choices:@[ @"Off", @"On" ] chosen:xenith::UprightPlay() action:^(NSInteger index) {
          [NSUserDefaults.standardUserDefaults setInteger:index forKey:kUprightPlay];
        }];
    [self row:@"Upright Picture"
         help:@"Fill uses the whole upper half and makes the picture a little taller. Zoom keeps its shape and cuts off the sides."
        choices:@[ @"Fit", @"Fill", @"Zoom" ] chosen:xenith::UprightPicture() action:^(NSInteger index) {
          xenith::SetUprightPicture(index);
        }];
  }
  [self row:@"Landscape Picture" help:@"Fill stretches the picture over the whole screen when the phone is on its side."
      choices:@[ @"Fit", @"Fill" ] game:{@"FillDisplay", YES}];
  [self row:@"Performance Figures" help:@"Frame rate, load, memory and heat during play."
      choices:@[ @"Off", @"On" ] game:{@"HidePerformanceHUD", NO}];
  [self row:@"Background Shader Compilation"
       help:@"Can reduce pauses in new areas. Some effects may briefly appear late or look wrong. Auto is what each game "
            @"was tested with."
      choices:@[ @"Auto", @"Off", @"On" ] chosen:SharedOrOwn(kBackgroundShaders)
       action:^(NSInteger index) { ShareOrOwn(kBackgroundShaders, index); }];

  [self section:@"Library" note:nil];
  [self row:@"Covers per Row" help:@"When the phone is upright." choices:@[ @"2", @"3", @"4" ]
      chosen:xenith::CoversPerRow() - 2 action:^(NSInteger index) {
        [NSUserDefaults.standardUserDefaults setInteger:index + 2 forKey:kCoversPerRow];
        [weakSelf changed];
      }];
  [self row:@"Moving Background" help:nil choices:@[ @"Off", @"On" ] chosen:xenith::MovingArt() action:^(NSInteger index) {
    [NSUserDefaults.standardUserDefaults setInteger:index forKey:kMovingArt];
    [weakSelf changed];
  }];

  [self section:@"Help" note:nil];
  UIButton* discord = style::Button(@"Discord", nil, false, ^{ xenith::OpenDiscord(); });
  UIButtonConfiguration* look = discord.configuration;
  look.image = style::DiscordMark(20);
  discord.configuration = look;
  [self buttons:@[ discord, style::Button(@"Share Log", @"square.and.arrow.up", false, ^{
    ShareFiles(weakSelf, @[ [NSURL fileURLWithPath:Str((xenith::DocumentsFolder() / "xenith.log").string())] ]);
  }) ]];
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
