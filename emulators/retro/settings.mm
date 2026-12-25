// The settings: a console's, a game's own over them. And the list of what the player can call up.

#import "discs.h"
#import "retro.h"

#include <set>

namespace xr {

const Machine* g_machine;
NSString* g_game;
bool g_only_this = false;
uint64_t g_changes = 0;

namespace {

// Before anyone chose. A console's own come first: "nes Key".
NSDictionary* Presets() {
  static NSDictionary* const presets = @{
    @"Volume" : @YES,
    @"Haptics" : @2,        // off, soft, light, medium, heavy, rigid
    @"Skin" : @"original",  // a style of skins.h, "xenith" (none), or "*<folder>" for one of the player's
    @"Stretch" : @YES,      // in a skin the picture fills the skin's screen
    @"AutoState" : @YES,
    @"Shortcuts" : @[ @"quit", @"restart", @"save", @"load", @"nextskin" ],
    @"DeadZone" : @50,
    @"Hold" : @2,
    @"JIT" : @YES,
    @"Screens" : @"auto",
  };
  return presets;
}

NSString* Name(bool game) {
  return game ? [NSString stringWithFormat:@"Game %s/%@", g_machine->id, g_game.lastPathComponent]
              : [NSString stringWithFormat:@"Console %s", g_machine->id];
}

NSMutableDictionary<NSString*, NSMutableDictionary*>* Loaded() {
  static NSMutableDictionary* const loaded = [NSMutableDictionary dictionary];
  return loaded;
}
NSMutableDictionary* Of(bool game) {
  NSString* name = Name(game);
  if (!Loaded()[name]) {
    Loaded()[name] = [[Kept() dictionaryForKey:name] mutableCopy] ?: [NSMutableDictionary dictionary];
  }
  return Loaded()[name];
}
void Put(bool game, NSString* key, id value) {
  NSMutableDictionary* all = Of(game);
  all[key] = value;
  [Kept() setObject:all forKey:Name(game)];
  ++g_changes;
}

}  // namespace

NSUserDefaults* Kept() {
  static NSUserDefaults* const kept = [] {
    NSUserDefaults* suite = [[NSUserDefaults alloc] initWithSuiteName:@"org.xenith.emulator.retro"];
#if TARGET_OS_SIMULATOR
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--retro-fresh"]) {  // for tests: as after an install
      [suite removePersistentDomainForName:@"org.xenith.emulator.retro"];
    }
#endif
    return suite;
  }();
  return kept;
}

void UseSettings(const Machine* machine, NSString* game) {
  g_machine = machine;
  g_game = [game copy];
  g_only_this = false;
  ++g_changes;
}

id Setting(NSString* key) {
  if (!g_machine) {
    return Presets()[key];
  }
  id own = g_game ? Of(true)[key] : nil;
  if (own ?: Of(false)[key]) {
    return own ?: Of(false)[key];
  }
  // The three of the part's first version, which were for all consoles.
  if ([key isEqualToString:@"Smooth"] || [key isEqualToString:@"Fill"]) {
    return [Kept() objectForKey:key];
  }
  if ([key isEqualToString:@"Haptics"] && [Kept() boolForKey:@"NoFeedback"]) {
    return @0;
  }
  if ([key isEqualToString:@"Rewind"]) {  // its key is on the skins: on from the start where the states are small
    static NSSet* const light = [NSSet setWithArray:@[ @"nes", @"snes", @"gb", @"gbc", @"gba", @"md", @"ms", @"gg", @"pce", @"ws", @"ngp", @"vb", @"lynx", @"a26", @"a78" ]];
    return @([light containsObject:@(g_machine->id)]);
  }
  return Presets()[key];
}

void SetSetting(NSString* key, id value) {
  const bool own = g_only_this && g_game;
  if (!own && g_game && Of(true)[key]) {
    Put(true, key, nil);  // or the game would go on with its own, and the choice would seem to do nothing
  }
  Put(own, key, value);
}

void SetForGame(NSString* key, id value) { Put(true, key, value); }

NSInteger Number(NSString* key) { return [Setting(key) integerValue]; }
bool On(NSString* key) { return [Setting(key) boolValue]; }

