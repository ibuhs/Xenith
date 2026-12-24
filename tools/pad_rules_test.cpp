// clang++ -std=c++23 -Iios-app tools/pad_rules_test.cpp ios-app/pad_rules.cpp -o pad_rules_test && ./pad_rules_test
#include <cmath>
#include <cstdio>

#include "pad_rules.h"

using namespace xenith;

static int failed = 0, passed = 0;
static void Check(bool ok, const char* what) {
  ok ? ++passed : ++failed;
  if (!ok) std::printf("FAILED: %s\n", what);
}
static bool Near(float a, float b) { return std::abs(a - b) < 0.001f; }

int main() {
  PadState pad;
  pad.buttons[kInputA] = pad.buttons[kInputLeft] = true;
  pad.axes = {0.5f, -0.25f, 1, 0, 0.1f, 0.8f};
  PadRules rules;
  Check(Shape(rules, pad) == pad, "without changes everything passes as it is");

  rules.becomes[kInputA] = kInputRightTrigger;
  rules.becomes[kInputRightTrigger] = kInputA;
  PadState out = Shape(rules, pad);
  Check(out.axes[kRightPull] == 1 && out.buttons[kInputA], "a button and a trigger change places");
  pad.axes[kRightPull] = 0.2f;
  Check(!Shape(rules, pad).buttons[kInputA], "a trigger hardly pulled is no button");
  rules = {};
  rules.becomes[kInputB] = kInputA;
  pad.buttons = {};
  pad.buttons[kInputB] = true;
  Check(Shape(rules, pad).buttons[kInputA] && !Shape(rules, pad).buttons[kInputB], "two buttons for the same action");
  rules.becomes[kInputB] = kInputNone;
  Check(!Shape(rules, pad).buttons[kInputA] && !Shape(rules, pad).buttons[kInputB], "a button that does nothing");
  rules = {};
  rules.becomes[kInputRightTrigger] = kInputLeftTrigger;
  pad.axes[kRightPull] = 0.6f;
  Check(Near(Shape(rules, pad).axes[kLeftPull], 0.6f), "a trigger as the other one keeps how far it is pulled");

  rules = {};
  rules.left_dead = 0.2f;
  pad.axes = {0.1f, 0.1f, 0, 0, 0, 0};
  Check(Shape(rules, pad).axes[kLeftX] == 0, "inside the dead zone nothing moves");
  pad.axes[kLeftX] = 0.6f, pad.axes[kLeftY] = 0;
  Check(Near(Shape(rules, pad).axes[kLeftX], 0.5f), "past it the way starts at zero");
  pad.axes[kLeftX] = -1;
  Check(Near(Shape(rules, pad).axes[kLeftX], -1), "and still ends at one");
  rules.left_speed = 2;
  pad.axes[kLeftX] = 0.6f, pad.axes[kLeftY] = 0.6f;
  out = Shape(rules, pad);
  Check(Near(std::hypot(out.axes[kLeftX], out.axes[kLeftY]), 1) && Near(out.axes[kLeftX], out.axes[kLeftY]), "faster keeps the direction");

  rules = {};
  rules.swap_sticks = rules.invert_look = true;
  pad.axes = {0.3f, 0.4f, -0.5f, 0.6f, 0, 0};
  out = Shape(rules, pad);
  Check(Near(out.axes[kLeftX], -0.5f) && Near(out.axes[kLeftY], 0.6f) && Near(out.axes[kRightX], 0.3f) && Near(out.axes[kRightY], -0.4f),
        "sticks swapped, looking up and down reversed");

  rules = {};
  pad = {};
  Check(Shape(rules, pad, {1, 0}) == pad, "turning the phone does nothing while it is off");
  rules.gyro = Gyro::WhileAiming;
  Check(Shape(rules, pad, {1, 0}).axes[kRightX] == 0, "nor without aiming");
  pad.axes[kLeftPull] = 1;
  Check(Shape(rules, pad, {1, 0}).axes[kRightX] > 0.24f, "aiming, a turn to the right looks right, past the game's dead zone");
  Check(Shape(rules, pad, {0, 1}).axes[kRightY] < -0.24f, "tilting up looks up");
  Check(Shape(rules, pad, {0.01f, 0}).axes[kRightX] == 0, "a still hand does not move");
  rules.gyro = Gyro::Always;
  pad = {};
  pad.axes[kRightX] = 1;
  out = Shape(rules, pad, {5, 5});
  Check(Near(std::hypot(out.axes[kRightX], out.axes[kRightY]), 1), "stick and turn together stay on the stick's circle");

  // Lying with its top to the left, the phone's x points up on the screen and its y to the left.
  Turn turn = TurnOnScreen(-1, 0, ScreenTurn::TopLeft);
  Check(turn.right == 1 && turn.up == 0, "top to the left: turning right");
  turn = TurnOnScreen(0, -1, ScreenTurn::TopLeft);
  Check(turn.right == 0 && turn.up == 1, "top to the left: tilting up");
  turn = TurnOnScreen(1, 0, ScreenTurn::TopRight);
  Check(turn.right == 1, "top to the right: turning right");
  turn = TurnOnScreen(0, -1, ScreenTurn::Upright);
  Check(turn.right == 1, "upright: turning right");
  std::printf("%d ok, %d failed\n", passed, failed);
  return failed != 0;
}
