// Xenith's JIT room (ios-app/jit_room.h), for the emulators' cores. Its functions are in Xenith's program; outside of
// it (a part's own tests) there is no room.
#pragma once

#include <dlfcn.h>
#include <stdbool.h>
#include <stddef.h>

// The emulator's code region below 8 GB, or null. *size is the most it wants and becomes what it got. Nothing may be
// mapped there or unmapped: other emulators use the same memory when it is their turn.
static inline void* XenithRoomBorrow(size_t* size, const char* who) {
  typedef void* (*Borrow)(size_t*, const char*);
  Borrow borrow = (Borrow)dlsym(RTLD_DEFAULT, "XenithJITRoomBorrow");
  return borrow ? borrow(size, who) : NULL;
}

// With the debugger attached: the region readable and executable, unless an emulator before had it prepared already.
// The core then maps it a second time to write to it, and lets the debugger go.
static inline bool XenithRoomPrepare(void* start, size_t size) {
  typedef bool (*Prepare)(void*, size_t);
  Prepare prepare = (Prepare)dlsym(RTLD_DEFAULT, "XenithJITRoomPrepare");
  return prepare && prepare(start, size);
}

// Whether all of it is prepared: no debugger is needed then.
static inline bool XenithRoomPrepared(void* start, size_t size) {
  typedef bool (*Prepared)(void*, size_t);
  Prepared prepared = (Prepared)dlsym(RTLD_DEFAULT, "XenithJITRoomPrepared");
  return prepared && prepared(start, size);
}

// The debugger is not needed any more.
static inline void XenithRoomLetGo(void) {
  typedef void (*LetGo)(void);
  LetGo go = (LetGo)dlsym(RTLD_DEFAULT, "XenithJITRoomLetGo");
  if (go) {
    go();
  }
}