const CoreKind& ChosenCore() {
  if (Visiting()) {
    return *VisitCore();  // the state is that one's
  }
  NSString* chosen = Setting(@"Core");
  for (const CoreKind* each : g_machine->cores) {
    if (each && [chosen isEqualToString:@(each->id)]) {
      return *each;
    }
  }
  if (strcmp(g_machine->id, "arcade") == 0) {  // the one that knows the game
    const CoreKind* core = ArcadeCore(g_game);
    return core ? *core : *g_machine->cores[0];
  }
  if (strcmp(g_machine->id, "saturn") == 0 && g_machine->cores[1] && SystemFileProblem(*g_machine, *g_machine->cores[0], g_game)) {
    return *g_machine->cores[1];  // it plays without the console's system file
  }
  return *g_machine->cores[0];
}

void Haptic() {
  static UIImpactFeedbackGenerator* feedback[6];
  const NSInteger strength = std::clamp<NSInteger>(Number(@"Haptics"), 0, 5);
  if (!strength) {
    return;
  }
  if (!feedback[strength]) {
    const UIImpactFeedbackStyle styles[] = {UIImpactFeedbackStyleSoft, UIImpactFeedbackStyleSoft, UIImpactFeedbackStyleLight,
                                            UIImpactFeedbackStyleMedium, UIImpactFeedbackStyleHeavy, UIImpactFeedbackStyleRigid};
    feedback[strength] = [[UIImpactFeedbackGenerator alloc] initWithStyle:styles[strength]];
  }
  [feedback[strength] impactOccurred];
}

// ---- What the player can call up ---------------------------------------------------------------------------------------------

const std::vector<Function>& Functions() {
  static const std::vector<Function> all = {
      {@"save", @"Save State", @"square.and.arrow.down", @"savestate"},
      {@"load", @"Quick Load", @"square.and.arrow.up", @"quickload"},
      {@"states", @"All States", @"square.stack", @"viewsavestates"},
      {@"forward", @"Fast Forward", @"forward.fill", @"fastforward"},
      {@"rewind", @"Rewind", @"backward.fill", @"rewind"},
      {@"slow", @"Slow Motion", @"slowmo", nil},
      {@"skins", @"Skins", @"gamecontroller", @"skin"},
      {@"nextskin", @"Next Skin", @"paintbrush", nil},
      {@"edit", @"Edit Layout", @"square.resize", @"flex-fill"},
      {@"triggers", @"Extra Buttons", @"plus.circle", @"triggerpro"},
      {@"shaders", @"Shaders", @"sparkles.tv", @"shaders"},
      {@"palette", @"Palette", @"paintpalette", nil},
      {@"scaling", @"Scaling", @"aspectratio", @"proportions"},
      {@"screens", @"Screens", @"rectangle.split.1x2", nil},
      {@"swap", @"Swap Screens", @"arrow.up.arrow.down.square", nil},
      {@"pixels", @"Pixels", @"square.grid.3x3", nil},
      {@"hide", @"Hide Controls", @"eye.slash", @"hidecontrols"},
      {@"turn", @"Orientation", @"rotate.right", @"autorotate"},
      {@"volume", @"Sound", @"speaker.wave.2.fill", @"volume"},
      {@"haptics", @"Haptics", @"iphone.radiowaves.left.and.right", @"rumble"},
      {@"analog", @"Analog Sticks", @"l.joystick", nil},
      {@"keyboard", @"Keyboard", @"keyboard", nil},
      {@"gamemenu", @"ScummVM Menu", @"list.bullet.rectangle", nil},
      {@"disc", @"Change Disc", @"opticaldisc", nil},
      {@"pads", @"Controller", @"gamecontroller.fill", @"controller"},
      {@"cheats", @"Cheats", @"wand.and.stars", @"cheat"},
      {@"trophies", @"Achievements", @"trophy", @"retroachievements"},
      {@"net", @"Netplay", @"person.2.fill", @"online"},
      {@"screenshot", @"Screenshot", @"camera", @"screenshot"},
      {@"clip", @"Clips", @"record.circle", nil},
      {@"airplay", @"TV Mode", @"airplay.video", @"airplay"},
      {@"manual", @"Manual", @"book", @"manuals"},
      {@"savefile", @"Save File", @"externaldrive", @"importgamesave"},
      {@"options", @"Core Settings", @"slider.horizontal.3", nil},
      {@"core", @"Switch Core", @"cpu", @"core"},
      {@"jit", @"JIT", @"bolt", nil},
      {@"system", @"System Files", @"folder", nil},
      {@"vram", @"SNES VRAM", @"memorychip", nil},
      {@"restart", @"Restart", @"arrow.counterclockwise", @"refresh"},
      {@"shortcuts", @"Shortcuts", @"square.grid.3x1.below.line.grid.1x2", nil},
      {@"order", @"Menu Order", @"arrow.up.arrow.down", nil},
      {@"quit", @"Quit", @"xmark.circle", @"quit"},
  };
  return all;
}

