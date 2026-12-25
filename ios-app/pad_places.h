// Where the controls of an upright game stand on the case below its picture: one arrangement for the emulators whose own
// layouts are made for other screens (PlayStation 2, PSP, PS Vita, GameCube, Wii, Wii U). As large as it can be with room between
// everything and to the edges. Only numbers, so that tests can go through every screen (local/tools/places_test.mm).
#pragma once

#include <CoreGraphics/CoreGraphics.h>

#include <algorithm>
#include <cmath>
#include <map>
#include <set>
#include <string>
#include <vector>

namespace xpads {

struct Place {
  CGRect frame;      // what is drawn and touched
  bool round;        // a disc; else a plate with round corners
  CGFloat over = 0;  // how far the drawing reaches beyond the frame: a stick's collar, the dish of a cross, a key's hollow
};
using Places = std::map<std::string, Place>;

// Room between the drawings of two controls; negative when they overlap.
inline CGFloat Gap(const Place& a, const Place& b) {
  const CGFloat ax = CGRectGetMidX(a.frame), ay = CGRectGetMidY(a.frame), bx = CGRectGetMidX(b.frame), by = CGRectGetMidY(b.frame);
  const CGFloat aw = a.frame.size.width / 2 + a.over, ah = a.frame.size.height / 2 + a.over;
  const CGFloat bw = b.frame.size.width / 2 + b.over, bh = b.frame.size.height / 2 + b.over;
  // Each is a segment with a radius: a disc's is a point, a longer one's lies along it.
  const auto segment = [](CGFloat w, CGFloat h) { return CGSizeMake(std::max<CGFloat>(w - h, 0), std::max<CGFloat>(h - w, 0)); };
  const CGFloat ar = std::min(aw, ah), br = std::min(bw, bh);
  const CGSize as = segment(aw, ah), bs = segment(bw, bh);
  const CGFloat dx = std::max<CGFloat>(std::abs(ax - bx) - as.width - bs.width, 0);
  const CGFloat dy = std::max<CGFloat>(std::abs(ay - by) - as.height - bs.height, 0);
  return std::hypot(dx, dy) - ar - br;
}

struct Group {  // of controls that keep their places to each other, around 0, 0
  std::vector<std::pair<std::string, Place>> parts;
  CGFloat left = 0, right = 0, up = 0, down = 0;
  bool empty() const { return parts.empty(); }
  void add(const std::string& key, CGFloat x, CGFloat y, CGFloat w, CGFloat h, bool round, CGFloat over) {
    parts.push_back({key, {CGRectMake(x - w / 2, y - h / 2, w, h), round, over}});
    left = std::max(left, w / 2 + over - x), right = std::max(right, w / 2 + over + x);
    up = std::max(up, h / 2 + over - y), down = std::max(down, h / 2 + over + y);
  }
};

constexpr CGFloat kApart = 6;  // at least, between two drawings

struct Try {
  CGFloat scale;
  bool stacked;  // the small keys in the middle below each other
};

inline Places Arrange(CGSize size, CGFloat bottom, const std::string& console, const std::set<std::string>& keys, Try with) {
  const CGFloat w = size.width, s = with.scale, small = std::min<CGFloat>(s, 1.2);
  const CGFloat edge = std::clamp<CGFloat>(w * 0.042, 16, 34), floor = size.height - std::max<CGFloat>(bottom, 12) - 4;
  const bool wide = w >= 440;
  const auto has = [&](const char* key) { return keys.count(key) > 0; };
  Places out;

  // ---- the uppermost row: shoulders at the sides, up to two small keys between them
  const CGFloat row = 40 * small, rowY = 13 + row / 2;
  const auto shoulders = [&](std::vector<std::string> names, bool right) {  // the outermost first
    std::erase_if(names, [&](const std::string& name) { return !keys.count(name); });
    const CGFloat each = (names.size() > 1 ? 58 : 92) * small;
    CGFloat x = edge + 3;
    for (const std::string& name : names) {
      const bool disc = name == "c";
      const CGFloat wide_one = disc ? row : each;
      out[name] = {CGRectMake(right ? w - x - wide_one : x, rowY - row / 2, wide_one, row), disc, 3};
      x += wide_one + 12.5;
    }
  };
  std::vector<std::string> middle, extra;
  const auto want = [&](std::vector<std::string>& to, std::initializer_list<const char*> names) {
    for (const char* name : names) {
      if (has(name)) {
        to.push_back(name);
      }
    }
  };
  bool labels = false;  // written below the keys
  if (console == "ps2" || console == "psp" || console == "vita") {
    shoulders({"l2", "l1"}, false), shoulders({"r2", "r1"}, true);
    want(middle, {"select", "start"});
    want(extra, {"home", "fast", "menu", "skin", "pressure"});
    labels = true;
  } else if (console == "gamecube") {
    shoulders({"l1"}, false), shoulders({"r1", "z"}, true);
    want(middle, {"start"});
    want(extra, {"menu", "skin"});
  } else {  // Wii, its Classic Controller, Wii U
    shoulders({"l2", "l1", "z", "c"}, false), shoulders({"r2", "r1", "b_trigger"}, true);
    want(middle, {"minus", "plus"});
    want(extra, {"home", "menu", "skin"});
  }
  const CGFloat pill = labels ? 46 * small : 34 * small, high = labels ? 20 * small : pill;
  for (size_t i = 0; i < middle.size(); ++i) {
    const CGFloat x = w / 2 + (CGFloat(i) - (CGFloat(middle.size()) - 1) / 2) * (pill + std::max<CGFloat>(14 * small, 13));
    out[middle[i]] = {CGRectMake(x - pill / 2, rowY - high / 2 - (labels ? 7 * small : 0), pill, high), !labels, 3};
  }
  const CGFloat under = rowY + row / 2 + 3;

  // ---- the groups for the thumbs
  const auto cross = [&](Group& g) { g.add("dpad", 0, 0, 122 * s, 122 * s, true, 9 * s); };
  const auto stick = [&](Group& g, const char* key) {
    if (has(key)) {
      g.add(key, 0, 0, 92 * s, 92 * s, true, 9 * s);
    }
  };
  const auto face = [&](Group& g) {
    const CGFloat step = 46 * s, key = 45 * s;
    g.add("north", 0, -step, key, key, true, 3), g.add("south", 0, step, key, key, true, 3);
    g.add("west", -step, 0, key, key, true, 3), g.add("east", step, 0, key, key, true, 3);
  };
  Group upper_left, lower_left, upper_right, lower_right;
  const bool stick_above = console == "gamecube" || console == "wiiu" || console == "classic";
  if (stick_above) {
    stick(upper_left, "lstick");
    if (has("dpad")) {
      cross(lower_left);
    }
  } else {
    if (has("dpad")) {
      cross(upper_left);
    }
    stick(lower_left, "lstick");
  }
  if (console == "gamecube") {
    upper_right.add("a", 0, 0, 64 * s, 64 * s, true, 3), upper_right.add("b", -61 * s, 31 * s, 42 * s, 42 * s, true, 3);
    upper_right.add("y", -11 * s, -65 * s, 56 * s, 37 * s, false, 3), upper_right.add("x", 65 * s, -11 * s, 37 * s, 56 * s, false, 3);
  } else if (console == "wii") {
    if (has("a")) {
      upper_right.add("a", 0, 0, 66 * s, 66 * s, true, 3);
    }
    if (has("one")) {
      lower_right.add("one", -33 * s, 0, 52 * s, 52 * s, true, 3);
    }
    if (has("two")) {
      lower_right.add("two", 33 * s, 0, 52 * s, 52 * s, true, 3);
    }
  } else if (has("south")) {
    face(upper_right);
  }
  stick(lower_right, "rstick");

  // The small keys in the middle stand between the upper groups on a wide case, on a narrow one in a row above them.
  const CGFloat tool = 36 * small, tools_high = extra.empty() ? 0 : wide ? 0 : tool + 10;
  const CGFloat top = under + 10 + tools_high;
  const CGFloat first = top + std::max(upper_left.up, upper_right.up);
  const CGFloat last = floor - std::max(lower_left.down, lower_right.down);
  const CGFloat apart = std::min<CGFloat>(last - first, 158 * s), spare = last - first - apart;
  const CGFloat upper = first + spare * 0.6, lower = upper + apart;
  const auto put = [&](const Group& g, CGFloat x, CGFloat y) {
    for (const auto& [key, place] : g.parts) {
      Place moved = place;
      moved.frame = CGRectOffset(place.frame, x, y);
      out[key] = moved;
    }
  };
  // The lower one stands further in, and at least as far as it needs to be clear of the upper one.
  const auto side = [&](const Group& above, const Group& below, bool right) {
    const CGFloat above_out = right ? above.right : above.left, below_out = right ? below.right : below.left;
    const CGFloat outer = edge + above_out;
    CGFloat inner = above.empty() ? edge + below_out : std::max(outer + (wide ? 58 : 16) * s, edge + below_out);
    if (above.empty() || below.empty()) {
      const CGFloat y = (upper + lower) / 2;  // alone: where the thumb rests
      put(above, right ? w - outer : outer, y);
      put(below, right ? w - inner : inner, y);
      return;
    }
    const auto clear = [&](CGFloat x) {
      for (const auto& [ka, a] : above.parts) {
        for (const auto& [kb, b] : below.parts) {
          Place pa = a, pb = b;
          pa.frame = CGRectOffset(a.frame, right ? -outer : outer, upper);
          pb.frame = CGRectOffset(b.frame, right ? -x : x, lower);
          if (Gap(pa, pb) < kApart) {
            return false;
          }
        }
      }
      return true;
    };
    while (!clear(inner) && inner < w / 2) {
      inner += 2;
    }
    put(above, right ? w - outer : outer, upper);
    put(below, right ? w - inner : inner, lower);
  };
  side(upper_left, lower_left, false);
  side(upper_right, lower_right, true);

  // ---- the small keys in the middle
  const CGFloat step = tool + 12, across = with.stacked ? 1 : CGFloat(extra.size());
  for (size_t i = 0; i < extra.size(); ++i) {
    const CGFloat column = with.stacked ? 0 : CGFloat(i), line = with.stacked ? CGFloat(i) : 0;
    const CGFloat x = w / 2 + (column - (across - 1) / 2) * step, y = under + (wide ? 16 : 10) + tool / 2 + line * (step + 3);
    out[extra[i]] = {CGRectMake(x - tool / 2, y - tool / 2, tool, tool), true, 3};
  }
  // The sticks' clicks, in the lower corners.
  for (const char* key : {"l3", "r3"}) {
    if (has(key)) {
      const CGFloat d = 34 * small, x = edge + d / 2;
      out[key] = {CGRectMake(key[0] == 'l' ? x - d / 2 : w - x - d / 2, floor - d - 2, d, d), true, 3};
    }
  }
  return out;
}

// The least room between any two drawings and to the edges of the case.
inline CGFloat Room(const Places& places, CGSize size, CGFloat bottom) {
  CGFloat least = CGFLOAT_MAX;
  for (auto a = places.begin(); a != places.end(); ++a) {
    const CGRect r = CGRectInset(a->second.frame, -a->second.over, -a->second.over);
    least = std::min({least, CGRectGetMinX(r) - 6, size.width - CGRectGetMaxX(r) - 6, CGRectGetMinY(r), size.height - bottom - CGRectGetMaxY(r) + 4});
    for (auto b = std::next(a); b != places.end(); ++b) {
      least = std::min(least, Gap(a->second, b->second));
    }
  }
  return least;
}

// `console`: ps2, psp, vita, gamecube, wii, classic (the Wii's Classic Controller) or wiiu. `keys`: which there are.
inline Places Find(CGSize size, CGFloat bottom, const std::string& console, const std::set<std::string>& keys) {
  Places best;
  CGFloat most = -CGFLOAT_MAX;
  for (CGFloat scale = console == "wii" || console == "gamecube" ? 1.12 : 1.26; scale > 0.44; scale -= 0.02) {
    for (const bool stacked : {false, true}) {
      Places places = Arrange(size, bottom, console, keys, {scale, stacked});
      const CGFloat room = Room(places, size, bottom);
      if (room >= kApart - 0.5) {
        return places;
      }
      if (room > most) {
        most = room;
        best = std::move(places);
      }
    }
  }
  return best;  // smaller than any phone's: what is clearest
}

}  // namespace xpads
