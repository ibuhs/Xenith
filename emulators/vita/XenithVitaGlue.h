// Xenith: what the part's Swift side (XenithVita.swift) asks of Hinoki's C++, and what Hinoki asks of the part.
#pragma once

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// The part's folders, before anything else: its own in Documents/Emulators, and its framework's, with Hinoki's resources.
void XenithVitaSetFolders(const char* documents, const char* resources);
const char* XenithVitaDocuments(void);
const char* XenithVitaResources(void);
// Xenith's log; any thread.
void XenithVitaSetTrace(void (*trace)(const char* line));

// Hinoki set up (what its main() did before its library), once; false when it could not be. Main thread.
bool XenithVitaStart(void);
// Cuts Hinoki's code caches from the prepared region (XenithVitaJIT.h), once; false when they do not fit.
bool XenithVitaMakeCaches(void);
// One game, until it has closed. Main thread, and not from a block of the main queue: SDL runs the run loop meanwhile.
void XenithVitaRun(const char* title);
// A game's threads did not stop, and the app has to end now (Hinoki's watchdog).
void XenithVitaGiveUp(void);

// What a file is, from what is in it: 0 nothing of the PS Vita's, 1 firmware (.PUP), 2 a game (.vpk, or a .zip of one),
// 3 a package (.pkg), 5 a licence (work.bin, .rif, .zrif).
int XenithVitaKind(const char* path);
// Whether this build can import encrypted games (.pkg, a licence): see emulators/vita/stage.py, --free.
bool XenithVitaTakesPackages(void);

#ifdef __cplusplus
}
#endif
