// Discs (PlayStation, PC Engine CD), arcade sets and system files: what a file is, and how it comes into the ROMs folder.
//
//   ROMs/<console>/<game>.chd|.pbp|.zip      one file
//   ROMs/<console>/<game>/<game>.cue|.m3u    with its tracks, or its discs, beside it
//   System/<console>/                        what the console itself needs
//
// arcade.tsv has the sets the two arcade cores know: name, F (FinalBurn Neo), M (MAME) or B (both), title, parent.

#import "discs.h"

#import <CommonCrypto/CommonDigest.h>

#include <sys/stat.h>
#include <zlib.h>

#include <set>
#include <unordered_map>

#include "libchdr/include/libchdr/chd.h"

namespace xr {

namespace {

NSString* Ending(NSString* path) { return path.pathExtension.lowercaseString; }
bool Among(NSString* ending, NSArray<NSString*>* list) { return [list containsObject:ending]; }

off_t SizeOf(NSString* path) {
  struct stat about;
  return stat(path.fileSystemRepresentation, &about) == 0 && S_ISREG(about.st_mode) ? about.st_size : -1;
}

NSString* TextOf(NSString* path) {
  NSData* data = SizeOf(path) < (1 << 20) ? [NSData dataWithContentsOfFile:path] : nil;
  if (!data) {
    return nil;
  }
  return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
             ?: [[NSString alloc] initWithData:data encoding:NSShiftJISStringEncoding]
             ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
}
NSArray<NSString*>* LinesOf(NSString* path) {
  NSMutableArray* lines = [NSMutableArray array];
  for (NSString* line in [TextOf(path) componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
    [lines addObject:[line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
  }
  return lines;
}

// A file named inside another one: beside it, whatever folder was named, and however its letters are written.
NSString* Beside(NSString* path, NSString* name) {
  name = [name stringByReplacingOccurrencesOfString:@"\\" withString:@"/"].lastPathComponent;
  NSString* folder = path.stringByDeletingLastPathComponent;
  NSString* exact = [folder stringByAppendingPathComponent:name];
  if (!name.length || [NSFileManager.defaultManager fileExistsAtPath:exact]) {
    return name.length ? exact : nil;
  }
  for (NSString* each in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil]) {
    if ([each caseInsensitiveCompare:name] == NSOrderedSame) {
      return [folder stringByAppendingPathComponent:each];
    }
  }
  return exact;  // it may be readable although the folder cannot be listed; if not, opening it says so
}

struct CueTrack {
  int number = 0;
  NSString* named;       // as the .cue has it
  int sector = 0, user = 0;  // 0: sound
  int start = 0;         // frames in its file
};
std::vector<CueTrack> TracksOf(NSString* cue) {
  std::vector<CueTrack> tracks;
  NSString* file = nil;
  for (NSString* line in LinesOf(cue)) {
    NSString* upper = line.uppercaseString;
    if ([upper hasPrefix:@"FILE "]) {
      const NSRange first = [line rangeOfString:@"\""], last = [line rangeOfString:@"\"" options:NSBackwardsSearch];
      if (first.location != NSNotFound && last.location > first.location) {
        file = [line substringWithRange:NSMakeRange(first.location + 1, last.location - first.location - 1)];
      } else {
        const NSRange kind = [line rangeOfString:@" " options:NSBackwardsSearch];
        file = kind.location > 5 ? [line substringWithRange:NSMakeRange(5, kind.location - 5)] : nil;
      }
    } else if ([upper hasPrefix:@"TRACK "] && file) {
      CueTrack track;
      track.number = [line substringFromIndex:6].intValue;
      track.named = file;
      if ([upper containsString:@"MODE1/2048"]) {
        track.sector = 2048;
      } else if ([upper containsString:@"MODE1/2352"]) {
        track.sector = 2352, track.user = 16;
      } else if ([upper containsString:@"MODE2/2352"] || [upper containsString:@"CDI/2352"]) {
        track.sector = 2352, track.user = 24;
      } else if ([upper containsString:@"MODE2/2336"]) {
        track.sector = 2336, track.user = 8;
      }
      tracks.push_back(track);
    } else if ([upper hasPrefix:@"INDEX 01"] && !tracks.empty()) {
      int minutes = 0, seconds = 0, frames = 0;
      if (sscanf(line.UTF8String + 8, "%d:%d:%d", &minutes, &seconds, &frames) == 3) {
        tracks.back().start = (minutes * 60 + seconds) * 75 + frames;
      }
    }
  }
  return tracks;
}

// The files a disc's description names, with the names it gives them.
struct Piece {
  NSString *path, *name;
};
std::vector<Piece> PartsOf(NSString* path) {
  std::vector<Piece> parts;
  NSString* ending = Ending(path);
  if ([ending isEqualToString:@"cue"]) {
    NSMutableSet* seen = [NSMutableSet set];
    for (const CueTrack& track : TracksOf(path)) {
      NSString* name = [track.named stringByReplacingOccurrencesOfString:@"\\" withString:@"/"].lastPathComponent;
      if (name.length && ![seen containsObject:name]) {
        [seen addObject:name];
        parts.push_back({Beside(path, name), name});
      }
    }
  } else if ([ending isEqualToString:@"ccd"]) {
    NSString* stem = path.lastPathComponent.stringByDeletingPathExtension;
    for (NSString* other in @[ @"img", @"sub" ]) {
      NSString* name = [stem stringByAppendingPathExtension:other];
      NSString* file = Beside(path, name);
      if ([other isEqualToString:@"img"] || SizeOf(file) > 0) {
        parts.push_back({file, name});
      }
    }
  } else if ([ending isEqualToString:@"m3u"]) {
    for (NSString* line in LinesOf(path)) {
      if (line.length && ![line hasPrefix:@"#"]) {
        NSString* name = [line stringByReplacingOccurrencesOfString:@"\\" withString:@"/"].lastPathComponent;
        parts.push_back({Beside(path, name), name});
      }
    }
  }
  return parts;
}

uint32_t Word(const uint8_t* at) { return uint32_t(at[0]) | uint32_t(at[1]) << 8 | uint32_t(at[2]) << 16 | uint32_t(at[3]) << 24; }

}  // namespace

// ---- Reading a disc ---------------------------------------------------------------------------------------------------

Disc::~Disc() {
  if (file_) {
    fclose(file_);
  }
  if (chd_) {
    chd_close(static_cast<chd_file*>(chd_));
  }
}

bool Disc::OpenFile(NSString* path, uint64_t offset, int sector, int user) {
  file_ = path ? fopen(path.fileSystemRepresentation, "rb") : nullptr;
  offset_ = offset;
  sector_ = sector;
  user_ = user;
  if (file_ && !sector) {  // not known: raw sectors begin with a mark
    static const uint8_t kMark[12] = {0, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 0};
    uint8_t head[16] = {};
    const bool raw = fread(head, 1, 16, file_) == 16 && memcmp(head, kMark, 12) == 0;
    sector_ = raw ? 2352 : 2048;
    user_ = raw ? (head[15] == 2 ? 24 : 16) : 0;
  }
  return file_ != nullptr;
}

bool Disc::OpenCue(NSString* path, int track) {
  for (const CueTrack& each : TracksOf(path)) {
    if (track ? each.number == track : each.sector != 0) {
      const int sector = each.sector ?: 2352;
      first = uint32_t(each.start);
      return OpenFile(Beside(path, each.named), uint64_t(each.start) * uint64_t(sector), sector, each.user);
    }
  }
  return false;
}

bool Disc::OpenChd(NSString* path, int track) {
  chd_file* chd = nullptr;
  if (chd_open(path.fileSystemRepresentation, CHD_OPEN_READ, nullptr, &chd) != CHDERR_NONE) {
    return false;
  }
  chd_ = chd;
  uint32_t frame = 0, on_disc = 0;
  for (uint32_t i = 0; i < 99; ++i) {
    char text[256] = "", type[64] = "", sub[64] = "", gap_type[64] = "", gap_sub[64] = "";
    uint32_t length = 0;
    int number = 0, frames = 0, gap = 0, after = 0;
    if (chd_get_metadata(chd, CDROM_TRACK_METADATA2_TAG, i, text, sizeof(text) - 1, &length, nullptr, nullptr) == CHDERR_NONE) {
      sscanf(text, "TRACK:%d TYPE:%63s SUBTYPE:%63s FRAMES:%d PREGAP:%d PGTYPE:%63s PGSUB:%63s POSTGAP:%d", &number, type, sub, &frames,
             &gap, gap_type, gap_sub, &after);
    } else if (chd_get_metadata(chd, CDROM_TRACK_METADATA_TAG, i, text, sizeof(text) - 1, &length, nullptr, nullptr) == CHDERR_NONE) {
      sscanf(text, "TRACK:%d TYPE:%63s SUBTYPE:%63s FRAMES:%d", &number, type, sub, &frames);
    } else {
      break;
    }
    const std::string kind = type;
    const bool sound = kind == "AUDIO";
    if (track ? number == track : !sound) {
      const int kept = gap_type[0] == 'V' ? gap : 0;  // the gap before the track is in the file
      offset_ = frame + uint32_t(kept);
      first = on_disc + uint32_t(gap);
      sector_ = 2352;
      user_ = kind == "MODE1_RAW" ? 16 : kind == "MODE2_RAW" ? 24 : kind == "MODE2_FORM_MIX" ? 8 : 0;
      const chd_header* header = chd_get_header(chd);
      if (header->hunkbytes % 2448 || !header->hunkbytes) {
        return false;
      }
      hunk_.resize(header->hunkbytes);
      return true;
    }
    frame += uint32_t(frames + 3) / 4 * 4;  // each track starts at a multiple of four
    on_disc += uint32_t(frames) + (gap_type[0] == 'V' ? 0 : uint32_t(gap));
  }
  return false;
}

bool Disc::Open(NSString* path, int track) {
  NSString* ending = Ending(path);
  if ([ending isEqualToString:@"m3u"]) {
    const std::vector<Piece> parts = PartsOf(path);
    return !parts.empty() && ![Ending(parts[0].path) isEqualToString:@"m3u"] && Open(parts[0].path, track);
  }
  if ([ending isEqualToString:@"chd"]) {
    return OpenChd(path, track);
  }
  if ([ending isEqualToString:@"cue"]) {
    return OpenCue(path, track);
  }
  if ([ending isEqualToString:@"ccd"]) {
    const std::vector<Piece> parts = PartsOf(path);
    return track < 2 && !parts.empty() && OpenFile(parts[0].path, 0, 0, 0);
  }
  return track < 2 && OpenFile(path, 0, 0, 0);
}

size_t Disc::Read(uint32_t sector, void* to, size_t bytes) {
  bytes = std::min<size_t>(bytes, 2048);
  if (chd_) {
    const uint32_t each = uint32_t(hunk_.size() / 2448), frame = uint32_t(offset_) + sector;
    if (each == 0) {
      return 0;
    }
    if (hunk_number_ != frame / each) {
      hunk_number_ = frame / each;
      if (chd_read(static_cast<chd_file*>(chd_), hunk_number_, hunk_.data()) != CHDERR_NONE) {
        hunk_number_ = UINT32_MAX;
        return 0;
      }
    }
    memcpy(to, hunk_.data() + size_t(frame % each) * 2448 + size_t(user_), bytes);
    return bytes;
  }
  if (!file_ || fseeko(file_, off_t(offset_ + uint64_t(sector) * uint64_t(sector_) + uint64_t(user_)), SEEK_SET) != 0) {
    return 0;
  }
  return fread(to, 1, bytes, file_);
}

bool IsDisc(NSString* path) {
  return Among(Ending(path), @[ @"cue", @"ccd", @"m3u", @"chd", @"pbp", @"iso", @"img", @"bin" ]);
}

std::string DiscConsole(NSString* path) {
  if ([Ending(path) isEqualToString:@"pbp"]) {  // a PlayStation game made for the PSP, not a PSP program
    FILE* file = fopen(path.fileSystemRepresentation, "rb");
    uint8_t head[40] = {};
    char mark[13] = "";
    const bool good = file && fread(head, 1, 40, file) == 40 && memcmp(head, "\0PBP", 4) == 0 &&
                      fseeko(file, off_t(Word(head + 0x24)), SEEK_SET) == 0 && fread(mark, 1, 12, file) == 12;
    if (file) {
      fclose(file);
    }
    return good && (strncmp(mark, "PSISOIMG", 8) == 0 || strncmp(mark, "PSTITLEIMG", 10) == 0) ? "ps1" : "";
  }
  Disc disc;
  std::array<uint8_t, 2048> sector{};
  if (!disc.Open(path)) {
    return "";
  }
  if (disc.Read(1, sector.data(), 2048) == 2048 && memcmp(sector.data() + 0x20, "PC Engine CD-ROM SYSTEM", 23) == 0) {
    return "pce";
  }
  if (disc.Read(16, sector.data(), 2048) != 2048 || memcmp(sector.data() + 1, "CD001", 5) != 0 || memcmp(sector.data() + 8, "PLAYSTATION", 11) != 0) {
    return "";
  }
  // Both PlayStations' discs say so; the second one's start their program with BOOT2.
  const uint32_t root = Word(sector.data() + 158), length = std::min<uint32_t>(Word(sector.data() + 166), 32 * 2048);
  for (uint32_t at = 0; at < length; at += 2048) {
    if (disc.Read(root + at / 2048, sector.data(), 2048) != 2048) {
      break;
    }
    for (size_t entry = 0; entry + 33 < 2048 && sector[entry]; entry += sector[entry]) {
      const size_t name = sector[entry + 32];
      if (entry + 33 + name <= 2048 && name >= 10 && strncasecmp(reinterpret_cast<const char*>(&sector[entry + 33]), "SYSTEM.CNF", 10) == 0) {
        std::array<char, 2049> text{};
        disc.Read(Word(&sector[entry + 2]), text.data(), 2048);
        return strcasestr(text.data(), "BOOT2") ? "ps2" : "ps1";
      }
    }
  }
  return "ps1";
}

bool OpenedByCore(NSString* game) {
  const Machine* machine = MachineFor(game);
  return machine && (machine->heavy || strcmp(machine->id, "arcade") == 0 || IsDisc(game));
}

bool IsCDGame(NSString* game) {
  const Machine* machine = MachineFor(game);
  return machine && strcmp(machine->id, "pce") == 0 && IsDisc(game);
}

uint32_t Fingerprint(NSString* game) {
  NSString* file = game;
  for (int i = 0; i < 2 && !PartsOf(file).empty(); ++i) {
    file = PartsOf(file)[0].path;
  }
  std::vector<uint8_t> start(size_t(1) << 20);
  FILE* in = fopen(file.fileSystemRepresentation, "rb");
  const size_t read = in ? fread(start.data(), 1, start.size(), in) : 0;
  if (in) {
    fclose(in);
  }
  const int64_t size = SizeOf(file);
  uLong sum = crc32(0, start.data(), uInt(read));
  return uint32_t(crc32(sum, reinterpret_cast<const Bytef*>(&size), sizeof(size)));
}

NSString* LaunchFile(NSString* folder) {
  NSArray<NSString*>* names = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil]
      sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
  for (NSString* ending in @[ @"m3u", @"cue", @"ccd", @"chd", @"pbp", @"iso", @"img", @"bin" ]) {
    for (NSString* name in names) {
      if ([Ending(name) isEqualToString:ending] && ![name hasPrefix:@"."]) {
        return [folder stringByAppendingPathComponent:name];
      }
    }
  }
  return nil;
}

// ---- Arcade --------------------------------------------------------------------------------------------------------------

namespace {
const std::unordered_map<std::string, ArcadeSet>& ArcadeSets() {
  static const std::unordered_map<std::string, ArcadeSet>& all = *[] {
    auto* sets = new std::unordered_map<std::string, ArcadeSet>;
    // Boards, whose programs many games need beside them.
    static const std::set<std::string> kSystems = {
        "neogeo", "neocdz", "pgm", "skns", "decocass", "stvbios", "naomi", "naomi2", "naomigd", "konamigx", "konamigv", "isgsm", "nmk004", "ym2608",
        "bubsys", "cchip", "midssio", "namcoc69", "namcoc70", "namcoc75", "coh1000c", "coh1000t", "coh1002m", "coh1002e", "coh1001l",
        "coh3002c", "coh1000a", "coh1000w", "cpzn1", "cpzn2", "tps", "taitofx1", "acpsx", "atarisy1", "atluspsx", "awbios", "hikaru", "megatech",
        "megaplay", "nss", "playch10", "hng64", "aleck64", "sys573", "sys246", "sys256", "sfcbox", "cdibios", "crysbios", "macsbios",
        "maxaflex", "galgbios", "alg_bios", "ar_bios", "aristmk5", "aristmk6", "gq863", "gts1", "iteagle", "kviper", "lindbios", "mie",
        "su2000", "shtzone", "tourvis", "triforce", "vspsx", "bctvidbs", "f355bios", "f355dlx", "airlbios", "chihiro", "sammymdl", "segasp", "ngp", "fdsbios", "spec128", "msx_msx", "channelf"};
    NSString* text = [NSString stringWithContentsOfFile:[Part().bundlePath stringByAppendingPathComponent:@"arcade.tsv"]
                                               encoding:NSUTF8StringEncoding error:nil];
    sets->reserve(13000);
    for (NSString* line in [text componentsSeparatedByString:@"\n"]) {
      NSArray<NSString*>* parts = [line componentsSeparatedByString:@"\t"];
      if (parts.count >= 4) {
        const std::string name = parts[0].UTF8String;
        (*sets)[name] = {![parts[1] isEqualToString:@"M"], ![parts[1] isEqualToString:@"F"], kSystems.contains(name), parts[2],
                         parts[3].length ? parts[3] : nil};
      }
    }
    for (const std::string& name : kSystems) {  // those no list has as a game
      if (!sets->contains(name)) {
        (*sets)[name] = {true, true, true, @(name.c_str()), nil};
      }
    }
    return sets;
  }();
  return all;
}

std::set<std::string> g_failed_arcade;  // "<core> <path>"
std::string FailureOf(NSString* game, const CoreKind& core) { return std::string(core.id) + " " + game.fileSystemRepresentation; }
}  // namespace

const ArcadeSet* ArcadeNamed(NSString* path) {
  const auto& all = ArcadeSets();
  const auto found = all.find(path.lastPathComponent.stringByDeletingPathExtension.lowercaseString.UTF8String ?: "");
  return found == all.end() ? nullptr : &found->second;
}

void ArcadeFailed(NSString* game, const CoreKind& core) { g_failed_arcade.insert(FailureOf(game, core)); }

const CoreKind* ArcadeCore(NSString* game) {
  const Machine& machine = *MachineNamed(@"arcade");
  const ArcadeSet* set = game ? ArcadeNamed(game) : nullptr;
  for (const CoreKind* each : machine.cores) {
    if (each && !(game && g_failed_arcade.contains(FailureOf(game, *each))) &&
        (!set || (each == machine.cores[0] ? set->fbneo : set->mame))) {
      return each;
    }
  }
  return nullptr;
}

// ---- System files --------------------------------------------------------------------------------------------------------

namespace {

struct SystemFile {
  const char *machine, *name, *md5;
};
constexpr SystemFile kSystemFiles[] = {
    {"ps1", "scph5500.bin", "8dd7d5296a650fac7319bce665a6a53c"}, {"ps1", "scph5501.bin", "490f666e1afb15b7362b406ed1cea246"},
    {"ps1", "scph5502.bin", "32736f17079d0b2b7024407c39bd3050"}, {"ps1", "scph1001.bin", "924e392ed05558ffdb115408c263dccf"},
    {"ps1", "scph7001.bin", "1e68c231d0896b7eadcad1d7d8e76129"}, {"ps1", "scph101.bin", "6e3735ff4c7dc899ee98981385f6f3d0"},
    {"ps1", "psxonpsp660.bin", "c53ca5908936d412331790f4426c6c33"}, {"ps1", "ps1_rom.bin", "81bbe60ba7a3d1cea1d48c14cbcc647b"},
    {"pce", "syscard3.pce", "38179df8f4ac870017db21ebcbf53114"}, {"pce", "syscard2.pce", "3cdd6614a918616bfc41c862e889dd79"},
    {"pce", "syscard1.pce", "2b7ccb3d86baa18f6402c176f3065082"}, {"pce", "gexpress.pce", "6d2cb14fc3e1f65ceb135633d1694122"},
};

NSString* DigestOf(NSData* data) {
  uint8_t sum[CC_MD5_DIGEST_LENGTH];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"  // to recognise files, not to protect any
  CC_MD5(data.bytes, CC_LONG(data.length), sum);
#pragma clang diagnostic pop
  NSMutableString* text = [NSMutableString string];
  for (const uint8_t each : sum) {
    [text appendFormat:@"%02x", each];
  }
  return text;
}

// Which console's own file this is, and the name the cores look for; {nil, nil} when it is none.
struct Known {
  NSString *machine, *name;
};
Known SystemFileOf(NSString* path) {
  const off_t size = SizeOf(path);
  NSString* name = path.lastPathComponent.lowercaseString;
  const bool ps1 = (size == 512 << 10 || size == 4 << 20) && [Ending(name) isEqualToString:@"bin"];
  const bool pce = (size == 256 << 10 || size == (256 << 10) + 512 || size == 32 << 10) && Among(Ending(name), @[ @"pce", @"bin", @"rom" ]);
  if (!ps1 && !pce) {
    return {};
  }
  NSString* sum = DigestOf([NSData dataWithContentsOfFile:path]);
  for (const SystemFile& each : kSystemFiles) {
    if ([sum isEqualToString:@(each.md5)]) {
      return {@(each.machine), @(each.name)};
    }
  }
  for (const SystemFile& each : kSystemFiles) {  // another version under the usual name
    if ([name isEqualToString:@(each.name)]) {
      return {@(each.machine), name};
    }
  }
  if (ps1 && [name rangeOfString:@"^scph[-0-9a-z]+\\.bin$" options:NSRegularExpressionSearch].location != NSNotFound) {
    return {@"ps1", [name stringByReplacingOccurrencesOfString:@"-" withString:@""]};
  }
  return {};
}

bool KeepSystemFile(NSString* path, const Known& known) {
  NSString* folder = SystemFolder(*MachineNamed(known.machine));
  NSData* data = [NSData dataWithContentsOfFile:path];
  bool good = data && [data writeToFile:[folder stringByAppendingPathComponent:known.name] atomically:YES];
  // Beetle PSX asks for one model of each region by name; another model of the same region does as well.
  static NSDictionary* const same = @{@"scph1001.bin" : @"scph5501.bin", @"scph7001.bin" : @"scph5501.bin", @"scph101.bin" : @"scph5501.bin",
                                      @"scph7003.bin" : @"scph5501.bin", @"scph1002.bin" : @"scph5502.bin", @"scph7002.bin" : @"scph5502.bin",
                                      @"scph7502.bin" : @"scph5502.bin", @"scph5552.bin" : @"scph5502.bin", @"scph1000.bin" : @"scph5500.bin",
                                      @"scph7000.bin" : @"scph5500.bin"};
  NSString* other = same[known.name] ? [folder stringByAppendingPathComponent:same[known.name]] : nil;
  if (good && other && ![NSFileManager.defaultManager fileExistsAtPath:other]) {
    [data writeToFile:other atomically:YES];
  }
  return good;
}

bool HasAny(const Machine& machine, NSArray<NSString*>* names) {
  for (NSString* name in names) {
    if (SizeOf([SystemFolder(machine) stringByAppendingPathComponent:name]) > 0) {
      return true;
    }
  }
  return false;
}

}  // namespace

NSString* SystemFileProblem(const Machine& machine, const CoreKind& core, NSString* game) {
  if (!strcmp(core.id, "mednafen.psx.hw") && !HasAny(machine, @[ @"scph5500.bin", @"scph5501.bin", @"scph5502.bin", @"psxonpsp660.bin", @"ps1_rom.bin" ])) {
    return @"Beetle PSX needs the system file (BIOS) of a PlayStation, such as scph5501.bin. Import it as you import a game, or choose "
           @"PCSX-ReARMed under Switch Core, which plays most games without one.";
  }
  if (IsCDGame(game) && !HasAny(machine, @[ @"syscard3.pce", @"syscard2.pce", @"syscard1.pce", @"gexpress.pce" ])) {
    return @"PC Engine CD games need the console's System Card, syscard3.pce. Import it as you import a game.";
  }
  return nil;
}

// ---- Import --------------------------------------------------------------------------------------------------------------

bool MayBeOurs(NSString* name) {
  return MachineFor(name) || IsDisc(name) || Among(Ending(name), @[ @"zip", @"7z", @"smd", @"rom" ]);
}

namespace {

bool IsArcade(NSString* path) {
  if (!Among(Ending(path), @[ @"zip", @"7z" ]) || !ArcadeNamed(path)) {
    return false;
  }
  if ([Ending(path) isEqualToString:@"7z"]) {
    return true;
  }
  // A console's game may have the same name as an arcade one.
  NSData* zip = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedAlways error:nil];
  const std::vector<Packed> inside = FilesInZip(zip);
  for (const Packed& each : inside) {
    if (MachineFor(each.name.lastPathComponent) || Among(Ending(each.name), @[ @"cue", @"smd" ])) {
      return false;
    }
  }
  if (inside.size() == 1 && [Ending(inside[0].name) isEqualToString:@"bin"]) {
    NSData* only = Unpack(zip, inside[0]);
    return !(only.length > 0x110 && memmem(static_cast<const uint8_t*>(only.bytes) + 0x100, 16, "SEGA", 4));
  }
  return !inside.empty();
}

NSString* CopyProblem(NSString* name) { return [NSString stringWithFormat:@"%@ could not be copied. Is there room for it?", name]; }

// "Final Fantasy VII (USA) (Disc 2)": the name without the disc, and which it is; 0 when there is no such mark.
int DiscNumber(NSString* name, NSString** rest) {
  static NSRegularExpression* const mark =
      [NSRegularExpression regularExpressionWithPattern:@"\\s*[\\(\\[](?:disc|disk|cd)\\s*([0-9]+)(?:\\s*of\\s*[0-9]+)?[\\)\\]]"
                                                options:NSRegularExpressionCaseInsensitive error:nil];
  NSTextCheckingResult* found = [mark firstMatchInString:name options:0 range:NSMakeRange(0, name.length)];
  if (!found) {
    *rest = name;
    return 0;
  }
  *rest = [name stringByReplacingCharactersInRange:found.range withString:@""];
  return [name substringWithRange:[found rangeAtIndex:1]].intValue;
}

struct OneDisc {
  NSString* path;            // its .cue, .chd, …
  std::vector<Piece> parts;   // what that names
  int number = 0;
  bool bare = false;         // only its data: a .cue is to be made
};

}  // namespace

bool IsDiscZip(NSData* zip) {
  bool data = false, name = false;
  for (const Packed& each : FilesInZip(zip)) {
    NSString* ending = Ending(each.name);
    name |= Among(ending, @[ @"cue", @"ccd", @"chd", @"m3u", @"pbp" ]);
    data |= Among(ending, @[ @"iso", @"img", @"bin" ]) && each.size > size_t(20) << 20;
  }
  return name || data;
}

bool SameAsKept(NSURL* file) {
  const off_t size = SizeOf(file.path);
  if (size <= 0 || !Among(Ending(file.path), @[ @"bin", @"img", @"iso", @"sub", @"wav", @"chd", @"cue", @"ccd", @"pbp" ])) {
    return false;
  }
  for (NSString* console in @[ @"ps1", @"pce" ]) {
    NSString* folder = [[g_documents stringByAppendingPathComponent:@"ROMs"] stringByAppendingPathComponent:console];
    for (NSString* game in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil]) {
      if (SizeOf([[folder stringByAppendingPathComponent:game] stringByAppendingPathComponent:file.lastPathComponent]) == size) {
        return true;
      }
    }
  }
  return false;
}

