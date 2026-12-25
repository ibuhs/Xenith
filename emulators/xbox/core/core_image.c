// Lets xemu start more than once in one process.
//
// QEMU keeps its state in some thousands of static variables, registers its types in initializers, and leaves the rest
// to the end of the process: threads that never end, memory nobody frees, exit() where something is wrong. Finding and
// undoing each would never be complete. So this file does what the end of the process did, for this one image:
//
// - Memory: the image's own malloc, free and mmap (seen by nothing outside it) work on a zone of its own, which is
//   destroyed after the game.
// - Data: its writable data is copied before its first initializer runs. After the game the copy is put back, the
//   zero-filled data is zeroed, and the initializers run again. dyld's work on it (addresses, imports) is in the copy.
// - Threads: every thread it makes is known, and joined. One that never ends by itself (only after a failure) is
//   suspended where that is safe: with nothing on its stack but this image, its code region and a system wait.
// - exit, abort and assert do not end Xenith: the session ends, and Xenith says why.
// - Files, thread keys, handlers and what it registers with the system (atexit, signals, fork) are kept here and undone.
//
// xenith_image_loads has to run before every initializer: the linker's -init (see stage.py).
//
// Copyright 2026 the Xenith project. GPL-2.0-or-later, like xemu.
#include "core_image.h"

#include <TargetConditionals.h>
#include <crt_externs.h>
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <locale.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <malloc/malloc.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

// Not put back: this file's own state.
#define KEEP __attribute__((section("__DATA,__xenith_keep")))
#define HIDDEN __attribute__((visibility("hidden"), used))

extern const struct mach_header_64 __dso_handle;

enum { kSections = 64, kThreads = 512, kMaps = 4096, kFiles = 1024, kKeys = 256, kAtExit = 64, kEnv = 64 };

typedef struct {
  uint8_t* start;
  size_t size;
  uint8_t* copy;  // NULL: zero-filled
} Section;

typedef struct {
  _Atomic int used;  // 0 free, 1 runs, 2 ended (to be joined)
  pthread_t thread;
  mach_port_t port;
  void* (*start)(void*);
  void* argument;
  bool detached, parked, joined;
  _Atomic(pthread_cond_t*) waits;
} Thread;

typedef struct {
  void* start;
  size_t size;
} Map;

KEEP static Section g_sections[kSections] = {{0}};
KEEP static int g_section_count = 0;
KEEP static malloc_zone_t* _Atomic g_zone = 0;
KEEP static Thread g_threads[kThreads] = {{0}};
KEEP static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
KEEP static pthread_key_t g_thread_key = 0;
KEEP static Map g_maps[kMaps] = {{0}};
KEEP static _Atomic uint8_t g_files[kFiles] = {0};
KEEP static pthread_key_t g_keys[kKeys] = {0};
KEEP static int g_key_count = 0;
KEEP static void (*g_at_exit[kAtExit])(void) = {0};
KEEP static int g_at_exit_count = 0;
KEEP static char* g_env[kEnv][2] = {{0}};
KEEP static int g_env_count = 0;
KEEP static XenithImageStart g_start = {0};
KEEP static char g_error[512] = {0};
KEEP static char g_last_line[512] = {0};
KEEP static _Atomic bool g_failed = false;
KEEP static char g_line[1024] = {0};
KEEP static size_t g_line_length = 0;
KEEP static pthread_mutex_t g_line_lock = PTHREAD_MUTEX_INITIALIZER;
KEEP static uintptr_t g_text_start = 0, g_text_end = 0;
KEEP static uintptr_t g_system[8][2] = {{0}};
KEEP static int g_system_count = 0;

// Its own standard error: a stream whose lines go to Xenith's log.
KEEP HIDDEN FILE* xenith_stderr __asm__("___stderrp") = 0;
KEEP HIDDEN FILE* xenith_stdout __asm__("___stdoutp") = 0;

static void Log(const char* format, ...) __attribute__((format(printf, 1, 2)));
static void Log(const char* format, ...) {
  char line[600];
  va_list args;
  va_start(args, format);
  vsnprintf(line, sizeof line, format, args);
  va_end(args);
  if (g_start.log) {
    g_start.log(line);
  }
}

static int WriteLines(void* cookie, const char* text, int size) {
  pthread_mutex_lock(&g_line_lock);
  for (int i = 0; i < size; i++) {
    if (text[i] != '\n' && g_line_length < sizeof g_line - 1) {
      g_line[g_line_length++] = text[i];
      continue;
    }
    g_line[g_line_length] = 0;
    if (g_line_length) {
      strlcpy(g_last_line, g_line, sizeof g_last_line);
      if (g_start.log) {
        g_start.log(g_line);
      }
    }
    g_line_length = 0;
  }
  pthread_mutex_unlock(&g_line_lock);
  return size;
}

// ---- Memory -------------------------------------------------------------------------------------------------------

static malloc_zone_t* Zone(void) {
  malloc_zone_t* zone = atomic_load_explicit(&g_zone, memory_order_relaxed);
  return zone ? zone : malloc_default_zone();
}

