#include "pad_rules.h"

#include <algorithm>
#include <cmath>

namespace xenith {

namespace {

constexpr float kPressed = 0.3f;       // how far a trigger is pulled when it counts as a button
constexpr float kFullTurn = 2.5f;      // radians a second that push the stick all the way
constexpr float kStillTurn = 0.03f;    // a hand holding the phone still
constexpr float kGameDeadZone = 0.24f; // what Xbox 360 games ignore around the middle of the stick

// The dead zone is a circle, and what is left of the way still starts at zero and ends at one.
void ShapeStick(float& x, float& y, float dead, float speed) {
  const float length = std::hypot(x, y);
  if (length <= dead || length <= 0) {
    x = y = 0;
    return;
  }
  const float wanted = std::min(1.0f, (std::min(length, 1.0f) - dead) / (1 - dead) * speed);
  x *= wanted / length;
  y *= wanted / length;
}

}  // namespace

Turn TurnOnScreen(float x, float y, ScreenTurn screen) {
  // Turning around the screen's upward axis looks left, around its rightward axis looks up.
  switch (screen) {
    case ScreenTurn::Upright: return {-y, x};
    case ScreenTurn::UpsideDown: return {y, -x};
    case ScreenTurn::TopLeft: return {-x, -y};
    case ScreenTurn::TopRight: return {x, y};
  }
  return {};
}

PadState Shape(const PadRules& rules, const PadState& from, Turn turn) {
  PadState to;
  for (int i = 0; i < kInputCount; ++i) {
    const int target = rules.becomes[size_t(i)];
    if (target < 0 || target >= kInputCount) {
      continue;
    }
    const bool trigger = i >= kInputButtons;
    const float pull = trigger ? from.axes[size_t(kLeftPull + i - kInputButtons)] : from.buttons[size_t(i)] ? 1.0f : 0.0f;
    if (target >= kInputButtons) {
      float& axis = to.axes[size_t(kLeftPull + target - kInputButtons)];
      axis = std::max(axis, pull);
    } else if (pull >= kPressed) {
      to.buttons[size_t(target)] = true;
    }
  }
  float move_x = from.axes[kLeftX], move_y = from.axes[kLeftY], look_x = from.axes[kRightX], look_y = from.axes[kRightY];
  ShapeStick(move_x, move_y, rules.left_dead, rules.left_speed);
  ShapeStick(look_x, look_y, rules.right_dead, rules.right_speed);
  if (rules.swap_sticks) {
    std::swap(move_x, look_x);
    std::swap(move_y, look_y);
  }
  if (rules.invert_look) {
    look_y = -look_y;
  }
  const bool aims = rules.gyro == Gyro::Always || (rules.gyro == Gyro::WhileAiming && to.axes[kLeftPull] >= kPressed);
  if (const float rate = std::hypot(turn.right, turn.up); aims && rate > kStillTurn) {
    // The game ignores small movements of the stick, so a slow turn starts just past them.
    const float push = std::min(1.0f, kGameDeadZone + (1 - kGameDeadZone) * rate * rules.gyro_speed / kFullTurn);
    look_x += turn.right / rate * push;
    look_y += (rules.gyro_invert ? 1 : -1) * turn.up / rate * push;
    if (const float length = std::hypot(look_x, look_y); length > 1) {
      look_x /= length;
      look_y /= length;
    }
  }
  to.axes[kLeftX] = move_x;
  to.axes[kLeftY] = move_y;
  to.axes[kRightX] = look_x;
  to.axes[kRightY] = look_y;
  return to;
}

}  // namespace xenith
