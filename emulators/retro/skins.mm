#import "skins.h"

#import "controls.h"

#include <cmath>
#include <map>
#include <random>
#include <string>
#include <vector>

namespace xr {

const std::array<SkinStyle, 11> kSkinStyles = {{
    {"original", @"Original", @"Like the console itself"},
    {"classic", @"Classic", @"Moulded plastic in the console's colors"},
    {"neon", @"Neon", @"Black, with glowing outlines"},
    {"clear", @"Clear", @"See-through plastic with the electronics behind it"},
    {"metal", @"Metal", @"Brushed aluminium and machined buttons"},
    {"sunset", @"Sunset", @"An eighties evening"},
    {"pixel", @"Pixel", @"Drawn in large pixels"},
    {"wood", @"Walnut", @"Wood and brass, as in the seventies"},
    {"carbon", @"Carbon", @"Woven carbon fiber with a line of color"},
    {"candy", @"Candy", @"Pastels, sprinkles and glossy buttons"},
    {"blueprint", @"Blueprint", @"The console as its engineers drew it"},
}};

namespace {

// ---- Colors ---

struct Colors {
  uint32_t shell, deck, ink, accent, second;
  std::array<uint32_t, 6> keys;  // of the round buttons, in the order of Cluster()
  uint32_t pad;
  bool panel;  // the controls are on a plate of the deck's color
  uint32_t rubber = 0;  // of the small keys; 0: by the shell
};

const Colors& Palette(const std::string& style) {
  // The consoles' own colors.
  static const std::map<std::string, Colors> real = {
      {"nes", {0xD5D3CE, 0x1A1A1C, 0xC8202B, 0xC8202B, 0x8C8A86, {0xCB1F2A, 0xCB1F2A}, 0x232326, true, 0x242427}},
      {"snes", {0xE4E3E8, 0x8D8C98, 0x77768A, 0x6A55B5, 0xA79BDD, {0xB3202C, 0xE0B020, 0x2A4FB8, 0x1D8A47}, 0x2C2C31, false, 0x55555E}},
      {"gb", {0xC6C4BB, 0x595B6D, 0x23277C, 0x7A2850, 0x23277C, {0x8E1F55, 0x8E1F55}, 0x1F1F22, false, 0x77767C}},
      {"gbc", {0xF0C230, 0xD9AA1E, 0x8A6500, 0x7A2850, 0x23277C, {0x232326, 0x232326}, 0x232326, false, 0x2F2F33}},
      {"gba", {0x4B36B4, 0x3A2894, 0xB9ADFF, 0x7BE04B, 0x47D7FF, {0xBDBCCB, 0xBDBCCB}, 0xBDBCCB, false, 0x8F8DA6}},
      {"nds", {0xEFEFF1, 0xDCDCE0, 0x8C8C93, 0x4F8DFF, 0xFF6F91, {0xA3A3A9, 0xA3A3A9, 0xA3A3A9, 0xA3A3A9}, 0xA3A3A9, false, 0xA3A3A9}},
      {"3ds", {0x313234, 0x262729, 0xA9A9AE, 0x7ED957, 0x47D7FF, {0x232426, 0x232426, 0x232426, 0x232426}, 0x232426, false, 0x232426}},
      {"ps1", {0xABABB0, 0x9C9CA2, 0x55565C, 0x5F7CFF, 0xFF7AB8, {0x4A4B51, 0x4A4B51, 0x4A4B51, 0x4A4B51}, 0x4F5057, false, 0x5A5B62}},
      {"md", {0x1E1E20, 0x141416, 0xC9C9CE, 0xC8202B, 0x8C8C92, {0x2F2F33, 0x2F2F33, 0x2F2F33, 0x2F2F33, 0x2F2F33, 0x2F2F33}, 0x2A2A2D, false, 0x3A3A3F}},
      {"ms", {0x161618, 0x6B7078, 0xE3E3E6, 0xB4201F, 0xB4201F, {0x232327, 0x232327}, 0x232327, false, 0x33343A}},
      {"gg", {0x33373D, 0x23262B, 0xB9BEC6, 0x3FA9F5, 0xFF5470, {0x17181B, 0x17181B}, 0x1C1D21, false, 0x1C1D21}},
      {"pce", {0xE9E8E4, 0x2C2C2F, 0xF0583A, 0xF0583A, 0xF0583A, {0x47474C, 0x47474C, 0x47474C, 0x47474C, 0xE9E8E4, 0xE9E8E4}, 0x222225, true, 0x1F1F22}},
      {"arcade", {0x242426, 0x19191B, 0xD8D8DC, 0xFFC928, 0xFF3D6E, {0xD42A2A, 0x2464D8, 0xE6B422, 0x2BA54C, 0xE87A1C, 0x9A3FD0}, 0xD42A2A, false, 0x3C3C40}},
      {"n64", {0xA9ABAF, 0x97999E, 0x4A4C52, 0xE03A32, 0x2E9A56, {0x2A56B5, 0x2E9A56, 0xF0C22A, 0xF0C22A, 0xF0C22A, 0xF0C22A}, 0x4A4B50, false, 0x55565C}},
      {"dc", {0xE9EAEC, 0xD6D8DB, 0x7C8087, 0xF07A22, 0x3E8EDE, {0x2F6FC8, 0xD8362E, 0x2F9E5C, 0xE9BE2C}, 0xB9BCC2, false, 0x9A9DA4}},
      {"saturn", {0xC9CACD, 0xB8BABE, 0x5C5F66, 0x3C6EC4, 0xE0B32E, {0x8A8C92, 0x8A8C92, 0x8A8C92, 0x3FA46A, 0xE0B32E, 0x3C6EC4}, 0x6A6C72, false, 0x74767C}},
      {"ws", {0x8FA6B8, 0x7D94A6, 0x2C3C49, 0x2C6FA8, 0xE9EDF1, {0xE6EAEE, 0xE6EAEE, 0x2A2E34, 0x2A2E34, 0x2A2E34, 0x2A2E34}, 0x2A2E34, false, 0x39414A}},
      {"ngp", {0x3B4048, 0x2E3239, 0xC9CDD4, 0xE0B12E, 0x5FA8E0, {0x1D1F23, 0x1D1F23}, 0x1D1F23, false, 0x23262B}},
      {"vb", {0x1B1B1E, 0x121214, 0xE0454A, 0xD0262C, 0x7A1F24, {0xB3202A, 0xB3202A, 0x34343A, 0x34343A, 0x34343A, 0x34343A}, 0x34343A, false, 0x3E3E45}},
      {"lynx", {0x2C2D31, 0x202125, 0xB9BCC3, 0xE2572B, 0xF0B23A, {0x55575E, 0x55575E}, 0x17181B, false, 0x3F4147}},
      {"a26", {0x1D1916, 0x120F0D, 0xE3A04A, 0xE0762A, 0xE3B23A, {0xD0302A}, 0x3A342E, false, 0x4A433B}},
      {"a78", {0x26272B, 0x1A1B1E, 0xC3C7CE, 0xD0452E, 0xB8BCC4, {0xD0452E, 0xD0452E}, 0x3A3B41, false, 0x4C4E55}},
      {"dos", {0xD8D0BC, 0xC4BBA5, 0x6E6654, 0x3F7F5F, 0xC2562E, {0x5F6B78, 0x5F6B78, 0x5F6B78, 0x5F6B78}, 0x5A5648, false, 0x7C7563}},
      {"scummvm", {0x2E6B3F, 0x23522F, 0xE9F3DA, 0xF2C230, 0xD9552E, {0xF2C230, 0xD9552E, 0x7FB04A}, 0x1C3B25, false, 0x1C3B25}},
      // Those whose controls are not ours to place; keys[5] is a second stick of a color of its own.
      {"xbox360", {0xE9E9E7, 0xD4D4D1, 0x77797C, 0x7DBB2B, 0xB4B7BA, {0x46A335, 0xC9352C, 0x2C6CC6, 0xE5AA17, 0x5B5E63, 0x5B5E63}, 0xA9ABAE, false, 0x5B5E63}},
      {"cloud", {0x1E1F22, 0x141517, 0xA9ADB4, 0x7DBB2B, 0x4FA3FF, {0x4DA83B, 0xD23B32, 0x3478D4, 0xE8B021, 0x2C2D32, 0x2C2D32}, 0x2A2B30, false, 0x34363B}},
      {"ps2", {0x1A1B1E, 0x121315, 0x8F939B, 0x3D6BFF, 0x7C8FD9, {0x2B2C31, 0x2B2C31, 0x2B2C31, 0x2B2C31, 0x2B2C31, 0x2B2C31}, 0x2F3036, false, 0x33353B}},
      {"psp", {0x141518, 0x0C0D0F, 0xA3A8B0, 0xB4BEC9, 0x6F7782, {0x222327, 0x222327, 0x222327, 0x222327, 0x222327, 0x222327}, 0x26272C, false, 0x2A2C31}},
      {"vita", {0x17181C, 0x0E0F12, 0xA8AEB8, 0x4C9BE8, 0x7F8794, {0x24262B, 0x24262B, 0x24262B, 0x24262B, 0x24262B, 0x24262B}, 0x282A2F, false, 0x2D3036}},
      {"gamecube", {0x4C418F, 0x3C3276, 0xC6BEF0, 0xF0BE2C, 0x8E84CE, {0x1FA98A, 0xC9303A, 0xC5C5CE, 0xC5C5CE, 0x5A4FC0, 0xEDBB2A}, 0xA6A5B4, false, 0xA6A5B4}},
      {"wii", {0xF3F4F5, 0xE3E6E9, 0x8F969D, 0x33BDEE, 0x9BDDF4, {0xE2E5E8, 0xE2E5E8, 0xE2E5E8, 0xE2E5E8, 0xE2E5E8, 0xE2E5E8}, 0xDCDFE3, false, 0xCFD4D9}},
      {"wiiu", {0x1C1D20, 0x131416, 0xA5AAB1, 0x2FB6E8, 0x7FD3F2, {0x2C2D32, 0x2C2D32, 0x2C2D32, 0x2C2D32, 0x2C2D32, 0x2C2D32}, 0x2C2D32, false, 0x34363B}},
      {"switch", {0x3A3B40, 0x2B2C30, 0xC9CCD1, 0xE8432F, 0x18A9C6, {0x1D1E21, 0x1D1E21, 0x1D1E21, 0x1D1E21, 0x1D1E21, 0x1D1E21}, 0x1D1E21, false, 0x26272B}},
  };
  static const std::map<std::string, Colors> styled = {
      {"wood", {0x5A3218, 0x3B1F0E, 0xE3BE72, 0xD9A94A, 0xE9DFC8, {0xEDE3CC, 0xEDE3CC, 0xEDE3CC, 0xEDE3CC, 0xEDE3CC, 0xEDE3CC}, 0x24170F, false, 0x2B1B11}},
  };
  if (style == "original") {
    const auto found = real.find(g_machine->id);
    return found == real.end() ? real.at("nes") : found->second;
  }
  if (const auto found = styled.find(style); found != styled.end()) {
    return found->second;
  }
  static const std::map<std::string, Colors> all = {
      {"nes", {0xE2DFD8, 0x232327, 0xC22A33, 0xE0313B, 0xF2B33D, {0xC9242F, 0xC9242F}, 0x2B2B30, true}},
      {"snes", {0xD8D7E0, 0xBDBBCB, 0x55508A, 0x7A63D8, 0x3CC4B4, {0x6A55B5, 0x6A55B5, 0xA79BDD, 0xA79BDD}, 0x3A3A42, false}},
      {"gb", {0xCAC8BC, 0xB5B3A7, 0x32357E, 0x9DBB3A, 0x9A2C60, {0x98295C, 0x98295C}, 0x2A2A2E, false}},
      {"gbc", {0x1FA79C, 0x178A81, 0x0C4B47, 0x2FE0CF, 0xFFD23F, {0x26282C, 0x26282C}, 0x26282C, false}},
      {"gba", {0x5C55BE, 0x4A44A3, 0xDCD9FF, 0x8C83FF, 0x47D7FF, {0xD9D9E6, 0xD9D9E6}, 0xD9D9E6, false}},
      {"nds", {0xE9EAEE, 0xD3D5DB, 0x5D626D, 0x4F8DFF, 0xFF6F91, {0xB9BDC7, 0xB9BDC7, 0xB9BDC7, 0xB9BDC7}, 0xB9BDC7, false}},
      {"3ds", {0x1489AD, 0x0F6C8A, 0xD5F4FF, 0x27C9F5, 0xFF5B5B, {0x1E2024, 0x1E2024, 0x1E2024, 0x1E2024}, 0x1E2024, false}},
      {"ps1", {0xBDBDC2, 0xA9A9AF, 0x4A4B52, 0x5F7CFF, 0xFF7AB8, {0x3A3B41, 0x3A3B41, 0x3A3B41, 0x3A3B41}, 0x3A3B41, false}},
      {"md", {0x1D1D21, 0x141417, 0xD9D9DE, 0xE3343C, 0x3E8BFF, {0x37373D, 0x37373D, 0x37373D, 0x37373D, 0x37373D, 0x37373D}, 0x2F2F35, false}},
      {"ms", {0x202024, 0x141416, 0xEDEDF0, 0xE8352F, 0x4FA3FF, {0x3A3A41, 0x3A3A41}, 0x303036, true}},
      {"gg", {0x2B3440, 0x212833, 0xBFD3E6, 0x3FA9F5, 0xFF5470, {0x14181E, 0x14181E}, 0x14181E, false}},
      {"pce", {0xEFEDE6, 0x2A2A2F, 0xFF7038, 0xFF6A2B, 0x35C2C1, {0xE8E6DF, 0xE8E6DF, 0xE8E6DF, 0xE8E6DF, 0xE8E6DF, 0xE8E6DF}, 0x1C1C20, true}},
      {"arcade", {0x1A1A24, 0x101018, 0xFFD23F, 0xFFC928, 0xFF3D6E, {0xE23B3B, 0x2F7BEA, 0xF2C230, 0x35B558, 0xF08A24, 0xB04BE0}, 0xC92A2A, false}},
  };
  const auto found = all.find(g_machine->id);
  if (found == all.end()) {
    const auto other = real.find(g_machine->id);
    return other == real.end() ? all.at("nes") : other->second;
  }
  return found->second;
}

UIColor* Of(uint32_t rgb, CGFloat alpha = 1) {
  return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:alpha];
}

// Toward white (above 0) or black.
uint32_t Shade(uint32_t rgb, double by) {
  uint32_t out = 0;
  for (int shift = 16; shift >= 0; shift -= 8) {
    const double value = (rgb >> shift) & 255;
    out |= uint32_t(std::lround(by > 0 ? value + (255 - value) * by : value * (1 + by))) << shift;
  }
  return out;
}

double Light(uint32_t rgb) {
  return (0.299 * ((rgb >> 16) & 255) + 0.587 * ((rgb >> 8) & 255) + 0.114 * (rgb & 255)) / 255;
}

// ---- Where everything is ---

struct Spot {
  NSString* kind;   // round, pill, shoulder, menu, pad, stick
  NSString* input;  // a skin's name for it
  NSString* label;
  CGRect frame;
  int color = 0;
  bool hidden = false;  // by the player
};

struct Plan {
  CGSize size;
  CGRect screen = CGRectNull, lower = CGRectNull;
  CGRect glass, deck;  // dark around the screens with the shortcuts; behind the controls
  CGRect glass2 = CGRectNull, hinge = CGRectNull;  // folded: the lower screen is between the controls
  CGPoint logo;
  CGFloat unit = 1;
  bool upright = false;
  bool loose = false;  // the controls are somebody else's: what is only for the eye keeps clear of them
  std::vector<Spot> spots;
};

NSString* LabelOf(NSString* name) {
  for (const Key& key : Keys()) {
    if ([key.name isEqualToString:name]) {
      return key.title;
    }
  }
  return nil;
}

CGRect Around(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { return CGRectMake(x - w / 2, y - h / 2, w, h); }

bool Is(const char* id) { return strcmp(g_machine->id, id) == 0; }
bool Six() { return Is("md") || Is("saturn") || Is("pce") || Is("arcade"); }

bool Crosses() { return SecondPad() && !Is("n64"); }  // two sets of directions, one for each thumb

// The round buttons: how large all are together, and each one's middle from theirs.
struct Cluster {
  CGSize size;
  CGFloat button;
  std::vector<std::pair<NSString*, CGPoint>> keys;
  int color = 0;  // of the first
};

// Four buttons as directions: the N64's yellow ones, or the second pad.
Cluster Second(CGFloat button, CGFloat apart) {
  NSArray<NSString*>* names = Is("n64") ? @[ @"cup", @"cdown", @"cleft", @"cright" ] : @[ @"up2", @"down2", @"left2", @"right2" ];
  Cluster c;
  c.keys = {{names[0], CGPointMake(0, -apart)}, {names[1], CGPointMake(0, apart)}, {names[2], CGPointMake(-apart, 0)}, {names[3], CGPointMake(apart, 0)}};
  c.button = button;
  c.size = CGSizeMake(2 * apart + button, 2 * apart + button);
  c.color = 2;
  return c;
}

Cluster ClusterOf(CGFloat k) {
  Cluster c;
  if (Crosses()) {
    return Second(50 * k, 48 * k);
  }
  if (Is("n64")) {
    c.keys = {{@"a", CGPointMake(32 * k, 22 * k)}, {@"b", CGPointMake(-32 * k, -22 * k)}};
    c.button = 66 * k;
    c.size = CGSizeMake(130 * k, 110 * k);
  } else if (Is("a26")) {
    c.keys = {{@"a", CGPointZero}};
    c.button = 92 * k;
    c.size = CGSizeMake(120 * k, 92 * k);
  } else if (Is("scummvm")) {
    c.keys = {{@"a", CGPointMake(-30 * k, 26 * k)}, {@"b", CGPointMake(38 * k, 4 * k)}, {@"x", CGPointMake(-22 * k, -42 * k)}};
    c.button = 62 * k;
    c.size = CGSizeMake(138 * k, 130 * k);
  } else if (Six()) {
    const CGFloat b = 52 * k, dx = 56 * k, dy = 60 * k, lean = 9 * k;  // the rows rise to the right
    NSArray* names = Is("md") || Is("saturn") ? @[ @"x", @"y", @"z", @"a", @"b", @"c" ] : Is("pce") ? @[ @"x", @"l1", @"r1", @"y", @"b", @"a" ]
                                                                                    : @[ @"y", @"x", @"l1", @"b", @"a", @"r1" ];
    for (int i = 0; i < 6; ++i) {
      const int column = i % 3 - 1, row = i / 3;
      c.keys.push_back({names[NSUInteger(i)], CGPointMake(column * dx, (row ? dy : -dy) / 2 - column * lean)});
    }
    c.button = b;
    c.size = CGSizeMake(2 * dx + b, dy + b + 2 * lean);
  } else if (g_machine->four) {
    const CGFloat b = 58 * k, d = 51 * k;
    c.keys = {{@"a", CGPointMake(d, 0)}, {@"b", CGPointMake(0, d)}, {@"x", CGPointMake(0, -d)}, {@"y", CGPointMake(-d, 0)}};
    if (Is("dc") || Is("dos")) {  // A below
      c.keys = {{@"b", CGPointMake(d, 0)}, {@"a", CGPointMake(0, d)}, {@"y", CGPointMake(0, -d)}, {@"x", CGPointMake(-d, 0)}};
    }
    c.button = b;
    c.size = CGSizeMake(2 * d + b, 2 * d + b);
  } else {
    const CGFloat b = 70 * k, dx = 41 * k, dy = Is("nes") || Is("ms") ? 0 : 20 * k;
    c.keys = {{@"a", CGPointMake(dx, -dy)}, {@"b", CGPointMake(-dx, dy)}};
    if (Is("ngp")) {  // A on the left
      std::swap(c.keys[0].second, c.keys[1].second);
    }
    c.button = b;
    c.size = CGSizeMake(2 * dx + b, 2 * dy + b);
  }
  return c;
}

void PlaceCluster(Plan& plan, const Cluster& c, CGFloat x, CGFloat y) {
  int color = c.color;
  for (const auto& [name, at] : c.keys) {
    NSString* label = LabelOf(name);
    if (c.color) {  // only the arrow
      label = [label substringFromIndex:label.length - 1];
    }
    plan.spots.push_back({@"round", name, label, Around(x + at.x, y + at.y, c.button, c.button), color++});
  }
}

// The shoulder keys that are not among the round ones: left and right, the outer one first.
std::array<std::vector<NSString*>, 2> Shoulders() {
  std::array<std::vector<NSString*>, 2> sides;
  for (NSString* name in @[ @"l", @"l1", Is("n64") ? @"z" : @"l2" ]) {
    if (LabelOf(name) && !(Six() && [name isEqualToString:@"l1"])) {
      sides[0].push_back(name);
    }
  }
  for (NSString* name in @[ @"r", @"r1", @"r2" ]) {
    if (LabelOf(name) && !(Six() && [name isEqualToString:@"r1"])) {
      sides[1].push_back(name);
    }
  }
  return sides;
}

double Aspect(int screen) {
  if (Is("gb") || Is("gbc")) { return 10.0 / 9; }
  if (Is("gba")) { return 1.5; }
  if (Is("3ds")) { return screen ? 4.0 / 3 : 5.0 / 3; }
  if (Is("nes") || Is("snes")) { return 8.0 / 7; }
  if (Is("ws")) { return 224.0 / 144; }
  if (Is("ngp")) { return 160.0 / 152; }
  if (Is("vb")) { return 384.0 / 224; }
  if (Is("lynx")) { return 160.0 / 102; }
  return 4.0 / 3;
}

constexpr CGFloat kStrip = 42;  // for the shortcuts, under the picture

// The screens in `room`, from its top (or in its middle); false when they are smaller than the room allows across.
bool PlaceScreens(Plan& plan, CGRect room, bool middle) {
  const CGFloat gap = 10, tall = room.size.height - kStrip;
  if (!g_machine->twin) {
    CGFloat w = room.size.width, h = w / Aspect(0);
    const bool full = h <= tall;
    if (!full) {
      h = tall;
      w = h * Aspect(0);
    }
    plan.screen = CGRectMake(CGRectGetMidX(room) - w / 2, room.origin.y + (middle ? (tall - h) / 2 : 0), w, h);
    plan.glass = CGRectInset(CGRectMake(plan.screen.origin.x, plan.screen.origin.y, w, h + kStrip), -6, -6);
    return full;
  }
  const double narrow = Is("3ds") ? 0.8 : 1;
  // One above the other, or, lying, next to each other when that is larger.
  const double one = 1 / Aspect(0) + narrow / Aspect(1);  // height for a width of 1
  CGFloat w = MIN(room.size.width, (tall - gap) / one);
  const CGFloat beside = MIN((room.size.width - gap) / (1 + narrow), tall * Aspect(0));
  if (middle && beside > w) {
    w = beside;
    const CGFloat all = w * (1 + narrow) + gap, h = w / Aspect(0), h2 = w * narrow / Aspect(1);
    const CGFloat y = room.origin.y + (tall - MAX(h, h2)) / 2;
    plan.screen = CGRectMake(CGRectGetMidX(room) - all / 2, y, w, h);
    plan.lower = CGRectMake(CGRectGetMaxX(plan.screen) + gap, y + MAX(0, h - h2), w * narrow, h2);
  } else {
    const CGFloat h = w / Aspect(0), h2 = w * narrow / Aspect(1);
    const CGFloat y = room.origin.y + (middle ? (tall - h - h2 - gap) / 2 : 0);
    plan.screen = CGRectMake(CGRectGetMidX(room) - w / 2, y, w, h);
    plan.lower = CGRectMake(CGRectGetMidX(room) - w * narrow / 2, y + h + gap, w * narrow, h2);
  }
  CGRect both = CGRectUnion(plan.screen, plan.lower);
  both.size.height += kStrip;
  plan.glass = CGRectInset(both, -6, -6);
  return w >= room.size.width * 0.9;
}

NSArray<NSString*>* MiddleKeys() {
  return Is("md") ? @[ @"mode", @"start" ] : LabelOf(@"select") ? @[ @"select", @"start" ] : @[ @"start" ];
}

// Back and forward in time, held; where the console's states are small enough for the first.
void PlaceTime(Plan& plan, CGPoint back, CGPoint forward, CGFloat size) {
  if (g_machine->twin) {
    return;
  }
  if (Offered(@"rewind")) {
    plan.spots.push_back({@"small", @"rewind", @"rewind", Around(back.x, back.y, size, size)});
  }
  plan.spots.push_back({@"small", @"fastforward", @"fastforward", Around(forward.x, forward.y, size, size)});
}

// Two screens on a wide display: the lower one between the controls, as in the consoles themselves.
Plan Folded(CGSize size, UIEdgeInsets safe) {
  Plan plan;
  plan.size = size;
  plan.upright = true;
  const CGFloat w = size.width, h = size.height, top = MAX(safe.top, 14) + 2, bottom = h - MAX(safe.bottom, 12);
  const CGFloat u = MIN(1.5, w / 466), side = 110 * u, bar = 36 * u;
  const bool stick = g_machine->sticks;
  const CGFloat wide = w - 2 * side - 24, needed = MAX(wide / Aspect(1) + kStrip + 14, (stick ? 252 : 236) * u);
  const CGFloat above = bottom - needed - bar - 22 - top;
  const CGFloat first = MIN(w - 24, above * Aspect(0));
  plan.screen = CGRectMake((w - first) / 2, top, first, first / Aspect(0));
  plan.glass = CGRectInset(plan.screen, -6, -6);
  const CGFloat y = CGRectGetMaxY(plan.glass) + 4;
  plan.hinge = CGRectMake(0, y, w, bar);
  const CGFloat from = y + bar + 8, room = bottom - from;
  plan.unit = u * 0.86;
  plan.deck = CGRectMake(6, from - 2, w - 12, h - from - 4);
  plan.logo = CGPointMake(w / 2, y + bar / 2);
  plan.lower = CGRectMake((w - wide) / 2, from + 6 + MAX(0, room - needed) / 2, wide, wide / Aspect(1));
  plan.glass2 = CGRectInset(CGRectMake(plan.lower.origin.x, plan.lower.origin.y, wide, plan.lower.size.height + kStrip), -6, -6);
  const auto sides = Shoulders();
  for (int s = 0; s < 2; ++s) {
    const size_t count = sides[size_t(s)].size();
    const CGFloat width = (count > 1 ? 58 : 92) * u;
    CGFloat x = 12 + width / 2;
    for (NSString* name : sides[size_t(s)]) {
      plan.spots.push_back({@"shoulder", name, LabelOf(name), Around(s ? w - x : x, y + bar / 2, width, 30 * u)});
      x += width + 6;
    }
  }
  const CGFloat left = side / 2 + 5, right = w - left, low = bottom - 20 * u;
  const Cluster c = ClusterOf(0.65 * u);
  if (stick) {
    plan.spots.push_back({@"stick", @"left", nil, Around(left, from + 52 * u, 92 * u, 92 * u)});
    plan.spots.push_back({@"pad", @"pad", nil, Around(left, MIN(from + 156 * u, low - 66 * u), 96 * u, 96 * u)});
    plan.spots.push_back({@"stick", @"right", nil, Around(right, MIN(from + 150 * u, low - 58 * u), 54 * u, 54 * u)});
  } else {
    plan.spots.push_back({@"pad", @"pad", nil, Around(left, from + 64 * u + MAX(0, room - 236 * u) * 0.3, 104 * u, 104 * u)});
  }
  PlaceCluster(plan, c, right, from + (stick ? 56 * u : 64 * u + MAX(0, room - 236 * u) * 0.3));
  NSArray* keys = MiddleKeys();
  for (NSUInteger i = 0; i < keys.count; ++i) {
    plan.spots.push_back({@"pill", keys[i], LabelOf(keys[i]), Around(right + (CGFloat(i) - CGFloat(keys.count - 1) / 2) * 52 * u, low - 5 * u, 42 * u, 17 * u)});
  }
  plan.spots.push_back({@"menu", @"menu", nil, Around(left, low - 2 * u, 34 * u, 34 * u)});
  return plan;
}

Plan Upright(CGSize size, UIEdgeInsets safe) {
  if (g_machine->twin && size.width > size.height * 0.6) {
    return Folded(size, safe);
  }
  Plan plan;
  plan.size = size;
  plan.upright = true;
  const CGFloat w = size.width, h = size.height, top = MAX(safe.top, 14) + 2, bottom = h - MAX(safe.bottom, 16);
  const bool ps1 = Is("ps1"), dos = Is("dos"), n64 = Is("n64"), sticks = Sticks() || SecondPad();
  const auto sides = Shoulders();
  const bool shoulders = !sides[0].empty() || !sides[1].empty();
  CGFloat k = MIN(1.35, w / 375), needed = 0, main = 0;
  Cluster c;
  for (;; k -= 0.05) {  // as large as leaves the picture its width
    c = ClusterOf(k);
    main = MAX(c.size.height, (sticks ? 126 : 146) * k);
    needed = 26 * k + (shoulders ? 46 * k : 0) + main + (sticks ? 94 * k : 0) + 50 * k + 16;
    if (PlaceScreens(plan, CGRectMake(10, top, w - 20, bottom - needed - top), false) || k <= (w > 500 ? 1 : 0.86)) {
      break;
    }
  }
  plan.unit = k;
  const CGFloat from = CGRectGetMaxY(plan.glass);
  plan.deck = CGRectMake(8, from + 6, w - 16, h - from - 14);
  const CGFloat slack = MAX(0, bottom - from - needed), edge = MAX(16, w * 0.045);
  plan.logo = CGPointMake(w / 2, from + 18 * k + slack * 0.12);
  CGFloat y = from + 30 * k + slack * 0.25;
  if (shoulders) {
    for (int side = 0; side < 2; ++side) {
      const CGFloat wide = (sides[size_t(side)].size() > 1 ? 66 : 96) * k;
      CGFloat x = edge + wide / 2;
      for (NSString* name : sides[size_t(side)]) {
        plan.spots.push_back({@"shoulder", name, LabelOf(name), Around(side ? w - x : x, y + 18 * k, wide, 34 * k)});
        x += wide + 8;
      }
    }
    y += 46 * k;
  }
  y += slack * 0.2;
  const CGFloat pad = (sticks ? 126 : 146) * k, middle = y + main / 2;
  const CGFloat left = edge + 73 * k, right = w - edge - c.size.width / 2;
  PlaceCluster(plan, c, right, middle);
  if (sticks) {
    const CGFloat low = y + main + 50 * k, big = 88 * k;
    if (ps1 || dos) {
      plan.spots.push_back({@"pad", @"pad", nil, Around(left, middle, pad, pad)});
      plan.spots.push_back({@"stick", @"left", nil, Around(w * 0.32, low, big, big)});
      plan.spots.push_back({@"stick", @"right", nil, Around(w * 0.68, low, big, big)});
      if (ps1) {
        plan.spots.push_back({@"small", @"l3", @"L3", Around(w * 0.32 - 70 * k, low, 34 * k, 34 * k)});
        plan.spots.push_back({@"small", @"r3", @"R3", Around(w * 0.68 + 70 * k, low, 34 * k, 34 * k)});
      }
    } else if (Crosses()) {
      plan.spots.push_back({@"pad", @"pad", nil, Around(left, middle, 140 * k, 140 * k)});
      plan.spots.push_back({@"round", @"a", LabelOf(@"a"), Around(w / 2 + 42 * k, low - 6 * k, 62 * k, 62 * k), 0});
      plan.spots.push_back({@"round", @"b", LabelOf(@"b"), Around(w / 2 - 42 * k, low + 6 * k, 62 * k, 62 * k), 1});
    } else {
      plan.spots.push_back({@"stick", @"left", nil, Around(left, middle, 112 * k, 112 * k)});
      plan.spots.push_back({@"pad", @"pad", nil, Around(left + 26 * k, low, 100 * k, 100 * k)});
      if (n64) {
        PlaceCluster(plan, Second(38 * k, 32 * k), right - 4 * k, low);
      } else if (Sticks() > 1) {
        plan.spots.push_back({@"stick", @"right", nil, Around(right - 20 * k, low, 60 * k, 60 * k)});
      }
    }
  } else {
    plan.spots.push_back({@"pad", @"pad", nil, Around(left, middle, pad, pad)});
  }
  const CGFloat row = bottom - 24 * k;
  NSArray* keys = MiddleKeys();
  const CGFloat step = 74 * k;
  for (NSUInteger i = 0; i < keys.count; ++i) {
    plan.spots.push_back({@"pill", keys[i], LabelOf(keys[i]), Around(w / 2 + (CGFloat(i) - CGFloat(keys.count - 1) / 2) * step, row - 5 * k, 54 * k, 18 * k)});
  }
  plan.spots.push_back({@"menu", @"menu", nil, Around(edge + 20 * k, row, 34 * k, 34 * k)});
  if (ps1) {
    plan.spots.push_back({@"small", @"toggleAnalog", @"Stick", Around(w - edge - 20 * k, row, 34 * k, 34 * k)});
  } else if (g_machine->desk) {
    plan.spots.push_back({@"small", @"keyboard", @"keyboard", Around(w - edge - 20 * k, row, 34 * k, 34 * k)});
  }
  PlaceTime(plan, CGPointMake(w / 2 - 92 * k, row), CGPointMake(w / 2 + 92 * k, row), 30 * k);
  return plan;
}

Plan Lying(CGSize size, UIEdgeInsets safe) {
  Plan plan;
  plan.size = size;
  const CGFloat w = size.width, h = size.height, l = MAX(safe.left, 14), r = MAX(safe.right, 14), bottom = h - MAX(safe.bottom * 0.6, 10);
  const bool ps1 = Is("ps1"), dos = Is("dos"), n64 = Is("n64"), sticks = Sticks() || SecondPad();
  const auto sides = Shoulders();
  // On a screen nearly as high as wide the picture needs the width more than the thumbs do.
  const CGFloat k = h > w * 0.6 ? MIN(1, MAX(0.8, w / 950)) : MAX(0.8, MIN(MIN(1.35, h / 385), w / 720));
  const Cluster c = ClusterOf(k);
  const CGFloat side = MAX(c.size.width, 150 * k) + 10, top = MAX(safe.top, 10);
  plan.unit = k;
  PlaceScreens(plan, CGRectMake(l + side + 8, top + 4, w - l - r - 2 * side - 16, bottom - top - 4), true);
  plan.deck = CGRectNull;
  const CGFloat left = l + side / 2, right = w - r - side / 2;
  for (int s = 0; s < 2; ++s) {
    const size_t count = sides[size_t(s)].size();
    const CGFloat wide = (count > 1 ? 66 : 100) * k;
    CGFloat x = -CGFloat(count - (count ? 1 : 0)) * (wide + 8) / 2;
    for (NSString* name : sides[size_t(s)]) {
      const CGFloat at = s ? right - x : left + x;
      plan.spots.push_back({@"shoulder", name, LabelOf(name), Around(at, top + 24 * k, wide, 34 * k)});
      x += wide + 8;
    }
  }
  const CGFloat first = top + 50 * k, last = bottom - 44 * k;  // between the shoulders and the lowest row
  const CGFloat row = bottom - 18 * k;
  if (sticks) {
    const CGFloat pad = 116 * k, tall = last - first, upper = first + MIN(tall * 0.32, 74 * k) , low = last - 40 * k;
    PlaceCluster(plan, c, right, first + MAX(c.size.height / 2, tall * 0.3));
    if (ps1 || dos) {
      plan.spots.push_back({@"pad", @"pad", nil, Around(left, upper, pad, pad)});
      plan.spots.push_back({@"stick", @"left", nil, Around(left + 26 * k, low, 78 * k, 78 * k)});
      plan.spots.push_back({@"stick", @"right", nil, Around(right - 26 * k, low, 78 * k, 78 * k)});
      if (ps1) {
        plan.spots.push_back({@"small", @"l3", @"L3", Around(left - 46 * k, low, 32 * k, 32 * k)});
        plan.spots.push_back({@"small", @"r3", @"R3", Around(right + 46 * k, low, 32 * k, 32 * k)});
      }
    } else if (Crosses()) {
      plan.spots.push_back({@"pad", @"pad", nil, Around(left, first + MAX(c.size.height / 2, tall * 0.3), 140 * k, 140 * k)});
      plan.spots.push_back({@"round", @"a", LabelOf(@"a"), Around(right + 36 * k, low - 4 * k, 58 * k, 58 * k), 0});
      plan.spots.push_back({@"round", @"b", LabelOf(@"b"), Around(right - 36 * k, low + 4 * k, 58 * k, 58 * k), 1});
    } else {
      plan.spots.push_back({@"stick", @"left", nil, Around(left, upper, 104 * k, 104 * k)});
      plan.spots.push_back({@"pad", @"pad", nil, Around(left, low - 6 * k, 96 * k, 96 * k)});
      if (n64) {
        PlaceCluster(plan, Second(36 * k, 30 * k), right, low - 6 * k);
      } else if (Sticks() > 1) {
        plan.spots.push_back({@"stick", @"right", nil, Around(right - 30 * k, low + 4 * k, 56 * k, 56 * k)});
      }
    }
  } else {
    const CGFloat middle = MIN((first + last) / 2 + 14 * k, last - 73 * k);
    plan.spots.push_back({@"pad", @"pad", nil, Around(left, middle, 146 * k, 146 * k)});
    PlaceCluster(plan, c, right, middle);
  }
  NSArray* keys = MiddleKeys();
  plan.spots.push_back({@"menu", @"menu", nil, Around(left - (g_machine->twin ? 48 : 62) * k, row, 32 * k, 32 * k)});
  if (keys.count > 1) {
    plan.spots.push_back({@"pill", keys[0], LabelOf(keys[0]), Around(left + 34 * k, row - 5 * k, 54 * k, 18 * k)});
  }
  plan.spots.push_back({@"pill", keys.lastObject, LabelOf(keys.lastObject), Around(right - 34 * k, row - 5 * k, 54 * k, 18 * k)});
  if (ps1) {
    plan.spots.push_back({@"small", @"toggleAnalog", @"Stick", Around(right + 60 * k, row, 32 * k, 32 * k)});
  } else if (g_machine->desk) {
    plan.spots.push_back({@"small", @"keyboard", @"keyboard", Around(right + 60 * k, row, 32 * k, 32 * k)});
  }
  PlaceTime(plan, CGPointMake(left - 22 * k, row), CGPointMake(right + 20 * k, row), 30 * k);
  plan.logo = CGPointMake(CGRectGetMidX(plan.glass), CGRectGetMaxY(plan.glass) + 9);
  return plan;
}

bool Slanted(const std::string& style) { return style == "original" && (Is("gb") || Is("snes")); }

Plan PlanFor(CGSize size, UIEdgeInsets safe, const std::string& style, NSDictionary* moved) {
  Plan plan = size.height > size.width ? Upright(size, safe) : Lying(size, safe);
  if (style == "original" && Is("gb") && plan.upright) {  // its small picture in a wide frame
    const CGRect s = plan.screen;
    const CGFloat w = s.size.width * 0.86, top = 24;
    plan.screen = CGRectMake(CGRectGetMidX(s) - w / 2, s.origin.y + top, w, w / Aspect(0));
  }
  if (Slanted(style)) {
    for (Spot& spot : plan.spots) {
      if ([spot.kind isEqualToString:@"pill"]) {
        const CGFloat k = plan.unit;
        spot.kind = @"slant";
        spot.frame = Around(CGRectGetMidX(spot.frame), CGRectGetMidY(spot.frame) - 6 * k, 54 * k, 38 * k);
      }
    }
  }
  if (!moved.count) {
    return plan;
  }
  int index = 0;
  for (Spot& spot : plan.spots) {
    NSDictionary* own = moved[@(index++).stringValue];
    if (own[@"frame"]) {
      spot.frame = CGRectFromString(own[@"frame"]);
    }
    spot.hidden = [own[@"hidden"] boolValue];
  }
  if (moved[@"screen"] || moved[@"lower"]) {
    if (moved[@"screen"]) {
      plan.screen = CGRectFromString(moved[@"screen"]);
    }
    if (moved[@"lower"] && !CGRectIsNull(plan.lower)) {
      plan.lower = CGRectFromString(moved[@"lower"]);
    }
    const bool two = !CGRectIsNull(plan.lower);
    CGRect lowest = two && CGRectGetMaxY(plan.lower) > CGRectGetMaxY(plan.screen) ? plan.lower : plan.screen;
    lowest.size.height += kStrip;
    if (two && !CGRectIsNull(plan.glass2)) {
      plan.glass = CGRectInset(plan.screen, -6, -6);
      plan.glass2 = CGRectInset(lowest, -6, -6);
    } else {
      plan.glass = CGRectInset(two ? CGRectUnion(CGRectUnion(plan.screen, plan.lower), lowest) : lowest, -6, -6);
    }
  }
  return plan;
}

// ---- Drawing ---

struct Pen {  // what is drawn into
  CGContextRef to;
  std::string style;
  const Colors& colors;
  bool words = false;  // only the words, which "pixel" has finer than the rest
};

UIBezierPath* Rounded(CGRect r, CGFloat radius) { return [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:MIN(radius, MIN(r.size.width, r.size.height) / 2)]; }
UIBezierPath* Oval(CGRect r) { return [UIBezierPath bezierPathWithOvalInRect:r]; }

void Fill(CGContextRef to, UIBezierPath* path, UIColor* color) {
  CGContextSetFillColorWithColor(to, color.CGColor);
  CGContextAddPath(to, path.CGPath);
  CGContextFillPath(to);
}

void Line(CGContextRef to, UIBezierPath* path, UIColor* color, CGFloat width) {
  CGContextSetStrokeColorWithColor(to, color.CGColor);
  CGContextSetLineWidth(to, width);
  CGContextAddPath(to, path.CGPath);
  CGContextStrokePath(to);
}

void Blend(CGContextRef to, UIBezierPath* path, NSArray<UIColor*>* colors, CGPoint from, CGPoint end, const CGFloat* stops = nullptr) {
  NSMutableArray* all = [NSMutableArray array];
  for (UIColor* color in colors) {
    [all addObject:(__bridge id)color.CGColor];
  }
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)all, stops);
  CGContextSaveGState(to);
  if (path) {
    CGContextAddPath(to, path.CGPath);
    CGContextClip(to);
  }
  CGContextDrawLinearGradient(to, gradient, from, end, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
  CGContextRestoreGState(to);
  CGGradientRelease(gradient);
  CGColorSpaceRelease(space);
}

void Glow(CGContextRef to, CGPoint middle, CGFloat radius, UIColor* color) {
  NSArray* all = @[ (__bridge id)color.CGColor, (__bridge id)[color colorWithAlphaComponent:0].CGColor ];
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)all, nullptr);
  CGContextDrawRadialGradient(to, gradient, middle, 0, middle, radius, 0);
  CGGradientRelease(gradient);
  CGColorSpaceRelease(space);
}

