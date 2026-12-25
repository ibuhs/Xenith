// Xenith: the C++ and Objective-C++ side of the PS Vita part (see XenithVitaGlue.h).

#include "XenithVitaGlue.h"

#include "../jit/ios_jit.h"

#define SDL_MAIN_HANDLED
#include <SDL3/SDL.h>
#include <SDL3/SDL_main.h>
#include <SDL3/SDL_system.h>

#include <string>

// vita3k/ios/main_ios.cpp
extern "C" bool XenithVitaOpen(void);

namespace {
std::string g_documents, g_resources;
void (*g_trace)(const char*);
}  // namespace

void XenithVitaSetFolders(const char* documents, const char* resources) {
  g_documents = documents;
  g_resources = resources;
}
const char* XenithVitaDocuments(void) { return g_documents.c_str(); }
const char* XenithVitaResources(void) { return g_resources.c_str(); }
void XenithVitaSetTrace(void (*trace)(const char*)) { g_trace = trace; }

bool XenithVitaStart(void) {
  // What SDL's own main() and app delegate did.
  SDL_SetMainReady();
  SDL_SetiOSEventPump(true);
  return XenithVitaOpen();
}

bool XenithVitaMakeCaches(void) { return ios::jit_pool_ready() || ios::prepare_jit_pool(); }

void XenithVitaGiveUp(void) {
  if (g_trace) {
    g_trace("a game's threads did not stop: Hinoki ends the app");
  }
}

// The app this source is linked as before relink.py makes it the part; never run.
int main() { return 0; }
