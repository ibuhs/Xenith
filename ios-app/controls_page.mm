#import "controls_page.h"

#include <algorithm>
#include <cmath>
#include <vector>

#import "dialogs.h"
#import "style.h"

namespace xenith {

namespace {

NSString* const kControls = @"XenithControls";

// Each entry is optional, so that later versions can add some.
NSDictionary* Packed(const Controls& controls) {
  const PadRules& rules = controls.rules;
  NSMutableArray<NSNumber*>* becomes = [NSMutableArray array];
  for (const int input : rules.becomes) {
    [becomes addObject:@(input)];
  }
  return @{
    @"buttons" : becomes, @"leftDead" : @(rules.left_dead), @"rightDead" : @(rules.right_dead), @"moveSpeed" : @(rules.left_speed),
    @"lookSpeed" : @(rules.right_speed), @"invert" : @(rules.invert_look), @"swap" : @(rules.swap_sticks), @"turning" : @(int(rules.gyro)),
    @"turningSpeed" : @(rules.gyro_speed), @"turningInvert" : @(rules.gyro_invert), @"feedback" : @(controls.touch_feedback),
  };
}

Controls Unpacked(NSDictionary* kept) {
  Controls controls;
  PadRules& rules = controls.rules;
  const auto number = [&](NSString* name, float least, float most, float& value) {
    if (NSNumber* found = kept[name]; [found isKindOfClass:NSNumber.class]) {
      value = std::clamp(found.floatValue, least, most);
    }
  };
  const auto flag = [&](NSString* name, bool& value) {
    if (NSNumber* found = kept[name]; [found isKindOfClass:NSNumber.class]) {
      value = found.boolValue;
    }
  };
  NSArray<NSNumber*>* becomes = kept[@"buttons"];
  if ([becomes isKindOfClass:NSArray.class] && becomes.count == kInputCount) {
    for (NSUInteger i = 0; i < becomes.count; ++i) {
      rules.becomes[i] = std::clamp(becomes[i].intValue, int(kInputNone), kInputCount - 1);
    }
  }
  number(@"leftDead", 0, 0.5f, rules.left_dead);
  number(@"rightDead", 0, 0.5f, rules.right_dead);
  number(@"moveSpeed", 0.3f, 3, rules.left_speed);
  number(@"lookSpeed", 0.3f, 3, rules.right_speed);
  number(@"turningSpeed", 0.3f, 3, rules.gyro_speed);
  flag(@"invert", rules.invert_look);
  flag(@"swap", rules.swap_sticks);
  flag(@"turningInvert", rules.gyro_invert);
  flag(@"feedback", controls.touch_feedback);
  if (NSNumber* turning = kept[@"turning"]; [turning isKindOfClass:NSNumber.class]) {
    rules.gyro = Gyro(std::clamp(turning.intValue, 0, 2));
  }
  return controls;
}

bool HasOwn(const Game* game) { return game && [GameDefaults(*game) dictionaryForKey:kControls]; }

void Keep(const Game* game, const Controls& controls) {
  [game ? GameDefaults(*game) : NSUserDefaults.standardUserDefaults setObject:Packed(controls) forKey:kControls];
}

NSString* InputName(int input) {
  static NSArray<NSString*>* const names = @[ @"A", @"B", @"X", @"Y", @"View", @"Guide", @"Menu", @"Left stick press", @"Right stick press",
    @"LB", @"RB", @"Up", @"Down", @"Left", @"Right", @"LT", @"RT" ];
  return input == kInputNone ? @"Nothing" : names[NSUInteger(input)];
}

// In the order of the page. Guide is the system's.
constexpr int kListed[] = {kInputA, kInputB, kInputX, kInputY, kInputLeftShoulder, kInputRightShoulder, kInputLeftTrigger, kInputRightTrigger,
    kInputLeftStick, kInputRightStick, kInputUp, kInputDown, kInputLeft, kInputRight, kInputStart, kInputBack};

NSInteger Nearest(float value, std::initializer_list<float> steps) {
  const auto found = std::ranges::min_element(steps, {}, [&](float step) { return std::abs(step - value); });
  return found - steps.begin();
}

constexpr std::initializer_list<float> kDead{0, 0.08f, 0.16f, 0.26f};
constexpr std::initializer_list<float> kSpeed{0.7f, 1, 1.5f};

}  // namespace

Controls ControlsFor(const Game* game) {
  return Unpacked([(HasOwn(game) ? GameDefaults(*game) : NSUserDefaults.standardUserDefaults) dictionaryForKey:kControls]);
}

}  // namespace xenith

using namespace xenith;

@interface ButtonChoicePage : RowsPage
@end
@implementation ButtonChoicePage {
  int _now;
  void (^_chosen)(int);
}
- (instancetype)initWithInput:(int)input now:(int)now chosen:(void (^)(int))chosen {
  self = [super initWithTitle:[NSString stringWithFormat:@"%@ on the controller", InputName(input)]];
  _now = now;
  _chosen = chosen;
  return self;
}
- (void)build {
  __weak ButtonChoicePage* weakSelf = self;
  [self section:@"In the game it is" note:nil];
  std::vector<int> inputs(std::begin(kListed), std::end(kListed));
  inputs.push_back(kInputNone);
  for (const int input : inputs) {
    [self item:InputName(input) line:nil value:input == _now ? @"Now" : nil image:nil action:^{
      if (ButtonChoicePage* page = weakSelf) {
        page->_chosen(input);
        [page dismissViewControllerAnimated:YES completion:nil];
      }
    }];
  }
}
@end

