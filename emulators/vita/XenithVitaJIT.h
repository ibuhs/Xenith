// Xenith: Hinoki's code region, a share of Xenith's JIT room below 8 GB (see Xenith's emulators/vita/stage.py).
#pragma once

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// Where each step is written (the part's trace); set once.
void XenithVitaJITSetTrace(void (*trace)(const char* line));
// Before every game: the part's share of Xenith's room, which other emulators use in between. Its size, or 0 without
// room for `least` bytes. The same region every time.
size_t XenithVitaJITBorrow(size_t want, size_t least);
// Whether the region can be used without a debugger: prepared already, by this part or another.
bool XenithVitaJITReady(void);
// Prepares the region as code (Xenith's debugger attached, unless XenithVitaJITReady) and maps it a second time
// writable. NULL when it worked, or what went wrong (a static text).
const char* XenithVitaJITPrepare(void);
// Lets the debugger go.
void XenithVitaJITLetGo(void);

// For dynarmic's code caches (vita3k/cpu/src/dynarmic_cpu.cpp): the region's size, and once prepared where it runs and
// where it is written (NULL until then).
size_t XenithVitaJITRegion(void** code, void** writable);

#ifdef __cplusplus
}
#endif
