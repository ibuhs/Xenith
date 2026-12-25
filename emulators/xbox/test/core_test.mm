// The emulator's core on a Mac, without a window and without sound: started and ended again and again in one process, its
// code in Xenith's JIT room (the test form of ios-app/jit_room.cpp) with another emulator's turn in between.
//   test/run.sh builds and starts it. Copyright 2026 the Xenith project. GPL-2.0-or-later.
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#include <dlfcn.h>
#include <libkern/OSCacheControl.h>
#include <mach/mach.h>
#include <sys/mman.h>

#include <atomic>
#include <mutex>
#include <string>
#include <thread>
#include <tuple>
#include <vector>

#include "../../../ios-app/jit_room.h"
#include "../core/XenithXboxCore.h"
#include "../part/files.h"

namespace xenith {
void Log(const std::string& line) { printf("  room: %s\n", line.c_str()); }
}
extern "C" void* XenithTestPrepare(void* address, size_t) { return address; }

#define CHECK(x) do { if (!(x)) { printf("FAIL line %d: %s\n", __LINE__, #x); exit(1); } } while (0)

static bool g_show = getenv("SHOW") != nullptr;
static std::mutex g_lock;
static std::vector<uint32_t> g_plain;
static int g_width, g_height;
static std::atomic<int> g_plain_count, g_drawn;

// Keeps the last picture given to it, as nobody looks at the layer.
@interface TestLayer : CAMetalLayer
@property(retain) id<CAMetalDrawable> last;
@end
@implementation TestLayer
- (id<CAMetalDrawable>)nextDrawable {
  id<CAMetalDrawable> drawable = [super nextDrawable];
  self.last = drawable;
  g_drawn++;
  return drawable;
}
@end

static std::vector<uint32_t> Pixels(TestLayer* layer, int* width, int* height) {
  id<MTLTexture> texture = layer.last.texture;
  if (!texture) return {};
  *width = int(texture.width); *height = int(texture.height);
  id<MTLBuffer> buffer = [layer.device newBufferWithLength:texture.width * texture.height * 4 options:MTLResourceStorageModeShared];
  id<MTLCommandBuffer> commands = [[layer.device newCommandQueue] commandBuffer];
  id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
  [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
             sourceSize:MTLSizeMake(texture.width, texture.height, 1) toBuffer:buffer destinationOffset:0
      destinationBytesPerRow:texture.width * 4 destinationBytesPerImage:texture.width * texture.height * 4];
  [blit endEncoding];
  [commands commit];
  [commands waitUntilCompleted];
  const uint32_t* p = static_cast<const uint32_t*>(buffer.contents);
  return {p, p + texture.width * texture.height};
}

static size_t Footprint() {
  task_vm_info_data_t info; mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
  task_info(mach_task_self(), TASK_VM_INFO, task_info_t(&info), &count);
  return info.phys_footprint >> 20;
}
static int Threads() {
  thread_act_array_t list; mach_msg_type_number_t count = 0;
  task_threads(mach_task_self(), &list, &count);
  for (unsigned i = 0; i < count; i++) mach_port_deallocate(mach_task_self(), list[i]);
  vm_deallocate(mach_task_self(), vm_address_t(list), count * sizeof *list);
  return int(count);
}
static int Files() {
  int open = 0;
  for (int i = 0; i < 1024; i++) open += fcntl(i, F_GETFD) != -1;
  return open;
}

int main(int argc, char** argv) {
  setvbuf(stdout, nullptr, _IOLBF, 0);
  if (argc < 6) { puts("core_test <core> <moltenvk> <flash> <work folder> <rounds> [plain|chip|break]"); return 2; }
  const std::string work = argv[4], how = argc > 6 ? argv[6] : "plain";
  // On a thread that ends, as in the app: nothing of the core's may stay with it.
  void* core = nullptr;
  std::thread([&] { core = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL); }).join();
  for (int i = 0; i < 64; i++) std::thread([] { void* p = malloc(400); memset(p, 0x41, 400); free(p); }).join();
  if (!core) { puts(dlerror()); return 1; }