HIDDEN void* xenith_malloc(size_t size) __asm__("_malloc");
HIDDEN void* xenith_malloc(size_t size) {
  void* p = malloc_zone_malloc(Zone(), size);
  if (!p) {
    errno = ENOMEM;
  }
  return p;
}
HIDDEN void* xenith_calloc(size_t count, size_t size) __asm__("_calloc");
HIDDEN void* xenith_calloc(size_t count, size_t size) {
  void* p = malloc_zone_calloc(Zone(), count, size);
  if (!p) {
    errno = ENOMEM;
  }
  return p;
}
HIDDEN void xenith_free(void* p) __asm__("_free");
HIDDEN void xenith_free(void* p) {
  if (!p) {
    return;
  }
  malloc_zone_t* zone = Zone();
  if (zone->size(zone, p) == 0) {  // from a system library: strdup in libc++, getcwd, realpath
    zone = malloc_zone_from_ptr(p);
    if (!zone) {
      zone = malloc_default_zone();
    }
  }
  malloc_zone_free(zone, p);
}
HIDDEN void* xenith_realloc(void* p, size_t size) __asm__("_realloc");
HIDDEN void* xenith_realloc(void* p, size_t size) {
  if (!p) {
    return xenith_malloc(size);
  }
  malloc_zone_t* zone = Zone();
  if (zone->size(zone, p) == 0) {
    zone = malloc_zone_from_ptr(p);
    if (!zone) {
      zone = malloc_default_zone();
    }
  }
  void* moved = malloc_zone_realloc(zone, p, size ? size : 1);
  if (!moved) {
    errno = ENOMEM;
  }
  return moved;
}
HIDDEN void* xenith_reallocf(void* p, size_t size) __asm__("_reallocf");
HIDDEN void* xenith_reallocf(void* p, size_t size) {
  void* moved = xenith_realloc(p, size);
  if (!moved) {
    xenith_free(p);
  }
  return moved;
}
HIDDEN void* xenith_valloc(size_t size) __asm__("_valloc");
HIDDEN void* xenith_valloc(size_t size) { return malloc_zone_valloc(Zone(), size); }
HIDDEN int xenith_posix_memalign(void** out, size_t alignment, size_t size) __asm__("_posix_memalign");
HIDDEN int xenith_posix_memalign(void** out, size_t alignment, size_t size) {
  void* p = malloc_zone_memalign(Zone(), alignment, size);
  if (!p) {
    return ENOMEM;
  }
  *out = p;
  return 0;
}
HIDDEN void* xenith_aligned_alloc(size_t alignment, size_t size) __asm__("_aligned_alloc");
HIDDEN void* xenith_aligned_alloc(size_t alignment, size_t size) {
  return malloc_zone_memalign(Zone(), alignment < sizeof(void*) ? sizeof(void*) : alignment, size);
}
HIDDEN char* xenith_strndup(const char* text, size_t most) __asm__("_strndup");
HIDDEN char* xenith_strndup(const char* text, size_t most) {
  const size_t length = strnlen(text, most);
  char* p = xenith_malloc(length + 1);
  if (p) {
    memcpy(p, text, length);
    p[length] = 0;
  }
  return p;
}
HIDDEN char* xenith_strdup(const char* text) __asm__("_strdup");
HIDDEN char* xenith_strdup(const char* text) { return xenith_strndup(text, SIZE_MAX); }

// The same with the type numbers newer compilers add, and C++'s.
#define TYPED(name) __asm__("_malloc_type_" name)
HIDDEN void* xenith_tmalloc(size_t size, uint64_t type) TYPED("malloc");
HIDDEN void* xenith_tmalloc(size_t size, uint64_t type) { return xenith_malloc(size); }
HIDDEN void* xenith_tcalloc(size_t count, size_t size, uint64_t type) TYPED("calloc");
HIDDEN void* xenith_tcalloc(size_t count, size_t size, uint64_t type) { return xenith_calloc(count, size); }
HIDDEN void xenith_tfree(void* p, uint64_t type) TYPED("free");
HIDDEN void xenith_tfree(void* p, uint64_t type) { xenith_free(p); }
HIDDEN void* xenith_trealloc(void* p, size_t size, uint64_t type) TYPED("realloc");
HIDDEN void* xenith_trealloc(void* p, size_t size, uint64_t type) { return xenith_realloc(p, size); }
HIDDEN void* xenith_tvalloc(size_t size, uint64_t type) TYPED("valloc");
HIDDEN void* xenith_tvalloc(size_t size, uint64_t type) { return xenith_valloc(size); }
HIDDEN void* xenith_taligned(size_t alignment, size_t size, uint64_t type) TYPED("aligned_alloc");
HIDDEN void* xenith_taligned(size_t alignment, size_t size, uint64_t type) { return xenith_aligned_alloc(alignment, size); }
HIDDEN int xenith_tmemalign(void** out, size_t alignment, size_t size, uint64_t type) TYPED("posix_memalign");
HIDDEN int xenith_tmemalign(void** out, size_t alignment, size_t size, uint64_t type) {
  return xenith_posix_memalign(out, alignment, size);
}

static void* NewOrFail(void* p) {
  if (!p) {
    xenith_image_fail("The emulator ran out of memory.");
  }
  return p;
}
#define NEW(name, params, make)               \
  HIDDEN void* name##_x params __asm__("_" #name); \
  HIDDEN void* name##_x params { return NewOrFail(make); }
NEW(_Znwm, (size_t size), xenith_malloc(size ? size : 1))
NEW(_Znam, (size_t size), xenith_malloc(size ? size : 1))
NEW(_ZnwmRKSt9nothrow_t, (size_t size, const void* n), xenith_malloc(size ? size : 1))
NEW(_ZnamRKSt9nothrow_t, (size_t size, const void* n), xenith_malloc(size ? size : 1))
NEW(_ZnwmSt11align_val_t, (size_t size, size_t to), xenith_aligned_alloc(to, size ? size : 1))
NEW(_ZnamSt11align_val_t, (size_t size, size_t to), xenith_aligned_alloc(to, size ? size : 1))
NEW(_ZnwmSt19__type_descriptor_t, (size_t size, uint64_t type), xenith_malloc(size ? size : 1))
NEW(_ZnamSt19__type_descriptor_t, (size_t size, uint64_t type), xenith_malloc(size ? size : 1))
#define DELETE(name, params)                  \
  HIDDEN void name##_x params __asm__("_" #name); \
  HIDDEN void name##_x params { xenith_free(p); }