// `draw` with a shadow (or a light) of `color`.
void Shadowed(CGContextRef to, CGSize by, CGFloat blur, UIColor* color, void (^draw)(void)) {
  CGContextSaveGState(to);
  CGContextSetShadowWithColor(to, by, blur, color.CGColor);
  CGContextBeginTransparencyLayer(to, nullptr);
  draw();
  CGContextEndTransparencyLayer(to);
  CGContextRestoreGState(to);
}

// A dent: dark at its upper edge, a light line at the lower.
void Dent(CGContextRef to, UIBezierPath* path, UIColor* floor, CGFloat deep) {
  Shadowed(to, CGSizeMake(0, deep * 0.5), 0.5, [UIColor colorWithWhite:1 alpha:0.35], ^{ Fill(to, path, floor); });
  CGContextSaveGState(to);
  CGContextAddPath(to, path.CGPath);
  CGContextClip(to);
  const CGRect box = CGRectInset(path.bounds, -40, -40);
  UIBezierPath* outside = [UIBezierPath bezierPathWithRect:box];
  [outside appendPath:path];
  CGContextSetShadowWithColor(to, CGSizeMake(0, deep), deep * 2, [UIColor colorWithWhite:0 alpha:0.75].CGColor);
  CGContextSetFillColorWithColor(to, UIColor.blackColor.CGColor);
  CGContextAddPath(to, outside.CGPath);
  CGContextEOFillPath(to);
  CGContextRestoreGState(to);
}