#define GET(name) auto name##_ = reinterpret_cast<decltype(&name)>(dlsym(core, #name)); CHECK(name##_)
  GET(XboxCoreStart); GET(XboxCoreStop); GET(XboxCoreState); GET(XboxCoreFinish); GET(XboxCoreError); GET(XboxCorePause);
  GET(XboxCoreDisc); GET(XboxCoreSaveState); GET(XboxCoreLoadState); GET(XboxCoreGiveUp);
  GET(XboxCoreRate); GET(XboxCorePad); GET(XboxCoreSound); GET(XboxCorePicture);
  puts(xenith::JITRoomTaken().c_str());
  constexpr size_t MB = 1 << 20;
  uint8_t* rw = nullptr;
  // Two "discs": the second in a whole disc's image, where the game's part begins later.
  const std::string disc = work + "/disc.iso", whole = work + "/whole.iso", disk = work + "/disk.qcow2";
  constexpr uint64_t kLater = 0x18300000;
  for (const auto& [path, at, mark] : {std::tuple{disc, uint64_t(0), "ONE"}, std::tuple{whole, kLater, "TWO"}}) {
    FILE* f = fopen(path.c_str(), "wb");
    fseeko(f, off_t(at + 32 * 2048), SEEK_SET); fwrite(mark, 1, 4, f);
    fseeko(f, off_t(at + 100 * 2048 - 1), SEEK_SET); fputc(0, f);
    fclose(f);
  }
  const auto Mark = [](const char* text) { return uint32_t(text[0] | text[1] << 8 | text[2] << 16); };
  unlink(disk.c_str());
  CHECK(xbox::MakeHardDisk(disk, 7));
  uint32_t starts = 0;
  static std::atomic<int> answered; static std::string answer;
  const auto Answer = [](void*, const char* error) { answer = error ? error : ""; answered = 1; };
  for (int round = 0; round < atoi(argv[5]); round++) {
    @autoreleasepool {
      size_t size = 128 * MB;
      uint8_t* rx = static_cast<uint8_t*>(XenithJITRoomBorrow(&size, "Xbox"));
      CHECK(rx && size == 128 * MB);
      if (!XenithJITRoomPrepared(rx, size)) CHECK(XenithJITRoomPrepare(rx, size));
      XenithJITRoomLetGo();
      vm_address_t second = 0; vm_prot_t now, most;
      CHECK(vm_remap(mach_task_self(), &second, size, 0, VM_FLAGS_ANYWHERE, mach_task_self(), vm_address_t(rx), false, &now, &most,
                     VM_INHERIT_NONE) == KERN_SUCCESS);
      CHECK(mprotect(reinterpret_cast<void*>(second), size, PROT_READ | PROT_WRITE) == 0);
      rw = reinterpret_cast<uint8_t*>(second);
      TestLayer* layer = [TestLayer layer];
      layer.device = MTLCreateSystemDefaultDevice();
      layer.framebufferOnly = NO;
      layer.bounds = CGRectMake(0, 0, 1280, 720);
      layer.drawableSize = CGSizeMake(1280, 720);
      { std::lock_guard hold(g_lock); g_plain.clear(); }
      const std::string eeprom = work + "/eeprom.bin";
      XboxCoreOptions o{};
      o.flash = argv[3];
      o.eeprom = eeprom.c_str();
      o.hard_disk = disk.c_str();
      o.disc = round % 2 ? whole.c_str() : disc.c_str();
      o.disc_offset = round % 2 ? kLater : 0;
      o.cache_folder = work.c_str();
      o.moltenvk = argv[2];
      o.metal_layer = (__bridge void*)layer;
      o.code_run = rx; o.code_write = rw; o.code_size = size;
      o.scale = 1; o.memory_mb = 64;
      o.log = [](const char* line) { if (g_show) printf("  core: %s\n", line); };
      o.plain = [](const void* pixels, int width, int height, int row) {
        std::lock_guard hold(g_lock);
        g_plain_count++;
        g_width = width; g_height = height;
        g_plain.clear();
        for (int y = 0; pixels && y < height; y++) {
          const uint32_t* line = reinterpret_cast<const uint32_t*>(static_cast<const uint8_t*>(pixels) + y * row);
          g_plain.insert(g_plain.end(), line, line + width);
        }
      };
      const auto Value = [&](int at) -> uint32_t {
        std::lock_guard hold(g_lock);
        return g_plain.size() > 16 && (g_plain[0] & 0xffff00) == 0xc0de00 ? g_plain[at] & 0xffffff : 0;
      };
      CHECK(XboxCoreStart_(&o) == 0);
      const double began = CACurrentMediaTime();
      const double wait = getenv("WAIT") ? atof(getenv("WAIT")) : 15;
      uint32_t first = 0;
      while (how != "chip" && !first && XboxCoreState_() == XBOX_CORE_RUNNING && CACurrentMediaTime() - began < wait) { usleep(20000); first = Value(1); }
      int16_t sound[1024];
      XboxCoreSound_(sound, 512);
      if (how == "break") {
        CHECK(XboxCoreState_() == XBOX_CORE_FAILED && XboxCoreError_());
      } else if (how == "chip") {
        // The first look may come before the first picture: until the colours are there.
        bool right = false;
        std::vector<uint32_t> p; int width = 0, height = 0;
        const auto Near = [&](double x, double y, uint32_t want) {  // of the console's 640 by 480
          const double scale = std::min(width / 640., height / 480.);
          const uint32_t got = p[size_t(height / 2. + (y - 240) * scale) * width + size_t(width / 2. + (x - 320) * scale)];
          for (int at = 0; at < 24; at += 8) {
            if (abs(int(got >> at & 255) - int(want >> at & 255)) > 24) return false;
          }
          return true;
        };
        while (!right && XboxCoreState_() == XBOX_CORE_RUNNING && CACurrentMediaTime() - began < wait) {
          usleep(100000);
          p = Pixels(layer, &width, &height);
          right = !p.empty() && Near(20, 20, 0x204060) && Near(320, 60, 0xf20607) && Near(560, 425, 0x0ce60c) && Near(80, 425, 0x0c0ce6);
        }
        if (!right && !p.empty()) {
          printf("  %d x %d: %06x %06x\n", width, height, p[0] & 0xffffff, p[p.size() / 2 + width / 2] & 0xffffff);
        }
        printf("round %d: the chip's picture is %s after %.2f s, %d drawn\n", round, right ? "right" : "WRONG", CACurrentMediaTime() - began,
               g_drawn.load());
        if (getenv("PICTURE") && !p.empty()) {
          NSBitmapImageRep* image = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr pixelsWide:width pixelsHigh:height
              bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:width * 4 bitsPerPixel:32];
          uint8_t* to = image.bitmapData;
          for (size_t i = 0; i < p.size(); i++) {
            to[i * 4] = p[i] >> 16; to[i * 4 + 1] = p[i] >> 8; to[i * 4 + 2] = p[i]; to[i * 4 + 3] = 255;
          }
          [[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(getenv("PICTURE")) atomically:YES];
        }
        CHECK(right);
      } else if (XboxCoreState_() == XBOX_CORE_RUNNING && first) {
        const double start = CACurrentMediaTime();
        usleep(1500000);
        const uint32_t frames = Value(1) - first;
        printf("round %d: picture after %.2f s, %.1f of the program's frames a second, wrong %u, %d plain, %d drawn\n", round,
               start - began, frames / (CACurrentMediaTime() - start), Value(2), g_plain_count.load(), g_drawn.load());
        CHECK(frames > 5 && Value(2) == 0);
        // A pause stops it, and it goes on.
        XboxCorePause_(1);
        usleep(100000);
        const uint32_t held = Value(1); usleep(400000);
        CHECK(Value(1) == held);
        XboxCorePause_(0);
        usleep(500000);
        CHECK(Value(1) != held);
        // The disk keeps what was written in the round before; the disc is the one asked for, and can be changed.
        const auto Until = [&](int at, uint32_t want) {
          for (int i = 0; i < 300 && Value(at) != want; i++) usleep(20000);
          return Value(at) == want;
        };
        const uint32_t was = Value(3);
        printf("round %d: start %u from this disk, disc %06x\n", round, was, Value(4));
        CHECK(was == ++starts);
        CHECK(Until(4, Mark(round % 2 ? "TWO" : "ONE")));
        const auto Saves = [&](auto call, const char* name) {
          answered = 0;
          const double from = CACurrentMediaTime();
          call(name, Answer, nullptr);
          for (int i = 0; i < 1000 && !answered; i++) usleep(10000);
          CHECK(answered);
          printf("round %d: state \"%s\" %.0f ms %s\n", round, name, (CACurrentMediaTime() - from) * 1000, answer.c_str());
          return answer.empty();
        };
        CHECK(!Saves(XboxCoreLoadState_, "not there"));
        const uint32_t before = Value(1);
        CHECK(Saves(XboxCoreSaveState_, "one"));
        CHECK(Until(1, Value(1)) );
        sleep(2);
        const uint32_t later = Value(1);
        CHECK(later > before + 5);
        CHECK(Saves(XboxCoreLoadState_, "one"));
        usleep(200000);
        printf("round %d: frame %u at the save, %u later, %u after loading\n", round, before, later, Value(1));
        CHECK(Value(1) < later && Value(1) >= before && Value(2) == 0);
        // The same from the menu, which holds the console: it stays held, and goes on after.
        XboxCorePause_(1);
        CHECK(Saves(XboxCoreSaveState_, "two"));
        CHECK(Saves(XboxCoreLoadState_, "one"));
        CHECK(Saves(XboxCoreLoadState_, "two"));
        XboxCorePause_(0);
        const uint32_t again = Value(1);
        usleep(600000);
        CHECK(Value(1) > again && Value(2) == 0);
        XboxCoreDisc_(round % 2 ? disc.c_str() : whole.c_str(), round % 2 ? 0 : kLater);
        CHECK(Until(4, Mark(round % 2 ? "ONE" : "TWO")));
        if (round % 3 == 2) {  // as for a console that does not switch off
          XboxCoreGiveUp_("given up");
          CHECK(XboxCoreState_() == XBOX_CORE_FAILED);
        }
      } else {
        printf("round %d: no picture (state %d, %s)\n", round, XboxCoreState_(), XboxCoreError_() ?: "no error");
        CHECK(getenv("ANY"));
      }
      const double stopping = CACurrentMediaTime();
      XboxCoreStop_();
      while (XboxCoreState_() == XBOX_CORE_RUNNING && CACurrentMediaTime() - stopping < 10) usleep(2000);
      const int ended = XboxCoreState_();
      const std::string error = XboxCoreError_() ?: "";
      const int state = XboxCoreFinish_();
      printf("round %d: ended (%d%s%s) and reset (%d) in %.0f ms; %zu MB, %d threads, %d files\n", round, ended, error.empty() ? "" : ", ",
             error.c_str(), state, (CACurrentMediaTime() - stopping) * 1000, Footprint(), Threads(), Files());
      CHECK(state == XBOX_CORE_IDLE);
      CHECK(mprotect(rw, size, PROT_READ | PROT_WRITE) == 0);
      memset(rw, 0, size);
      vm_deallocate(mach_task_self(), second, size);
      if (getenv("HOLD") && atoi(getenv("HOLD")) == round) { puts("held"); sleep(12); }
      // Another emulator's turn in the same memory: its function there is right, and nothing of the console's is put aside.
      size_t other = 64 * MB;
      uint8_t* theirs = static_cast<uint8_t*>(XenithJITRoomBorrow(&other, "PSP"));
      CHECK(theirs == rx);
      for (size_t i = 0; i < other; i += 4096) CHECK(theirs[i] == 0);
    }
  }
  puts("ok");
  exit(0);
}