DELETE(_ZdlPv, (void* p))
DELETE(_ZdaPv, (void* p))
DELETE(_ZdlPvm, (void* p, size_t size))
DELETE(_ZdaPvm, (void* p, size_t size))
DELETE(_ZdlPvSt11align_val_t, (void* p, size_t to))
DELETE(_ZdaPvSt11align_val_t, (void* p, size_t to))
DELETE(_ZdlPvSt19__type_descriptor_t, (void* p, uint64_t type))
DELETE(_ZdaPvSt19__type_descriptor_t, (void* p, uint64_t type))

// The system's own function behind one of these names.
static void* System(const char* name) {
  void* function = dlsym(RTLD_NEXT, name);
  return function ? function : dlsym(RTLD_DEFAULT, name);
}
#define SYSTEM(name)                         \
  KEEP static __typeof__(name)* _Atomic real_##name = 0; \
  if (!real_##name) {                        \
    real_##name = (__typeof__(name)*)System(#name); \
  }

static void KeepMap(void* start, size_t size) {
  pthread_mutex_lock(&g_lock);
  for (int i = 0; i < kMaps; i++) {
    if (!g_maps[i].size) {
      g_maps[i] = (Map){start, size};
      break;
    }
  }
  pthread_mutex_unlock(&g_lock);
}

HIDDEN void* xenith_mmap(void* at, size_t size, int prot, int flags, int fd, off_t offset) __asm__("_mmap");
HIDDEN void* xenith_mmap(void* at, size_t size, int prot, int flags, int fd, off_t offset) {
  SYSTEM(mmap)
  void* p = real_mmap(at, size, prot, flags, fd, offset);
  if (p != MAP_FAILED && !(flags & MAP_FIXED)) {
    KeepMap(p, size);
  }
  return p;
}

HIDDEN int xenith_munmap(void* start, size_t size) __asm__("_munmap");
HIDDEN int xenith_munmap(void* start, size_t size) {
  SYSTEM(munmap)
  // The whole of a mapping, its beginning, its end or a piece from its middle: QEMU cuts mappings to align them.
  const uintptr_t from = (uintptr_t)start, to = from + ((size + PAGE_MASK) & ~(size_t)PAGE_MASK);
  Map rest = {0};
  pthread_mutex_lock(&g_lock);
  for (int i = 0; i < kMaps; i++) {
    const uintptr_t a = (uintptr_t)g_maps[i].start, b = a + g_maps[i].size;
    if (!g_maps[i].size || to <= a || from >= b) {
      continue;
    }
    if (from > a && to < b) {
      rest = (Map){(void*)to, b - to};
      g_maps[i].size = from - a;
    } else if (from > a) {
      g_maps[i].size = from - a;
    } else if (to < b) {
      g_maps[i] = (Map){(void*)to, b - to};
    } else {
      g_maps[i] = (Map){0};
    }
  }
  pthread_mutex_unlock(&g_lock);
  if (rest.size) {
    KeepMap(rest.start, rest.size);
  }
  return real_munmap(start, size);
}

// ---- Files --------------------------------------------------------------------------------------------------------

static int KeepFile(int fd) {
  if (fd >= 0 && fd < kFiles) {
    g_files[fd] = 1;
  }
  return fd;
}
HIDDEN int xenith_open(const char* path, int flags, ...) __asm__("_open");
HIDDEN int xenith_open(const char* path, int flags, ...) {
  SYSTEM(open)
  int mode = 0;
  if (flags & O_CREAT) {
    va_list args;
    va_start(args, flags);
    mode = va_arg(args, int);
    va_end(args);
  }
  return KeepFile(real_open(path, flags, mode));
}
HIDDEN int xenith_close(int fd) __asm__("_close");
HIDDEN int xenith_close(int fd) {
  SYSTEM(close)
  if (fd >= 0 && fd < kFiles) {
    g_files[fd] = 0;
  }
  return real_close(fd);
}
// GLib's own name for it, and the ways a file ends without close: what is forgotten here would be closed later, when its
// number may be another file of Xenith's.
HIDDEN int xenith_close_nocancel(int fd) __asm__("_close$NOCANCEL");
HIDDEN int xenith_close_nocancel(int fd) { return xenith_close(fd); }
HIDDEN FILE* xenith_fdopen(int fd, const char* mode) __asm__("_fdopen");
HIDDEN FILE* xenith_fdopen(int fd, const char* mode) {
  SYSTEM(fdopen)
  FILE* file = real_fdopen(fd, mode);
  if (file && fd >= 0 && fd < kFiles) {
    g_files[fd] = 0;
  }
  return file;
}
HIDDEN DIR* xenith_fdopendir(int fd) __asm__("_fdopendir");
HIDDEN DIR* xenith_fdopendir(int fd) {
  SYSTEM(fdopendir)
  DIR* folder = real_fdopendir(fd);
  if (folder && fd >= 0 && fd < kFiles) {
    g_files[fd] = 0;
  }
  return folder;
}
HIDDEN int xenith_kqueue(void) __asm__("_kqueue");
HIDDEN int xenith_kqueue(void) {
  SYSTEM(kqueue)
  return KeepFile(real_kqueue());
}
HIDDEN int xenith_pipe(int fds[2]) __asm__("_pipe");
HIDDEN int xenith_pipe(int fds[2]) {
  SYSTEM(pipe)
  const int result = real_pipe(fds);
  if (result == 0) {
    KeepFile(fds[0]);
    KeepFile(fds[1]);
  }
  return result;
}
// New in iOS 27: a build with its SDK finds it, iOS 26 does not have it.
HIDDEN int xenith_pipe2(int fds[2], int flags) __asm__("_pipe2");
HIDDEN int xenith_pipe2(int fds[2], int flags) {
  if (xenith_pipe(fds) != 0) {
    return -1;
  }
  for (int i = 0; i < 2; i++) {
    if (flags & O_CLOEXEC) {
      fcntl(fds[i], F_SETFD, FD_CLOEXEC);
    }
    if (flags & O_NONBLOCK) {
      fcntl(fds[i], F_SETFL, fcntl(fds[i], F_GETFL) | O_NONBLOCK);
    }
  }
  return 0;
}
HIDDEN int xenith_dup(int fd) __asm__("_dup");
HIDDEN int xenith_dup(int fd) {
  SYSTEM(dup)
  return KeepFile(real_dup(fd));
}
HIDDEN int xenith_socket(int domain, int type, int protocol) __asm__("_socket");
HIDDEN int xenith_socket(int domain, int type, int protocol) {
  SYSTEM(socket)
  return KeepFile(real_socket(domain, type, protocol));
}
HIDDEN int xenith_socketpair(int domain, int type, int protocol, int fds[2]) __asm__("_socketpair");
HIDDEN int xenith_socketpair(int domain, int type, int protocol, int fds[2]) {
  SYSTEM(socketpair)
  const int result = real_socketpair(domain, type, protocol, fds);
  if (result == 0) {
    KeepFile(fds[0]);
    KeepFile(fds[1]);
  }
  return result;
}