UIFont* Face(const std::string& style, CGFloat size) {
  if (style == "blueprint") {
    return [UIFont monospacedSystemFontOfSize:size * 0.94 weight:UIFontWeightSemibold];
  }
  if (style == "neon" || style == "metal" || style == "carbon") {
    return [UIFont systemFontOfSize:size weight:UIFontWeightMedium];
  }
  if (style == "pixel") {
    return [UIFont monospacedSystemFontOfSize:size weight:UIFontWeightHeavy];
  }
  UIFontDescriptor* round = [[UIFont systemFontOfSize:size weight:UIFontWeightHeavy].fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
  return round ? [UIFont fontWithDescriptor:round size:size] : [UIFont boldSystemFontOfSize:size];
}

void Text(NSString* text, UIFont* font, UIColor* color, CGPoint middle, CGFloat apart = 0) {
  if (!text.length) {
    return;
  }
  static NSDictionary<NSString*, NSString*>* const signs = @{
    @"skin" : @"paintbrush.fill", @"rewind" : @"backward.fill", @"fastforward" : @"forward.fill", @"keyboard" : @"keyboard",
  };
  if (NSString* sign = signs[text]) {  // keys that are Xenith's own: the skin, time, the keyboard
    UIImageSymbolConfiguration* as = [UIImageSymbolConfiguration configurationWithPointSize:font.pointSize * 1.45 weight:UIImageSymbolWeightSemibold];
    UIImage* brush = [[UIImage systemImageNamed:sign withConfiguration:as] imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
    [brush drawAtPoint:CGPointMake(middle.x - brush.size.width / 2, middle.y - brush.size.height / 2)];
    return;
  }
  NSDictionary* look = @{NSFontAttributeName : font, NSForegroundColorAttributeName : color, NSKernAttributeName : @(apart)};
  const CGSize size = [text sizeWithAttributes:look];
  [text drawAtPoint:CGPointMake(middle.x - (size.width - apart) / 2, middle.y - size.height / 2) withAttributes:look];
}

UIBezierPath* Cross(CGRect r, CGFloat arm, CGFloat radius) {  // `arm`: its width, as a part of the whole
  const CGFloat t = r.size.width * arm;
  CGPathRef a = CGPathCreateWithRoundedRect(Around(CGRectGetMidX(r), CGRectGetMidY(r), t, r.size.height), radius, radius, nullptr);
  CGPathRef b = CGPathCreateWithRoundedRect(Around(CGRectGetMidX(r), CGRectGetMidY(r), r.size.width, t), radius, radius, nullptr);
  CGPathRef both = CGPathCreateCopyByUnioningPath(a, b, false);
  UIBezierPath* path = [UIBezierPath bezierPathWithCGPath:both];
  CGPathRelease(a);
  CGPathRelease(b);
  CGPathRelease(both);
  return path;
}

UIBezierPath* Arrow(CGPoint tip, CGFloat size, int way) {  // 0 up, then clockwise
  UIBezierPath* path = [UIBezierPath bezierPath];
  [path moveToPoint:CGPointMake(0, 0)];
  [path addLineToPoint:CGPointMake(size * 0.6, size)];
  [path addLineToPoint:CGPointMake(-size * 0.6, size)];
  [path closePath];
  [path applyTransform:CGAffineTransformMakeRotation(way * M_PI_2)];
  [path applyTransform:CGAffineTransformMakeTranslation(tip.x, tip.y)];
  return path;
}

void Arrows(CGContextRef to, CGRect r, UIColor* color, CGFloat size) {
  const CGFloat in = r.size.width * 0.07, x = CGRectGetMidX(r), y = CGRectGetMidY(r);
  Fill(to, Arrow(CGPointMake(x, r.origin.y + in), size, 0), color);
  Fill(to, Arrow(CGPointMake(CGRectGetMaxX(r) - in, y), size, 1), color);
  Fill(to, Arrow(CGPointMake(x, CGRectGetMaxY(r) - in), size, 2), color);
  Fill(to, Arrow(CGPointMake(r.origin.x + in, y), size, 3), color);
}

void Bars(CGContextRef to, CGRect r, UIColor* color) {  // the menu's sign
  const CGFloat w = r.size.width * 0.4, h = MAX(1.5, r.size.height * 0.065);
  for (int i = -1; i <= 1; ++i) {
    Fill(to, Rounded(Around(CGRectGetMidX(r), CGRectGetMidY(r) + i * h * 2.3, w, h), h / 2), color);
  }
}

// The PlayStation's buttons have signs of these colors.
UIColor* SignOf(NSString* label, UIColor* other, bool on_light = false) {
  if (!Is("ps1") && !Is("ps2")) {
    return other;
  }
  NSDictionary* all = @{@"○" : Of(0xFF7C7C), @"✕" : Of(0x8FB2FF), @"△" : Of(0x5FD9B0), @"□" : Of(0xF29CD8)};
  if (on_light) {
    all = @{@"○" : Of(0xD0353F), @"✕" : Of(0x3560C8), @"△" : Of(0x14876A), @"□" : Of(0xC04A9C)};
  }
  return all[label] ?: other;
}

UIImage* Grain(bool brushed) {  // the surface of plastic, or of brushed metal
  static UIImage* made[2];
  UIImage* __strong& image = made[brushed];
  if (!image) {
    constexpr int kSide = 256;
    std::mt19937 dice(7);
    std::vector<uint8_t> pixels(kSide * kSide * 4);
    for (int y = 0; y < kSide; ++y) {
      const int row = int(dice() % 256);
      for (int x = 0; x < kSide; ++x) {
        const int value = brushed ? (row * 3 + int(dice() % 256)) / 4 : int(dice() % 256);
        const uint8_t alpha = uint8_t(abs(value - 128) / (brushed ? 7 : 11));
        uint8_t* p = &pixels[size_t(y * kSide + x) * 4];
        p[0] = p[1] = p[2] = value > 128 ? alpha : 0;
        p[3] = alpha;
      }
    }
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef to = CGBitmapContextCreate(pixels.data(), kSide, kSide, 8, kSide * 4, space, uint32_t(kCGImageAlphaPremultipliedLast));
    CGImageRef made_image = CGBitmapContextCreateImage(to);
    image = [UIImage imageWithCGImage:made_image scale:2 orientation:UIImageOrientationUp];
    CGImageRelease(made_image);
    CGContextRelease(to);
    CGColorSpaceRelease(space);
  }
  return image;
}

void Surface(CGRect all, bool brushed) {
  [[UIColor colorWithPatternImage:Grain(brushed)] setFill];
  UIRectFillUsingBlendMode(all, kCGBlendModeNormal);
}

// The middle row's names, under their keys.
bool LabelBelow(const Spot& spot) { return !spot.hidden && [spot.kind isEqualToString:@"pill"]; }

void Labels(const Plan& plan, const std::string& style, UIColor* color) {
  for (const Spot& spot : plan.spots) {
    if (LabelBelow(spot)) {
      const CGFloat size = MAX(8, 9.5 * plan.unit);
      Text(spot.label.uppercaseString, Face(style, size), color, CGPointMake(CGRectGetMidX(spot.frame), CGRectGetMaxY(spot.frame) + size * 0.8), 0.6);
    }
  }
}

CGFloat GlassRadius(const Plan& plan) { return MIN(22, plan.glass.size.height * 0.06); }

// Nothing of the controls is in `area`.
bool Clear(const Plan& plan, CGRect area) {
  return std::none_of(plan.spots.begin(), plan.spots.end(), [&](const Spot& spot) { return !spot.hidden && CGRectIntersectsRect(CGRectInset(spot.frame, -7, -7), area); });
}

bool LogoFits(const Plan& plan) { return plan.logo.y + 7 < plan.size.height; }

void Logo(const Plan& plan, const std::string& style, UIColor* color) {
  if (!LogoFits(plan)) {
    return;
  }
  Text(@"XENITH", Face(style, plan.upright ? 15 * plan.unit : 10), color, plan.logo, plan.upright ? 5 * plan.unit : 3);
}

// Around the screens.
UIBezierPath* GlassOf(const Plan& plan, CGFloat round = 1) {
  UIBezierPath* path = Rounded(plan.glass, GlassRadius(plan) * round);
  if (!CGRectIsNull(plan.glass2)) {
    [path appendPath:Rounded(plan.glass2, GlassRadius(plan) * round)];
  }
  return path;
}

UIBezierPath* WellOf(const Spot& spot, CGFloat more) {
  const CGRect r = CGRectInset(spot.frame, -more, -more);
  if ([spot.kind isEqualToString:@"pad"]) {
    return Cross(r, 0.36, r.size.width * 0.05);
  }
  if ([spot.kind isEqualToString:@"pill"] || [spot.kind isEqualToString:@"shoulder"] || [spot.kind isEqualToString:@"plate"]) {
    return Rounded(r, [spot.kind isEqualToString:@"pill"] ? 99 : 12);
  }
  return Oval(r);
}

std::vector<Spot> Seen(const Plan& plan) {
  std::vector<Spot> seen = plan.spots;
  std::erase_if(seen, [](const Spot& spot) { return spot.hidden || [spot.kind isEqualToString:@"other"]; });
  return seen;
}

void ClassicBody(const Pen& pen, const Plan& plan) {
  CGContextRef to = pen.to;
  const CGRect all = CGRectMake(0, 0, plan.size.width, plan.size.height);
  const Colors& c = pen.colors;
  Blend(to, nil, @[ Of(Shade(c.shell, 0.22)), Of(c.shell), Of(Shade(c.shell, -0.14)) ], CGPointZero, CGPointMake(all.size.width * 0.35, all.size.height));
  const bool panel = c.panel && plan.upright;
  if (panel) {
    Dent(to, Rounded(plan.deck, 26), Of(c.deck), 2);
  }
  Surface(all, false);
  const uint32_t ground = panel ? c.deck : c.shell;
  // Two lines beside the name.
  if (plan.upright && CGRectIsNull(plan.hinge)) {
    const CGFloat reach = 74 * plan.unit;
    const bool lines = !plan.loose || (LogoFits(plan) && Clear(plan, CGRectMake(0, plan.logo.y - 5, all.size.width, 11)));
    for (int side = -1; lines && side <= 1; side += 2) {
      for (int i = 0; i < 2; ++i) {
        const CGFloat wide = all.size.width / 2 - reach - 22;
        Fill(to, Rounded(CGRectMake(side < 0 ? 22 : all.size.width / 2 + reach, plan.logo.y - 4 + i * 5, wide, 2.5), 1.2), Of(i ? c.second : c.accent, 0.9));
      }
    }
    // A loudspeaker where nothing is, right of the middle keys.
    if (!Is("ps1") && !g_machine->desk && (!plan.loose || Clear(plan, CGRectMake(all.size.width - 68 * plan.unit, plan.size.height - 58 * plan.unit, 52 * plan.unit, 30 * plan.unit)))) {
      const CGFloat u = plan.unit, x = all.size.width - 22 * u, y = plan.size.height - 44 * u;
      for (int i = 0; i < 6; ++i) {
        const CGRect slot = CGRectMake(x - i * 8 * u - 3 * u, y - 12 * u, 3.4 * u, 26 * u);
        Dent(to, Rounded(slot, 2), Of(Shade(ground, -0.6)), 1);
      }
    }
  }
  Dent(to, GlassOf(plan), Of(0x0E0E11), 2.5);
  for (const Spot& spot : Seen(plan)) {
    const bool round = [spot.kind isEqualToString:@"round"];
    if (round || [spot.kind isEqualToString:@"stick"]) {
      const CGRect ring = CGRectInset(spot.frame, -6, -6);
      Blend(to, Oval(ring), @[ Of(Shade(ground, -0.25)), Of(Shade(ground, 0.2)) ], ring.origin, CGPointMake(ring.origin.x, CGRectGetMaxY(ring)));
    }
    Dent(to, WellOf(spot, 2.5), Of(Shade(ground, -0.55)), 2);
  }
  UIColor* ink = Of(c.ink);
  Labels(plan, pen.style, panel || Light(c.shell) < 0.35 ? Of(Shade(c.ink, 0.15)) : ink);
  Shadowed(to, CGSizeMake(0, 1), 0, [UIColor colorWithWhite:1 alpha:Light(ground) > 0.5 ? 0.6 : 0.12], ^{ Logo(plan, pen.style, ink); });
}

void NeonBody(const Pen& pen, const Plan& plan) {
  CGContextRef to = pen.to;
  const CGRect all = CGRectMake(0, 0, plan.size.width, plan.size.height);
  UIColor *accent = Of(pen.colors.accent), *second = Of(pen.colors.second);
  Fill(to, [UIBezierPath bezierPathWithRect:all], Of(0x050508));
  Glow(to, CGPointMake(0, all.size.height), all.size.height * 0.55, [accent colorWithAlphaComponent:0.30]);
  Glow(to, CGPointMake(all.size.width, all.size.height * (plan.upright ? 0.62 : 0.1)), all.size.height * 0.45, [second colorWithAlphaComponent:0.22]);
  UIBezierPath* grid = [UIBezierPath bezierPath];
  for (CGFloat x = 11; x < all.size.width; x += 22) {
    [grid moveToPoint:CGPointMake(x, 0)];
    [grid addLineToPoint:CGPointMake(x, all.size.height)];
  }
  for (CGFloat y = 11; y < all.size.height; y += 22) {
    [grid moveToPoint:CGPointMake(0, y)];
    [grid addLineToPoint:CGPointMake(all.size.width, y)];
  }
  Line(to, grid, [UIColor colorWithWhite:1 alpha:0.028], 1);
  UIBezierPath* glass = GlassOf(plan);
  Shadowed(to, CGSizeZero, 16, accent, ^{ Line(to, glass, accent, 2); });
  Fill(to, glass, Of(0x030305));
  Line(to, glass, [UIColor colorWithWhite:1 alpha:0.55], 0.7);
  for (const Spot& spot : Seen(plan)) {
    if ([spot.kind isEqualToString:@"stick"]) {
      Shadowed(to, CGSizeZero, 8, second, ^{ Line(to, Oval(spot.frame), [second colorWithAlphaComponent:0.7], 1.2); });
    }
  }
  Labels(plan, pen.style, [UIColor colorWithWhite:1 alpha:0.55]);
  Shadowed(to, CGSizeZero, 12, accent, ^{ Logo(plan, pen.style, [UIColor colorWithWhite:1 alpha:0.95]); });
}

void ClearBody(const Pen& pen, const Plan& plan) {
  CGContextRef to = pen.to;
  const CGRect all = CGRectMake(0, 0, plan.size.width, plan.size.height);
  const uint32_t tint = Light(pen.colors.shell) > 0.6 || Light(pen.colors.shell) < 0.2 ? pen.colors.accent : pen.colors.shell;
  // The board: always the same one for a size.
  Fill(to, [UIBezierPath bezierPathWithRect:all], Of(0x12241C));
  std::mt19937 dice(uint32_t(g_machine->achievements) * 97 + 5);
  const auto pick = [&](int most) { return CGFloat(dice() % uint32_t(MAX(1, most))); };
  for (int i = 0; i < int(all.size.width * all.size.height / 5200); ++i) {
    CGFloat x = std::floor(pick(int(all.size.width)) / 8) * 8, y = std::floor(pick(int(all.size.height)) / 8) * 8;
    UIBezierPath* trace = [UIBezierPath bezierPath];
    const int lanes = 1 + int(dice() % 4);
    const CGFloat run = 30 + pick(90), slant = (dice() % 2 ? 1 : -1) * (8 + pick(26)), on = 20 + pick(80);
    for (int lane = 0; lane < lanes; ++lane) {
      const CGFloat o = lane * 5;
      [trace moveToPoint:CGPointMake(x + o, y)];
      [trace addLineToPoint:CGPointMake(x + o, y + run - (slant > 0 ? o : -o) * 0.4)];
      [trace addLineToPoint:CGPointMake(x + o + slant, y + run + fabs(slant) - (slant > 0 ? o : -o) * 0.4)];
      [trace addLineToPoint:CGPointMake(x + o + slant, y + run + fabs(slant) + on)];
    }
    Line(to, trace, Of(dice() % 3 ? 0x4F8F6B : 0xC9A24B, 0.6), 1.5);
    Fill(to, Oval(Around(x, y, 5.5, 5.5)), Of(0xD9B45A, 0.9));
  }
  for (int i = 0; i < int(all.size.width * all.size.height / 42000) + 2; ++i) {
    const CGRect chip = CGRectMake(pick(int(all.size.width) - 60), pick(int(all.size.height) - 60), 44 + pick(44), 34 + pick(34));
    for (CGFloat x = chip.origin.x + 5; x < CGRectGetMaxX(chip) - 4; x += 7) {
      Fill(to, [UIBezierPath bezierPathWithRect:CGRectMake(x, chip.origin.y - 4, 3, chip.size.height + 8)], Of(0xB9BEC4));
    }
    Fill(to, Rounded(chip, 3), Of(0x17181B));
    Text([NSString stringWithFormat:@"XN-%03d", int(dice() % 900) + 100], [UIFont monospacedSystemFontOfSize:7 weight:UIFontWeightRegular],
         [UIColor colorWithWhite:1 alpha:0.5], CGPointMake(CGRectGetMidX(chip), CGRectGetMidY(chip)));
  }
  // The plastic over it.
  Blend(to, nil, @[ Of(Shade(tint, 0.25), 0.62), Of(tint, 0.66), Of(Shade(tint, -0.35), 0.8) ], CGPointZero, CGPointMake(all.size.width * 0.3, all.size.height));
  UIBezierPath* shine = [UIBezierPath bezierPath];
  [shine moveToPoint:CGPointMake(all.size.width * 0.1, 0)];
  [shine addLineToPoint:CGPointMake(all.size.width * 0.42, 0)];
  [shine addLineToPoint:CGPointMake(0, all.size.height * 0.62)];
  [shine addLineToPoint:CGPointMake(0, all.size.height * 0.16)];
  [shine closePath];
  Fill(to, shine, [UIColor colorWithWhite:1 alpha:0.08]);
  UIBezierPath* rim = Rounded(CGRectInset(all, 5, 5), 48);
  Line(to, rim, [UIColor colorWithWhite:1 alpha:0.22], 1.5);
  Dent(to, GlassOf(plan), Of(0x08090B), 2);
  for (const Spot& spot : Seen(plan)) {
    UIBezierPath* ring = WellOf(spot, 6);
    Fill(to, ring, [UIColor colorWithWhite:0 alpha:0.28]);
    Line(to, ring, [UIColor colorWithWhite:1 alpha:0.3], 1);
  }
  Shadowed(to, CGSizeMake(0, 1), 2, [UIColor colorWithWhite:0 alpha:0.7], ^{
    Labels(plan, pen.style, [UIColor colorWithWhite:1 alpha:0.9]);
    Logo(plan, pen.style, UIColor.whiteColor);
  });
}

void MetalBody(const Pen& pen, const Plan& plan) {
  CGContextRef to = pen.to;
  const CGRect all = CGRectMake(0, 0, plan.size.width, plan.size.height);
  const bool dark = Light(pen.colors.shell) < 0.35;
  NSArray* tones = dark ? @[ Of(0x4A4C52), Of(0x2B2C31), Of(0x3D3F45), Of(0x212226) ] : @[ Of(0xDCDEE3), Of(0xA8ABB3), Of(0xCBCED4), Of(0x8E9199) ];
  Blend(to, nil, tones, CGPointZero, CGPointMake(all.size.width, all.size.height));
  Surface(all, true);
  Surface(all, true);
  if (plan.upright) {  // a line of the console's color across the case
    const CGRect line = CGRectMake(0, CGRectGetMaxY(plan.glass) + 3, all.size.width, 2.5);
    Fill(to, [UIBezierPath bezierPathWithRect:line], Of(pen.colors.accent));
    Fill(to, [UIBezierPath bezierPathWithRect:CGRectOffset(line, 0, 2.5)], [UIColor colorWithWhite:1 alpha:dark ? 0.12 : 0.5]);
  }
  for (const CGPoint at : {CGPointMake(0, 0), CGPointMake(1, 0), CGPointMake(0, 1), CGPointMake(1, 1)}) {  // screws
    const CGFloat in = plan.upright ? 18 : 14;
    const CGPoint p = CGPointMake(at.x ? all.size.width - in : in, at.y ? all.size.height - in : in);
    Dent(to, Oval(Around(p.x, p.y, 11, 11)), Of(dark ? 0x55575D : 0xB5B8BF), 1);
    UIBezierPath* slot = [UIBezierPath bezierPathWithRect:CGRectMake(-4, -0.8, 8, 1.6)];
    [slot applyTransform:CGAffineTransformMakeRotation(0.6 + at.x * 1.1 + at.y * 2)];
    [slot applyTransform:CGAffineTransformMakeTranslation(p.x, p.y)];
    Fill(to, slot, [UIColor colorWithWhite:0 alpha:0.65]);
  }
  Dent(to, GlassOf(plan, 0.6), Of(0x0B0B0D), 2.5);
  for (const Spot& spot : Seen(plan)) {
    Dent(to, WellOf(spot, 3), Of(dark ? 0x17181B : 0x5E6168), 2);
  }
  UIColor* cut = dark ? [UIColor colorWithWhite:0.86 alpha:1] : Of(0x33353A);
  Labels(plan, pen.style, cut);
  Shadowed(to, CGSizeMake(0, 1), 0, [UIColor colorWithWhite:1 alpha:dark ? 0.1 : 0.7], ^{ Logo(plan, pen.style, cut); });
}

void SunsetBody(const Pen& pen, const Plan& plan) {
  CGContextRef to = pen.to;
  const CGFloat w = plan.size.width, h = plan.size.height;
  const CGFloat stops[] = {0, 0.42, 0.72, 1};
  const CGFloat horizon = plan.upright ? CGRectGetMaxY(plan.glass) + (h - CGRectGetMaxY(plan.glass)) * 0.46 : h * 0.62;
  Blend(to, [UIBezierPath bezierPathWithRect:CGRectMake(0, 0, w, horizon)], @[ Of(0x140A33), Of(0x4A1272), Of(0xD42C7E), Of(0xFF9A4A) ],
        CGPointZero, CGPointMake(0, horizon), stops);
  std::mt19937 dice(uint32_t(g_machine->achievements) + 3);
  for (int i = 0; i < 90; ++i) {
    const CGFloat size = 0.8 + (dice() % 12) / 10.0;
    Fill(to, Oval(CGRectMake(dice() % uint32_t(w), dice() % uint32_t(horizon * 0.6), size, size)), [UIColor colorWithWhite:1 alpha:0.2 + (dice() % 60) / 100.0]);
  }
  // The sun, cut by lines that grow downward.
  const CGFloat radius = plan.upright ? w * 0.34 : h * 0.42;
  const CGRect sun = Around(w / 2, horizon - radius * 0.35, 2 * radius, 2 * radius);
  CGContextSaveGState(to);
  CGContextClipToRect(to, CGRectMake(0, 0, w, horizon));
  Glow(to, CGPointMake(w / 2, CGRectGetMidY(sun)), radius * 1.7, Of(0xFF7A5C, 0.5));
  Blend(to, Oval(sun), @[ Of(0xFFE36B), Of(0xFF8A3C), Of(0xFF3D8B) ], sun.origin, CGPointMake(sun.origin.x, horizon));
  for (int i = 0; i < 6; ++i) {
    const CGFloat y = CGRectGetMidY(sun) - radius * 0.25 + i * radius * 0.17;
    Fill(to, [UIBezierPath bezierPathWithRect:CGRectMake(0, y, w, 1.5 + i * 1.3)], Of(0xC92F80, 0.85));
  }
  // Hills in two rows.
  for (int row = 0; row < 2; ++row) {
    UIBezierPath* hill = [UIBezierPath bezierPath];
    [hill moveToPoint:CGPointMake(-10, horizon)];
    for (CGFloat x = -10; x <= w + 30; x += 30) {
      const CGFloat away = fabs(x - w / 2) / (w / 2);
      [hill addLineToPoint:CGPointMake(x, horizon - (6 + (dice() % 22)) * (0.4 + away * 1.6) * (row ? 0.7 : 1.3))];
    }
    [hill addLineToPoint:CGPointMake(w + 30, horizon)];
    [hill closePath];
    Fill(to, hill, Of(row ? 0x1B0B3B : 0x4B1770));
  }
  CGContextRestoreGState(to);
  // The floor.
  const CGRect floor = CGRectMake(0, horizon, w, h - horizon);
  Blend(to, [UIBezierPath bezierPathWithRect:floor], @[ Of(0x2A0C55), Of(0x0C0522) ], floor.origin, CGPointMake(0, h));
  CGContextSaveGState(to);
  CGContextClipToRect(to, floor);
  UIBezierPath* grid = [UIBezierPath bezierPath];
  for (int i = -16; i <= 16; ++i) {
    [grid moveToPoint:CGPointMake(w / 2 + i * w * 0.045, horizon)];
    [grid addLineToPoint:CGPointMake(w / 2 + i * w * 0.24, h)];
  }
  for (int i = 0; i < 12; ++i) {
    const CGFloat y = horizon + floor.size.height * std::pow(i / 11.0, 2.1);
    [grid moveToPoint:CGPointMake(0, y)];
    [grid addLineToPoint:CGPointMake(w, y)];
  }
  Shadowed(to, CGSizeZero, 6, Of(0xFF3DB8), ^{ Line(to, grid, Of(0xFF4FC3, 0.6), 1); });
  CGContextRestoreGState(to);
  UIBezierPath* glass = GlassOf(plan);
  Shadowed(to, CGSizeZero, 14, Of(0xFF4FC3, 0.9), ^{ Fill(to, glass, Of(0x0B0618)); });
  Blend(to, [UIBezierPath bezierPathWithCGPath:CGPathCreateCopyByStrokingPath(glass.CGPath, nullptr, 2, kCGLineCapButt, kCGLineJoinRound, 1)],
        @[ Of(0x4FE3FF), Of(0xFF4FC3) ], plan.glass.origin, CGPointMake(CGRectGetMaxX(plan.glass), CGRectGetMaxY(plan.glass)));
  for (const Spot& spot : Seen(plan)) {
    if ([spot.kind isEqualToString:@"stick"]) {
      Fill(to, Oval(spot.frame), [UIColor colorWithWhite:0 alpha:0.35]);
      Line(to, Oval(spot.frame), Of(0x4FE3FF, 0.8), 1.5);
    }
  }
  Shadowed(to, CGSizeMake(0, 1), 3, Of(0x14062E), ^{
    Labels(plan, pen.style, [UIColor colorWithWhite:1 alpha:0.9]);
    Logo(plan, pen.style, UIColor.whiteColor);
  });
}

// A small landscape in the console's colors. It is drawn small and then enlarged, see DrawnPicture.
void PixelBody(const Pen& pen, const Plan& plan) {
  CGContextRef to = pen.to;
  const CGFloat w = plan.size.width, h = plan.size.height, p = 4;
  const Colors& c = pen.colors;
  const uint32_t sky = Light(c.shell) > 0.6 ? Shade(c.accent, 0.25) : c.shell;
  const auto box = [&](CGFloat x, CGFloat y, CGFloat wide, CGFloat tall, uint32_t color) {
    Fill(to, [UIBezierPath bezierPathWithRect:CGRectMake(std::floor(x / p) * p, std::floor(y / p) * p, std::ceil(wide / p) * p, std::ceil(tall / p) * p)], Of(color));
  };
  const int bands = 6;
  for (int i = 0; i < bands; ++i) {
    box(0, h * i / bands, w, h / bands + p, Shade(sky, -0.5 + i * 0.09));
  }
  std::mt19937 dice(uint32_t(g_machine->achievements) * 31 + 1);
  for (int i = 0; i < 60; ++i) {
    box(dice() % uint32_t(w), dice() % uint32_t(h * 0.7), p, p, Shade(sky, 0.35));
  }
  const CGFloat ground = h - (plan.upright ? 84 * plan.unit : 58);
  for (int i = 0; i < 4; ++i) {  // clouds
    const CGFloat x = dice() % uint32_t(w), y = (plan.upright ? CGRectGetMaxY(plan.glass) : 0) + 20 + dice() % uint32_t(MAX(30, (ground - CGRectGetMaxY(plan.glass)) * 0.6 + 40));
    box(x, y, 56, 12, Shade(sky, 0.18));
    box(x + 12, y - 8, 32, 8, Shade(sky, 0.18));
  }
  for (CGFloat x = 0; x < w; x += p * 2) {  // hills
    const CGFloat tall = 46 + 26 * std::sin(x / 47) + 14 * std::sin(x / 19 + 2);
    box(x, ground - tall, p * 2, tall, Shade(sky, -0.62));
  }
  for (CGFloat y = ground, row = 0; y < h; y += 16, ++row) {  // bricks
    for (CGFloat x = -16 * (int(row) % 2); x < w; x += 32) {
      box(x, y, 32, 16, Shade(c.second, -0.55));
      box(x + p, y + p, 28, 12, Shade(c.second, -0.3));
      box(x + p, y + p, 28, p, Shade(c.second, -0.08));
    }
  }
  box(0, ground - p, w, p * 2, Shade(c.accent, 0.1));
  for (const CGRect g : {plan.glass, plan.glass2}) {
    if (!CGRectIsNull(g)) {
      box(g.origin.x - p, g.origin.y - p, g.size.width + 2 * p, g.size.height + 2 * p, 0x000000);
      box(g.origin.x, g.origin.y, g.size.width, g.size.height, 0x15151B);
    }
  }
  for (const Spot& spot : Seen(plan)) {
    if ([spot.kind isEqualToString:@"stick"]) {
      Fill(to, Oval(spot.frame), Of(0x000000));
      Fill(to, Oval(CGRectInset(spot.frame, p, p)), Of(0x2A2A36));
    }
  }
  if (!LogoFits(plan)) {
    return;
  }
  Text(@"XENITH", Face("pixel", plan.upright ? 20 * plan.unit : 12), UIColor.blackColor, CGPointMake(plan.logo.x + p / 2, plan.logo.y + p / 2), 4);
  Text(@"XENITH", Face("pixel", plan.upright ? 20 * plan.unit : 12), Of(Shade(c.accent, 0.35)), plan.logo, 4);
}

// ---- "Original": each console's own shape, with our name on it ---

void Turned(CGContextRef to, CGPoint middle, CGFloat by, void (^draw)(void)) {  // drawn around 0, 0
  CGContextSaveGState(to);
  CGContextTranslateCTM(to, middle.x, middle.y);
  CGContextRotateCTM(to, by);
  draw();
  CGContextRestoreGState(to);
}

UIFont* Slim(CGFloat size, bool slanted = false) {
  UIFont* font = [UIFont systemFontOfSize:size weight:UIFontWeightHeavy];
  UIFontDescriptor* turned = slanted ? [font.fontDescriptor fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitItalic | UIFontDescriptorTraitBold] : nil;
  return turned ? [UIFont fontWithDescriptor:turned size:size] : font;
}

// A raised or sunken area of the case itself.
void Raised(CGContextRef to, UIBezierPath* path, uint32_t color, bool sunken) {
  const CGRect r = path.bounds;
  Shadowed(to, CGSizeMake(0, sunken ? 1 : 1.5), sunken ? 0.5 : 3, [UIColor colorWithWhite:sunken ? 1 : 0 alpha:sunken ? 0.35 : 0.35], ^{
    Blend(to, path, sunken ? @[ Of(Shade(color, -0.14)), Of(Shade(color, 0.05)) ] : @[ Of(Shade(color, 0.12)), Of(Shade(color, -0.08)) ], r.origin,
          CGPointMake(r.origin.x, CGRectGetMaxY(r)));
  });
}

// Around two or more keys in a row.
UIBezierPath* Capsule(CGPoint a, CGPoint b, CGFloat width) {
  CGMutablePathRef line = CGPathCreateMutable();
  CGPathMoveToPoint(line, nullptr, a.x, a.y);
  CGPathAddLineToPoint(line, nullptr, b.x, b.y);
  CGPathRef thick = CGPathCreateCopyByStrokingPath(line, nullptr, width, kCGLineCapRound, kCGLineJoinRound, 1);
  UIBezierPath* path = [UIBezierPath bezierPathWithCGPath:thick];
  CGPathRelease(thick);
  CGPathRelease(line);
  return path;
}

void Holes(CGContextRef to, CGPoint middle, int across, int down, CGFloat apart, CGFloat size, uint32_t ground, bool round) {
  for (int y = 0; y < down; ++y) {
    for (int x = 0; x < across; ++x) {
      const CGFloat dx = (x - (across - 1) / 2.0 + (round && y % 2 ? 0.5 : 0)) * apart, dy = (y - (down - 1) / 2.0) * apart;
      if (round && std::hypot(dx, dy) > apart * down * 0.52) {
        continue;
      }
      Dent(to, Oval(Around(middle.x + dx, middle.y + dy, size, size)), Of(Shade(ground, -0.75)), 0.8);
    }
  }
}

void OriginalBody(const Pen& pen, const Plan& plan) {
  CGContextRef to = pen.to;
  const Colors& c = pen.colors;
  const CGFloat w = plan.size.width, h = plan.size.height, u = plan.unit;
  const CGRect all = CGRectMake(0, 0, w, h);
  const std::vector<Spot> spots = Seen(plan);
  const bool folded = !CGRectIsNull(plan.hinge), dark = Light(c.shell) < 0.4;
  const Spot *pad = nullptr, *left = nullptr, *right = nullptr;
  std::vector<Spot> keys, pills;
  for (const Spot& spot : spots) {
    if ([spot.kind isEqualToString:@"pad"]) {
      pad = &spot;
    } else if ([spot.kind isEqualToString:@"stick"]) {
      ([spot.input isEqualToString:@"right"] ? right : left) = &spot;
    } else if ([spot.kind isEqualToString:@"round"]) {
      keys.push_back(spot);
    } else if ([spot.kind isEqualToString:@"pill"] || [spot.kind isEqualToString:@"slant"]) {
      pills.push_back(spot);
    }
  }
  const auto mid = [](CGRect r) { return CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)); };
  CGRect cluster = CGRectNull, row = CGRectNull;
  for (const Spot& key : keys) {
    cluster = CGRectUnion(cluster, key.frame);
  }
  for (const Spot& pill : pills) {
    row = CGRectUnion(row, pill.frame);
  }
  const CGRect dpad = pad ? pad->frame : CGRectNull;
  const CGFloat radius = MAX(cluster.size.width, cluster.size.height) / 2;

  Fill(to, [UIBezierPath bezierPathWithRect:all], Of(0x060607));
  UIBezierPath* shell = Is("gb") && plan.upright ? [UIBezierPath bezierPathWithRoundedRect:all byRoundingCorners:UIRectCornerBottomRight cornerRadii:CGSizeMake(92 * u, 92 * u)]
                                                 : Rounded(all, 34);
  Blend(to, shell, @[ Of(Shade(c.shell, 0.12)), Of(c.shell), Of(Shade(c.shell, -0.1)) ], CGPointZero, CGPointMake(w * 0.25, h));
  if (folded) {  // two halves
    const CGRect bar = plan.hinge;
    Blend(to, [UIBezierPath bezierPathWithRect:CGRectMake(0, bar.origin.y - 14, w, 14)], @[ Of(0, 0), Of(0, 0.35) ], CGPointMake(0, bar.origin.y - 14), bar.origin);
    Blend(to, Rounded(CGRectInset(bar, 2, 0), 9), @[ Of(Shade(c.shell, -0.25)), Of(Shade(c.shell, 0.3)), Of(Shade(c.shell, -0.05)), Of(Shade(c.shell, -0.4)) ],
          bar.origin, CGPointMake(0, CGRectGetMaxY(bar)));
    for (const CGFloat x : {w * 0.02 + 124 * u / 0.86, w - w * 0.02 - 124 * u / 0.86}) {
      Fill(to, [UIBezierPath bezierPathWithRect:CGRectMake(x, bar.origin.y, 1.2, bar.size.height)], [UIColor colorWithWhite:0 alpha:0.35]);
    }
  } else if (Is("gba") && plan.upright) {
    const CGRect bar = CGRectMake(0, plan.logo.y - 15 * u, w, 30 * u);
    Blend(to, [UIBezierPath bezierPathWithRect:bar], @[ Of(Shade(c.shell, -0.35)), Of(Shade(c.shell, 0.35)), Of(c.shell), Of(Shade(c.shell, -0.45)) ], bar.origin,
          CGPointMake(0, CGRectGetMaxY(bar)));
    for (const CGFloat x : {w * 0.12, w * 0.24, w * 0.76, w * 0.88}) {
      Fill(to, [UIBezierPath bezierPathWithRect:CGRectMake(x, bar.origin.y, 1.2, bar.size.height)], [UIColor colorWithWhite:0 alpha:0.4]);
    }
  }
  if (Is("nes") && plan.upright) {
    Dent(to, Rounded(plan.deck, 22), Of(c.deck), 1.5);
    CGContextSaveGState(to);
    CGContextAddPath(to, Rounded(plan.deck, 22).CGPath);
    CGContextClip(to);
    for (CGFloat y = plan.deck.origin.y + 6 * u; y < CGRectGetMaxY(plan.deck); y += 38 * u) {  // the bars between the keys
      Fill(to, Rounded(CGRectMake(w / 2 - 50 * u, y, 100 * u, 29 * u), 4), Of(0x2C2C30));
    }
    CGContextRestoreGState(to);
  }
  if (Is("pce") && plan.upright) {  // a dark plate with a tab cut out for the name
    const CGRect d = plan.deck;
    const CGFloat in = 74 * u, deep = plan.logo.y + 13 * u - d.origin.y, r = 20;
    UIBezierPath* plate = [UIBezierPath bezierPath];
    [plate moveToPoint:CGPointMake(d.origin.x, CGRectGetMaxY(d) - r)];
    [plate addLineToPoint:CGPointMake(d.origin.x, d.origin.y + r)];
    [plate addQuadCurveToPoint:CGPointMake(d.origin.x + r, d.origin.y) controlPoint:d.origin];
    [plate addLineToPoint:CGPointMake(w / 2 - in - 14, d.origin.y)];
    [plate addQuadCurveToPoint:CGPointMake(w / 2 - in, d.origin.y + deep) controlPoint:CGPointMake(w / 2 - in, d.origin.y)];
    [plate addLineToPoint:CGPointMake(w / 2 + in, d.origin.y + deep)];
    [plate addQuadCurveToPoint:CGPointMake(w / 2 + in + 14, d.origin.y) controlPoint:CGPointMake(w / 2 + in, d.origin.y)];
    [plate addLineToPoint:CGPointMake(CGRectGetMaxX(d) - r, d.origin.y)];
    [plate addQuadCurveToPoint:CGPointMake(CGRectGetMaxX(d), d.origin.y + r) controlPoint:CGPointMake(CGRectGetMaxX(d), d.origin.y)];
    [plate addLineToPoint:CGPointMake(CGRectGetMaxX(d), CGRectGetMaxY(d) - r)];
    [plate addQuadCurveToPoint:CGPointMake(CGRectGetMaxX(d) - r, CGRectGetMaxY(d)) controlPoint:CGPointMake(CGRectGetMaxX(d), CGRectGetMaxY(d))];
    [plate addLineToPoint:CGPointMake(d.origin.x + r, CGRectGetMaxY(d))];
    [plate addQuadCurveToPoint:CGPointMake(d.origin.x, CGRectGetMaxY(d) - r) controlPoint:CGPointMake(d.origin.x, CGRectGetMaxY(d))];
    [plate closePath];
    Dent(to, plate, Of(c.deck), 1.5);
  }
  const uint32_t ground = (Is("nes") || Is("pce")) && plan.upright ? c.deck : c.shell;
  Surface(all, false);
  Line(to, Rounded(CGRectInset(all, 1.5, 1.5), 34), [UIColor colorWithWhite:1 alpha:dark ? 0.12 : 0.45], 1.5);

  // Around the screen.
  if (Is("gb")) {
    const CGFloat r = MIN(16, plan.glass.size.height * 0.05), big = plan.upright ? 46 * u : 28;
    const CGRect g = plan.glass;
    UIBezierPath* frame = [UIBezierPath bezierPath];
    [frame addArcWithCenter:CGPointMake(g.origin.x + r, g.origin.y + r) radius:r startAngle:M_PI endAngle:1.5 * M_PI clockwise:YES];
    [frame addArcWithCenter:CGPointMake(CGRectGetMaxX(g) - r, g.origin.y + r) radius:r startAngle:1.5 * M_PI endAngle:0 clockwise:YES];
    [frame addArcWithCenter:CGPointMake(CGRectGetMaxX(g) - big, CGRectGetMaxY(g) - big) radius:big startAngle:0 endAngle:M_PI_2 clockwise:YES];
    [frame addArcWithCenter:CGPointMake(g.origin.x + r, CGRectGetMaxY(g) - r) radius:r startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
    [frame closePath];
    Dent(to, frame, Of(c.deck), 2);
    if (plan.upright) {
      const CGFloat y = (g.origin.y + plan.screen.origin.y) / 2;
      NSString* words = @"PORTABLE GAMES WITH STEREO SOUND";
      UIFont* font = [UIFont systemFontOfSize:7.5 * u weight:UIFontWeightMedium];
      const CGFloat wide = [words sizeWithAttributes:@{NSFontAttributeName : font, NSKernAttributeName : @0.4}].width / 2 + 8;
      for (int i = 0; i < 2; ++i) {
        Fill(to, [UIBezierPath bezierPathWithRect:CGRectMake(g.origin.x + 16, y - 3 + i * 4.5, w / 2 - wide - g.origin.x - 16, 1.8)], Of(i ? 0x2B2F86 : 0x8A2A5C));
        Fill(to, [UIBezierPath bezierPathWithRect:CGRectMake(w / 2 + wide, y - 3 + i * 4.5, w / 2 - wide - g.origin.x - 16, 1.8)], Of(i ? 0x2B2F86 : 0x8A2A5C));
      }
      Text(words, font, Of(0xB9BAC6), CGPointMake(w / 2, y), 0.4);
      const CGFloat x = (g.origin.x + plan.screen.origin.x) / 2, at = plan.screen.origin.y + plan.screen.size.height * 0.36;
      Glow(to, CGPointMake(x, at), 11, Of(0xFF3A2E, 0.7));
      Fill(to, Oval(Around(x, at, 7, 7)), Of(0xFF4A3A));
    }
    Dent(to, [UIBezierPath bezierPathWithRect:CGRectInset(plan.screen, -3, -3)], Of(0x15161B), 1.5);
  } else {
    if (Is("snes") || Is("pce") || Is("nds")) {  // a light rim
      UIBezierPath* rim = Rounded(CGRectInset(plan.glass, -3, -3), GlassRadius(plan) * 0.7 + 3);
      Raised(to, rim, Shade(c.shell, 0.2), false);
    }
    Dent(to, GlassOf(plan, Is("snes") || Is("nds") || Is("3ds") || Is("pce") ? 0.5 : 1.2), Of(0x09090B), 2.5);
  }

  // Under the pad.
  if (pad) {
    const CGPoint m = mid(dpad);
    const CGFloat s = dpad.size.width;
    if (Is("nes")) {
      Fill(to, Cross(CGRectInset(dpad, -6, -6), 0.42, 5), Of(0xE6E4DE));
      Fill(to, Cross(CGRectInset(dpad, -2, -2), 0.37, 4), Of(0x0F0F11));
    } else if (Is("ms")) {
      const CGRect box = CGRectInset(dpad, -5, -5);
      Line(to, Rounded(CGRectInset(box, -5, -5), 5), Of(c.accent), 1.6);
      Raised(to, Rounded(box, 5), c.deck, false);
      for (const CGPoint corner : {CGPointMake(-1, -1), CGPointMake(1, -1), CGPointMake(-1, 1), CGPointMake(1, 1)}) {
        UIBezierPath* cut = [UIBezierPath bezierPath];
        [cut moveToPoint:CGPointMake(m.x + corner.x * s * 0.3, m.y + corner.y * s * 0.3)];
        [cut addLineToPoint:CGPointMake(m.x + corner.x * box.size.width * 0.49, m.y + corner.y * box.size.width * 0.49)];
        Line(to, cut, Of(0x15161A, 0.7), 1.6);
      }
      Dent(to, Rounded(CGRectInset(dpad, s * 0.06, s * 0.06), s * 0.2), Of(0x0E0E10), 2);
    } else if (Is("arcade") || Is("a26")) {
      Raised(to, Oval(CGRectInset(dpad, -4, -4)), 0x2E2E32, false);
      Dent(to, Oval(CGRectInset(dpad, s * 0.12, s * 0.12)), Of(0x111113), 3);
    } else if (Is("ps1")) {
      for (const CGRect& r : {dpad, cluster}) {
        if (!CGRectIsNull(r)) {
          Raised(to, Oval(CGRectInset(r, -14 * u, -14 * u)), c.shell, false);
          Raised(to, Oval(CGRectInset(r, -5 * u, -5 * u)), c.shell, true);
        }
      }
    } else {
      if (Is("pce")) {
        CGContextSetLineCap(to, kCGLineCapRound);
        Line(to, [UIBezierPath bezierPathWithArcCenter:m radius:s / 2 + 9 * u startAngle:-2.6 endAngle:1.4 clockwise:YES], Of(c.accent), 2.6);
        Line(to, Oval(CGRectInset(dpad, -3, -3)), Of(0xE4E3DF), 2.5);
      }
      const bool dish = Is("md") || Is("saturn") || Is("ngp") || Is("gg") || Is("pce") || Is("xbox360") || Is("cloud");
      Raised(to, Oval(CGRectInset(dpad, dish ? -2 : -9 * u, dish ? -2 : -9 * u)), Is("snes") ? Shade(ground, 0.4) : ground, true);
      if (!dish) {
        Dent(to, WellOf(*pad, 2.5), Of(Shade(ground, -0.6)), 1.5);
      }
    }
  }

  // Under the round keys.
  if (Is("snes") && keys.size() == 4) {
    Raised(to, Oval(Around(CGRectGetMidX(cluster), CGRectGetMidY(cluster), 2 * radius + 20 * u, 2 * radius + 20 * u)), c.deck, true);
    Raised(to, Capsule(mid(keys[3].frame), mid(keys[2].frame), keys[0].frame.size.width + 7 * u), 0xDAD9DF, true);
    Raised(to, Capsule(mid(keys[1].frame), mid(keys[0].frame), keys[0].frame.size.width + 7 * u), 0xDAD9DF, true);
  } else if ((Is("gb") || Is("gba") || Is("gg")) && keys.size() == 2) {
    Raised(to, Capsule(mid(keys[0].frame), mid(keys[1].frame), keys[0].frame.size.width + 18 * u), Shade(c.shell, 0.05), true);
  } else if (Is("md") && !keys.empty()) {
    const CGPoint m = mid(cluster);
    CGContextSaveGState(to);
    CGContextClipToRect(to, all);
    Raised(to, Oval(Around(m.x, m.y, 2 * radius + 34 * u, 2 * radius + 34 * u)), 0x101012, true);
    Line(to, Oval(Around(m.x, m.y, 2 * radius + 34 * u, 2 * radius + 34 * u)), Of(c.accent, 0.85), 1.4);
    CGContextRestoreGState(to);
  } else if (Is("pce") && keys.size() == 6) {
    Fill(to, Capsule(mid(keys[4].frame), mid(keys[5].frame), keys[4].frame.size.width + 9 * u), Of(c.accent));
  }
  for (const Spot& key : keys) {
    const CGRect r = key.frame;
    if (Is("nes")) {
      Raised(to, Rounded(CGRectInset(r, -4.5 * u, -4.5 * u), 7), 0xDEDCD6, false);
    } else if (Is("ms")) {
      const CGRect box = CGRectInset(r, -4 * u, -4 * u);
      Raised(to, Rounded(box, 3), c.deck, false);
      const CGRect head = CGRectMake(box.origin.x, box.origin.y - 17 * u, box.size.width, 14 * u);
      Fill(to, [UIBezierPath bezierPathWithRect:head], Of(c.accent));
      Text(key.label, Slim(10 * u), UIColor.whiteColor, mid(head));
    } else if (Is("arcade")) {
      const uint32_t rim = c.keys[size_t(MIN(key.color, 5))];
      Raised(to, Oval(CGRectInset(r, -3.5 * u, -3.5 * u)), rim, false);
    }
    if (!Is("arcade")) {
      Dent(to, Oval(CGRectInset(r, -2, -2)), Of(Shade(ground, -0.6)), 1.5);
    }
  }
  // Letters on the case.
  UIColor* ink = Of(c.ink);
  if (Is("nes")) {
    for (const Spot& key : keys) {
      Text(key.label, Slim(17 * u), ink, CGPointMake(CGRectGetMaxX(key.frame) - 8 * u, key.frame.origin.y - 17 * u));
    }
    if (!CGRectIsNull(row) && plan.upright) {
      Raised(to, Rounded(CGRectMake(row.origin.x - 11 * u, row.origin.y - 8 * u, row.size.width + 22 * u, row.size.height + 26 * u), 7), 0xDEDCD6, false);
    }
  } else if (Is("gb")) {
    for (const Spot& key : keys) {
      const CGPoint m = mid(key.frame);
      Turned(to, CGPointMake(m.x + 15 * u, m.y + key.frame.size.height / 2 + 17 * u), -0.44, ^{ Text(key.label, Slim(15 * u, true), ink, CGPointZero); });
    }
  }

  for (const Spot& spot : spots) {
    const bool stick = [spot.kind isEqualToString:@"stick"];
    if ([spot.kind isEqualToString:@"round"] || [spot.kind isEqualToString:@"pad"]) {
      continue;
    }
    if ([spot.kind isEqualToString:@"slant"]) {
      const CGPoint m = mid(spot.frame);
      const CGFloat k = plan.unit;
      Turned(to, m, -0.48, ^{
        Raised(to, Rounded(Around(0, 0, 58 * k, 22 * k), 99), Shade(ground, 0.04), true);
        Dent(to, Rounded(Around(0, 0, 49 * k, 14.5 * k), 99), Of(Shade(ground, -0.55)), 1);
        Text(spot.label.uppercaseString, Slim(8.5 * k, true), ink, CGPointMake(3, 18.5 * k), 0.5);
      });
      continue;
    }
    if (stick) {
      const CGRect ring = CGRectInset(spot.frame, -9 * u, -9 * u);
      Raised(to, Oval(ring), c.shell, false);
      Dent(to, Oval(spot.frame), Of(Shade(c.shell, dark ? -0.5 : -0.3)), 3);
      continue;
    }
    Dent(to, WellOf(spot, 2), Of(Shade(ground, -0.55)), 1.5);
  }
  Labels(plan, pen.style, Is("nes") ? ink : (ground == c.deck || dark) ? Of(Shade(c.ink, 0.05)) : ink);

  // What is only for the eye: loudspeakers and lights, where nothing else is.
  const bool room = plan.upright && !folded && !Is("ps1") && !g_machine->desk;
  const CGPoint corner = CGPointMake(w - 40 * u, h - 46 * u);
  if (plan.loose) {
    if (Is("psp") || Is("vita") || Is("wiiu") || Is("ps2")) {  // a gloss
      UIBezierPath* shine = [UIBezierPath bezierPath];
      [shine moveToPoint:CGPointMake(w * 0.08, 0)];
      [shine addLineToPoint:CGPointMake(w * 0.5, 0)];
      [shine addLineToPoint:CGPointMake(w * 0.1, h)];
      [shine addLineToPoint:CGPointMake(-w * 0.32, h)];
      [shine closePath];
      Fill(to, shine, [UIColor colorWithWhite:1 alpha:0.035]);
    }
    for (const CGFloat x : {w - 40 * u, 40 * u}) {
      if ((Is("wii") || Is("gamecube") || Is("psp") || Is("wiiu")) && Clear(plan, Around(x, corner.y, 54 * u, 54 * u))) {
        Holes(to, CGPointMake(x, corner.y), 7, 7, 7 * u, 3.4 * u, ground, true);
      }
    }
  }
  if (room && Is("gb")) {
    for (int i = 3; i < 6; ++i) {  // the other three made room for a key
      Turned(to, CGPointMake(w - (100 - i * 13) * u, h - (28 + i * 6.5) * u), 0.5, ^{ Dent(to, Rounded(Around(0, 0, 4.5 * u, 40 * u), 3), Of(Shade(c.shell, -0.4)), 1.2); });
    }
  } else if (room && (Is("gbc") || Is("arcade") || Is("gg") || Is("snes") || Is("md") || Is("ngp") || Is("lynx") || Is("ws"))) {
    Holes(to, corner, 7, 7, 7 * u, 3.4 * u, ground, true);
  } else if (room && Is("gba")) {
    Holes(to, corner, 4, 4, 9 * u, 3.6 * u, ground, false);
    Fill(to, Rounded(CGRectMake(w - 5, CGRectGetMinY(dpad), 4, 13), 2), Of(c.accent));
  } else if (folded) {
    const CGFloat y = plan.glass2.origin.y + plan.glass2.size.height + 4;
    if (h - y > 40) {
      Holes(to, CGPointMake(w / 2 - 70 * u, (y + h) / 2 - 6), 4, 3, 7 * u, 3.2 * u, c.shell, true);
      Holes(to, CGPointMake(w / 2 + 70 * u, (y + h) / 2 - 6), 4, 3, 7 * u, 3.2 * u, c.shell, true);
    }
  }

  // The name.
  if (!LogoFits(plan)) {
    return;
  }
  const CGFloat size = plan.upright ? 15 * u : 10;
  if (Is("gb") || Is("ms") || (Is("nes") && plan.upright)) {
    Text(@"XENITH", Slim(size * (Is("ms") ? 1.25 : 1.1), true), Is("ms") ? UIColor.whiteColor : ink, plan.logo, plan.upright ? 2.5 : 1.5);
    if (Is("ms") && plan.upright) {
      for (int side = -1; side <= 1; side += 2) {
        for (int i = 0; i < 9; ++i) {
          Fill(to, [UIBezierPath bezierPathWithRect:CGRectMake(w / 2 + side * (68 + i * 5) * u, plan.logo.y - 9 * u, 1.4, 18 * u)], [UIColor colorWithWhite:0.75 alpha:0.7 - i * 0.07]);
        }
      }
    }
    return;
  }
  // Pressed into the plastic.
  const uint32_t under = Is("pce") ? c.shell : ground;
  if ((Is("gbc") || Is("gg") || Is("md")) && plan.upright) {
    Raised(to, Rounded(Around(plan.logo.x, plan.logo.y, 136 * u, 25 * u), 99), under, true);
  }
  Shadowed(to, CGSizeMake(0, 1), 0, [UIColor colorWithWhite:1 alpha:Light(under) > 0.4 ? 0.65 : 0.22], ^{
    Text(@"XENITH", Slim(size * 0.95), Of(Shade(under, Light(under) > 0.4 ? -0.32 : -0.5)), plan.logo, plan.upright ? 4 * u : 2.5);
  });
}

// ---- Four more ---

void WoodBody(const Pen& pen, const Plan& plan) {
  CGContextRef to = pen.to;
  const Colors& c = pen.colors;
  const CGFloat w = plan.size.width, h = plan.size.height;
  Blend(to, nil, @[ Of(0x6E4020), Of(0x4F2A12), Of(0x66391B) ], CGPointZero, CGPointMake(w, h * 0.3));
  std::mt19937 dice(uint32_t(g_machine->achievements) * 13 + 1);
  const double bend = 0.004 + (dice() % 40) / 10000.0, shift = dice() % 100;
  CGContextSetLineCap(to, kCGLineCapRound);
  for (CGFloat x = -40; x < w + 40; x += 1.6 + (dice() % 30) / 10.0) {  // the grain, around two knots
    UIBezierPath* line = [UIBezierPath bezierPath];
    for (CGFloat y = -10; y <= h + 20; y += 14) {
      CGFloat at = x + 9 * std::sin(y * bend + shift + x * 0.004) + 4 * std::sin(y * bend * 3.1 + x * 0.02);
      for (const CGPoint knot : {CGPointMake(w * 0.2, h * 0.72), CGPointMake(w * 0.83, h * 0.93)}) {
        const CGFloat dx = at - knot.x, dy = (y - knot.y) / 2.4;
        at += (dx < 0 ? -1 : 1) * 15 * std::exp(-(dx * dx + dy * dy) / 900);
      }
      y < 0 ? [line moveToPoint:CGPointMake(at, y)] : [line addLineToPoint:CGPointMake(at, y)];
    }
    Line(to, line, dice() % 3 ? Of(0x241005, 0.12 + (dice() % 25) / 100.0) : Of(0xC98A4E, 0.10 + (dice() % 12) / 100.0), 0.6 + (dice() % 14) / 10.0);
  }
  Blend(to, nil, @[ [UIColor colorWithWhite:1 alpha:0.12], [UIColor colorWithWhite:1 alpha:0], [UIColor colorWithWhite:0 alpha:0.28] ], CGPointZero, CGPointMake(w * 0.2, h));
  const auto brass = [&](UIBezierPath* path, CGFloat width) {
    CGPathRef edge = CGPathCreateCopyByStrokingPath(path.CGPath, nullptr, width, kCGLineCapButt, kCGLineJoinRound, 4);
    const CGRect r = path.bounds;
    Shadowed(to, CGSizeMake(0, 1.5), 2, [UIColor colorWithWhite:0 alpha:0.6], ^{
      Blend(to, [UIBezierPath bezierPathWithCGPath:edge], @[ Of(0xFFE7A6), Of(0xB98534), Of(0xF3CF7C), Of(0x8D6022) ], r.origin, CGPointMake(CGRectGetMaxX(r), CGRectGetMaxY(r)));
    });
    CGPathRelease(edge);
  };
  Dent(to, GlassOf(plan), Of(0x0C0908), 2.5);
  brass(GlassOf(plan), 3);
  for (const Spot& spot : Seen(plan)) {
    Dent(to, WellOf(spot, 2.5), Of(0x1A0D06), 2);
    if (![spot.kind isEqualToString:@"pad"]) {
      brass(WellOf(spot, 3), 1.8);
    }
  }
  Labels(plan, pen.style, Of(c.ink));
  Shadowed(to, CGSizeMake(0, 1), 1, [UIColor colorWithWhite:0 alpha:0.8], ^{ Logo(plan, pen.style, Of(0xEBC97F)); });
}

void CarbonBody(const Pen& pen, const Plan& plan) {
  CGContextRef to = pen.to;
  const CGFloat w = plan.size.width, h = plan.size.height, s = 7;
  Fill(to, [UIBezierPath bezierPathWithRect:CGRectMake(0, 0, w, h)], Of(0x141416));
  for (int y = 0; y * s < h; ++y) {  // two over, two under
    for (int x = 0; x * s < w; ++x) {
      const bool across = (x + y) % 4 < 2;
      const CGRect cell = CGRectMake(x * s + 0.4, y * s + 0.4, s - 0.8, s - 0.8);
      Blend(to, [UIBezierPath bezierPathWithRect:cell], across ? @[ Of(0x3C3C41), Of(0x1D1D20) ] : @[ Of(0x101012), Of(0x2A2A2E) ], cell.origin,
            across ? CGPointMake(cell.origin.x, CGRectGetMaxY(cell)) : CGPointMake(CGRectGetMaxX(cell), cell.origin.y));
    }
  }
  Blend(to, nil, @[ [UIColor colorWithWhite:1 alpha:0.16], [UIColor colorWithWhite:1 alpha:0.02], [UIColor colorWithWhite:0 alpha:0.35] ], CGPointZero, CGPointMake(w * 0.5, h));
  UIColor* accent = Of(pen.colors.accent);
  if (plan.upright) {
    const CGFloat y = CGRectIsNull(plan.hinge) ? CGRectGetMaxY(plan.glass) + 5 : CGRectGetMidY(plan.hinge);
    UIBezierPath* line = [UIBezierPath bezierPath];
    const CGFloat reach = 76 * plan.unit;
    [line moveToPoint:CGPointMake(0, y)];
    if (!plan.loose || (LogoFits(plan) && plan.logo.y < 60 && plan.logo.x == w / 2)) {
      [line addLineToPoint:CGPointMake(w / 2 - reach - 16, y)];
      [line addLineToPoint:CGPointMake(w / 2 - reach, plan.logo.y + 13 * plan.unit)];
      [line addLineToPoint:CGPointMake(w / 2 + reach, plan.logo.y + 13 * plan.unit)];
      [line addLineToPoint:CGPointMake(w / 2 + reach + 16, y)];
    }
    [line addLineToPoint:CGPointMake(w, y)];
    Line(to, line, accent, 2);
  }
  Dent(to, GlassOf(plan, 0.7), Of(0x070708), 2.5);
  for (const Spot& spot : Seen(plan)) {
    Dent(to, WellOf(spot, 3), Of(0x08080A), 2);
  }
  Shadowed(to, CGSizeMake(0, 1), 2, UIColor.blackColor, ^{
    Labels(plan, pen.style, [UIColor colorWithWhite:0.88 alpha:1]);
    Logo(plan, pen.style, UIColor.whiteColor);
  });
}

void CandyBody(const Pen& pen, const Plan& plan) {
  CGContextRef to = pen.to;
  const CGFloat w = plan.size.width, h = plan.size.height;
  Blend(to, nil, @[ Of(0xFFD3E6), Of(0xFFE7D6), Of(0xD5F4E8), Of(0xD3E3FF) ], CGPointZero, CGPointMake(w * 0.4, h));
  std::mt19937 dice(uint32_t(g_machine->achievements) * 7 + 2);
  const uint32_t sweets[] = {0xFF8FB8, 0xFFC567, 0x7ED9B7, 0x8EB4FF, 0xC79BFF};
  for (int i = 0; i < int(w * h / 1900); ++i) {
    const CGPoint at = CGPointMake(dice() % uint32_t(w), dice() % uint32_t(h));
    const uint32_t color = sweets[dice() % 5];
    const double turn = (dice() % 314) / 100.0;
    Turned(to, at, turn, ^{ Fill(to, Rounded(Around(0, 0, 11, 3.6), 2), Of(color, 0.75)); });
  }
  Shadowed(to, CGSizeMake(0, 3), 8, Of(0xD77FA8, 0.6), ^{
    Line(to, GlassOf(plan), UIColor.whiteColor, 7);
    Fill(to, GlassOf(plan), Of(0x33263A));
  });
  for (const Spot& spot : Seen(plan)) {
    Shadowed(to, CGSizeMake(0, 1.5), 4, Of(0xC77FA8, 0.45), ^{ Fill(to, WellOf(spot, 4.5), [UIColor colorWithWhite:1 alpha:0.92]); });
  }
  for (const Spot& spot : Seen(plan)) {
    if (LabelBelow(spot)) {  // on a ribbon, as sprinkles are under it
      const CGFloat s = MAX(8, 9.5 * plan.unit);
      Fill(to, Rounded(Around(CGRectGetMidX(spot.frame), CGRectGetMaxY(spot.frame) + s * 0.9, 46 * plan.unit, s * 1.35), 99), [UIColor colorWithWhite:1 alpha:0.85]);
    }
  }
  Labels(plan, pen.style, Of(0xB04A80));
  Fill(to, Rounded(Around(plan.logo.x, plan.logo.y, plan.upright ? 138 * plan.unit : 84, plan.upright ? 23 * plan.unit : 13), 99), [UIColor colorWithWhite:1 alpha:0.9]);
  Logo(plan, pen.style, Of(0xF0609A));
}

void BlueprintBody(const Pen& pen, const Plan& plan) {
  CGContextRef to = pen.to;
  const CGFloat w = plan.size.width, h = plan.size.height;
  Blend(to, nil, @[ Of(0x1B4F93), Of(0x123C75) ], CGPointZero, CGPointMake(w * 0.4, h));
  for (int fine = 1; fine >= 0; --fine) {
    UIBezierPath* grid = [UIBezierPath bezierPath];
    const CGFloat step = fine ? 10 : 50;
    for (CGFloat x = 0; x <= w; x += step) {
      [grid moveToPoint:CGPointMake(x, 0)];
      [grid addLineToPoint:CGPointMake(x, h)];
    }
    for (CGFloat y = 0; y <= h; y += step) {
      [grid moveToPoint:CGPointMake(0, y)];
      [grid addLineToPoint:CGPointMake(w, y)];
    }
    Line(to, grid, [UIColor colorWithWhite:1 alpha:fine ? 0.06 : 0.13], fine ? 0.5 : 0.9);
  }
  UIColor* chalk = [UIColor colorWithWhite:1 alpha:0.85];
  UIColor* thin = [UIColor colorWithWhite:1 alpha:0.45];
  UIFont* small = [UIFont monospacedSystemFontOfSize:7.5 weight:UIFontWeightMedium];
  Fill(to, GlassOf(plan), Of(0x0B2850));
  Line(to, GlassOf(plan), chalk, 1.6);
  for (const Spot& spot : Seen(plan)) {
    const CGRect r = spot.frame;
    const CGPoint m = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
    if ([spot.kind isEqualToString:@"round"] || [spot.kind isEqualToString:@"stick"] || [spot.kind isEqualToString:@"pad"]) {  // its axes
      const CGFloat reach = r.size.width / 2 + 7;
      UIBezierPath* axes = [UIBezierPath bezierPath];
      [axes moveToPoint:CGPointMake(m.x - reach, m.y)];
      [axes addLineToPoint:CGPointMake(m.x + reach, m.y)];
      [axes moveToPoint:CGPointMake(m.x, m.y - reach)];
      [axes addLineToPoint:CGPointMake(m.x, m.y + reach)];
      const CGFloat dashes[] = {6, 2, 1.5, 2};
      CGContextSaveGState(to);
      CGContextSetLineDash(to, 0, dashes, 4);
      Line(to, axes, thin, 0.7);
      CGContextRestoreGState(to);
    }
    if ([spot.kind isEqualToString:@"stick"]) {
      Line(to, Oval(r), chalk, 1.2);
    }
    if ([spot.kind isEqualToString:@"pad"]) {  // how wide it is
      const CGFloat y = CGRectGetMaxY(r) + 12;
      UIBezierPath* measure = [UIBezierPath bezierPath];
      for (const CGFloat x : {CGRectGetMinX(r), CGRectGetMaxX(r)}) {
        [measure moveToPoint:CGPointMake(x, y - 5)];
        [measure addLineToPoint:CGPointMake(x, y + 4)];
      }
      [measure moveToPoint:CGPointMake(CGRectGetMinX(r), y)];
      [measure addLineToPoint:CGPointMake(CGRectGetMaxX(r), y)];
      Line(to, measure, thin, 0.8);
      Fill(to, [UIBezierPath bezierPathWithRect:Around(m.x, y, 34, 9)], Of(0x164485));
      Text([NSString stringWithFormat:@"%.1f", r.size.width / 6.2], small, chalk, CGPointMake(m.x, y));
    }
  }
  Labels(plan, pen.style, chalk);
  Logo(plan, pen.style, UIColor.whiteColor);
}

// One button, in all of `r`.
void Button(const Pen& pen, NSString* kind, NSString* label, int color, CGRect r) {
  CGContextRef to = pen.to;
  const Colors& c = pen.colors;
  const std::string& style = pen.style;
  const bool plate = [kind isEqualToString:@"plate"];  // the color of a round one, the shape of a shoulder
  const bool round = plate || [kind isEqualToString:@"round"], pad = [kind isEqualToString:@"pad"], menu = [kind isEqualToString:@"menu"],
             stick = [kind isEqualToString:@"stick"], shoulder = [kind isEqualToString:@"shoulder"], small = [kind isEqualToString:@"small"],
             pill = [kind isEqualToString:@"pill"];
  if ([kind isEqualToString:@"slant"]) {  // the same key, turned
    const CGFloat k = r.size.width / 54;
    Turned(to, CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)), -0.48, ^{ Button(pen, @"pill", nil, 0, Around(0, 0, 46 * k, 12.5 * k)); });
    return;
  }
  const bool original = style == "original";
  const CGFloat side = MIN(r.size.width, r.size.height), x = CGRectGetMidX(r), y = CGRectGetMidY(r);
  const uint32_t base = round || (stick && color) ? c.keys[size_t(MIN(round ? color : 5, 5))] : pad ? c.pad : c.rubber ? c.rubber : Light(c.shell) > 0.6 || c.panel ? 0x4A4B52 : 0x2A2B30;
  const auto shape = [&](CGFloat in) {
    const CGRect f = CGRectInset(r, in, in);
    return pad ? Cross(f, 0.34, f.size.width * 0.045) : pill ? Rounded(f, 99) : shoulder || plate ? Rounded(f, 10) : Oval(f);
  };
  const CGFloat word = label.length > 3 && (plate || shoulder) ? MIN(side * 0.34, r.size.width * 1.35 / label.length) : round ? side * (label.length > 2 ? 0.26 : label.length > 1 ? 0.32 : 0.42) : shoulder ? side * 0.42 : side * (label.length > 2 ? 0.27 : 0.34);
  NSString* text = pill || (original && round && (Is("nes") || Is("gb") || Is("ms"))) ? nil : label;

  if (style == "blueprint") {
    UIColor* chalk = [UIColor colorWithWhite:1 alpha:0.92];
    const CGFloat in = 1.2;
    Fill(to, shape(in), Of(0x1B4F93, 0.9));
    Line(to, shape(in), chalk, 1.5);
    if (pad) {
      Arrows(to, r, chalk, side * 0.07);
    } else if (menu) {
      Bars(to, r, chalk);
    } else if (round || stick) {
      Line(to, Oval(CGRectInset(r, side * 0.09, side * 0.09)), [UIColor colorWithWhite:1 alpha:0.4], 0.8);
    }
    Text(text, Face(style, word), UIColor.whiteColor, CGPointMake(x, y));
    return;
  }
  if (style == "neon") {
    UIColor* light = Of(round ? (color % 2 ? c.second : c.accent) : pad || shoulder ? c.accent : c.second);
    const CGFloat in = MAX(3, side * 0.09);
    Fill(to, shape(in), Of(0x0A0A10, 0.92));
    Shadowed(to, CGSizeZero, in * 1.2, light, ^{ Line(to, shape(in), light, MAX(1.4, side * 0.028)); });
    Line(to, shape(in), [UIColor colorWithWhite:1 alpha:0.55], 0.7);
    if (pad) {
      Arrows(to, CGRectInset(r, in, in), light, side * 0.07);
    } else if (menu) {
      Bars(to, r, UIColor.whiteColor);
    } else if (stick) {
      Line(to, Oval(CGRectInset(r, side * 0.28, side * 0.28)), [light colorWithAlphaComponent:0.6], 1);
    }
    Text(text, Face(style, word), SignOf(label, UIColor.whiteColor), CGPointMake(x, y));
    return;
  }
  if (style == "clear" || style == "sunset" || style == "candy") {
    const bool candy = style == "candy", sunset = style == "sunset" || candy;
    static constexpr uint32_t kSweet[] = {0xFF7FB0, 0x5FCFA6, 0xFFB648, 0x7AA6FF, 0xB98AFF, 0xFF9A7A};
    const uint32_t tint = candy ? (round ? kSweet[color % 6] : pad ? 0xFF8DBB : stick ? 0x9C8CFF : 0x7FB4FF) : sunset ? (round ? (color % 2 ? 0x37C8F0 : 0xFF4FA8) : 0x8A4DFF) : round && Light(base) < 0.75 && Light(base) > 0.2 ? base : 0xF2F4F8;
    const CGFloat in = 1.5;
    Shadowed(to, CGSizeMake(0, side * 0.03), side * 0.06, [UIColor colorWithWhite:0 alpha:0.5], ^{
      Blend(to, shape(in), @[ Of(Shade(tint, 0.35), sunset ? 0.9 : 0.85), Of(tint, sunset ? 0.72 : 0.6), Of(Shade(tint, -0.3), 0.8) ], r.origin, CGPointMake(r.origin.x, CGRectGetMaxY(r)));
    });
    Line(to, shape(in + 0.5), [UIColor colorWithWhite:1 alpha:0.6], 1);
    if (!pad) {  // the light on it
      CGContextSaveGState(to);
      CGContextAddPath(to, shape(in).CGPath);
      CGContextClip(to);
      Fill(to, Oval(CGRectMake(r.origin.x + r.size.width * 0.1, r.origin.y - r.size.height * 0.32, r.size.width * 0.8, r.size.height * 0.72)), [UIColor colorWithWhite:1 alpha:0.25]);
      CGContextRestoreGState(to);
    }
    UIColor* ink = sunset || Light(tint) < 0.6 ? UIColor.whiteColor : Of(0x22252B);
    if (pad) {
      Arrows(to, r, [ink colorWithAlphaComponent:0.75], side * 0.07);
    } else if (menu) {
      Bars(to, r, ink);
    } else if (stick) {
      Line(to, Oval(CGRectInset(r, side * 0.2, side * 0.2)), [ink colorWithAlphaComponent:0.4], 1.5);
    }
    Text(text, Face(style, word), ink, CGPointMake(x, y));
    return;
  }
  if (style == "pixel") {
    const uint32_t face = round ? (Light(base) < 0.25 || Light(base) > 0.8 ? (color % 2 ? c.second : c.accent) : base) : pad ? 0x3A3A48 : 0x55556A;
    // Steps instead of a curve.
    const auto blocky = [&](CGRect f) -> UIBezierPath* {
      if (pad) {
        return Cross(f, 0.36, 0);
      }
      const CGFloat s = MAX(1, MIN(f.size.width, f.size.height) * (round || stick || menu || small ? 0.14 : 0.2));
      UIBezierPath* path = [UIBezierPath bezierPathWithRect:CGRectInset(f, 2 * s, 0)];
      path.usesEvenOddFillRule = NO;
      [path appendPath:[UIBezierPath bezierPathWithRect:CGRectInset(f, s, s)]];
      [path appendPath:[UIBezierPath bezierPathWithRect:CGRectInset(f, 0, 2 * s)]];
      return path;
    };
    const CGFloat p = MAX(2, side * 0.05);
    if (!pen.words) {
    Fill(to, blocky(r), UIColor.blackColor);
    Fill(to, blocky(CGRectInset(r, p, p)), Of(Shade(face, -0.4)));
    CGRect top = CGRectInset(r, p, p);
    top.size.height -= p * 1.5;
    Fill(to, blocky(top), Of(face));
    if (!pad) {
      Fill(to, [UIBezierPath bezierPathWithRect:CGRectMake(r.origin.x + r.size.width * 0.3, r.origin.y + p * 1.6, r.size.width * 0.22, p)], Of(Shade(face, 0.55)));
    }
    if (pad) {
      Arrows(to, r, Of(0xB9B9C9), side * 0.09);
    }
    }
    if (pen.words) {
      if (menu) {
        Bars(to, r, UIColor.whiteColor);
      }
      Text(text, Face(style, word * 1.05), Light(face) > 0.65 ? UIColor.blackColor : UIColor.whiteColor, CGPointMake(x, y - p * 0.5));
    }
    return;
  }
  // Plastic and metal: raised, lit from above.
  const bool carbon = style == "carbon", metal = style == "metal" || carbon;
  const bool dark = carbon || Light(c.shell) < 0.35;
  if (original && pad && (Is("arcade") || Is("a26"))) {  // a ball on a stick
    Glow(to, CGPointMake(x, y + side * 0.05), side * 0.34, [UIColor colorWithWhite:0 alpha:0.8]);
    const CGRect ball = Around(x, y - side * 0.03, side * 0.5, side * 0.5);
    Blend(to, Oval(ball), @[ Of(Shade(c.pad, 0.25)), Of(c.pad), Of(Shade(c.pad, -0.55)) ], ball.origin, CGPointMake(CGRectGetMaxX(ball), CGRectGetMaxY(ball)));
    CGContextSaveGState(to);
    CGContextAddPath(to, Oval(ball).CGPath);
    CGContextClip(to);
    Glow(to, CGPointMake(x - side * 0.09, y - side * 0.14), side * 0.15, [UIColor colorWithWhite:1 alpha:0.8]);
    CGContextRestoreGState(to);
    Arrows(to, r, [UIColor colorWithWhite:1 alpha:0.35], side * 0.055);
    return;
  }
  if (original && pad && (Is("md") || Is("saturn") || Is("ngp") || Is("gg") || Is("pce") || Is("ms") || Is("xbox360") || Is("cloud"))) {  // a dish with a cross on it
    const CGFloat edge = Is("ms") ? side * 0.08 : 2;
    UIBezierPath* plate = Is("ms") ? Rounded(CGRectInset(r, edge, edge), side * 0.18) : Oval(CGRectInset(r, edge, edge));
    Shadowed(to, CGSizeMake(0, 2), 3, [UIColor colorWithWhite:0 alpha:0.6], ^{ Blend(to, plate, @[ Of(Shade(c.pad, 0.2)), Of(Shade(c.pad, -0.25)) ], r.origin, CGPointMake(r.origin.x, CGRectGetMaxY(r))); });
    Line(to, plate, [UIColor colorWithWhite:1 alpha:0.12], 1);
    if (!Is("ms")) {
      UIBezierPath* cross = Cross(CGRectInset(r, side * 0.13, side * 0.13), 0.33, side * 0.04);
      Shadowed(to, CGSizeMake(0, 1.5), 2.5, [UIColor colorWithWhite:0 alpha:0.8], ^{ Blend(to, cross, @[ Of(Shade(c.pad, 0.26)), Of(Shade(c.pad, 0.02)) ], r.origin, CGPointMake(r.origin.x, CGRectGetMaxY(r))); });
      Arrows(to, CGRectInset(r, side * 0.13, side * 0.13), [UIColor colorWithWhite:1 alpha:0.35], side * 0.055);
    } else {
      Arrows(to, CGRectInset(r, side * 0.09, side * 0.09), [UIColor colorWithWhite:1 alpha:0.4], side * 0.05);
    }
    return;
  }
  if (original && pad && (Is("ps1") || Is("ps2") || Is("psp") || Is("vita"))) {  // four keys
    for (int way = 0; way < 4; ++way) {
      Turned(to, CGPointMake(x, y), way * M_PI_2, ^{
        const CGFloat a = side * 0.155, out = side * 0.49, in_ = side * 0.2, tip = side * 0.05;
        UIBezierPath* key = [UIBezierPath bezierPath];
        [key moveToPoint:CGPointMake(-a, -out)];
        [key addLineToPoint:CGPointMake(a, -out)];
        [key addLineToPoint:CGPointMake(a, -in_)];
        [key addLineToPoint:CGPointMake(0, -tip)];
        [key addLineToPoint:CGPointMake(-a, -in_)];
        [key closePath];
        key.lineJoinStyle = kCGLineJoinRound;
        Shadowed(to, CGSizeMake(0, 1.5), 2, [UIColor colorWithWhite:0 alpha:0.6], ^{
          Blend(to, key, @[ Of(Shade(c.pad, 0.22)), Of(Shade(c.pad, -0.15)) ], CGPointMake(0, -out), CGPointZero);
          CGContextSetLineJoin(to, kCGLineJoinRound);
          Line(to, key, Of(Shade(c.pad, 0.05)), side * 0.03);
        });
        Fill(to, Arrow(CGPointMake(0, -out + side * 0.06), side * 0.07, 0), [UIColor colorWithWhite:0 alpha:0.35]);
      });
    }
    return;
  }
  const uint32_t face = carbon ? 0x3E3F45 : metal ? (dark ? 0x6A6C73 : 0xD3D5DA) : base;
  const CGFloat in = MAX(1, side * 0.03);
  Shadowed(to, CGSizeMake(0, in), in * 1.5, [UIColor colorWithWhite:0 alpha:0.55], ^{ Fill(to, shape(in), Of(Shade(face, -0.5))); });
  const CGRect f = CGRectInset(r, in, in);
  Blend(to, shape(in * 1.4), @[ Of(Shade(face, metal ? 0.5 : 0.3)), Of(face), Of(Shade(face, -0.25)) ], f.origin, CGPointMake(f.origin.x + (metal ? f.size.width : 0), CGRectGetMaxY(f)));
  if ((round && !plate) || stick || small || menu) {  // hollow in the middle
    const CGFloat deep = side * (stick ? 0.16 : 0.12);
    Blend(to, Oval(CGRectInset(r, deep, deep)), @[ Of(Shade(face, -0.18)), Of(Shade(face, metal ? 0.35 : 0.14)) ], r.origin, CGPointMake(r.origin.x, CGRectGetMaxY(r)));
  }
  if (metal) {
    if ((round && !plate) || stick) {  // turned on a lathe
      for (int i = 1; i < 7; ++i) {
        const CGFloat d = side * (0.12 + i * 0.05);
        Line(to, Oval(CGRectInset(r, d, d)), [UIColor colorWithWhite:i % 2 ? 0 : 1 alpha:0.07], 0.8);
      }
      Line(to, Oval(CGRectInset(r, side * 0.11, side * 0.11)), Of(round ? (color % 2 ? c.second : c.accent) : c.accent), MAX(1.2, side * 0.03));
    }
  } else if (stick) {
    for (int i = 0; i < 24; ++i) {  // ribs around the edge
      const double a = i * M_PI / 12, from = side * 0.37, till = side * 0.44;
      UIBezierPath* rib = [UIBezierPath bezierPath];
      [rib moveToPoint:CGPointMake(x + cos(a) * from, y + sin(a) * from)];
      [rib addLineToPoint:CGPointMake(x + cos(a) * till, y + sin(a) * till)];
      Line(to, rib, [UIColor colorWithWhite:0 alpha:0.3], 1.5);
    }
  }
  UIColor* ink = metal ? (dark ? UIColor.whiteColor : Of(0x2B2D32)) : Light(face) > 0.55 ? Of(Shade(face, -0.62)) : [UIColor colorWithWhite:1 alpha:0.88];
  if (pad) {
    const CGRect hollow = Around(x, y, side * 0.2, side * 0.2);
    Blend(to, Oval(hollow), @[ Of(Shade(face, -0.3)), Of(Shade(face, 0.12)) ], hollow.origin, CGPointMake(hollow.origin.x, CGRectGetMaxY(hollow)));
    Arrows(to, r, metal ? Of(c.accent) : [ink colorWithAlphaComponent:0.4], side * 0.065);
  } else if (menu) {
    Bars(to, r, ink);
  }
  Shadowed(to, CGSizeMake(0, -0.7), 0, [UIColor colorWithWhite:0 alpha:Light(face) > 0.55 ? 0 : 0.4], ^{ Text(text, Face(style, word), metal ? ink : SignOf(label, ink, Light(face) > 0.55), CGPointMake(x, y)); });
}

