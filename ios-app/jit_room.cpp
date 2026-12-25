#include "jit_room.h"

#include <dlfcn.h>
#include <libkern/OSCacheControl.h>
#include <mach/mach.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/ucontext.h>
#include <sys/utsname.h>
#include <TargetConditionals.h>

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <format>
#include <mutex>
#include <string_view>
#include <vector>

#ifdef XENITH_JIT_ROOM_TEST
extern "C" void* XenithTestPrepare(void* address, size_t size);
#endif

namespace xenith {
void Log(const std::string& line);

namespace {

constexpr size_t kMB = size_t(1) << 20;
constexpr size_t kUnit = 16 * kMB;    // what is prepared is counted in these
constexpr size_t kPiece = 64 * kMB;   // what the debugger is asked for at once: more was not answered, or not done
constexpr size_t kMost = 512 * kMB;   // Xenia's region, and the largest MeloNX and EspressU use
constexpr size_t kLeast = 96 * kMB;
constexpr size_t kPage = size_t(16) << 10;

struct Kept {
  size_t at;  // from the region's start
  std::vector<uint8_t> bytes;
};

struct User {
  const char* who;
  const char* folder;  // its console's name in Xenith, where that is another one
  size_t least;        // below this it cannot run with JIT
  size_t unit;         // what it can use comes in steps of this
  size_t size = 0;     // its region, from the room's start; 0 until it has asked
  std::vector<Kept> kept = {};  // while another's turn
};

std::mutex g_lock;
uintptr_t g_start = 0;
size_t g_size = 0;
std::string g_taken;
std::array<bool, kMost / kUnit> g_prepared{};
uint8_t* g_write = nullptr;  // the prepared units again, writable; for putting aside and back
size_t g_writable = 0;
User* g_turn = nullptr;

std::array<User, 13> g_users{{{"GameCube and Wii", "GameCube and Wii", 96 * kMB, 16 * kMB},
                             {"Wii U", "Wii U", 128 * kMB, 128 * kMB},  // its arena: 128, 256, 384 or 512 MB
                             {"PSP", "PSP", 32 * kMB, 16 * kMB},
                             {"Switch", "Switch", 128 * kMB, 64 * kMB},
                             {"PlayStation 2", "PlayStation 2", 304 * kMB, 16 * kMB},
                             {"Xbox 360", "Xbox 360", 512 * kMB, 16 * kMB},
                             {"Nintendo DS", "", 16 * kMB, 16 * kMB},
                             {"Nintendo 3DS", "", 256 * kMB, 16 * kMB},
                             {"PlayStation Vita", "PlayStation Vita", 128 * kMB, 64 * kMB},
                             {"Nintendo 64", "", 64 * kMB, 16 * kMB},
                             {"Dreamcast", "", 64 * kMB, 16 * kMB},
                             {"DOS", "", 16 * kMB, 16 * kMB},
                             {"Xbox", "Xbox", 32 * kMB, 16 * kMB}}};

User* Find(const std::string& who) {
  for (User& user : g_users) {
    if (who == user.who || (*user.folder && who == user.folder)) {
      return &user;
    }
  }
  return nullptr;
}

// How much of the room from its start is prepared without a gap.
size_t PreparedFromStart() {
  size_t units = 0;
  while (units < g_size / kUnit && g_prepared[units]) {
    ++units;
  }
  return units * kUnit;
}

// The prepared part, writable. Made again when more is prepared.
bool MapWritable() {
  const size_t size = PreparedFromStart();
  if (g_writable == size) {
    return size > 0;
  }
  vm_address_t address = 0;
  vm_prot_t current = 0, most = 0;
  if (vm_remap(mach_task_self(), &address, size, 0, VM_FLAGS_ANYWHERE, mach_task_self(), g_start, false, &current, &most,
               VM_INHERIT_NONE) != KERN_SUCCESS) {
    return false;
  }
  if (mprotect(reinterpret_cast<void*>(address), size, PROT_READ | PROT_WRITE) != 0) {
    vm_deallocate(mach_task_self(), address, size);
    return false;
  }
  if (g_write) {
    vm_deallocate(mach_task_self(), reinterpret_cast<vm_address_t>(g_write), g_writable);
  }
  g_write = reinterpret_cast<uint8_t*>(address);
  g_writable = size;
  return true;
}

bool Empty(const uint8_t* page) {
  static const std::array<uint8_t, kPage> zeros{};
  return std::memcmp(page, zeros.data(), kPage) == 0;
}

// Everything of `user` that is in the room, page by page, neighbours together; pages with nothing are left out.
void PutAside(User& user, size_t size) {
  user.kept.clear();
  for (size_t at = 0; at < size; at += kPage) {
    if (Empty(g_write + at)) {
      continue;
    }
    size_t end = at + kPage;
    while (end < size && !Empty(g_write + end)) {
      end += kPage;
    }
    user.kept.push_back({at, std::vector<uint8_t>(g_write + at, g_write + end)});
    at = end;  // the page at `end` is empty, or the end
  }
}

// The room as `user` left it, or empty for one that has not been here.
void PutBack(User& user, size_t size) {
  size_t at = 0;
  const auto clear = [&](size_t until) {
    for (; at < until; at += kPage) {
      if (!Empty(g_write + at)) {
        std::memset(g_write + at, 0, kPage);
      }
    }
  };
  for (const Kept& kept : user.kept) {
    clear(kept.at);
    std::memcpy(g_write + kept.at, kept.bytes.data(), kept.bytes.size());
    at = kept.at + kept.bytes.size();
  }
  clear(size);
  std::vector<Kept>().swap(user.kept);
  sys_icache_invalidate(reinterpret_cast<void*>(g_start), size);
}

void Turn(User& user) {
  if (g_turn == &user || !user.size) {
    return;
  }
  User* last = g_turn;
  g_turn = &user;
  if (!PreparedFromStart()) {
    return;  // no one has written anything
  }
  const auto began = std::chrono::steady_clock::now();
  if (!MapWritable()) {
    Log(std::format("JIT room: {}'s code could not be put aside for {}", last ? last->who : "?", user.who));
    return;
  }
  size_t aside = 0, back = 0;
  if (last) {
    PutAside(*last, std::min(last->size, g_writable));
    for (const Kept& kept : last->kept) {
      aside += kept.bytes.size();
    }
  }
  for (const Kept& kept : user.kept) {
    back += kept.bytes.size();
  }
  PutBack(user, g_writable);
  Log(std::format("JIT room: {}'s turn after {}, {} MB put aside, {} MB put back, {} ms", user.who, last ? last->who : "none",
                  aside / kMB, back / kMB,
                  std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - began).count()));
}

#ifdef XENITH_JIT_ROOM_TEST
void* Ask(void* address, size_t size) { return XenithTestPrepare(address, size); }
#elif defined(__arm64__) && !TARGET_OS_SIMULATOR
// StikJIT's universal script: x16 = 1 asks the debugger to prepare a piece; x0 answers with its address.
__attribute__((noinline, optnone, naked)) void* Ask(void*, size_t) {
  asm("mov x16, #1\n"
      "brk #0xf00d\n"
      "ret");
}
// x16 = 0 lets it go.
__attribute__((noinline, optnone, naked)) void LetGo() {
  asm("mov x16, #0\n"
      "brk #0xf00d\n"
      "ret");
}
#elif TARGET_OS_SIMULATOR
void* Ask(void* address, size_t) { return address; }  // needs no debugger: the emulators' way through the room is tested here
#else
void* Ask(void*, size_t) { return nullptr; }
#endif

// With no debugger the brk raises SIGTRAP: the handler steps over it and says so, rather than ending the app.
volatile sig_atomic_t g_unanswered = 0;
void Trap(int, siginfo_t*, void* context) {
#if defined(__arm64__)
  auto* uc = static_cast<ucontext_t*>(context);
  const uint64_t pc = __darwin_arm_thread_state64_get_pc(uc->uc_mcontext->__ss);
  uc->uc_mcontext->__ss.__x[0] = 0;
  __darwin_arm_thread_state64_set_pc_fptr(uc->uc_mcontext->__ss, reinterpret_cast<void*>(pc + 4));
#endif
  g_unanswered = 1;
}

bool Inside(uintptr_t start, size_t size) {
  return g_start && size && start >= g_start && size <= g_size && start - g_start <= g_size - size &&
         (start - g_start) % kUnit == 0;
}

}  // namespace