// ---- What belongs to the whole process ----------------------------------------------------------------------------

// After a failure every thread of the session has to stand still for good, and none of them in the queue of a lock or a
// condition: the kernel keeps those queues by address, and the next session has its own locks at the same addresses.
// So the image's locks and waits go through here. A thread that comes out of one after a failure lets go of all it holds,
// which wakes the next, and waits where no queue is.
typedef struct {
  Thread* mine;  // NULL: a thread of the app, which is left alone
  bool leaves;
  int count;
  pthread_mutex_t* held[32];
} Locks;
static _Thread_local Locks t_locks;

static _Noreturn void Leave(void) {
  SYSTEM(pthread_mutex_unlock)
  t_locks.leaves = true;
  while (t_locks.count) {
    real_pthread_mutex_unlock(t_locks.held[--t_locks.count]);
  }
  for (;;) {
    sleep(1000);  // xenith_image_settle suspends it here
  }
}
static void Took(pthread_mutex_t* mutex) {
  if (t_locks.count < 32) {
    t_locks.held[t_locks.count++] = mutex;
  }
  if (atomic_load_explicit(&g_failed, memory_order_relaxed) && t_locks.mine && !t_locks.leaves) {
    Leave();
  }
}
static void Gives(pthread_mutex_t* mutex) {
  for (int i = t_locks.count; i-- > 0;) {
    if (t_locks.held[i] == mutex) {
      memmove(&t_locks.held[i], &t_locks.held[i + 1], (size_t)(--t_locks.count - i) * sizeof mutex);
      break;
    }
  }
}
HIDDEN int xenith_mutex_lock(pthread_mutex_t* mutex) __asm__("_pthread_mutex_lock");
HIDDEN int xenith_mutex_lock(pthread_mutex_t* mutex) {
  SYSTEM(pthread_mutex_lock)
  const int result = real_pthread_mutex_lock(mutex);
  if (result == 0) {
    Took(mutex);
  }
  return result;
}
HIDDEN int xenith_mutex_trylock(pthread_mutex_t* mutex) __asm__("_pthread_mutex_trylock");
HIDDEN int xenith_mutex_trylock(pthread_mutex_t* mutex) {
  SYSTEM(pthread_mutex_trylock)
  const int result = real_pthread_mutex_trylock(mutex);
  if (result == 0) {
    Took(mutex);
  }
  return result;
}
HIDDEN int xenith_mutex_unlock(pthread_mutex_t* mutex) __asm__("_pthread_mutex_unlock");
HIDDEN int xenith_mutex_unlock(pthread_mutex_t* mutex) {
  SYSTEM(pthread_mutex_unlock)
  Gives(mutex);
  return real_pthread_mutex_unlock(mutex);
}
// `waits` tells xenith_image_settle whom to wake; it is said before g_failed is looked at, and settle asks again and again.
#define WAITING(call)                                                                          \
  if (t_locks.mine) {                                                                          \
    atomic_store(&t_locks.mine->waits, condition);                                             \
  }                                                                                            \
  const int result = atomic_load(&g_failed) && t_locks.mine && !t_locks.leaves ? 0 : (call);   \
  if (t_locks.mine) {                                                                          \
    atomic_store(&t_locks.mine->waits, NULL);                                                  \
  }                                                                                            \
  if (atomic_load(&g_failed) && t_locks.mine && !t_locks.leaves) {                             \
    Leave();                                                                                   \
  }                                                                                            \
  return result;
HIDDEN int xenith_cond_wait(pthread_cond_t* condition, pthread_mutex_t* mutex) __asm__("_pthread_cond_wait");
HIDDEN int xenith_cond_wait(pthread_cond_t* condition, pthread_mutex_t* mutex) {
  SYSTEM(pthread_cond_wait)
  WAITING(real_pthread_cond_wait(condition, mutex))
}
HIDDEN int xenith_cond_timedwait(pthread_cond_t* condition, pthread_mutex_t* mutex, const struct timespec* until) __asm__("_pthread_cond_timedwait");
HIDDEN int xenith_cond_timedwait(pthread_cond_t* condition, pthread_mutex_t* mutex, const struct timespec* until) {
  SYSTEM(pthread_cond_timedwait)
  WAITING(real_pthread_cond_timedwait(condition, mutex, until))
}
HIDDEN int xenith_cond_timedwait_relative(pthread_cond_t* condition, pthread_mutex_t* mutex, const struct timespec* time) __asm__("_pthread_cond_timedwait_relative_np");
HIDDEN int xenith_cond_timedwait_relative(pthread_cond_t* condition, pthread_mutex_t* mutex, const struct timespec* time) {
  SYSTEM(pthread_cond_timedwait_relative_np)
  WAITING(real_pthread_cond_timedwait_relative_np(condition, mutex, time))
}