// The games' pictures are behind the skin.
void Open(CGContextRef to, const Plan& plan, CGFloat radius) {
  CGContextSetBlendMode(to, kCGBlendModeClear);
  for (const CGRect screen : {plan.screen, plan.lower}) {
    if (!CGRectIsNull(screen)) {
      Fill(to, Rounded(screen, radius), UIColor.blackColor);
    }
  }
  CGContextSetBlendMode(to, kCGBlendModeNormal);
}

UIEdgeInsets InsetsIn(NSArray<NSString*>* parts) {  // "body|width|height|top|left|bottom|right"
  return parts.count < 7 ? UIEdgeInsetsZero : UIEdgeInsetsMake(parts[3].doubleValue, parts[4].doubleValue, parts[5].doubleValue, parts[6].doubleValue);
}

NSDictionary* MovesIn(NSArray<NSString*>* parts) {
  NSString* text = parts.count > 7 ? [parts[7] stringByReplacingOccurrencesOfString:@"_" withString:@"/"] : @"";
  NSData* data = text.length ? [[NSData alloc] initWithBase64EncodedString:text options:0] : nil;
  return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
}

void Body(const Pen& pen, const Plan& plan) {
  const std::string& style = pen.style;
  style == "neon" ? NeonBody(pen, plan) : style == "clear" ? ClearBody(pen, plan) : style == "metal" ? MetalBody(pen, plan)
      : style == "sunset" ? SunsetBody(pen, plan) : style == "pixel" ? PixelBody(pen, plan) : style == "original" ? OriginalBody(pen, plan)
      : style == "wood" ? WoodBody(pen, plan) : style == "carbon" ? CarbonBody(pen, plan) : style == "candy" ? CandyBody(pen, plan)
      : style == "blueprint" ? BlueprintBody(pen, plan) : ClassicBody(pen, plan);
}

}  // namespace

