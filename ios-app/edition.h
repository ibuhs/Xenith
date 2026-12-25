// Whether this build of Xenith can play the native ports. The library in the simulator cannot, nor can the editions with
// emulators only (tools/build-edition.sh, -DXENITH_EMULATORS_ONLY=ON): they hold nothing of the ports' runtime. That
// runtime replaces operator new and delete for the whole app, which iOS honours only in an app's own main program; inside
// another app, such as LiveContainer, the system's C++ library would free the runtime's blocks with its own.
#pragma once

#if XENITH_PREVIEW || XENITH_EMULATORS_ONLY
#define XENITH_NATIVE 0
#else
#define XENITH_NATIVE 1
#endif
