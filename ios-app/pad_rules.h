// What the player changed about their gamepad: other buttons, dead zones, stick speed, aiming by turning the phone.
// Only arithmetic, so that tools/pad_rules_test.cpp can check it without a phone.
#pragma once

#include <array>

namespace xenith {

// The buttons in SDL's order (SDL_GamepadButton), then the two triggers.
enum PadInput {
  kInputA, kInputB, kInputX, kInputY, kInputBack, kInputGuide, kInputStart, kInputLeftStick, kInputRightStick,
  kInputLeftShoulder, kInputRightShoulder, kInputUp, kInputDown, kInputLeft, kInputRight,
  kInputLeftTrigger, kInputRightTrigger, kInputCount,
  kInputNone = -1,
};
constexpr int kInputButtons = kInputLeftTrigger;

// The axes in SDL's order (SDL_GamepadAxis): sticks from -1 to 1 with down positive, triggers from 0 to 1.
enum PadAxis { kLeftX, kLeftY, kRightX, kRightY, kLeftPull, kRightPull, kAxisCount };

struct PadState {
  std::array<bool, kInputButtons> buttons{};
  std::array<float, kAxisCount> axes{};
  bool operator==(const PadState&) const = default;
};

enum class Gyro { Off, WhileAiming, Always };  // aiming: the game's left trigger is held

struct PadRules {
  std::array<int, kInputCount> becomes;  // for each button of the controller, the game's button or kInputNone
  float left_dead = 0, right_dead = 0;   // part of the stick's way that does nothing, 0 to 0.5
  float left_speed = 1, right_speed = 1;
  bool invert_look = false;
  bool swap_sticks = false;
  Gyro gyro = Gyro::Off;
  float gyro_speed = 1;
  bool gyro_invert = false;

  PadRules() {
    for (int i = 0; i < kInputCount; ++i) {
      becomes[size_t(i)] = i;
    }
  }
  bool operator==(const PadRules&) const = default;
};

enum class ScreenTurn { Upright, UpsideDown, TopLeft, TopRight };  // where the phone's top points

struct Turn {
  float right = 0, up = 0;  // radians a second, as the player sees the screen
};
// From the phone's own axes (x to the right and y up on an upright phone).
Turn TurnOnScreen(float around_x, float around_y, ScreenTurn screen);

// What the game gets for what the player does.
PadState Shape(const PadRules& rules, const PadState& from, Turn turn = {});

}  // namespace xenith
