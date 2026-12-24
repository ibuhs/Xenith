// Xenith: MeloNX's code region (see XenithMeloNXJIT.h and Xenith's emulators/switch/stage.py).
//
// On iOS 27 code the debugger has prepared can be neither unmapped nor mapped over again, and the debugger reaches
// no higher than 8 GB. So the part takes one share of Xenith's room below 8 GB for the session, has the debugger
// prepare it in 64 MB pieces with StikJIT's universal script, maps it a second time writable and hands out blocks of
// it: MeloNX's translated-code cache (made once per session and used by every game) and the small blocks next to it.

#include "XenithMeloNXJIT.h"
#include "XenithJITRoom.h"

#include <dlfcn.h>
#include <errno.h>
#include <mach/mach.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/ucontext.h>
#include <time.h>

#define PAGE ((size_t)16 << 10)
#define SMALL ((size_t)16 << 20)  // kept out of the cache for the other blocks (the signal handler's code)

static void (*g_trace)(const char*);
static uint8_t* g_start;     // the share, executable once prepared
static size_t g_size;
static uint8_t* g_rw;        // the same memory, writable
static size_t g_used;        // blocks are handed out from the start; never given back
static atomic_bool g_ready;
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;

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

void XenithMeloNXJITSetTrace(void (*trace)(const char*)) { g_trace = trace; }

// StikJIT's universal script: x16 = 0 lets the debugger go.
__attribute__((noinline, optnone, naked)) static void Detach(void) {
  __asm__("mov x16, #0\n"
          "brk #0xf00d\n"
          "ret");
}

// With no debugger the brk raises SIGTRAP: the handler steps over it and says so, rather than ending the app.
static volatile sig_atomic_t g_unanswered;
static void Trap(int signal, siginfo_t* info, void* context) {
  ucontext_t* uc = (ucontext_t*)context;
  const uint64_t pc = __darwin_arm_thread_state64_get_pc(uc->uc_mcontext->__ss);
  g_unanswered = 1;
  uc->uc_mcontext->__ss.__x[0] = 0;
  __darwin_arm_thread_state64_set_pc_fptr(uc->uc_mcontext->__ss, (void*)(pc + 4));
}

static struct sigaction Trapping(void) {
  struct sigaction trap = {0}, before = {0};
  trap.sa_sigaction = Trap;
  trap.sa_flags = SA_SIGINFO;
  sigaction(SIGTRAP, &trap, &before);
  g_unanswered = 0;
  return before;
}

size_t XenithMeloNXJITBorrow(size_t want, size_t least) {
  if (g_start) {
    return g_size;
  }
  size_t size = want;
  void* start = XenithRoomBorrow(&size, "Switch");
  if (!start || size < least) {
    Trace("JIT: no share of Xenith's room (%zu MB offered, %zu MB needed)", start ? size >> 20 : 0, least >> 20);
    return 0;
  }
  if (size > want) {
    size = want;
  }
  g_start = (uint8_t*)start;
  g_size = size;
  Trace("JIT: share of %zu MB at %p", size >> 20, start);
  return size;
}

const char* XenithMeloNXJITPrepare(void) {
  if (atomic_load(&g_ready)) {
    return NULL;
  }
  if (!g_start) {
    return "no room below 8 GB for the JIT's code";
  }
  if (!XenithRoomPrepare(g_start, g_size)) {
    return "the debugger did not prepare the code region";
  }
  vm_address_t rw = 0;
  vm_prot_t current = 0, most = 0;
  const kern_return_t mapped = vm_remap(mach_task_self(), &rw, g_size, 0, VM_FLAGS_ANYWHERE, mach_task_self(),
                                        (vm_address_t)g_start, false, &current, &most, VM_INHERIT_DEFAULT);
  if (mapped != KERN_SUCCESS || mprotect((void*)rw, g_size, PROT_READ | PROT_WRITE) != 0) {
    Trace("JIT: the region could not be made writable (%d)", mapped);
    return "the code region could not be made writable";
  }
  g_rw = (uint8_t*)rw;
  atomic_store(&g_ready, true);
  Trace("JIT: %zu MB of code at %p, writable at %p", g_size >> 20, (void*)g_start, (void*)g_rw);
  return NULL;
}

void XenithMeloNXJITLetGo(void) {
  struct sigaction before = Trapping();
  Detach();
  sigaction(SIGTRAP, &before, NULL);
  Trace(g_unanswered ? "JIT: no debugger to let go" : "JIT: debugger let go");
}

bool XenithMeloNXJITReady(void) { return atomic_load(&g_ready); }

size_t XenithMeloNXJITRegionSize(void) { return g_size; }

__attribute__((visibility("default"))) size_t XenithMeloNXJITCacheSize(void) { return g_size > SMALL ? g_size - SMALL : 0; }

__attribute__((visibility("default"))) int XenithMeloNXJITTake(size_t size, void** rx, void** rw) {
  const size_t length = (size + PAGE - 1) & ~(PAGE - 1);
  pthread_mutex_lock(&g_lock);
  const bool fits = atomic_load(&g_ready) && length <= g_size - g_used;
  const size_t at = g_used;
  if (fits) {
    g_used += length;
  }
  pthread_mutex_unlock(&g_lock);
  if (!fits) {
    Trace("JIT: no room for a block of %zu KB (%zu of %zu MB used)", size >> 10, g_used >> 20, g_size >> 20);
    return -1;
  }
  *rx = g_start + at;
  *rw = g_rw + at;
  Trace("JIT: block of %zu KB at %p", length >> 10, (void*)(g_start + at));
  return 0;
}
