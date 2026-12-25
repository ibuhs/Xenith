// Xenith: Hinoki's code region (see XenithVitaJIT.h and Xenith's emulators/vita/stage.py).
//
// Hinoki asks the debugger for a region per code cache, some 70 of them, wherever they fall. On iOS 27 prepared code can
// be neither unmapped nor mapped over again, and the debugger reaches no higher than 8 GB. So the part takes one share of
// Xenith's room, has it prepared once per session, maps it a second time writable, and dynarmic cuts its caches from it.

#include "XenithVitaJIT.h"
#include "XenithJITRoom.h"

#include <mach/mach.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/mman.h>

static void (*g_trace)(const char*);
static void* g_start;  // the share, executable once prepared
static size_t g_size;
static void* g_rw;     // the same memory, writable

static void Trace(const char* format, ...) __attribute__((format(printf, 1, 2)));
static void Trace(const char* format, ...) {
  if (!g_trace) {
    return;
  }
  char line[256];
  va_list args;
  va_start(args, format);
  vsnprintf(line, sizeof line, format, args);
  va_end(args);
  g_trace(line);
}

void XenithVitaJITSetTrace(void (*trace)(const char*)) { g_trace = trace; }

size_t XenithVitaJITBorrow(size_t want, size_t least) {
  size_t size = g_start ? g_size : want;
  void* start = XenithRoomBorrow(&size, "PlayStation Vita");
  if (!start || size < least) {
    Trace("JIT: no share of Xenith's room (%zu MB offered, %zu MB needed)", start ? size >> 20 : 0, least >> 20);
    return 0;
  }
  if (g_start && (start != g_start || size < g_size)) {
    // Hinoki's caches are cut from the first share for the whole session.
    Trace("JIT: Xenith's room moved from %p to %p", g_start, start);
    return 0;
  }
  if (!g_start) {
    g_start = start;
    g_size = size < want ? size : want;
    Trace("JIT: share of %zu MB at %p", g_size >> 20, g_start);
  }
  return g_size;
}

bool XenithVitaJITReady(void) { return g_start && XenithRoomPrepared(g_start, g_size); }

const char* XenithVitaJITPrepare(void) {
  if (!g_start) {
    return "no room below 8 GB for the JIT's code";
  }
  if (!XenithVitaJITReady() && !XenithRoomPrepare(g_start, g_size)) {
    return "the debugger did not prepare the code region";
  }
  if (g_rw) {
    return NULL;
  }
  vm_address_t rw = 0;
  vm_prot_t current = 0, most = 0;
  const kern_return_t mapped = vm_remap(mach_task_self(), &rw, g_size, 0, VM_FLAGS_ANYWHERE, mach_task_self(),
                                        (vm_address_t)g_start, false, &current, &most, VM_INHERIT_DEFAULT);
  if (mapped != KERN_SUCCESS || mprotect((void*)rw, g_size, PROT_READ | PROT_WRITE) != 0) {
    Trace("JIT: the region could not be made writable (%d)", mapped);
    return "the code region could not be made writable";
  }
  g_rw = (void*)rw;
  Trace("JIT: %zu MB of code at %p, writable at %p", g_size >> 20, g_start, g_rw);
  return NULL;
}

void XenithVitaJITLetGo(void) { XenithRoomLetGo(); }

size_t XenithVitaJITRegion(void** code, void** writable) {
  if (code) {
    *code = g_rw ? g_start : NULL;
  }
  if (writable) {
    *writable = g_rw;
  }
  return g_size;
}
