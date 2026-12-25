// What a second screen is, and where a game's picture goes on it. Plain rules, without UIKit, so that they can be tested.
#pragma once

#include <algorithm>
#include <cmath>
#include <vector>

namespace xenith {

// What iOS says of a screen besides the phone's main one.
struct ScreenFacts {
  double wide = 0, high = 0;  // in pixels
  double scale = 1;           // pixels per point
  double corner = 0;          // the radius of its rounded corners; a television has none
  int modes = 0;              // resolutions it offers
  bool duo = false;           // this phone has a second screen of its own
  bool tv_sound = false;      // sound goes to HDMI or AirPlay now
};

enum class ScreenIs { Television, OwnScreen, Unsure };

// An iPhone Duo offers whichever of its two screens is not in use as an external display, seen on 2026-12-20 as
// 951 x 669 points at three pixels per point. It must never be taken for a television. No television has three pixels
// per point, rounded corners or such a shape.
inline ScreenIs JudgeScreen(const ScreenFacts& screen) {
  if (!screen.duo) {
    return ScreenIs::Television;  // every other phone has one screen
  }
  const auto is = [&](double a, double b) {
    const double small = std::min(screen.wide, screen.high), large = std::max(screen.wide, screen.high);
    return std::abs(small - a) < 3 && std::abs(large - b) < 3;
  };
  if (is(2007, 2853) || is(1398, 2034) || screen.corner > 0) {
    return ScreenIs::OwnScreen;
  }
  const double shape = screen.high > 0 ? screen.wide / screen.high : 0;
  if (screen.scale >= 2.5) {  // sharp as a phone's, and yet not a size that is known
    return screen.tv_sound && shape > 1.6 ? ScreenIs::Unsure : ScreenIs::OwnScreen;
  }
  return screen.modes > 1 || screen.tv_sound || std::abs(shape - 16.0 / 9) < 0.02 ? ScreenIs::Television : ScreenIs::Unsure;
}

struct Place {
  double x = 0, y = 0, wide = 0, high = 0;
};

// The part of a television's picture that is used: some cut off its edges.
inline Place InsideEdges(double wide, double high, double percent) {
  const double x = std::round(wide * percent / 100), y = std::round(high * percent / 100);
  return {x, y, wide - 2 * x, high - 2 * y};
}

// The game's picture in that part: in its own shape, or filling it. A shape of 0 is one the game keeps itself.
inline Place PictureIn(Place room, double shape, bool fill) {
  if (fill || shape <= 0 || room.high <= 0) {
    return room;
  }
  double wide = room.wide, high = std::round(wide / shape);
  if (high > room.high) {
    high = room.high;
    wide = std::round(high * shape);
  }
  return {room.x + std::round((room.wide - wide) / 2), room.y + std::round((room.high - high) / 2), wide, high};
}

inline bool Clear(const std::vector<Place>& taken, const Place& at, double gap) {
  return std::none_of(taken.begin(), taken.end(), [&](const Place& one) {
    return at.x < one.x + one.wide + gap && one.x < at.x + at.wide + gap && at.y < one.y + one.high + gap && one.y < at.y + at.high + gap;
  });
}

// Where something of this size covers nothing that is taken, inside the room and as near as can be to where it is
// wanted (its middle). False when there is no such place.
inline bool FindClear(const std::vector<Place>& taken, Place room, double wide, double high, double wantX, double wantY, double gap, Place& found) {
  double best = -1;
  for (double y = room.y; y + high <= room.y + room.high; y += 4) {
    for (double x = room.x; x + wide <= room.x + room.wide; x += 4) {
      const double far = std::hypot(x + wide / 2 - wantX, y + high / 2 - wantY);
      if ((best < 0 || far < best) && Clear(taken, {x, y, wide, high}, gap)) {
        best = far;
        found = {x, y, wide, high};
      }
    }
  }
  return best >= 0;
}

}  // namespace xenith