bool IsDrawn(NSString* path) { return [path hasPrefix:@"xenith:"]; }

NSDictionary* DrawnSkin(NSString* folder, CGSize size, UIEdgeInsets safe, NSDictionary* moved) {
  const std::string style = [folder substringFromIndex:7].UTF8String;
  // Without the moves: who asks puts them over these. The case is drawn with them.
  const Plan plan = PlanFor(size, safe, style, nil);
  NSMutableDictionary* placed = [moved mutableCopy];
  [placed removeObjectForKey:@"background"];
  for (NSString* number in placed.allKeys) {  // the case does not depend on how clear a button is
    if (NSDictionary* own = placed[number]; [own isKindOfClass:NSDictionary.class]) {
      NSMutableDictionary* rest = [own mutableCopy];
      rest[@"opacity"] = nil;
      placed[number] = rest.count ? rest : nil;
    }
  }
  NSData* data = placed.count ? [NSJSONSerialization dataWithJSONObject:placed options:NSJSONWritingSortedKeys error:nil] : nil;
  NSString* moves = [[data base64EncodedStringWithOptions:0] stringByReplacingOccurrencesOfString:@"/" withString:@"_"] ?: @"";
  const auto rect = [](CGRect r) { return @{@"x" : @(r.origin.x), @"y" : @(r.origin.y), @"width" : @(r.size.width), @"height" : @(r.size.height)}; };
  NSMutableArray* items = [NSMutableArray array];
  for (const Spot& spot : plan.spots) {
    const bool pad = [spot.kind isEqualToString:@"pad"], stick = [spot.kind isEqualToString:@"stick"], round = [spot.kind isEqualToString:@"round"];
    NSString* picture = [NSString stringWithFormat:@"%@|%@|%d", spot.kind, [spot.label ?: @"" stringByReplacingOccurrencesOfString:@"/" withString:@"⁄"], spot.color];  // it is in a path
    NSMutableDictionary* item = [@{@"frame" : rect(spot.frame)} mutableCopy];
    const CGFloat reach = pad ? 8 : round ? 2 : 6;
    item[@"extendedEdges"] = @{@"top" : @(reach), @"bottom" : @(reach), @"left" : @(reach), @"right" : @(reach)};
    if (stick) {
      const bool right = [spot.input isEqualToString:@"right"];
      item[@"inputs"] = @{@"up" : right ? @"rightThumbstickUp" : @"leftThumbstickUp"};
      item[@"thumbstick"] = @{@"name" : picture, @"width" : @(spot.frame.size.width * 0.7), @"height" : @(spot.frame.size.height * 0.7)};
    } else {
      item[@"inputs"] = pad ? @{@"up" : @"up", @"down" : @"down", @"left" : @"left", @"right" : @"right"} : @[ spot.input ];
      item[@"asset"] = @{@"normal" : picture};
    }
    [items addObject:item];
  }
  NSMutableArray* screens = [NSMutableArray arrayWithObject:@{@"outputFrame" : rect(plan.screen)}];
  if (!CGRectIsNull(plan.lower)) {
    [screens addObject:@{@"outputFrame" : rect(plan.lower)}];
  }
  return @{
    @"mappingSize" : @{@"width" : @(size.width), @"height" : @(size.height)},
    @"screens" : screens,
    @"items" : items,
    @"assets" : @{@"resizable" : [NSString stringWithFormat:@"body|%g|%g|%g|%g|%g|%g|%@", size.width, size.height, safe.top, safe.left, safe.bottom, safe.right, moves]},
  };
}

