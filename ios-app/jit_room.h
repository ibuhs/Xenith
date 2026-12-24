// The memory below 8 GB that every emulator's JIT uses, one emulator at a time.
//
// On iOS 27 the debugger that prepares code memory reaches no higher than 8 GB, and what it has prepared can be neither
// unmapped nor mapped over while the app runs. Until version 88 each emulator therefore had a share of its own for the
// session, and after a few of them there was no room for the next. The same pages can be written again through a second,
// writable mapping, though. So there is one room, as large as the largest emulator needs, and every emulator's code
// region starts at its beginning: before another emulator's turn, what the last one left there is put aside, and what
// the next one had there before is put back.
#pragma once

#include <cstddef>
#include <string>

namespace xenith {

// Taken as Xenith starts, before main(); again later only when there was none.
void TakeJITRoom();
std::string JITRoomTaken();  // a line for the log

// Before anything of an emulator runs (its game, its pages): its code is where it left it. Nothing happens when it has
// no code region yet, or when the last one was its own. `who` is a name of kJITUsers, or a console's folder.
void JITRoomTurn(const std::string& who);

}  // namespace xenith

// For the emulators' cores, found with dlsym(RTLD_DEFAULT).
extern "C" {
// The emulator's code region, or null. *size is the most it wants (0: no limit) and becomes what it got. An emulator
// that asks again gets the same region. It is this emulator's turn from then on. Nothing may be mapped there.
void* XenithJITRoomBorrow(size_t* size, const char* who);
// Has the attached debugger prepare what is not prepared yet of a region: readable and executable afterwards. False
// when a piece was not answered for. The caller maps it a second time to write to it, and lets the debugger go.
bool XenithJITRoomPrepare(void* start, size_t size);
// Whether all of a region is prepared, so that no debugger is needed.
bool XenithJITRoomPrepared(void* start, size_t size);
// Lets the debugger go, after XenithJITRoomPrepare.
void XenithJITRoomLetGo();
}
