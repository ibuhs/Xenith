#include "drive_shelf.h"

#include "unpack/unpack.h"

#include <algorithm>
#include <map>
#include <set>

namespace xenith {

namespace {

std::string Small(std::string_view text) {
  std::string out(text);
  for (char& c : out) {
    c = c >= 'A' && c <= 'Z' ? char(c + 32) : c;
  }
  return out;
}

std::string Ending(std::string_view name) {
  const size_t dot = name.rfind('.');
  return dot == std::string_view::npos || dot == 0 ? "" : Small(name.substr(dot + 1));
}
std::string Stem(std::string_view name) {
  const size_t dot = name.rfind('.');
  return std::string(dot == std::string_view::npos || dot == 0 ? name : name.substr(0, dot));
}

// An ending that belongs to one console only.
std::string ConsoleOfEnding(const std::string& ending) {
  static const std::map<std::string, std::string, std::less<>> kKnown = {
      {"nes", "nes"}, {"fds", "nes"}, {"sfc", "snes"}, {"smc", "snes"}, {"gb", "gb"}, {"gbc", "gbc"}, {"gba", "gba"}, {"nds", "nds"},
      {"3ds", "3ds"}, {"cci", "3ds"}, {"cxi", "3ds"}, {"3dsx", "3ds"}, {"n64", "n64"}, {"z64", "n64"}, {"v64", "n64"}, {"md", "md"},
      {"gen", "md"}, {"smd", "md"}, {"sms", "ms"}, {"sg", "ms"}, {"gg", "gg"}, {"pce", "pce"}, {"sgx", "pce"}, {"gcm", "gamecube"},
      {"wbfs", "wii"}, {"wad", "wii"}, {"wua", "wiiu"}, {"wud", "wiiu"}, {"wux", "wiiu"}, {"nsp", "switch"}, {"xci", "switch"}, {"vpk", "vita"},
      {"cso", "psp"}, {"pbp", "psp"}, {"zar", "xbox360"}, {"gdi", "dc"}, {"cdi", "dc"}, {"ngp", "ngp"}, {"ngc", "ngp"}, {"ws", "ws"},
      {"wsc", "ws"}, {"vb", "vb"}, {"lnx", "lynx"}, {"a26", "a26"}, {"a78", "a78"}};
  const auto at = kKnown.find(ending);
  return at == kKnown.end() ? "" : at->second;
}

// Endings several consoles share: the folder decides.
bool Shared(const std::string& ending) {
  static const std::set<std::string, std::less<>> kShared = {"iso", "chd", "cue", "m3u", "ccd", "bin", "rvz", "gcz", "ciso", "wia", "zip"};
  return kShared.contains(ending);
}

// Which endings a console's folder is believed for: a .iso among NES games is not a NES game.
bool Fits(const std::string& console, const std::string& ending) {
  static const std::set<std::string, std::less<>> kDiscs = {"ps1", "ps2", "psp", "saturn", "dc", "pce", "gamecube", "wii", "xbox", "xbox360", "md", "dos"};
  if (ending == "zip") {  // stands for all archives
    return !console.empty();  // unpacked on the phone when its emulator does not take it packed
  }
  if (ending == "rvz" || ending == "gcz" || ending == "ciso" || ending == "wia") {
    return console == "gamecube" || console == "wii";
  }
  if (ending == "bin") {
    return console == "md" || console == "a26" || console == "a78" || console == "ps1" || console == "nes";
  }
  return kDiscs.contains(console);
}

std::string Squeezed(std::string_view text) {
  std::string out;
  for (const char c : Small(text)) {
    if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || (c & 0x80)) {
      out += c;
    }
  }
  return out;
}

}  // namespace