NSArray<NSURL*>* WholeDisc(NSURL* file) {
  NSMutableOrderedSet<NSString*>* paths = [NSMutableOrderedSet orderedSetWithObject:file.path];
  NSString* folder = file.path.stringByDeletingLastPathComponent;
  if (!IsDisc(file.path)) {
    return @[ file ];
  }
  if (Among(Ending(file.path), @[ @"bin", @"img", @"iso" ])) {  // what describes it
    NSString* stem = file.path.stringByDeletingPathExtension;
    const NSRange track = [stem rangeOfString:@"\\s*\\(Track\\s*[0-9]+\\)$" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
    NSString* plain = track.location == NSNotFound ? stem : [stem substringToIndex:track.location];
    for (NSString* each in @[ [stem stringByAppendingPathExtension:@"cue"], [plain stringByAppendingPathExtension:@"cue"],
                              [stem stringByAppendingPathExtension:@"ccd"] ]) {
      for (const Piece& piece : PartsOf(each)) {
        if ([piece.name caseInsensitiveCompare:file.lastPathComponent] == NSOrderedSame) {
          [paths addObject:each];
        }
      }
    }
  }
  // Other discs, whether by a list or by their names.
  for (NSString* path in paths.array) {
    if ([Ending(path) isEqualToString:@"m3u"]) {
      for (const Piece& piece : PartsOf(path)) {
        [paths addObject:piece.path];
      }
    }
    NSString *rest = nil, *stem = path.lastPathComponent.stringByDeletingPathExtension;
    const int number = DiscNumber(stem, &rest);
    NSString* mark = [NSString stringWithFormat:@"isc %d", number];
    for (int other = 1; number && other < 10; ++other) {
      NSString* name = [[stem stringByReplacingOccurrencesOfString:mark withString:[NSString stringWithFormat:@"isc %d", other]]
          stringByAppendingPathExtension:path.pathExtension];
      NSString* beside = [folder stringByAppendingPathComponent:name];
      if (access(beside.fileSystemRepresentation, R_OK) == 0) {
        [paths addObject:beside];
      }
    }
  }
  for (NSString* path in paths.array) {
    if (Among(Ending(path), @[ @"cue", @"ccd" ])) {
      for (const Piece& piece : PartsOf(path)) {
        [paths addObject:piece.path];
      }
    }
  }
  NSMutableArray<NSURL*>* files = [NSMutableArray array];
  for (NSString* path in paths) {
    if (SizeOf(path) >= 0) {
      [files addObject:[NSURL fileURLWithPath:path]];
    }
  }
  return files;
}

void JoinDiscs() {
  NSFileManager* manager = NSFileManager.defaultManager;
  for (NSString* console in @[ @"ps1", @"pce" ]) {
    NSString* folder = Folder(Folder(g_documents, @"ROMs"), console);
    NSMutableDictionary<NSString*, NSMutableDictionary<NSNumber*, NSString*>*>* games = [NSMutableDictionary dictionary];
    for (NSString* name in [manager contentsOfDirectoryAtPath:folder error:nil]) {
      NSString* path = [folder stringByAppendingPathComponent:name];
      BOOL inside = NO;
      [manager fileExistsAtPath:path isDirectory:&inside];
      NSString *stem = inside ? name : name.stringByDeletingPathExtension, *rest = nil;
      const int number = [name hasPrefix:@"."] ? 0 : DiscNumber(stem, &rest);
      if (number) {
        games[rest] = games[rest] ?: [NSMutableDictionary dictionary];
        games[rest][@(number)] = name;
      }
    }
    for (NSString* game in games) {
      NSString* target = [folder stringByAppendingPathComponent:game];
      NSString* sheet = [target stringByAppendingPathComponent:[game stringByAppendingPathExtension:@"m3u"]];
      const bool there = [manager fileExistsAtPath:sheet];
      if ((games[game].count < 2 && !there) || (!there && [manager fileExistsAtPath:target])) {
        continue;
      }
      Folder(target, @"");
      NSMutableArray<NSString*>* list = [NSMutableArray array];
      for (NSString* line in LinesOf(sheet)) {
        if (line.length) {
          [list addObject:line];
        }
      }
      NSString* first = nil;
      for (NSNumber* number in [games[game].allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSString* path = [folder stringByAppendingPathComponent:games[game][number]];
        BOOL inside = NO;
        [manager fileExistsAtPath:path isDirectory:&inside];
        NSString* launch = inside ? LaunchFile(path) : path;
        bool moved = launch != nil;
        for (NSString* file in inside && launch ? [manager contentsOfDirectoryAtPath:path error:nil] : @[]) {
          moved = [manager moveItemAtPath:[path stringByAppendingPathComponent:file] toPath:[target stringByAppendingPathComponent:file] error:nil] && moved;
        }
        if (inside && moved) {
          rmdir(path.fileSystemRepresentation);  // only when nothing is left in it
        } else if (launch && !inside) {
          moved = [manager moveItemAtPath:path toPath:[target stringByAppendingPathComponent:games[game][number]] error:nil];
        }
        if (moved) {
          [list addObject:launch.lastPathComponent];
          first = first ?: launch.lastPathComponent.stringByDeletingPathExtension;
        }
      }
      [list sortUsingComparator:^NSComparisonResult(NSString* a, NSString* b) {
        NSString* rest = nil;
        return [@(DiscNumber(a, &rest)) compare:@(DiscNumber(b, &rest))];
      }];
      [[[list componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"] writeToFile:sheet atomically:YES encoding:NSUTF8StringEncoding error:nil];
      // What was saved with the first disc goes on under the game's name.
      for (NSString* kind in there || !first ? @[] : @[ @"Saves", @"States" ]) {
        NSString* saved = Folder(Folder(g_documents, kind), console);
        for (NSString* file in [manager contentsOfDirectoryAtPath:saved error:nil]) {
          if ([file hasPrefix:[first stringByAppendingString:@"."]] || [file hasPrefix:[first stringByAppendingString:@"~"]]) {
            [manager moveItemAtPath:[saved stringByAppendingPathComponent:file]
                             toPath:[saved stringByAppendingPathComponent:[game stringByAppendingString:[file substringFromIndex:first.length]]] error:nil];
          }
        }
      }
    }
  }
}

bool TakesFile(NSURL* file) {
  NSString* path = file.path;
  if (SystemFileOf(path).name || IsArcade(path) || SameAsKept(file)) {
    return true;
  }
  if ([Ending(path) isEqualToString:@"zip"]) {
    return IsDiscZip([NSData dataWithContentsOfFile:path options:NSDataReadingMappedAlways error:nil]);
  }
  if (!IsDisc(path)) {
    return false;
  }
  const std::string console = DiscConsole(path);
  // A .cue whose files cannot be read: taken, to be able to say what is missing.
  return console == "ps1" || console == "pce" ||
         ([Ending(path) isEqualToString:@"cue"] && !PartsOf(path).empty() && SizeOf(PartsOf(path)[0].path) < 0);
}

NSSet<NSString*>* ImportOthers(NSArray<NSURL*>* files, Import& result, void (^tell)(double)) {
  NSFileManager* manager = NSFileManager.defaultManager;
  NSMutableSet<NSString*>* handled = [NSMutableSet set];
  NSString* roms = Folder(g_documents, @"ROMs");
  // System files and arcade sets first: they are known for certain.
  for (NSURL* file in files) {
    @autoreleasepool {
      NSString *path = file.path, *name = path.lastPathComponent;
      if (const Known known = SystemFileOf(path); known.name) {
        [handled addObject:path];
        if (KeepSystemFile(path, known)) {
          ++result.system;
        } else {
          [result.problems addObject:CopyProblem(name)];
        }
      } else if (IsArcade(path)) {
        [handled addObject:path];
        // The cores go by the name, in small letters.
        NSString* to = [Folder(roms, @"arcade") stringByAppendingPathComponent:name.lowercaseString];
        NSString* aside = [Folder(roms, @"arcade") stringByAppendingPathComponent:[@"." stringByAppendingString:NSUUID.UUID.UUIDString]];
        const bool same = [manager fileExistsAtPath:to] && [manager contentsEqualAtPath:path andPath:to];
        if (same || (Copy(path, aside, ^(double) {}) && rename(aside.fileSystemRepresentation, to.fileSystemRepresentation) == 0)) {
          ArcadeNamed(path)->system ? ++result.system : ++result.added;  // another version of a set takes its place
        } else {
          [manager removeItemAtPath:aside error:nil];
          [result.problems addObject:CopyProblem(name)];
        }
      }
    }
  }
  if (result.system || result.added) {  // what a set lacked may be there now
    dispatch_async(dispatch_get_main_queue(), ^{ g_failed_arcade.clear(); });
  }
  // Discs: those that name their files, then what is left.
  std::vector<OneDisc> discs;
  NSMutableArray<NSString*>* lists = [NSMutableArray array];
  for (int round = 0; round < 3; ++round) {
    for (NSURL* file in files) {
      NSString *path = file.path, *ending = Ending(path);
      if ([handled containsObject:path] || !IsDisc(path)) {
        continue;
      }
      const bool list = [ending isEqualToString:@"m3u"], names = Among(ending, @[ @"cue", @"ccd" ]);
      if (round != (list ? 0 : names ? 1 : 2)) {
        continue;
      }
      if (list) {  // made anew from the discs' names, or used when these have no numbers
        [handled addObject:path];
        [lists addObject:path];
        continue;
      }
      OneDisc disc{path, PartsOf(path)};
      disc.bare = Among(ending, @[ @"iso", @"img", @"bin" ]);
      NSString* missing = nil;
      for (const Piece& part : disc.parts) {
        [handled addObject:part.path];
        missing = SizeOf(part.path) < 0 ? part.name : missing;
      }
      if (missing) {
        [handled addObject:path];
        [result.problems addObject:[NSString stringWithFormat:@"%@ needs %@. Choose all files of the disc together, the folder they are in, or a .zip of them.",
                                                              path.lastPathComponent, missing]];
        continue;
      }
      const std::string console = DiscConsole(path);
      if (console == "ps1" || console == "pce") {
        [handled addObject:path];
        discs.push_back(disc);
      } else if (console == "ps2") {
        [handled addObject:path];
        [result.problems addObject:[NSString stringWithFormat:@"%@ is a PlayStation 2 disc. Unpack it and import the disc image by itself.", path.lastPathComponent]];
      }
    }
  }
  // Discs of one game together.
  std::map<std::string, std::vector<OneDisc>> games;
  for (OneDisc& disc : discs) {
    NSString* stem = disc.path.lastPathComponent.stringByDeletingPathExtension;
    NSString* name = stem;
    disc.number = DiscNumber(stem, &name);
    for (NSString* list in lists) {  // the player's own list
      int at = 0;
      for (const Piece& part : PartsOf(list)) {
        ++at;
        if ([part.path isEqualToString:disc.path]) {
          name = list.lastPathComponent.stringByDeletingPathExtension;
          disc.number = at;
        }
      }
    }
    games[std::string(DiscConsole(disc.path)) + "/" + name.UTF8String].push_back(disc);
  }
  double done = 0;
  const double all = MAX(1.0, double(discs.size()));
  for (auto& [key, parts] : games) {
    @autoreleasepool {
      std::sort(parts.begin(), parts.end(), [](const OneDisc& a, const OneDisc& b) {
        return a.number != b.number ? a.number < b.number : [a.path.lastPathComponent localizedStandardCompare:b.path.lastPathComponent] == NSOrderedAscending;
      });
      NSString* console = [@(key.c_str()) componentsSeparatedByString:@"/"][0];
      NSString* folder = Folder(roms, console);
      const bool several = parts.size() > 1;
      // One disc of several keeps its number in the name.
      NSString* name = several ? [@(key.c_str()) substringFromIndex:console.length + 1] : parts[0].path.lastPathComponent.stringByDeletingPathExtension;
      const bool alone = !several && parts[0].parts.empty() && !parts[0].bare;
      NSString* target = [folder stringByAppendingPathComponent:alone ? parts[0].path.lastPathComponent : name];
      if ([manager fileExistsAtPath:target]) {
        NSString* before = alone ? target : [target stringByAppendingPathComponent:parts[0].path.lastPathComponent];
        const bool same = SizeOf(before) == SizeOf(parts[0].path) &&
                          (parts[0].parts.empty() || SizeOf([target stringByAppendingPathComponent:parts[0].parts[0].name]) == SizeOf(parts[0].parts[0].path));
        if (same) {
          ++result.added;
        } else {
          [result.problems addObject:[NSString stringWithFormat:@"Another game is already called %@. Rename the file first.", name]];
        }
        done += double(parts.size());
        continue;
      }
      NSString* aside = [folder stringByAppendingPathComponent:[@"." stringByAppendingString:NSUUID.UUID.UUIDString]];
      NSString* failed = nil;
      NSMutableArray<NSString*>* list = [NSMutableArray array];
      if (!alone) {
        Folder(aside, @"");
      }
      for (const OneDisc& disc : parts) {
        std::vector<Piece> copied = disc.parts;
        copied.push_back({disc.path, disc.path.lastPathComponent});
        double bytes = 0, before = 0;
        for (const Piece& part : copied) {
          bytes += double(MAX(SizeOf(part.path), off_t(1)));
        }
        for (const Piece& part : copied) {
          const double from = before, size = double(MAX(SizeOf(part.path), off_t(1))), start = done;
          before += size;
          if (!failed && !Copy(part.path, alone ? aside : [aside stringByAppendingPathComponent:part.name],
                               ^(double share) { tell((start + (from + share * size) / bytes) / all); })) {
            failed = part.name;
          }
        }
        NSString* launch = disc.path.lastPathComponent;
        if (disc.bare) {
          Disc data;
          uint8_t head[16] = {};
          FILE* file = fopen(disc.path.fileSystemRepresentation, "rb");
          const bool raw = file && fread(head, 1, 16, file) == 16 && head[0] == 0 && head[1] == 255 && head[11] == 0;
          if (file) {
            fclose(file);
          }
          launch = [launch.stringByDeletingPathExtension stringByAppendingPathExtension:@"cue"];
          NSString* text = [NSString stringWithFormat:@"FILE \"%@\" BINARY\n  TRACK 01 %s\n    INDEX 01 00:00:00\n", disc.path.lastPathComponent,
                                                      !raw ? "MODE1/2048" : head[15] == 2 ? "MODE2/2352" : "MODE1/2352"];
          if (![text writeToFile:[aside stringByAppendingPathComponent:launch] atomically:NO encoding:NSUTF8StringEncoding error:nil]) {
            failed = failed ?: launch;
          }
        }
        [list addObject:launch];
        done += 1;
      }
      if (several && ![[[list componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"]
                          writeToFile:[aside stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"m3u"]]
                           atomically:NO encoding:NSUTF8StringEncoding error:nil]) {
        failed = failed ?: name;
      }
      if (!failed && ![manager moveItemAtPath:aside toPath:target error:nil]) {
        failed = name;
      }
      if (failed) {
        [manager removeItemAtPath:aside error:nil];
        [result.problems addObject:CopyProblem(failed)];
      } else {
        ++result.added;
      }
      tell(done / all);
    }
  }
  return handled;
}

}  // namespace xr
