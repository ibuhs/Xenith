// Xenith: MeloNX's code region, a share of Xenith's JIT room below 8 GB (see Xenith's emulators/switch/stage.py).
#pragma once

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// Where each step is written (the part's trace); set once.
void XenithMeloNXJITSetTrace(void (*trace)(const char* line));
// Takes the part's share of Xenith's room, between `least` and `want` bytes; its size, or 0 with no room.
size_t XenithMeloNXJITBorrow(size_t want, size_t least);
// With Xenith's debugger attached: prepares the share as code and maps it a second time writable. NULL when it
// worked, or what went wrong (a static text).
const char* XenithMeloNXJITPrepare(void);
// Lets the debugger go.
void XenithMeloNXJITLetGo(void);
bool XenithMeloNXJITReady(void);
size_t XenithMeloNXJITRegionSize(void);

// For MeloNX's C# core (Ryujinx.Memory/DualMappedJitAllocator.cs).
// The size of the translated-code cache: the region, less what the smaller code blocks need.
size_t XenithMeloNXJITCacheSize(void);
// A block of the region: 0 and its executable and writable addresses, or -1 when it does not fit.
int XenithMeloNXJITTake(size_t size, void** rx, void** rw);

#ifdef __cplusplus
}
#endif