const Function* FunctionNamed(NSString* id) {
  for (const Function& each : Functions()) {
    if ([each.id isEqualToString:id]) {
      return &each;
    }
  }
  return nullptr;
}

bool Offered(NSString* id) {
  const std::string machine = g_machine->id, core = ChosenCore().id;
  if ([id isEqualToString:@"palette"]) {
    return core == "nestopia" || (core == "mgba" && machine != "gba") || core == "gambatte" || (core == "vbam" && machine != "gba");
  }
  if ([id isEqualToString:@"vram"]) {
    return core == "bsnes";
  }
  if ([id isEqualToString:@"screens"] || [id isEqualToString:@"swap"]) {
    return g_machine->twin;
  }
  if ([id isEqualToString:@"system"]) {
    return g_machine->files;
  }
  if ([id isEqualToString:@"analog"]) {
    return machine == "ps1";
  }
  if ([id isEqualToString:@"disc"]) {
    return g_run && g_run->discs > 1;
  }
  if ([id isEqualToString:@"keyboard"]) {
    return g_machine->desk;
  }
  if ([id isEqualToString:@"gamemenu"]) {
    return machine == "scummvm";
  }
  if ([id isEqualToString:@"cheats"]) {  // the others' cores take none; arcade: among the core's settings, by name
    static const std::set<std::string> kNone = {"pce", "arcade", "dc", "ngp", "vb", "lynx", "a26", "a78", "dos", "scummvm"};
    if (kNone.contains(machine) || core == "yabause") {
      return false;
    }
  }
  if ([id isEqualToString:@"trophies"] && (core == "mame" || !g_machine->achievements)) {
    return false;  // the site knows FinalBurn Neo's sets
  }
  if ([id isEqualToString:@"savefile"]) {  // these keep theirs in a way of their own, in Saves, or have none
    static const std::set<std::string> kOwn = {"arcade", "dc", "saturn", "ngp", "lynx", "a26", "a78", "dos", "scummvm"};
    if (kOwn.contains(machine)) {
      return false;
    }
  }
  if ([id isEqualToString:@"rewind"] && g_machine->large_states) {
    return false;
  }
  if ([id isEqualToString:@"save"] || [id isEqualToString:@"load"] || [id isEqualToString:@"states"]) {
    return machine != "scummvm";  // it saves by itself, and has its own menu
  }
  if ([id isEqualToString:@"jit"]) {
    return ChosenCore().code_mb > 0;
  }
  if ([id isEqualToString:@"rewind"] || [id isEqualToString:@"cheats"] || [id isEqualToString:@"trophies"]) {
    return !g_machine->heavy;
  }
  if ([id isEqualToString:@"savefile"]) {
    return !g_machine->heavy;  // a 3DS game's is a folder, in Saves
  }
  if ([id isEqualToString:@"net"]) {
    return g_machine->players > 1 && !g_machine->large_states && machine != "saturn";
  }
  return true;
}

UIImage* IconOf(const Function& function, CGFloat size) {
  UIImageSymbolConfiguration* look = [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightMedium];
  UIImage* own = function.icon ? [UIImage imageNamed:[@"manic-" stringByAppendingString:function.icon] inBundle:Part()
                                       withConfiguration:look] : nil;
  return own ?: [UIImage systemImageNamed:function.symbol withConfiguration:look] ?: [UIImage systemImageNamed:@"circle" withConfiguration:look];
}

}  // namespace xr