void TakeJITRoom() {
  std::lock_guard guard(g_lock);
  if (g_start) {
    return;
  }
  constexpr uintptr_t kLow = uintptr_t(1) << 32, kHigh = uintptr_t(1) << 33;
  uintptr_t best_start = 0;
  size_t best = 0;
  for (uintptr_t cursor = kLow; cursor < kHigh;) {
    vm_address_t address = cursor;
    vm_size_t size = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object = MACH_PORT_NULL;
    const kern_return_t found = vm_region_64(mach_task_self(), &address, &size, VM_REGION_BASIC_INFO_64,
                                             reinterpret_cast<vm_region_info_t>(&info), &count, &object);
    const uintptr_t next = found == KERN_SUCCESS ? std::min<uintptr_t>(address, kHigh) : kHigh;
    if (next > cursor && next - cursor > best) {
      best = next - cursor;
      best_start = cursor;
    }
    if (found != KERN_SUCCESS) {
      break;
    }
    cursor = address + size;
  }
  // At the top of the largest gap; what is below it stays free for the parts' libraries and EspressU's small regions.
  const uintptr_t top = (best_start + best) & ~uintptr_t(kUnit - 1);
  const size_t size = top > best_start ? std::min<size_t>(top - best_start, kMost) & ~(kUnit - 1) : 0;
  const uintptr_t start = top - size;
  void* room = size >= kLeast
                   ? mmap(reinterpret_cast<void*>(start), size, PROT_NONE, MAP_ANON | MAP_PRIVATE, -1, 0)
                   : MAP_FAILED;
  if (room != MAP_FAILED && room != reinterpret_cast<void*>(start)) {  // taken meanwhile: never map over anything
    munmap(room, size);
    room = MAP_FAILED;
  }
  if (room == MAP_FAILED) {
    g_taken = std::format("JIT room: none below 8 GB (largest gap {} MB)", best / kMB);
    return;
  }
  g_start = start;
  g_size = size;
  g_taken = std::format("JIT room: {} MB at {:#x} for all emulators in turn, at the top of a gap of {} MB", size / kMB, start,
                        best / kMB);
}