std::string ConsoleOfFolder(std::string_view name) {
  static const std::map<std::string, std::string, std::less<>> kNames = {
      {"xbox360", "xbox360"}, {"x360", "xbox360"}, {"xbox", "xbox"}, {"ogxbox", "xbox"}, {"originalxbox", "xbox"},
      {"playstation", "ps1"}, {"playstation1", "ps1"}, {"psx", "ps1"}, {"ps1", "ps1"}, {"psone", "ps1"},
      {"playstation2", "ps2"}, {"ps2", "ps2"}, {"psp", "psp"}, {"playstationportable", "psp"},
      {"psvita", "vita"}, {"vita", "vita"}, {"playstationvita", "vita"},
      {"wii", "wii"}, {"wiiu", "wiiu"}, {"gamecube", "gamecube"}, {"gc", "gamecube"}, {"ngc", "gamecube"}, {"switch", "switch"}, {"nx", "switch"},
      {"nes", "nes"}, {"famicom", "nes"}, {"entertainmentsystem", "nes"}, {"snes", "snes"}, {"superfamicom", "snes"}, {"sfc", "snes"},
      {"supernintendoentertainmentsystem", "snes"}, {"supernintendo", "snes"}, {"supernes", "snes"}, {"gb", "gb"}, {"gameboy", "gb"}, {"gbc", "gbc"}, {"gameboycolor", "gbc"},
      {"gba", "gba"}, {"gameboyadvance", "gba"}, {"nds", "nds"}, {"ds", "nds"}, {"3ds", "3ds"}, {"n3ds", "3ds"}, {"n64", "n64"}, {"64", "n64"},
      {"dreamcast", "dc"}, {"dc", "dc"}, {"saturn", "saturn"}, {"megadrive", "md"}, {"genesis", "md"}, {"megadrivegenesis", "md"}, {"md", "md"},
      {"mastersystem", "ms"}, {"mastersystemmarkiii", "ms"}, {"sms", "ms"}, {"gamegear", "gg"}, {"gg", "gg"},
      {"pcengine", "pce"}, {"turbografx16", "pce"}, {"tg16", "pce"}, {"pce", "pce"}, {"pcenginecd", "pce"}, {"pcengineturbografx16", "pce"},
      {"arcade", "arcade"}, {"mame", "arcade"}, {"fbneo", "arcade"}, {"fba", "arcade"}, {"neogeopocket", "ngp"}, {"neogeopocketcolor", "ngp"},
      {"ngp", "ngp"}, {"wonderswan", "ws"}, {"wonderswancolor", "ws"}, {"ws", "ws"}, {"virtualboy", "vb"}, {"vb", "vb"}, {"lynx", "lynx"},
      {"atarilynx", "lynx"}, {"atari2600", "a26"}, {"2600", "a26"}, {"atari7800", "a78"}, {"7800", "a78"}, {"dos", "dos"}, {"msdos", "dos"},
      {"scummvm", "scummvm"}};
  std::string plain = Squeezed(name.substr(0, name.find_first_of("([")));
  for (const char* maker : {"", "nintendo", "sony", "sega", "microsoft", "bandai", "snk", "nec"}) {
    std::string rest = plain;
    // "Nintendo - Nintendo DS": the maker may be there twice.
    for (const std::string_view front = maker; !front.empty() && rest.size() > front.size() && rest.starts_with(front);) {
      rest.erase(0, front.size());
    }
    for (const char* tail : {"", "roms", "games", "isos"}) {
      std::string one = rest;
      if (const std::string_view end = tail; !end.empty() && one.size() > end.size() && one.ends_with(end)) {
        one.erase(one.size() - end.size());
      }
      if (const auto at = kNames.find(one); at != kNames.end()) {
        return at->second;
      }
    }
  }
  return "";
}

std::string TitleOfFile(const std::string& name) {
  std::string out;
  int deep = 0;
  std::string disc;
  const std::string stem = Stem(name);
  for (size_t i = 0; i < stem.size(); ++i) {
    const char c = stem[i];
    if (c == '(' || c == '[') {
      if (!deep++) {
        const std::string rest = Small(std::string_view(stem).substr(i + 1, 7));
        if (rest.starts_with("disc ") || rest.starts_with("disk ")) {
          disc = " (Disc " + stem.substr(i + 6, 1) + ")";
        }
      }
    } else if (c == ')' || c == ']') {
      deep = std::max(0, deep - 1);
    } else if (!deep) {
      out += c == '_' ? ' ' : c;
    }
  }
  std::string tidy;
  for (const char c : out) {
    if (c != ' ' || (!tidy.empty() && tidy.back() != ' ')) {
      tidy += c;
    }
  }
  while (!tidy.empty() && (tidy.back() == ' ' || tidy.back() == '-')) {
    tidy.pop_back();
  }
  // "Legend of Zelda, The - A Link to the Past"
  if (const size_t at = tidy.find(", The"); at != std::string::npos && (at + 5 == tidy.size() || tidy[at + 5] == ' ')) {
    tidy = "The " + tidy.substr(0, at) + tidy.substr(at + 5);
  }
  return tidy.empty() ? stem : tidy + disc;
}

std::string PlainTitle(std::string_view title) {
  std::string plain = Squeezed(title);
  return plain.starts_with("the") && plain.size() > 6 ? plain.substr(3) : plain;
}

bool WorthALook(std::string_view folder) {
  static const std::set<std::string, std::less<>> kNot = {"bios", "firmware", "keys", "system", "saves", "save", "savestates", "states", "screenshots",
      "xenithlists", "cheats", "updates", "update", "dlc", "media", "images", "boxart", "covers", "manuals", "videos", "recyclebin", "recycle", "systemvolumeinformation",
      "artwork", "downloadedmedia"};
  return !folder.empty() && folder[0] != '.' && folder[0] != '@' && folder[0] != '#' && folder[0] != '$' && !kNot.contains(Squeezed(folder));
}