void xenith_image_give_up(const char* why) {
  if (!atomic_exchange(&g_failed, true)) {
    strlcpy(g_error, why, sizeof g_error);
    Log("The emulator stopped: %s", why);
    xenith_core_failed();
  }
}
_Noreturn void xenith_image_fail(const char* why) {
  xenith_image_give_up(why);
  // The rest of this thread's work is dropped with its stack.
  Leave();
}
const char* xenith_image_error(void) { return g_error[0] ? g_error : NULL; }
void xenith_image_all_rest(void) { g_failed = false; }
void xenith_image_clear_error(void) {
  g_error[0] = g_last_line[0] = 0;
  g_failed = false;
}

static _Noreturn void FailWithLastLine(const char* what) {
  char why[600];
  pthread_mutex_lock(&g_line_lock);
  snprintf(why, sizeof why, "%s", g_last_line[0] ? g_last_line : what);
  pthread_mutex_unlock(&g_line_lock);
  xenith_image_fail(why);
}
HIDDEN _Noreturn void xenith_exit(int code) __asm__("_exit");
HIDDEN _Noreturn void xenith_exit(int code) { FailWithLastLine("exit"); }
HIDDEN _Noreturn void xenith__exit(int code) __asm__("__exit");
HIDDEN _Noreturn void xenith__exit(int code) { FailWithLastLine("_exit"); }
HIDDEN _Noreturn void xenith_abort(void) __asm__("_abort");
HIDDEN _Noreturn void xenith_abort(void) { FailWithLastLine("abort"); }
HIDDEN _Noreturn void xenith_assert(const char* function, const char* file, int line, const char* what) __asm__("___assert_rtn");
HIDDEN _Noreturn void xenith_assert(const char* function, const char* file, int line, const char* what) {
  const char* name = file ? strrchr(file, '/') : NULL;
  char why[400];
  snprintf(why, sizeof why, "%s (%s:%d)", what ? what : "assert", name ? name + 1 : file ? file : "?", line);
  xenith_image_fail(why);
}
HIDDEN int xenith_raise(int number) __asm__("_raise");
HIDDEN int xenith_raise(int number) { FailWithLastLine("signal"); }
HIDDEN int xenith_kill(pid_t process, int number) __asm__("_kill");
HIDDEN int xenith_kill(pid_t process, int number) { FailWithLastLine("signal"); }
HIDDEN _Noreturn void xenith_terminate(void) __asm__("__ZSt9terminatev");
HIDDEN _Noreturn void xenith_terminate(void) { FailWithLastLine("terminate"); }
HIDDEN _Noreturn void xenith_verbose_abort(const char* format, ...) __asm__("__ZNSt3__122__libcpp_verbose_abortEPKcz");
HIDDEN _Noreturn void xenith_verbose_abort(const char* format, ...) { FailWithLastLine(format); }
// Of the whole app: its language, its folder, the rights of its new files.
HIDDEN char* xenith_setlocale(int category, const char* name) __asm__("_setlocale");
HIDDEN char* xenith_setlocale(int category, const char* name) { return (char*)"C"; }
HIDDEN int xenith_chdir(const char* path) __asm__("_chdir");
HIDDEN int xenith_chdir(const char* path) { return 0; }
HIDDEN mode_t xenith_umask(mode_t mask) __asm__("_umask");
HIDDEN mode_t xenith_umask(mode_t mask) { return 022; }
HIDDEN int xenith_atexit(void (*function)(void)) __asm__("_atexit");
HIDDEN int xenith_atexit(void (*function)(void)) {
  pthread_mutex_lock(&g_lock);
  if (g_at_exit_count < kAtExit) {
    g_at_exit[g_at_exit_count++] = function;
  }
  pthread_mutex_unlock(&g_lock);
  return 0;
}
// C++ destructors of static objects: their memory goes with the zone.
HIDDEN int xenith_cxa_atexit(void (*function)(void*), void* argument, void* image) __asm__("___cxa_atexit");
HIDDEN int xenith_cxa_atexit(void (*function)(void*), void* argument, void* image) { return 0; }
HIDDEN int xenith_atfork(void (*a)(void), void (*b)(void), void (*c)(void)) __asm__("_pthread_atfork");
HIDDEN int xenith_atfork(void (*a)(void), void (*b)(void), void (*c)(void)) { return 0; }
// Signals are Xenith's.
HIDDEN int xenith_sigaction(int number, const struct sigaction* set, struct sigaction* old) __asm__("_sigaction");
HIDDEN int xenith_sigaction(int number, const struct sigaction* set, struct sigaction* old) {
  if (old) {
    memset(old, 0, sizeof *old);
  }
  return 0;
}
HIDDEN void (*xenith_signal(int number, void (*handler)(int)))(int) __asm__("_signal");
HIDDEN void (*xenith_signal(int number, void (*handler)(int)))(int) { return SIG_DFL; }

void xenith_image_run_atexit(void) {
  while (g_at_exit_count > 0) {
    void (*function)(void) = g_at_exit[--g_at_exit_count];
    function();
  }
}