@implementation ControlsPage {
  const Game* _game;
  void (^_changed)(void);
}

- (instancetype)initWithGame:(const Game*)game changed:(void (^)(void))changed {
  self = [super initWithTitle:@"Controls"];
  _game = game;
  _changed = changed;
  return self;
}

- (void)change:(void (^)(Controls& controls))edit {
  const Game* owner = HasOwn(_game) ? _game : nullptr;
  Controls controls = ControlsFor(owner);
  edit(controls);
  Keep(owner, controls);
  if (_changed) {
    _changed();
  }
}

- (void)build {
  __weak ControlsPage* weakSelf = self;
  const Controls controls = ControlsFor(_game);
  const PadRules& rules = controls.rules;
  const bool own = HasOwn(_game);
  if (_game) {
    [self row:@"These controls are for" help:own ? Str(_game->title) : @"Every native Xbox 360 game without controls of its own"
        choices:@[ @"All", @"This" ] chosen:own ? 1 : 0 action:^(NSInteger chosen) {
      ControlsPage* page = weakSelf;
      if (!page) {
        return;
      }
      if (chosen == 1) {
        Keep(page->_game, ControlsFor(nullptr));
      } else {
        [GameDefaults(*page->_game) removeObjectForKey:kControls];
      }
      if (page->_changed) {
        page->_changed();
      }
      [page reload];
    }];
  } else {
    [self text:@"For every native Xbox 360 game that has no controls of its own. A game gets its own on its page. Switch games and the emulators have their own settings."];
  }

  [self section:@"Sticks" note:nil];
  NSArray<NSString*>* const zones = @[ @"Off", @"S", @"M", @"L" ];
  NSArray<NSString*>* const speeds = @[ @"Slow", @"1×", @"Fast" ];
  [self row:@"Left Dead Zone" help:@"How far the stick moves before the game notices. Larger helps against a drifting stick." choices:zones
      chosen:Nearest(rules.left_dead, kDead) action:^(NSInteger chosen) {
    [weakSelf change:^(Controls& now) { now.rules.left_dead = kDead.begin()[chosen]; }];
  }];
  [self row:@"Right Dead Zone" help:nil choices:zones chosen:Nearest(rules.right_dead, kDead) action:^(NSInteger chosen) {
    [weakSelf change:^(Controls& now) { now.rules.right_dead = kDead.begin()[chosen]; }];
  }];
  [self row:@"Look Speed" help:@"How soon the right stick reaches its full speed" choices:speeds chosen:Nearest(rules.right_speed, kSpeed)
      action:^(NSInteger chosen) {
    [weakSelf change:^(Controls& now) { now.rules.right_speed = kSpeed.begin()[chosen]; }];
  }];
  [self row:@"Invert Looking Up and Down" help:nil choices:@[ @"Off", @"On" ] chosen:rules.invert_look action:^(NSInteger chosen) {
    [weakSelf change:^(Controls& now) { now.rules.invert_look = chosen == 1; }];
  }];
  [self row:@"Swap Sticks" help:nil choices:@[ @"Off", @"On" ] chosen:rules.swap_sticks action:^(NSInteger chosen) {
    [weakSelf change:^(Controls& now) { now.rules.swap_sticks = chosen == 1; }];
  }];

  [self section:@"Aim by Turning the Phone" note:@"Turns the view as the phone turns, on top of the right stick. Aiming means while LT is held."];
  [self row:@"Turning" help:nil choices:@[ @"Off", @"Aiming", @"Always" ] chosen:NSInteger(rules.gyro) action:^(NSInteger chosen) {
    [weakSelf change:^(Controls& now) { now.rules.gyro = Gyro(chosen); }];
  }];
  [self row:@"Turning Speed" help:nil choices:speeds chosen:Nearest(rules.gyro_speed, kSpeed) action:^(NSInteger chosen) {
    [weakSelf change:^(Controls& now) { now.rules.gyro_speed = kSpeed.begin()[chosen]; }];
  }];
  [self row:@"Invert Turning Up and Down" help:nil choices:@[ @"Off", @"On" ] chosen:rules.gyro_invert action:^(NSInteger chosen) {
    [weakSelf change:^(Controls& now) { now.rules.gyro_invert = chosen == 1; }];
  }];

  [self section:@"Touch Controls" note:nil];
  [self row:@"Tap Feedback" help:@"A small tap from the phone for each button" choices:@[ @"Off", @"On" ] chosen:controls.touch_feedback
      action:^(NSInteger chosen) {
    [weakSelf change:^(Controls& now) { now.touch_feedback = chosen == 1; }];
  }];

  [self section:@"Buttons" note:@"Choose what each button of the controller is in the game. This also changes the touch controls."];
  for (const int input : kListed) {
    const int now = rules.becomes[size_t(input)];
    [self item:InputName(input) line:nil value:InputName(now) image:nil action:^{
      ControlsPage* page = weakSelf;
      [page presentViewController:[[ButtonChoicePage alloc] initWithInput:input now:now chosen:^(int chosen) {
        [weakSelf change:^(Controls& controls) { controls.rules.becomes[size_t(input)] = chosen; }];
        [weakSelf reload];
      }] animated:YES completion:nil];
    }];
  }
  [self buttons:@[ style::Button(@"Reset", @"arrow.counterclockwise", false, ^{
    [weakSelf change:^(Controls& now) { now = Controls{}; }];
    [weakSelf reload];
  }) ]];
}
@end