UIImage* DrawnPicture(NSString* path, CGSize size, CGFloat scale) {
  static NSCache<NSString*, UIImage*>* const kept = [] {
    NSCache* cache = [NSCache new];
    cache.totalCostLimit = 96 << 20;
    return cache;
  }();
  NSString* key = [NSString stringWithFormat:@"%s %@ %gx%g@%g", g_machine->id, path, size.width, size.height, scale];
  if (UIImage* found = [kept objectForKey:key]) {
    return found;
  }
  NSString* what = path.lastPathComponent;
  const std::string style = [path.stringByDeletingLastPathComponent substringFromIndex:7].UTF8String;
  NSArray<NSString*>* parts = [what componentsSeparatedByString:@"|"];
  const bool body = [parts[0] isEqualToString:@"body"], pixel = style == "pixel";
  if (parts.count < 3) {
    return nil;
  }
  const CGSize full = body ? CGSizeMake(parts[1].doubleValue, parts[2].doubleValue) : size;
  void (^draw)(CGContextRef) = ^(CGContextRef to) {
    const Pen pen{to, style, Palette(style)};
    if (!body) {
      Button(pen, parts[0], parts[1].length ? parts[1] : nil, parts[2].intValue, CGRectMake(0, 0, size.width, size.height));
      return;
    }
    const Plan plan = PlanFor(full, InsetsIn(parts), style, MovesIn(parts));
    CGContextScaleCTM(to, size.width / full.width, size.height / full.height);
    Body(pen, plan);
    if (!pixel) {
      Open(to, plan, 5);
    }
  };
  UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat new];
  format.scale = pixel ? MIN(scale, 0.5 * full.width / size.width) : scale;  // two points to a pixel
  UIImage* image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext* context) {
    if (pixel) {
      CGContextSetShouldAntialias(context.CGContext, false);
      CGContextSetAllowsFontSmoothing(context.CGContext, false);
    }
    draw(context.CGContext);
  }];
  if (pixel) {
    format.scale = scale;
    UIImage* rough = image;
    image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext* context) {
      CGContextSetInterpolationQuality(context.CGContext, kCGInterpolationNone);
      CGContextRef to = context.CGContext;
      [rough drawInRect:CGRectMake(0, 0, size.width, size.height)];
      const Pen words{to, style, Palette(style), true};
      if (body) {
        const Plan plan = PlanFor(full, InsetsIn(parts), style, MovesIn(parts));
        CGContextScaleCTM(to, size.width / full.width, size.height / full.height);
        Labels(plan, style, UIColor.whiteColor);
        Open(to, plan, 0);
      } else {
        Button(words, parts[0], parts[1].length ? parts[1] : nil, parts[2].intValue, CGRectMake(0, 0, size.width, size.height));
      }
    }];
  }
  [kept setObject:image forKey:key cost:NSUInteger(size.width * size.height * scale * scale * 4)];
  return image;
}