void xenith_image_setenv(const char* name, const char* value) {
  if (g_env_count < kEnv) {
    g_env[g_env_count][0] = xenith_strdup(name);
    g_env[g_env_count++][1] = xenith_strdup(value);
  }
}
HIDDEN int xenith_setenv(const char* name, const char* value, int over) __asm__("_setenv");
HIDDEN int xenith_setenv(const char* name, const char* value, int over) {
  xenith_image_setenv(name, value);
  return 0;
}
HIDDEN int xenith_unsetenv(const char* name) __asm__("_unsetenv");
HIDDEN int xenith_unsetenv(const char* name) { return 0; }
HIDDEN char* xenith_getenv(const char* name) __asm__("_getenv");
HIDDEN char* xenith_getenv(const char* name) {
  for (int i = 0; i < g_env_count; i++) {
    if (strcmp(g_env[i][0], name) == 0) {
      return g_env[i][1];
    }
  }
  // Of the app's own only what names folders, and xemu's own switches (for tests).
  if (strcmp(name, "TMPDIR") != 0 && strcmp(name, "HOME") != 0 && strncmp(name, "XEMU_", 5) != 0) {
    return NULL;
  }
  const size_t length = strlen(name);
  for (char** entry = *_NSGetEnviron(); entry && *entry; entry++) {
    if (strncmp(*entry, name, length) == 0 && (*entry)[length] == '=') {
      return *entry + length + 1;
    }
  }
  return NULL;
}

// ---- Threads ------------------------------------------------------------------------------------------------------

static void ThreadEnds(void* value) { atomic_store(&((Thread*)value)->used, 2); }

static void* ThreadStarts(void* value) {
  Thread* t = value;
  pthread_setspecific(g_thread_key, t);
  t_locks.mine = t;
  return t->start(t->argument);
}

// Ended threads nobody waits for are joined as others start, or their stacks would stay until the game ends.
static void Reap(void) {
  for (int i = 0; i < kThreads; i++) {
    Thread* t = &g_threads[i];
    if (atomic_load(&t->used) == 2 && t->detached) {
      SYSTEM(pthread_join)
      real_pthread_join(t->thread, NULL);
      atomic_store(&t->used, 0);
    }
  }
}

HIDDEN int xenith_pthread_create(pthread_t* out, const pthread_attr_t* attributes, void* (*start)(void*), void* argument) __asm__("_pthread_create");
HIDDEN int xenith_pthread_create(pthread_t* out, const pthread_attr_t* attributes, void* (*start)(void*), void* argument) {
  SYSTEM(pthread_create)
  int detach = PTHREAD_CREATE_JOINABLE;
  if (attributes) {
    pthread_attr_getdetachstate(attributes, &detach);
    pthread_attr_setdetachstate((pthread_attr_t*)attributes, PTHREAD_CREATE_JOINABLE);
  }
  int result = EAGAIN;
  pthread_mutex_lock(&g_lock);
  Reap();
  for (int i = 0; i < kThreads; i++) {
    Thread* t = &g_threads[i];
    if (atomic_load(&t->used)) {
      continue;
    }
    *t = (Thread){.start = start, .argument = argument, .detached = detach == PTHREAD_CREATE_DETACHED};
    atomic_store(&t->used, 1);
    result = real_pthread_create(&t->thread, attributes, ThreadStarts, t);
    if (result == 0) {
      t->port = pthread_mach_thread_np(t->thread);
      if (out) {
        *out = t->thread;
      }
    } else {
      atomic_store(&t->used, 0);
    }
    break;
  }
  pthread_mutex_unlock(&g_lock);
  if (attributes && detach != PTHREAD_CREATE_JOINABLE) {
    pthread_attr_setdetachstate((pthread_attr_t*)attributes, detach);
  }
  return result;
}
HIDDEN int xenith_pthread_join(pthread_t thread, void** value) __asm__("_pthread_join");
HIDDEN int xenith_pthread_join(pthread_t thread, void** value) {
  SYSTEM(pthread_join)
  const int result = real_pthread_join(thread, value);
  pthread_mutex_lock(&g_lock);
  for (int i = 0; result == 0 && i < kThreads; i++) {
    if (atomic_load(&g_threads[i].used) && g_threads[i].thread == thread) {
      atomic_store(&g_threads[i].used, 0);
      break;
    }
  }
  pthread_mutex_unlock(&g_lock);
  return result;
}
HIDDEN int xenith_pthread_detach(pthread_t thread) __asm__("_pthread_detach");
HIDDEN int xenith_pthread_detach(pthread_t thread) {
  pthread_mutex_lock(&g_lock);
  for (int i = 0; i < kThreads; i++) {
    if (atomic_load(&g_threads[i].used) && g_threads[i].thread == thread) {
      g_threads[i].detached = true;
    }
  }
  pthread_mutex_unlock(&g_lock);
  return 0;
}
HIDDEN int xenith_key_create(pthread_key_t* key, void (*destroy)(void*)) __asm__("_pthread_key_create");
HIDDEN int xenith_key_create(pthread_key_t* key, void (*destroy)(void*)) {
  SYSTEM(pthread_key_create)
  const int result = real_pthread_key_create(key, destroy);
  pthread_mutex_lock(&g_lock);
  if (result == 0 && g_key_count < kKeys) {
    g_keys[g_key_count++] = *key;
  }
  pthread_mutex_unlock(&g_lock);
  return result;
}
HIDDEN int xenith_key_delete(pthread_key_t key) __asm__("_pthread_key_delete");
HIDDEN int xenith_key_delete(pthread_key_t key) {
  SYSTEM(pthread_key_delete)
  pthread_mutex_lock(&g_lock);
  for (int i = 0; i < g_key_count; i++) {
    if (g_keys[i] == key) {
      g_keys[i] = g_keys[--g_key_count];
      break;
    }
  }
  pthread_mutex_unlock(&g_lock);
  return real_pthread_key_delete(key);
}