std::string JITRoomTaken() {
  std::lock_guard guard(g_lock);
  return g_taken;
}

void JITRoomTurn(const std::string& who) {
  std::lock_guard guard(g_lock);
  if (User* user = Find(who)) {
    Turn(*user);
  }
}

}  // namespace xenith

using namespace xenith;

// As Xenith starts, before main(): only its own program and the system's libraries are there yet.
__attribute__((constructor)) static void TakeJITRoomEarly() { TakeJITRoom(); }

extern "C" __attribute__((visibility("default"), used)) void* XenithJITRoomBorrow(size_t* size, const char* who) {
  std::lock_guard guard(g_lock);
  User* user = Find(who ? who : "");
  if (!user) {
    Log(std::format("JIT room: {} is not known", who ? who : "?"));
    return nullptr;
  }
  if (!user->size) {
    size_t grant = *size ? std::min(*size, g_size) : g_size;
    grant -= grant % user->unit;
    if (!g_start || grant < user->least) {
      Log(std::format("JIT room: {} needs {} MB, the room has {}", user->who, user->least / kMB, g_size / kMB));
      return nullptr;
    }
    user->size = grant;
    Log(std::format("JIT room: {} MB at {:#x} for {}", grant / kMB, g_start, user->who));
  }
  Turn(*user);
  *size = user->size;
  return reinterpret_cast<void*>(g_start);
}

extern "C" __attribute__((visibility("default"), used)) bool XenithJITRoomPrepared(void* start, size_t size) {
  std::lock_guard guard(g_lock);
  const auto address = reinterpret_cast<uintptr_t>(start);
  if (!Inside(address, size)) {
    return false;
  }
  for (size_t unit = (address - g_start) / kUnit; unit < (address - g_start + size + kUnit - 1) / kUnit; ++unit) {
    if (!g_prepared[unit]) {
      return false;
    }
  }
  return true;
}

extern "C" __attribute__((visibility("default"), used)) bool XenithJITRoomPrepare(void* start, size_t size) {
  std::lock_guard guard(g_lock);
  const auto address = reinterpret_cast<uintptr_t>(start);
  if (!Inside(address, size)) {
    Log(std::format("JIT room: {} MB at {:#x} is not in the room", size / kMB, address));
    return false;
  }
  const size_t end = (address - g_start + size + kUnit - 1) / kUnit;
  struct sigaction trap = {}, before = {};
  trap.sa_sigaction = Trap;
  trap.sa_flags = SA_SIGINFO;
  sigaction(SIGTRAP, &trap, &before);
  bool good = true;
  size_t asked = 0;
  for (size_t unit = (address - g_start) / kUnit; unit < end && good;) {
    if (g_prepared[unit]) {
      ++unit;
      continue;
    }
    size_t last = unit + 1;
    while (last < end && !g_prepared[last] && (last - unit) * kUnit < kPiece) {
      ++last;
    }
    auto* piece = reinterpret_cast<uint8_t*>(g_start + unit * kUnit);
    const size_t length = (last - unit) * kUnit;
    // Readable and executable; refused for a piece that was prepared although its answer was lost, which is asked for again.
    mmap(piece, length, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);
    g_unanswered = 0;
    const auto began = std::chrono::steady_clock::now();
    void* answer = Ask(piece, length);
    good = !g_unanswered && answer == piece;
    Log(std::format("JIT room: {} MB at {} {} after {} ms", length / kMB, static_cast<void*>(piece),
                    good ? "prepared" : g_unanswered ? "not prepared: no debugger" : "not prepared: the debugger answered otherwise",
                    std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - began).count()));
    if (good) {
      std::fill(g_prepared.begin() + unit, g_prepared.begin() + last, true);
      asked += length;
    }
    unit = last;
  }
  sigaction(SIGTRAP, &before, nullptr);
  if (good && !asked) {
    Log(std::format("JIT room: {} MB already prepared for an emulator before", size / kMB));
  }
  return good;
}

