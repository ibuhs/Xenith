// Controllers: up to four, in the order they were connected (or as iOS numbers them), and their motors.
#import <CoreHaptics/CoreHaptics.h>

#import "xbox.h"

namespace xbox {

static NSArray<GCController*>* Connected() {
#if TARGET_OS_SIMULATOR
  static bool said;  // the simulator passes the Mac's own controllers on
  if (!said) {
    said = true;
    Trace([NSString stringWithFormat:@"%lu controllers", (unsigned long)GCController.controllers.count]);
  }
  if ([NSProcessInfo.processInfo.arguments containsObject:@"--xbox-touch"]) {
    return @[];
  }
#endif
  NSMutableArray* found = [NSMutableArray array];
  for (GCController* each in GCController.controllers) {
    if (each.extendedGamepad && found.count < 4) {
      [found addObject:each];
    }
  }
  return found;
}

static int16_t Axis(float v) { return int16_t(std::clamp(v, -1.0f, 1.0f) * 32767); }

Pads ReadPads() {
  Pads all;
  static CFTimeInterval held_since = 0;
  bool held = false;
  for (GCController* controller in Connected()) {
    GCExtendedGamepad* g = controller.extendedGamepad;
    XboxPad& pad = all.pads[all.count++];
    const auto on = [&](GCControllerButtonInput* key, int bit) { pad.buttons |= key.pressed ? uint16_t(bit) : 0; };
    on(g.buttonA, XBOX_PAD_A);
    on(g.buttonB, XBOX_PAD_B);
    on(g.buttonX, XBOX_PAD_X);
    on(g.buttonY, XBOX_PAD_Y);
    on(g.dpad.left, XBOX_PAD_LEFT);
    on(g.dpad.up, XBOX_PAD_UP);
    on(g.dpad.right, XBOX_PAD_RIGHT);
    on(g.dpad.down, XBOX_PAD_DOWN);
    on(g.buttonOptions, XBOX_PAD_BACK);
    on(g.buttonMenu, XBOX_PAD_START);
    // As Microsoft put them on the next console's controller.
    on(g.leftShoulder, XBOX_PAD_WHITE);
    on(g.rightShoulder, XBOX_PAD_BLACK);
    on(g.leftThumbstickButton, XBOX_PAD_LSTICK);
    on(g.rightThumbstickButton, XBOX_PAD_RSTICK);
    pad.left_trigger = uint8_t(g.leftTrigger.value * 255);
    pad.right_trigger = uint8_t(g.rightTrigger.value * 255);
    pad.left_x = Axis(g.leftThumbstick.xAxis.value);
    pad.left_y = Axis(g.leftThumbstick.yAxis.value);
    pad.right_x = Axis(g.rightThumbstick.xAxis.value);
    pad.right_y = Axis(g.rightThumbstick.yAxis.value);
    if (g.leftShoulder.pressed && g.rightShoulder.pressed && g.buttonMenu.pressed) {
      held = true;
      pad.buttons &= uint16_t(~(XBOX_PAD_WHITE | XBOX_PAD_BLACK | XBOX_PAD_START));  // meant for Xenith
    }
  }
  const CFTimeInterval now = CACurrentMediaTime();
  held_since = held ? (held_since ?: now) : 0;
  all.menu = held && now - held_since > 0.8;
  return all;
}

// ---- Motors ---

static NSMapTable<GCController*, NSMutableDictionary*>* Motors() {
  static NSMapTable* const motors = [NSMapTable weakToStrongObjectsMapTable];
  return motors;
}

// One motor's player, which runs until it is told another strength.
static id<CHHapticPatternPlayer> Motor(GCController* controller, NSString* side, bool weak) {
  NSMutableDictionary* of = [Motors() objectForKey:controller];
  if (!of) {
    of = [NSMutableDictionary dictionary];
    [Motors() setObject:of forKey:controller];
  }
  if (id known = of[side]) {
    return known == NSNull.null ? nil : known;
  }
  of[side] = NSNull.null;
  if (!controller.haptics || ![controller.haptics.supportedLocalities containsObject:side]) {
    return nil;
  }
  CHHapticEngine* engine = [controller.haptics createEngineWithLocality:side];
  engine.playsHapticsOnly = YES;
  __weak NSMutableDictionary* weakly = of;
  engine.stoppedHandler = ^(CHHapticEngineStoppedReason) {
    dispatch_async(dispatch_get_main_queue(), ^{ [weakly removeObjectForKey:side]; });  // made again with the next one
  };
  if (![engine startAndReturnError:nil]) {
    return nil;
  }
  CHHapticEvent* event = [[CHHapticEvent alloc]
      initWithEventType:CHHapticEventTypeHapticContinuous
             parameters:@[
               [[CHHapticEventParameter alloc] initWithParameterID:CHHapticEventParameterIDHapticIntensity value:1],
               [[CHHapticEventParameter alloc] initWithParameterID:CHHapticEventParameterIDHapticSharpness value:weak ? 0.7f : 0.2f],
             ]
           relativeTime:0
               duration:GCHapticDurationInfinite];
  CHHapticPattern* pattern = [[CHHapticPattern alloc] initWithEvents:@[ event ] parameters:@[] error:nil];
  id<CHHapticPatternPlayer> player = pattern ? [engine createPlayerWithPattern:pattern error:nil] : nil;
  if (!player) {
    return nil;
  }
  of[side] = player;
  of[[side stringByAppendingString:@" engine"]] = engine;
  return player;
}

void Rumble(int port, float weak, float strong) {
  NSArray<GCController*>* all = Connected();
  if (port < 0 || port >= int(all.count)) {
    return;
  }
  GCController* controller = all[NSUInteger(port)];
  for (const bool light : {false, true}) {
    const float strength = light ? weak : strong;
    NSString* side = light ? GCHapticsLocalityRightHandle : GCHapticsLocalityLeftHandle;
    NSMutableDictionary* of = [Motors() objectForKey:controller];
    NSString* running = [side stringByAppendingString:@" runs"];
    if (strength <= 0 && !of[running]) {
      continue;
    }
    id<CHHapticPatternPlayer> motor = Motor(controller, side, light);
    of = [Motors() objectForKey:controller];
    if (strength <= 0) {
      [motor stopAtTime:0 error:nil];
      [of removeObjectForKey:running];
      continue;
    }
    if (!of[running]) {
      [motor startAtTime:0 error:nil];
      of[running] = @YES;
    }
    CHHapticDynamicParameter* now = [[CHHapticDynamicParameter alloc] initWithParameterID:CHHapticDynamicParameterIDHapticIntensityControl
                                                                                     value:strength
                                                                              relativeTime:0];
    [motor sendParameters:@[ now ] atTime:0 error:nil];
  }
}

void StopRumble() {
  for (GCController* controller in Motors().keyEnumerator.allObjects) {
    NSMutableDictionary* of = [Motors() objectForKey:controller];
    for (id each in of.allValues) {
      if ([each isKindOfClass:CHHapticEngine.class]) {
        [(CHHapticEngine*)each stopWithCompletionHandler:nil];
      }
    }
  }
  [Motors() removeAllObjects];
}

}  // namespace xbox
