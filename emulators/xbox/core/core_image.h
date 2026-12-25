// What core_image.c gives core_main.c. See core_image.c.
#pragma once
#include <stdbool.h>
#include <stddef.h>

typedef struct XenithImageStart {
  void* code_run;
  void* code_write;
  size_t code_size;
  void (*log)(const char*);
} XenithImageStart;

// Before the first thread of a session: who hears its lines.
void xenith_image_begin(const XenithImageStart* start);
// Runs what was registered with atexit, last first.
void xenith_image_run_atexit(void);
// Sets an answer of getenv; xemu's iOS options are read that way.
void xenith_image_setenv(const char* name, const char* value);
// Waits until every thread of the session has ended, or puts those that will not to rest. False: one is where it
// cannot be stopped safely.
bool xenith_image_settle(int milliseconds, bool may_park);
// Every page, file, key and block of the session is given back, the image's data is as it was when it was loaded, and
// its initializers have run again.
void xenith_image_reset(void);
// The session cannot go on: remembers why, tells core_main.c, and never returns.
_Noreturn void xenith_image_fail(const char* why);
// The session has failed, for a thread of the app that goes on.
void xenith_image_give_up(const char* why);
const char* xenith_image_error(void);
// After xenith_image_settle: new threads may do their work, though the session has failed.
void xenith_image_all_rest(void);
void xenith_image_clear_error(void);

// In core_main.c.
void xenith_core_failed(void);