bool InsideOfAGame(const std::vector<std::string>& folders) {
  std::set<std::string> here;
  for (const std::string& folder : folders) {
    here.insert(Small(folder));
  }
  return (here.contains("code") && here.contains("content") && here.contains("meta")) ||  // Wii U
         (here.contains("romfs") || here.contains("exefs")) || here.contains("ps3_game") || here.contains("sce_sys") || here.contains("$systemupdate");
}

std::vector<ShelfItem> GamesInFolder(const std::string& folder, const std::vector<ShelfFile>& files) {
  std::string console;  // the innermost folder that names one
  for (size_t from = 0; from < folder.size();) {
    const size_t end = std::min(folder.find('/', from), folder.size());
    if (std::string named = ConsoleOfFolder(std::string_view(folder).substr(from, end - from)); !named.empty()) {
      console = std::move(named);
    }
    from = end + 1;
  }
  // What a list or a sheet stands for: whatever begins with its name, or, when it is the only one, every track here.
  std::vector<std::string> lists, sheets;
  for (const ShelfFile& file : files) {
    const std::string ending = Ending(file.name);
    if (ending == "m3u") {
      lists.push_back(Small(Stem(file.name)));
    } else if (ending == "cue" || ending == "gdi" || ending == "ccd") {
      sheets.push_back(Small(Stem(file.name)));
    }
  }
  const auto owner = [](const std::vector<std::string>& owners, const std::string& stem) -> const std::string* {
    const std::string* best = nullptr;
    for (const std::string& one : owners) {
      if (stem.starts_with(one) && (!best || one.size() > best->size())) {
        best = &one;
      }
    }
    return best ? best : owners.size() == 1 ? &owners[0] : nullptr;
  };
  std::vector<ShelfItem> games;
  std::map<std::string, uint64_t> parts;  // a sheet's name to the size of what belongs to it
  std::map<std::string, size_t> heads;
  std::vector<std::string> names;
  for (const ShelfFile& file : files) {
    names.push_back(file.name);
  }
  for (const ShelfFile& file : files) {
    const bool packed = !file.name.empty() && IsArchiveName(file.name);
    const std::string ending = packed ? "zip" : Ending(file.name), stem = Small(Stem(file.name));
    if (file.name.empty() || file.name[0] == '.' || ending.empty()) {
      continue;
    }
    const bool list = ending == "m3u", sheet = ending == "cue" || ending == "gdi" || ending == "ccd";
    const bool track = ending == "bin" || ending == "img" || ending == "raw" || ending == "sub" || ending == "wav";
    if (!list && !lists.empty() && (sheet || track || ending == "chd" || ending == "iso")) {
      if (const std::string* of = owner(lists, stem)) {
        parts["m3u " + *of] += file.size;
        continue;
      }
    }
    if (track && !sheets.empty()) {
      if (const std::string* of = owner(sheets, stem)) {
        parts["cue " + *of] += file.size;
        continue;
      }
    }
    std::string own = ConsoleOfEnding(ending);
    // A .pbp or .cso among PlayStation games is one of theirs.
    if ((ending == "pbp" && console == "ps1") || (ending == "cso" && console == "ps2") || (ending == "cdi" && console == "saturn") ||
        (ending == "gb" && console == "gbc") || (ending == "gcm" && console == "wii")) {
      own = console;
    }
    if (own.empty()) {
      if (!Shared(ending)) {
        continue;
      }
      const bool archive = ending == "zip";
      if (!console.empty() && Fits(console, ending)) {
        own = console;
      } else if (archive || ending == "bin" || !console.empty()) {
        continue;  // anything at all may be in there
      } else if (ending == "rvz" || ending == "gcz" || ending == "ciso" || ending == "wia") {
        own = file.size > 1'500'000'000 ? "wii" : "gamecube";  // a GameCube disc holds 1.46 GB
      }
    }
    uint64_t size = file.size;
    if (packed) {
      const ArchiveSet set = PartsOf(file.name, names);
      if (FaceOf(set) != file.name) {
        continue;  // its first part stands for it
      }
      size = 0;
      for (const ShelfFile& part : files) {
        size += std::ranges::contains(set.parts, part.name) ? part.size : 0;
      }
    }
    if (list || sheet) {
      heads[(list ? "m3u " : "cue ") + stem] = games.size();
    }
    games.push_back({folder.empty() ? file.name : folder + "/" + file.name, size, own, TitleOfFile(packed ? ArchiveTitle(file.name) + ".zip" : file.name)});
  }
  for (const auto& [name, size] : parts) {
    if (const auto at = heads.find(name); at != heads.end()) {
      games[at->second].size += size;
    }
  }
  return games;
}

}  // namespace xenith
