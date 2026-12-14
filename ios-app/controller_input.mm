#import "controller_input.h"

#import <GameController/GameController.h>

#include <array>
#include <cmath>

@implementation ControllerInput {
  CADisplayLink* _link;
  std::array<BOOL, PadButtonCount> _held;
  std::array<CFTimeInterval, PadButtonCount> _repeatAt;
  CFTimeInterval _leaveSince;
}

+ (GCExtendedGamepad*)pad {
  if (GCExtendedGamepad* current = GCController.current.extendedGamepad) {
    return current;
  }
  for (GCController* controller in GCController.controllers) {
    if (controller.extendedGamepad) {
      return controller.extendedGamepad;
    }
  }
  return nil;
}

+ (BOOL)connected {
  return [self pad] != nil;
}

+ (NSString*)symbolFor:(PadButton)button {
  GCExtendedGamepad* pad = [self pad];
  switch (button) {
    case PadA: return pad.buttonA.sfSymbolsName;
    case PadB: return pad.buttonB.sfSymbolsName;
    case PadX: return pad.buttonX.sfSymbolsName;
    case PadY: return pad.buttonY.sfSymbolsName;
    case PadMenu: return pad.buttonMenu.sfSymbolsName;
    case PadNext: return pad.rightShoulder.sfSymbolsName;
    case PadPrevious: return pad.leftShoulder.sfSymbolsName;
    case PadTabNext: return pad.rightTrigger.sfSymbolsName;
    case PadTabPrevious: return pad.leftTrigger.sfSymbolsName;
    default: return nil;
  }
}

- (instancetype)init {
  self = [super init];
  _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(poll)];
  _link.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  for (NSNotificationName name in @[ GCControllerDidConnectNotification, GCControllerDidDisconnectNotification,
                                     GCControllerDidBecomeCurrentNotification ]) {
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:name object:nil];
  }
  [self changed];
  return self;
}

- (void)setPaused:(BOOL)paused {
  _paused = paused;
  [self changed];
}

- (void)changed {
  _link.paused = _paused || !ControllerInput.connected;
  // What is held now was pressed for something else, such as leaving a game.
  _held.fill(YES);
  _repeatAt.fill(HUGE_VAL);
  if (!_paused && self.connectionChanged) {
    self.connectionChanged();
  }
}

// One press per push; a held direction repeats.
- (void)poll {
  GCExtendedGamepad* pad = [ControllerInput pad];
  if (!pad || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
    return;
  }
  const float x = pad.leftThumbstick.xAxis.value, y = pad.leftThumbstick.yAxis.value;
  const bool sideways = std::abs(x) > std::abs(y);
  const CFTimeInterval time = CACurrentMediaTime();
  const bool leave = pad.leftShoulder.pressed && pad.rightShoulder.pressed && pad.buttonMenu.pressed;
  _leaveSince = !leave ? 0 : _leaveSince ?: time;
  const std::array<BOOL, PadButtonCount> now{
      pad.dpad.left.pressed || (sideways && x < -0.5f), pad.dpad.right.pressed || (sideways && x > 0.5f),
      pad.dpad.up.pressed || (!sideways && y > 0.5f),   pad.dpad.down.pressed || (!sideways && y < -0.5f),
      pad.buttonA.pressed, pad.buttonB.pressed, pad.buttonX.pressed, pad.buttonY.pressed,
      pad.buttonMenu.pressed, pad.leftShoulder.pressed, pad.rightShoulder.pressed,
      pad.leftTrigger.pressed, pad.rightTrigger.pressed, leave && time - _leaveSince >= 1.5};
  for (NSInteger button = 0; button < PadButtonCount; ++button) {
    const size_t i = size_t(button);
    const BOOL first = now[i] && !_held[i];
    const BOOL again = now[i] && button <= PadDown && time >= _repeatAt[i];
    _held[i] = now[i];
    if (first || again) {
      _repeatAt[i] = time + (first ? 0.4 : 0.14);
      if (self.pressed) {
        self.pressed(PadButton(button));
      }
      if (_paused) {
        return;
      }
    } else if (!now[i]) {
      _repeatAt[i] = HUGE_VAL;
    }
  }
}
@end
