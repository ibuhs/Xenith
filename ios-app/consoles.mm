#import "consoles.h"

#include <algorithm>

#import "emulators.h"
#import "host.h"
#import "switch_games.h"

namespace xenith {

const std::vector<ConsoleFacts>& PlayableConsoles() {
  static const std::vector<ConsoleFacts> all = [] {
    std::vector<ConsoleFacts> found;
    for (const ConsoleFacts& one : {
             ConsoleFacts{"xbox360", @"Xbox 360", @"Microsoft", 2005, "xbox360"}, {"xbox", @"Xbox", @"Microsoft", 2001, "xbox"},
             {"ps2", @"PlayStation 2", @"Sony", 2000, "ps2"}, {"psp", @"PSP", @"Sony", 2004, "psp"},
             {"vita", @"PlayStation Vita", @"Sony", 2011, "vita"}, {"wiiu", @"Wii U", @"Nintendo", 2012, "wiiu"},
             {"gamecube", @"GameCube", @"Nintendo", 2001, "wii"}, {"wii", @"Wii", @"Nintendo", 2006, "wii"},
             {"switch", @"Switch", @"Nintendo", 2017, "switch"}, {"switch2", @"Switch 2", @"Nintendo", 2025, ""},
             {"nes", @"NES", @"Nintendo", 1983, "retro"}, {"snes", @"SNES", @"Nintendo", 1990, "retro"},
             {"gb", @"Game Boy", @"Nintendo", 1989, "retro"}, {"gbc", @"Game Boy Color", @"Nintendo", 1998, "retro"},
             {"gba", @"Game Boy Advance", @"Nintendo", 2001, "retro"}, {"nds", @"Nintendo DS", @"Nintendo", 2004, "retro"},
             {"3ds", @"Nintendo 3DS", @"Nintendo", 2011, "retro"}, {"n64", @"Nintendo 64", @"Nintendo", 1996, "retro"},
             {"ps1", @"PlayStation", @"Sony", 1994, "retro"}, {"dc", @"Dreamcast", @"Sega", 1998, "retro"},
             {"saturn", @"Saturn", @"Sega", 1994, "retro"}, {"md", @"Mega Drive", @"Sega", 1988, "retro"},
             {"ms", @"Master System", @"Sega", 1985, "retro"}, {"gg", @"Game Gear", @"Sega", 1990, "retro"},
             {"pce", @"PC Engine", @"NEC", 1987, "retro"}, {"arcade", @"Arcade", @"Many makers", 0, "retro"},
             {"ngp", @"Neo Geo Pocket", @"SNK", 1998, "retro"}, {"ws", @"WonderSwan", @"Bandai", 1999, "retro"},
             {"vb", @"Virtual Boy", @"Nintendo", 1995, "retro"}, {"lynx", @"Atari Lynx", @"Atari", 1989, "retro"},
             {"a26", @"Atari 2600", @"Atari", 1977, "retro"}, {"a78", @"Atari 7800", @"Atari", 1986, "retro"},
             {"dos", @"DOS", @"PC games", 1981, "retro"}, {"scummvm", @"ScummVM", @"Adventure games", 0, "retro"}}) {
      // Native games play a console too, where there is no emulator for it.
      const bool native = std::ranges::any_of(Games(), [&](const Game& game) { return game.console == one.id; });
#if XENITH_PREVIEW
      if ([NSProcessInfo.processInfo.arguments containsObject:@"--all-consoles"]) {
        found.push_back(one);
        continue;
      }
#endif
      if (native || (!one.part.empty() && EmulatorPlays(one.part, one.id)) || (one.id == "switch" && HasSwitchPart())) {
        found.push_back(one);
      }
    }
    return found;
  }();
  return all;
}

UIImage* ConsolePhoto(const std::string& console) {
  static NSCache<NSString*, UIImage*>* const kept = [NSCache new];
  NSString* name = @(console.c_str());
  UIImage* photo = [kept objectForKey:name];
  if (!photo) {
    NSString* file = [NSBundle.mainBundle pathForResource:name ofType:@"heic" inDirectory:@"consoles"];
    photo = file ? [[UIImage imageWithContentsOfFile:file] imageByPreparingForDisplay] : nil;
    if (photo) {
      [kept setObject:photo forKey:name];
    }
  }
  return photo;
}

}  // namespace xenith