extern "C" __attribute__((visibility("default"), used)) void XenithJITRoomLetGo() {
#if defined(__arm64__) && !TARGET_OS_SIMULATOR && !defined(XENITH_JIT_ROOM_TEST)
  std::lock_guard guard(g_lock);
  struct sigaction trap = {}, before = {};
  trap.sa_sigaction = Trap;
  trap.sa_flags = SA_SIGINFO;
  sigaction(SIGTRAP, &trap, &before);
  g_unanswered = 0;
  LetGo();
  sigaction(SIGTRAP, &before, nullptr);
  Log(g_unanswered ? "JIT room: no debugger to let go" : "JIT room: debugger let go");
#endif
}

// ---- For cores that map their region themselves (emulators/retro/core_jit.py) -----------------------------------------

// Whose region a core's program asks for, by the program's name and, where a core also maps other executable memory, the size.
static const char* CoreUser(const void* caller, size_t size) {
  Dl_info info{};
  const char* path = dladdr(caller, &info) && info.dli_fname ? info.dli_fname : "";
  const char* name = std::strrchr(path, '/');
  const std::string_view core = name ? name + 1 : path;
  struct Core { std::string_view name; const char* who; size_t from, to; };
  static constexpr Core kCores[] = {{"mupen64plus", "Nintendo 64", 64 * kMB, 64 * kMB}, {"flycast", "Dreamcast", 32 * kMB, 64 * kMB},
                                    {"dosbox", "DOS", 1 * kMB, 16 * kMB}, {"melonds", "Nintendo DS", 16 * kMB, 16 * kMB},
                                    {"azahar", "Nintendo 3DS", 256 * kMB, 256 * kMB}};
  for (const Core& each : kCores) {
    if (core.starts_with(each.name)) {
      return size >= each.from && size <= each.to ? each.who : nullptr;
    }
  }
  return nullptr;
}

// vm_map: a core's region for code is in the room, and prepared by now. The rest is the system's.
extern "C" __attribute__((visibility("default"), used)) kern_return_t xr_map(
    vm_map_t task, vm_address_t* address, vm_size_t size, vm_address_t mask, int flags, mem_entry_name_port_t object,
    vm_offset_t offset, boolean_t copy, vm_prot_t current, vm_prot_t most, vm_inherit_t inheritance) {
  const char* who = !object || !(current & VM_PROT_EXECUTE) ? nullptr : CoreUser(__builtin_return_address(0), size);
  if (!who) {
    return vm_map(task, address, size, mask, flags, object, offset, copy, current, most, inheritance);
  }
  const size_t whole = (size + kUnit - 1) / kUnit * kUnit;
  size_t got = whole;
  void* region = XenithJITRoomBorrow(&got, who);
  if (!region || got < size || !XenithJITRoomPrepared(region, whole)) {
    Log(std::format("JIT room: {}'s core asked for its region of {} KB, which is not prepared", who, size >> 10));
    return KERN_NO_SPACE;
  }
  *address = reinterpret_cast<vm_address_t>(region);
  return KERN_SUCCESS;
}

extern "C" __attribute__((visibility("default"), used)) kern_return_t xr_deallocate(vm_map_t task, vm_address_t address,
                                                                                    vm_size_t size) {
  if (g_start && address >= g_start && address < g_start + g_size) {
    return KERN_SUCCESS;  // the room stays
  }
  return vm_deallocate(task, address, size);
}

// uname: a phone whose code memory a debugger has to prepare, so that the core always takes its region as above.
extern "C" __attribute__((visibility("default"), used)) int xname(struct utsname* of) {
  const int result = uname(of);
  strlcpy(of->machine, "iPhone18,1", sizeof(of->machine));
  return result;
}
