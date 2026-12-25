// The Xbox emulator core as Xenith's part sees it: a framework of its own (XenithXboxCore.framework) with these C
// functions and nothing else visible. It holds xemu (DukeX's version for iOS), which was written as a program that
// starts once and ends with its process. core_image.c lets it start again: see there.
//
// Copyright 2026 the Xenith project. GPL-2.0-or-later, like xemu.
#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {  // what is pressed, as xemu numbers it
  XBOX_PAD_A = 1 << 0,
  XBOX_PAD_B = 1 << 1,
  XBOX_PAD_X = 1 << 2,
  XBOX_PAD_Y = 1 << 3,
  XBOX_PAD_LEFT = 1 << 4,
  XBOX_PAD_UP = 1 << 5,
  XBOX_PAD_RIGHT = 1 << 6,
  XBOX_PAD_DOWN = 1 << 7,
  XBOX_PAD_BACK = 1 << 8,
  XBOX_PAD_START = 1 << 9,
  XBOX_PAD_WHITE = 1 << 10,
  XBOX_PAD_BLACK = 1 << 11,
  XBOX_PAD_LSTICK = 1 << 12,
  XBOX_PAD_RSTICK = 1 << 13,
};

typedef struct XboxPad {
  uint16_t buttons;
  uint8_t left_trigger, right_trigger;          // 0 to 255
  int16_t left_x, left_y, right_x, right_y;     // up and right are positive
} XboxPad;

enum { XBOX_PICTURE_FIT = 0, XBOX_PICTURE_FILL = 1, XBOX_PICTURE_ZOOM = 2 };

typedef struct XboxCoreOptions {
  // Files, UTF-8. The boot ROM and the disc may be NULL; the EEPROM is made when it is not there.
  const char* boot_rom;
  const char* flash;
  const char* hard_disk;
  const char* eeprom;
  const char* disc;
  uint64_t disc_offset;      // where the game's file system begins in it
  const char* cache_folder;  // the shader and pipeline caches
  const char* moltenvk;      // the MoltenVK library to load
  void* metal_layer;         // a CAMetalLayer, kept by the caller until the core has ended
  // Where the translated code goes: the same memory at two addresses, page aligned.
  void* code_run;
  void* code_write;
  size_t code_size;
  int scale;          // the picture's resolution, 1 to 4
  int memory_mb;      // 64 or 128
  int hrtf;           // sound placed around the head
  int skip_animation; // the short start animation
  void (*log)(const char* line);
  void (*rumble)(int port, uint16_t weak, uint16_t strong);
  // A picture the console's software drew by itself, without its graphics chip (its messages, some home-made programs):
  // it is not in the layer. width by height, 32 bits BGRX, bytes_per_row apart; valid during the call. NULL: the
  // graphics chip's pictures are back. On a thread of the core, only when it changed.
  void (*plain)(const void* pixels, int width, int height, int bytes_per_row);
} XboxCoreOptions;

enum {
  XBOX_CORE_IDLE = 0,      // nothing runs, XboxCoreStart may be called
  XBOX_CORE_RUNNING = 1,
  XBOX_CORE_ENDED = 2,     // its threads are ending or have ended: call XboxCoreFinish
  XBOX_CORE_FAILED = 3,    // it gave up (XboxCoreError says why): call XboxCoreFinish
  XBOX_CORE_STUCK = 4,     // a thread could not be put to rest: no start until the app is started again
};

int XboxCoreState(void);
// The reason of a failure, or NULL. Valid until the next start.
const char* XboxCoreError(void);
// Starts a game on threads of the core's own. Returns 0, or -1 when something still runs.
int XboxCoreStart(const XboxCoreOptions* options);
// Asks the console to switch off. The state becomes XBOX_CORE_ENDED when it has.
void XboxCoreStop(void);
// When it does not: the state becomes XBOX_CORE_FAILED.
void XboxCoreGiveUp(const char* why);
// After XBOX_CORE_ENDED or XBOX_CORE_FAILED, not on the main thread: waits for every thread of the core, gives its
// memory back and makes it as it was when it was loaded. Afterwards nothing of it runs or writes. Returns the state.
int XboxCoreFinish(void);

// Stops or continues the console. Returns when the pictures have stopped too, at most after a second.
void XboxCorePause(int paused);
// Port 0 to 3; pad NULL: no controller there.
void XboxCorePad(int port, const XboxPad* pad);
// Fills interleaved 48 kHz stereo; silence where there is none. For a sound thread: never waits.
void XboxCoreSound(int16_t* samples, int frames);
// How the picture sits in the layer; sizes in pixels, all 0: the whole layer.
void XboxCorePicture(int mode, int x, int y, int width, int height);
void XboxCoreScale(int scale);
// Pictures per second: those shown, and those the game made.
void XboxCoreRate(float* shown, float* made);
// Another disc (NULL: none), as pressing the eject button does.
void XboxCoreDisc(const char* path, uint64_t offset);
// Save states, kept in the hard disk image. done is called on a thread of the core with NULL or what went wrong.
void XboxCoreSaveState(const char* name, void (*done)(void* context, const char* error), void* context);
void XboxCoreLoadState(const char* name, void (*done)(void* context, const char* error), void* context);

#ifdef __cplusplus
}
#endif
