// Games that are not one cartridge file: discs, arcade sets, and the consoles' own system files.
#pragma once

#import "retro.h"

namespace xr {

// ---- Discs ---

// The first data track of a disc image, or one asked for by number, as sectors of 2048 bytes.
class Disc {
 public:
  Disc() = default;
  ~Disc();
  Disc(const Disc&) = delete;
  Disc& operator=(const Disc&) = delete;
  // track 0: the first with data. A .cue, .ccd, .m3u (its first disc), .chd, .bin, .img or .iso.
  bool Open(NSString* path, int track = 0);
  size_t Read(uint32_t sector, void* to, size_t bytes);  // from the track's start
  uint32_t first = 0;                                    // where on the disc the track starts
  bool dreamcast = false;                                // a .chd of a GD-ROM

 private:
  bool OpenFile(NSString* path, uint64_t offset, int sector, int user);
  bool OpenCue(NSString* path, int track);
  bool OpenChd(NSString* path, int track);
  FILE* file_ = nullptr;
  void* chd_ = nullptr;  // chd_file
  uint64_t offset_ = 0;  // of the track: bytes in the file, or frames in the .chd
  int sector_ = 2048, user_ = 0;
  std::vector<uint8_t> hunk_;
  uint32_t hunk_number_ = UINT32_MAX;
};

bool IsDisc(NSString* path);                 // by its ending
std::string DiscConsole(NSString* path);     // "ps1", "pce", "saturn", "dc", "dos", "ps2", or "" for none of these
bool OpenedByCore(NSString* game);           // a disc or an arcade set: not read into memory
bool IsCDGame(NSString* game);               // of the PC Engine: from a disc
uint32_t Fingerprint(NSString* game);        // of a game that is not in memory: from its beginning and its size
NSString* LaunchFile(NSString* folder);      // of a disc game's folder: .m3u, .cue, .ccd, .chd, .pbp, or nil

// ---- Arcade ---

struct ArcadeSet {
  bool fbneo, mame;     // which cores know it
  bool system;          // a board's own programs, not a game
  NSString* title;      // whole, as the cores and the cover collection have it
  NSString* parent;     // the set it takes files from, or nil
};
const ArcadeSet* ArcadeNamed(NSString* path);  // by the file's name
void ArcadeFailed(NSString* game, const CoreKind& core);  // not to be tried again this session
const CoreKind* ArcadeCore(NSString* game);    // the one that knows the game; nullptr: every one failed

// ---- DOS programs and ScummVM's games ---

bool IsArcade(NSString* path);        // a set one of the two cores knows
bool IsProgramZip(NSString* path);    // a .zip with DOS programs in it
bool TakesFolder(NSURL* folder);      // a DOS game's or one of ScummVM's
struct Import;
// A folder or .zip with such a game; false: it is none, and nothing was done.
bool ImportProgram(NSURL* file, Import& result, void (^tell)(double share));
struct ScummGame {
  NSString *id, *title;  // "engine:game", and what ScummVM calls it
};
void BringScummFiles();                // the core's own data into its system folder
ScummGame ScummIn(NSString* folder);  // programs.mm: asks ScummVM; {nil, nil}: no game it can play

// ---- The consoles' own files ---

bool AddSystemFile(NSString* path);  // under the name the cores look for; false: none that is known
NSString* SystemFileProblem(const Machine& machine, const CoreKind& core, NSString* game);  // nil: it can start

// ---- Import ---

bool MayBeOurs(NSString* name);      // a file worth looking into, by its ending
bool TakesFile(NSURL* file);         // it is, or has in it, something for this part besides cartridges
struct Import {
  NSUInteger added = 0, system = 0;
  NSMutableArray<NSString*>* problems = [NSMutableArray array];
};
// The discs, arcade sets and system files among `files`; the paths it dealt with, also with a problem.
NSSet<NSString*>* ImportOthers(NSArray<NSURL*>* files, Import& result, void (^tell)(double share));
bool IsDiscZip(NSData* zip);         // it holds disc images: to be unpacked to a folder first
bool SameAsKept(NSURL* file);        // a disc's file that came in with its .cue already
// The files of the disc a chosen file belongs to, as far as they can be read: its .cue, that one's tracks, its other discs.
NSArray<NSURL*>* WholeDisc(NSURL* file);
void JoinDiscs();                    // discs of one game that came one after the other

bool Copy(NSString* from, NSString* to, void (^progress)(double));  // XenithRetro.mm
bool SameFile(NSString* a, NSString* b, void (^progress)(double));  // byte by byte

}  // namespace xr
