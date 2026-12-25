// The JIT room with real code, on a Mac: every emulator in every order, each finding its code as it left it.
//   clang++ -std=c++20 -O1 -DXENITH_JIT_ROOM_TEST -I ios-app ios-app/jit_room.cpp tools/jit_room_test.cpp -o /tmp/t && /tmp/t
#include <libkern/OSCacheControl.h>
#include <mach/mach.h>
#include <sys/mman.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <random>
#include <set>
#include <string>
#include <vector>

#include "jit_room.h"

namespace xenith {
void Log(const std::string& line) { if (getenv("SHOW")) puts(line.c_str()); }
}

static bool g_debugger = true;
static std::set<uintptr_t> g_units;  // as on the phone: a piece is prepared once
extern "C" void* XenithTestPrepare(void* address, size_t size) {
  if (!g_debugger) return nullptr;
  for (size_t at = 0; at < size; at += 16 << 20) {
    if (!g_units.insert(uintptr_t(address) + at).second) { puts("FAIL: prepared twice"); exit(1); }
  }
  return address;
}

#define CHECK(x) do { if (!(x)) { printf("FAIL line %d: %s\n", __LINE__, #x); exit(1); } } while (0)

struct Emulator {
  const char* who; size_t want;
  uint8_t* rx = nullptr; uint8_t* rw = nullptr; size_t size = 0;
  std::map<size_t, uint16_t> code;  // offset -> what the function there returns
};

int main() {
  puts(xenith::JITRoomTaken().c_str());
  constexpr size_t MB = 1 << 20;
  std::vector<Emulator> all{{"GameCube and Wii", 288 * MB}, {"Wii U", 256 * MB}, {"PSP", 64 * MB}, {"Switch", 512 * MB},
                            {"PlayStation 2", 304 * MB}, {"Xbox 360", 512 * MB}, {"Nintendo DS", 16 * MB}, {"Nintendo 3DS", 256 * MB},
                            {"PlayStation Vita", 128 * MB}, {"Nintendo 64", 64 * MB}, {"Dreamcast", 64 * MB}, {"DOS", 16 * MB}, {"Xbox", 128 * MB}};
  std::mt19937 random(7);
  size_t none = 0;
  CHECK(!XenithJITRoomBorrow(&none, "nobody"));
  size_t runs = 0;
  // Without a debugger: refused, and good later.
  { size_t size = 64 * MB; void* p = XenithJITRoomBorrow(&size, "PSP"); CHECK(p); g_debugger = false;
    CHECK(!XenithJITRoomPrepare(p, size)); CHECK(!XenithJITRoomPrepared(p, size)); g_debugger = true; }
  for (int turn = 0; turn < 120; ++turn) {
    Emulator& e = all[turn < int(all.size()) ? turn : random() % all.size()];
    if (!e.rx || random() % 2) {
      size_t size = e.want;
      void* p = XenithJITRoomBorrow(&size, e.who);
      CHECK(p && size == e.want && (!e.rx || p == e.rx));
      if (!e.rx) {
        CHECK(XenithJITRoomPrepare(p, size) && XenithJITRoomPrepared(p, size));
        vm_address_t rw = 0; vm_prot_t a, b;
        CHECK(vm_remap(mach_task_self(), &rw, size, 0, VM_FLAGS_ANYWHERE, mach_task_self(), vm_address_t(p), false, &a, &b, VM_INHERIT_NONE) == KERN_SUCCESS);
        CHECK(mprotect((void*)rw, size, PROT_READ | PROT_WRITE) == 0);
        e.rx = (uint8_t*)p; e.rw = (uint8_t*)rw; e.size = size;
        for (size_t at = 0; at < size; at += 16384) CHECK(*(uint64_t*)(e.rx + at) == 0);  // empty for a new one
      }
    } else {
      xenith::JITRoomTurn(e.who);  // as Xenith does before play
    }
    for (auto [at, value] : e.code) { CHECK(((int (*)())(e.rx + at))() == value); ++runs; }
    for (int i = 0; i < 40; ++i) {  // more code, the last page included
      const size_t at = i == 0 ? e.size - 8 : (random() % (e.size / 8)) * 8;
      const uint16_t value = random();
      const uint32_t code[2] = {0x52800000u | uint32_t(value) << 5, 0xd65f03c0u};  // mov w0, #value; ret
      memcpy(e.rw + at, code, 8); sys_icache_invalidate(e.rx + at, 8);
      e.code[at] = value;
      CHECK(((int (*)())(e.rx + at))() == value);
    }
  }
  printf("PASS: 120 turns of %zu emulators, %zu functions found as they were left, %zu units prepared once\n", all.size(), runs, g_units.size());
}