static bool Inside(uintptr_t pc) {
  if (pc >= g_text_start && pc < g_text_end) {
    return true;
  }
  const uintptr_t code = (uintptr_t)g_start.code_run;
  if (pc >= code && pc < code + g_start.code_size) {
    return true;
  }
  for (int i = 0; i < g_system_count; i++) {
    if (pc >= g_system[i][0] && pc < g_system[i][1]) {
      return true;
    }
  }
  return false;
}

// Whether a suspended thread holds nothing of the system's: only this image, its code, and libc's thread and kernel
// calls are on its stack.
static bool AtRest(mach_port_t port) {
#if defined(__arm64__)
  arm_thread_state64_t state;
  mach_msg_type_number_t count = ARM_THREAD_STATE64_COUNT;
  if (thread_get_state(port, ARM_THREAD_STATE64, (thread_state_t)&state, &count) != KERN_SUCCESS) {
    return false;
  }
  if (!Inside(arm_thread_state64_get_pc(state)) || !Inside(arm_thread_state64_get_lr(state) & 0x7fffffffffULL)) {
    return false;
  }
  uintptr_t frame = arm_thread_state64_get_fp(state);
  for (int depth = 0; frame && depth < 256; depth++) {
    uintptr_t pair[2];
    vm_size_t read = 0;
    if (vm_read_overwrite(mach_task_self(), frame, sizeof pair, (vm_address_t)pair, &read) != KERN_SUCCESS) {
      return false;
    }
    if (pair[1] && !Inside(pair[1] & 0x7fffffffffULL)) {
      return false;
    }
    frame = pair[0];
  }
  return true;
#else
  return false;
#endif
}

static int Running(void) {
  int running = 0;
  pthread_mutex_lock(&g_lock);
  for (int i = 0; i < kThreads; i++) {
    running += atomic_load(&g_threads[i].used) == 1 && !g_threads[i].parked;
  }
  pthread_mutex_unlock(&g_lock);
  return running;
}

bool xenith_image_settle(int milliseconds, bool may_park) {
  for (int waited = 0; Running() && waited < milliseconds; waited += 5) {
    usleep(5000);
  }
  const bool failed = g_failed;
  for (int round = 0; may_park && Running() && round < 400; round++) {
    // Those in a wait come out of it (see Leave). The first rounds are only for that.
    SYSTEM(pthread_cond_broadcast)
    pthread_mutex_lock(&g_lock);
    int waiting = 0;
    for (int i = 0; failed && i < kThreads; i++) {
      Thread* t = &g_threads[i];
      pthread_cond_t* condition = atomic_load(&t->used) == 1 && !t->parked ? atomic_load(&t->waits) : NULL;
      if (condition) {
        real_pthread_cond_broadcast(condition);
        waiting++;
      }
    }
    pthread_mutex_unlock(&g_lock);
    if (failed && round < (waiting ? 100 : 20)) {
      usleep(5000);
      continue;
    }
    // With both locks held here, no thread is suspended while it holds one.
    pthread_mutex_lock(&g_line_lock);
    pthread_mutex_lock(&g_lock);
    int parked = 0;
    for (int i = 0; i < kThreads; i++) {
      Thread* t = &g_threads[i];
      if (atomic_load(&t->used) != 1 || t->parked || thread_suspend(t->port) != KERN_SUCCESS) {
        continue;
      }
      if (AtRest(t->port) && atomic_load(&t->used) == 1) {
        t->parked = true;
        parked++;
      } else {
        thread_resume(t->port);
      }
    }
    pthread_mutex_unlock(&g_lock);
    pthread_mutex_unlock(&g_line_lock);
    if (parked) {
      Log("%d thread(s) that did not end put to rest", parked);
    }
    usleep(5000);
  }
  const int left = Running();
  if (left) {
    Log("%d thread(s) did not end", left);
  }
  return left == 0;
}

// ---- Start and reset ----------------------------------------------------------------------------------------------

typedef void (*Initializer)(int, const char**, const char**, const char**, const void*);
HIDDEN void xenith_image_loads(void);

static uintptr_t Slide(void) { return (uintptr_t)&__dso_handle; }

// Calls every initializer of the image, as dyld did after xenith_image_loads.
static void RunInitializers(void) {
  const struct mach_header_64* header = &__dso_handle;
  unsigned long size = 0;
  const uint32_t* offsets = (const uint32_t*)getsectiondata(header, "__TEXT", "__init_offsets", &size);
  for (unsigned long i = 0; offsets && i < size / 4; i++) {
    const Initializer initializer = (Initializer)(Slide() + offsets[i]);
    if (initializer != (Initializer)xenith_image_loads) {
      initializer(0, NULL, NULL, NULL, NULL);
    }
  }
  const char* segments[] = {"__DATA_CONST", "__DATA"};
  for (int s = 0; s < 2 && !offsets; s++) {
    Initializer* list = (Initializer*)getsectiondata(header, segments[s], "__mod_init_func", &size);
    for (unsigned long i = 0; list && i < size / sizeof *list; i++) {
      if (list[i] != (Initializer)xenith_image_loads) {
        list[i](0, NULL, NULL, NULL, NULL);
      }
    }
  }
}

static void AddSystem(const char* symbol) {
  Dl_info info;
  void* function = System(symbol);
  if (!function || !dladdr(function, &info)) {
    return;
  }
  unsigned long size = 0;
  const struct mach_header_64* header = info.dli_fbase;
  const uint8_t* text = getsectiondata(header, "__TEXT", "__text", &size);
  if (text && g_system_count < 8) {
    g_system[g_system_count][0] = (uintptr_t)header;
    g_system[g_system_count++][1] = (uintptr_t)text + size + 0x4000;  // the stubs after it too
  }
}