UIImage* DrawnDeck(NSString* folder, CGSize size, NSArray<NSDictionary*>* controls, CGFloat scale) {
  const std::string style = folder.UTF8String;
  const bool pixel = style == "pixel";
  const CGFloat w = size.width, h = size.height;
  Plan plan;
  plan.size = size;
  plan.upright = plan.loose = true;
  plan.unit = MAX(0.7, MIN(1.3, w / 402));
  plan.glass = CGRectMake(-20, -62, w + 40, 60);  // the picture is above the case
  plan.deck = CGRectMake(8, 8, w - 16, h - 16);
  for (NSDictionary* control in controls) {
    Spot spot{control[@"kind"], nil, control[@"label"], [control[@"frame"] CGRectValue], [control[@"color"] intValue]};
    if (CGRectIsEmpty(spot.frame)) {
      continue;
    }
    if (pixel && [spot.kind isEqualToString:@"stick"]) {
      spot.frame = CGRectIntegral(spot.frame);
    }
    plan.spots.push_back(spot);
  }
  // The name where the controls leave room for it: near the middle, and rather high than low.
  const CGSize name = CGSizeMake(138 * plan.unit, 24 * plan.unit);
  CGFloat best = CGFLOAT_MAX;
  plan.logo = CGPointMake(w / 2, h + 1000);
  for (CGFloat y = name.height / 2 + 6; y < h - name.height / 2 - 8; y += 4) {
    for (const CGFloat part : {0.5, 0.42, 0.58, 0.34, 0.66}) {
      const CGPoint at = CGPointMake(w * part, y);
      const CGRect area = Around(at.x, at.y, name.width, name.height);
      const CGFloat cost = y + fabs(part - 0.5) * 3 * w;
      if (cost < best && area.origin.x > 6 && CGRectGetMaxX(area) < w - 6 && Clear(plan, area)) {
        best = cost;
        plan.logo = at;
      }
    }
  }
  const auto paint = [&](CGFloat at, bool rough, UIImage* under) {
    UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat new];
    format.scale = at;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext* context) {
      CGContextRef to = context.CGContext;
      if (under) {
        CGContextSetInterpolationQuality(to, kCGInterpolationNone);
        [under drawInRect:CGRectMake(0, 0, w, h)];
        Labels(plan, style, UIColor.whiteColor);
        return;
      }
      if (rough) {
        CGContextSetShouldAntialias(to, false);
        CGContextSetAllowsFontSmoothing(to, false);
      }
      Body(Pen{to, style, Palette(style)}, plan);
    }];
  };
  return pixel ? paint(scale, false, paint(0.5, true, nil)) : paint(scale, false, nil);
}

}  // namespace xr