static void MakeZone(void) {
  malloc_zone_t* zone = malloc_create_zone(0, 0);
  malloc_set_zone_name(zone, "Xbox emulator");
  g_zone = zone;
}

static void MakeStreams(void) {
  if (!xenith_stderr) {
    xenith_stderr = funopen(&g_line, NULL, WriteLines, NULL, NULL);
    setvbuf(xenith_stderr, NULL, _IOLBF, 1024);
    xenith_stdout = xenith_stderr;
  }
}

HIDDEN void xenith_image_loads(void) {
  const struct mach_header_64* header = &__dso_handle;
  const uintptr_t slide = Slide();
  const uint8_t* command = (const uint8_t*)(header + 1);
  uintptr_t text_address = 0;
  for (uint32_t i = 0; i < header->ncmds; i++, command += ((const struct load_command*)command)->cmdsize) {
    const struct segment_command_64* segment = (const void*)command;
    if (segment->cmd != LC_SEGMENT_64) {
      continue;
    }
    if (strcmp(segment->segname, "__TEXT") == 0) {
      text_address = segment->vmaddr;
      g_text_start = slide;
      g_text_end = slide + segment->vmsize;
    }
    if (strcmp(segment->segname, "__DATA") != 0 && strcmp(segment->segname, "__DATA_DIRTY") != 0) {
      continue;
    }
    const struct section_64* sections = (const void*)(segment + 1);
    for (uint32_t s = 0; s < segment->nsects; s++) {
      const struct section_64* section = &sections[s];
      const uint32_t type = section->flags & SECTION_TYPE;
      const bool zero = type == S_ZEROFILL || type == S_GB_ZEROFILL;
      if ((type != S_REGULAR && !zero && type != S_COALESCED && type != S_LITERAL_POINTERS) || !section->size ||
          strcmp(section->sectname, "__xenith_keep") == 0 || strncmp(section->sectname, "__objc", 6) == 0 ||
          strcmp(section->sectname, "__got") == 0 || g_section_count == kSections) {
        continue;
      }
      Section* kept = &g_sections[g_section_count++];
      kept->start = (uint8_t*)(slide + (section->addr - text_address));
      kept->size = section->size;
      if (!zero) {
        vm_address_t copy = 0;
        if (vm_allocate(mach_task_self(), &copy, section->size, VM_FLAGS_ANYWHERE) != KERN_SUCCESS) {
          __builtin_trap();
        }
        memcpy((void*)copy, kept->start, section->size);
        kept->copy = (uint8_t*)copy;
      }
    }
  }
  SYSTEM(pthread_key_create)
  real_pthread_key_create(&g_thread_key, ThreadEnds);
  AddSystem("__psynch_cvwait");
  AddSystem("pthread_mutex_lock");
  // Of the C library only its ways to sleep: elsewhere in it a thread may hold a lock.
  const char* sleeps[] = {"sleep", "usleep", "nanosleep"};
  for (int i = 0; i < 3; i++) {
    const uintptr_t function = (uintptr_t)System(sleeps[i]);
    g_system[g_system_count][0] = function;
    g_system[g_system_count++][1] = function + 0x100;
  }
  MakeStreams();
  MakeZone();
}

void xenith_image_begin(const XenithImageStart* start) {
  g_start = *start;
  xenith_image_clear_error();
}

void xenith_image_reset(void) {
  // Threads: all have ended or are suspended for good. The ended ones still have to be joined.
  SYSTEM(pthread_join)
  bool parked = false;
  for (int i = 0; i < kThreads; i++) {
    Thread* t = &g_threads[i];
    if (atomic_load(&t->used) == 2) {
      real_pthread_join(t->thread, NULL);
    }
    parked |= t->parked;
    *t = (Thread){0};
  }
  if (parked) {  // one of them may stand in the queue of these
    g_lock = (pthread_mutex_t)PTHREAD_MUTEX_INITIALIZER;
    g_line_lock = (pthread_mutex_t)PTHREAD_MUTEX_INITIALIZER;
  }
  SYSTEM(pthread_key_delete)
  for (int i = 0; i < g_key_count; i++) {
    real_pthread_key_delete(g_keys[i]);
  }
  g_key_count = 0;
  SYSTEM(close)
  int files = 0;
  for (int i = 0; i < kFiles; i++) {
    if (atomic_exchange(&g_files[i], 0)) {
      real_close(i);
      files++;
    }
  }
  SYSTEM(munmap)
  size_t mapped = 0;
  for (int i = 0; i < kMaps; i++) {
    if (g_maps[i].size) {
      real_munmap(g_maps[i].start, g_maps[i].size);
      mapped += g_maps[i].size;
      g_maps[i] = (Map){0};
    }
  }
  malloc_statistics_t used = {0};
  malloc_zone_statistics(g_zone, &used);
  malloc_destroy_zone(g_zone);
  g_zone = NULL;
  Log("Given back: %zu MB of memory, %zu MB of mappings, %d files%s", used.size_in_use >> 20, mapped >> 20, files,
      parked ? "; some threads stay suspended" : "");
  g_at_exit_count = g_env_count = 0;
  g_start = (XenithImageStart){.log = g_start.log};
  for (int i = 0; i < g_section_count; i++) {
    if (g_sections[i].copy) {
      memcpy(g_sections[i].start, g_sections[i].copy, g_sections[i].size);
    } else {
      memset(g_sections[i].start, 0, g_sections[i].size);
    }
  }
  MakeZone();
  RunInitializers();
}
