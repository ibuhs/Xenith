// The console: its core (XenithXboxCore.framework, loaded with the first game), its share of Xenith's JIT room, and its
// sound. All calls into the core that may take a while are made one after another on a queue of their own.

#import <AVFoundation/AVFoundation.h>

#include <atomic>
#include <dlfcn.h>
#include <mach/mach.h>
#include <sys/mman.h>
#include <sys/stat.h>

#include "../../XenithJITRoom.h"
#import "xbox.h"

namespace xbox {

void (^g_plain)(UIImage*);
void (^g_rumble)(int, float, float);

namespace {

// ---- The core's functions ---

#define CORE(F)                                                                                                             \
  F(XboxCoreState) F(XboxCoreError) F(XboxCoreStart) F(XboxCoreStop) F(XboxCoreFinish) F(XboxCorePause) F(XboxCorePad)      \
  F(XboxCoreSound) F(XboxCorePicture) F(XboxCoreScale) F(XboxCoreRate) F(XboxCoreDisc) F(XboxCoreSaveState)                 \
  F(XboxCoreLoadState) F(XboxCoreGiveUp)
struct Core {
#define F(name) decltype(&::name) name;
  CORE(F)
#undef F
};
Core g_core;
std::atomic<bool> g_loaded{false};

NSString* Frameworks() { return [NSBundle bundleForClass:XenithXbox.class].bundlePath.stringByDeletingLastPathComponent; }

NSString* LoadCore() {
  if (g_loaded) {
    return nil;
  }
#if TARGET_OS_SIMULATOR
  setenv("MVK_CONFIG_FULL_IMAGE_VIEW_SWIZZLE", "1", 1);  // its graphics device cannot swap a picture's channels itself
#endif
  NSString* path = [Frameworks() stringByAppendingPathComponent:@"XenithXboxCore.framework/XenithXboxCore"];
  void* library = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
  if (!library) {
    Trace([NSString stringWithFormat:@"the core could not be loaded: %s", dlerror()]);
    return @"The Xbox emulator is not complete in this copy of Xenith.";
  }
#define F(name)                                                       \
  g_core.name = (decltype(&::name))dlsym(library, #name);              \
  if (!g_core.name) {                                                  \
    Trace(@"the core has no " #name);                                  \
    return @"The Xbox emulator is not complete in this copy of Xenith."; \
  }
  CORE(F)
#undef F
  g_loaded = true;
  return nil;
}

dispatch_queue_t Work() {
  static dispatch_queue_t const work = dispatch_queue_create("org.xenith.xbox", dispatch_queue_attr_make_with_qos_class(
                                                                                     DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
  return work;
}

// ---- The code region ---
// One share of the room all of Xenith's emulators use in turn. It stays the console's own to write to only while a game
// runs: before the room goes to another emulator nothing of the core runs in it any more, and it is empty again.

constexpr size_t kWant = size_t(128) << 20, kLeast = size_t(32) << 20;

uint8_t* g_run;  // where the code runs
uint8_t* g_write;  // the same memory, to write to
size_t g_size;

// The share, or what is wrong.
NSString* Borrow() {
  size_t size = kWant;
  uint8_t* start = static_cast<uint8_t*>(XenithRoomBorrow(&size, "Xbox"));
  if (!start || size < kLeast) {
    Trace([NSString stringWithFormat:@"JIT: no share of Xenith's room (%zu MB offered)", start ? size >> 20 : 0]);
    return @"There is no room for the Xbox's JIT memory right now. Close Xenith, open it again and start this game first.";
  }
  size = std::min(size, kWant);
  if (g_run && (start != g_run || size != g_size)) {
    // Another place than last time: the old second address goes, the memory itself is the room's.
    vm_deallocate(mach_task_self(), reinterpret_cast<vm_address_t>(g_write), g_size);
    g_run = g_write = nullptr;
  }
  if (!g_run) {
    g_run = start;
    g_size = size;
  }
  return nil;
}

// The share is prepared: its second address.
NSString* MapWritable() {
  if (!g_write) {
    vm_address_t second = 0;
    vm_prot_t current = 0, most = 0;
    const kern_return_t mapped = vm_remap(mach_task_self(), &second, g_size, 0, VM_FLAGS_ANYWHERE, mach_task_self(),
                                          reinterpret_cast<vm_address_t>(g_run), false, &current, &most, VM_INHERIT_DEFAULT);
    if (mapped != KERN_SUCCESS) {
      Trace([NSString stringWithFormat:@"JIT: no second address for the code (%d)", mapped]);
      return @"The Xbox emulator could not set up its JIT memory.";
    }
    g_write = reinterpret_cast<uint8_t*>(second);
    Trace([NSString stringWithFormat:@"JIT: %zu MB of code at %p, writable at %p", g_size >> 20, g_run, g_write]);
  }
  if (mprotect(g_write, g_size, PROT_READ | PROT_WRITE) != 0) {
    Trace([NSString stringWithFormat:@"JIT: the code cannot be written (%d)", errno]);
    return @"The Xbox emulator could not set up its JIT memory.";
  }
  return nil;
}

// After the core has ended. Only what was used is written to: the room puts pages that are not empty aside.
void Empty() {
  if (!g_write || mprotect(g_write, g_size, PROT_READ | PROT_WRITE) != 0) {
    return;
  }
  for (size_t at = 0; at < g_size; at += vm_page_size) {
    const uint64_t* words = reinterpret_cast<const uint64_t*>(g_write + at);
    for (size_t i = 0; i < vm_page_size / 8; ++i) {
      if (words[i]) {
        memset(g_write + at, 0, vm_page_size);
        break;
      }
    }
  }
}

// A thread of the core could not be put to rest: whatever it still writes goes somewhere else.
void CutOff() {
  vm_address_t at = reinterpret_cast<vm_address_t>(g_write);
  if (at && vm_map(mach_task_self(), &at, g_size, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE, MACH_PORT_NULL, 0, false,
                   VM_PROT_READ | VM_PROT_WRITE, VM_PROT_READ | VM_PROT_WRITE, VM_INHERIT_NONE) != KERN_SUCCESS) {
    Trace(@"JIT: the code region could not be cut off");
  }
}

// ---- What the core tells (on its threads) ---

void FromCore(const char* line) {
  NSString* text = [NSString stringWithUTF8String:line] ?: @"?";
  // Its counters come every second, for its own window.
  if (![text hasPrefix:@"xemu-ios-perf"] && ![text hasPrefix:@"[iOS perf"] && ![text hasPrefix:@"xemu_ios: raw"]) {
    Trace(text);
  }
}

void RumbleFromCore(int port, uint16_t weak, uint16_t strong) {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (g_rumble) {
      g_rumble(port, weak / 65535.0f, strong / 65535.0f);
    }
  });
}

std::atomic<int> g_plain_waiting{0};
void PlainFromCore(const void* pixels, int width, int height, int bytes_per_row) {
  UIImage* picture = nil;
  if (pixels && width > 0 && height > 0) {
    if (g_plain_waiting > 1) {
      return;  // the screen is behind: a newer one follows
    }
    NSMutableData* data = [NSMutableData dataWithLength:size_t(width) * height * 4];
    for (int y = 0; y < height; ++y) {
      memcpy(static_cast<uint8_t*>(data.mutableBytes) + size_t(y) * width * 4, static_cast<const uint8_t*>(pixels) + size_t(y) * bytes_per_row,
             size_t(width) * 4);
    }
    CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGColorSpaceRef colors = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate(size_t(width), size_t(height), 8, 32, size_t(width) * 4, colors,
                                     CGBitmapInfo(uint32_t(kCGImageAlphaNoneSkipFirst) | uint32_t(kCGBitmapByteOrder32Little)), from, nullptr, true,
                                     kCGRenderingIntentDefault);
    picture = image ? [UIImage imageWithCGImage:image] : nil;
    CGImageRelease(image);
    CGColorSpaceRelease(colors);
    CGDataProviderRelease(from);
  }
  ++g_plain_waiting;
  dispatch_async(dispatch_get_main_queue(), ^{
    --g_plain_waiting;
    if (g_plain) {
      g_plain(picture);
    }
  });
}

int g_attempt = 0;  // counts starts; a start that was cancelled finds another number

}  // namespace

// ---- Start and end ---------------------------------------------------------------------------------------------------------

static void Begin(const Start& start, int attempt, void (^started)(void), void (^failed)(NSString*)) {
  const Start from = start;
  const int scale = int(std::clamp<NSInteger>(Choice(@"Scale"), 1, 4)), picture = int(Choice(@"XenithPicture"));
  const bool film = Choice(@"StartFilm") != 0;
  dispatch_async(Work(), ^{
    NSString* problem = LoadCore();
    if (!problem && g_core.XboxCoreState() == XBOX_CORE_STUCK) {
      problem = @"The Xbox emulator did not end cleanly last time. Close Xenith and open it again to play Xbox games.";
    }
    problem = problem ?: MapWritable();
    if (!problem) {
      NSString* moltenvk = [Frameworks() stringByAppendingPathComponent:@"MoltenVK.framework/MoltenVK"];
      XboxCoreOptions o = {};
      o.boot_rom = from.boot_rom.empty() ? nullptr : from.boot_rom.c_str();
      o.flash = from.flash.c_str();
      o.hard_disk = from.hard_disk.c_str();
      o.eeprom = from.eeprom.c_str();
      o.disc = from.disc.empty() ? nullptr : from.disc.c_str();
      o.disc_offset = from.disc_offset;
      o.cache_folder = from.cache_folder.c_str();
      o.moltenvk = moltenvk.fileSystemRepresentation;
      o.metal_layer = (__bridge void*)from.layer;
      o.code_run = g_run;
      o.code_write = g_write;
      o.code_size = g_size;
      o.scale = scale;
      o.memory_mb = 64;
      o.skip_animation = !film;
      o.log = FromCore;
      o.rumble = RumbleFromCore;
      o.plain = PlainFromCore;
      if (g_core.XboxCoreStart(&o) != 0) {
        problem = @"The Xbox emulator is still busy with the last game. Try again in a moment.";
      } else {
        g_core.XboxCorePicture(picture, 0, 0, 0, 0);
      }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (attempt != g_attempt) {
        if (!problem) {
          EndConsole(^(NSString*) {});
        }
      } else if (problem) {
        failed(problem);
      } else {
        started();
      }
    });
  });
}

void StartConsole(const Start& start, void (^status)(NSString*), void (^started)(void), void (^failed)(NSString*)) {
  const int attempt = ++g_attempt;
  const Start from = start;
  if (NSString* problem = Borrow()) {
    failed(problem);
    return;
  }
  if (XenithRoomPrepared(g_run, g_size)) {
    status(@"Starting…");
    Begin(from, attempt, started, failed);
    return;
  }
#if TARGET_OS_SIMULATOR
  if (XenithRoomPrepare(g_run, g_size)) {  // there needs no debugger
    Begin(from, attempt, started, failed);
    return;
  }
#endif
  if (![g_host respondsToSelector:@selector(emulatorNeedsJIT:)]) {
    failed(@"Xbox games need JIT, which this copy of Xenith cannot turn on.");
    return;
  }
  status(@"Turning on JIT…");
  [g_host emulatorNeedsJIT:^(BOOL attached, NSString* problem) {
    if (attempt != g_attempt) {
      if (attached) {
        XenithRoomLetGo();
      }
      return;
    }
    if (!attached) {
      failed(problem ?: @"JIT could not be turned on, and Xbox games need it.");
      return;
    }
    const bool prepared = XenithRoomPrepare(g_run, g_size);
    XenithRoomLetGo();
    if (!prepared) {
      failed(@"The debugger did not prepare the Xbox's JIT memory. Close Xenith, open it again and try once more.");
      return;
    }
    status(@"Starting…");
    Begin(from, attempt, started, failed);
  }];
}

void CancelStart() { ++g_attempt; }

int ConsoleState() { return g_loaded ? g_core.XboxCoreState() : XBOX_CORE_IDLE; }

bool ConsoleRuns() { return ConsoleState() == XBOX_CORE_RUNNING; }

void EndConsole(void (^done)(NSString*)) {
  SetSound(false);
  dispatch_async(Work(), ^{
    NSString* error = nil;
    if (g_loaded && g_core.XboxCoreState() != XBOX_CORE_IDLE && g_core.XboxCoreState() != XBOX_CORE_STUCK) {
      g_core.XboxCoreStop();
      for (int i = 0; i < 1000 && g_core.XboxCoreState() == XBOX_CORE_RUNNING; ++i) {
        usleep(10000);
      }
      if (g_core.XboxCoreState() == XBOX_CORE_RUNNING) {
        Trace(@"the console does not switch off; it is put to rest");
        g_core.XboxCoreGiveUp("the console did not switch off");
      } else if (g_core.XboxCoreState() == XBOX_CORE_FAILED) {
        const char* why = g_core.XboxCoreError();
        error = [NSString stringWithUTF8String:why ?: "?"] ?: @"?";
      }
      if (g_core.XboxCoreFinish() == XBOX_CORE_IDLE) {
        Empty();
        Trace(@"the console is off and its memory given back");
      } else {
        CutOff();
        Trace(@"a thread of the console could not be put to rest");
      }
    }
    dispatch_async(dispatch_get_main_queue(), ^{ done(error); });
  });
}

void PauseConsole(bool pause, bool wait) {
  void (^work)(void) = ^{
    if (g_loaded) {
      g_core.XboxCorePause(pause);
    }
  };
  if (wait) {
    dispatch_sync(Work(), work);
  } else {
    dispatch_async(Work(), work);
  }
}

void ConsolePad(int port, const XboxPad* pad) {
  if (g_loaded) {
    g_core.XboxCorePad(port, pad);
  }
}

void ConsoleRate(float* shown, float* made) {
  *shown = *made = 0;
  if (g_loaded) {
    g_core.XboxCoreRate(shown, made);
  }
}

void ConsoleScale(int scale) {
  if (g_loaded) {
    g_core.XboxCoreScale(scale);
  }
}

void ConsolePicture(int mode) {
  if (g_loaded) {
    g_core.XboxCorePicture(mode, 0, 0, 0, 0);
  }
}

void ConsoleDisc(NSString* path, uint64_t offset) {
  NSString* disc = [path copy];
  dispatch_async(Work(), ^{
    if (g_loaded) {
      g_core.XboxCoreDisc(disc.fileSystemRepresentation, offset);
    }
  });
}

static void Saved(void* context, const char* error) {
  void (^done)(NSString*) = (__bridge_transfer void (^)(NSString*))context;
  NSString* problem = error ? [NSString stringWithUTF8String:error] ?: @"?" : nil;
  dispatch_async(dispatch_get_main_queue(), ^{ done(problem); });
}

void ConsoleSaves(bool load, NSString* name, void (^done)(NSString*)) {
  NSString* state = [name copy];
  void* context = (__bridge_retained void*)[done copy];
  dispatch_async(Work(), ^{
    if (g_loaded) {
      (load ? g_core.XboxCoreLoadState : g_core.XboxCoreSaveState)(state.UTF8String, Saved, context);
    } else {
      Saved(context, "the console does not run");
    }
  });
}

// ---- Sound -------------------------------------------------------------------------------------------------------------------

static AVAudioEngine* g_engine;
static id g_engine_changed;
static bool g_sound = false;

void SetSound(bool on) {
  g_sound = on;
  if (!on) {
    [NSNotificationCenter.defaultCenter removeObserver:g_engine_changed ?: NSNull.null];
    g_engine_changed = nil;
    [g_engine stop];
    g_engine = nil;
    return;
  }
  if (g_engine) {
    return;
  }
  AVAudioSession* session = AVAudioSession.sharedInstance;
  [session setCategory:AVAudioSessionCategoryPlayback error:nil];
  [session setPreferredSampleRate:48000 error:nil];
  [session setPreferredIOBufferDuration:0.01 error:nil];
  NSError* error = nil;
  [session setActive:YES error:&error];
  g_engine = [AVAudioEngine new];
  AVAudioFormat* format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:2];
  auto* const sound = g_core.XboxCoreSound;
  AVAudioSourceNode* source = [[AVAudioSourceNode alloc] initWithFormat:format
      renderBlock:^OSStatus(BOOL*, const AudioTimeStamp*, AVAudioFrameCount frames, AudioBufferList* out) {
        float* const left = static_cast<float*>(out->mBuffers[0].mData);
        float* const right = static_cast<float*>(out->mBuffers[1].mData);
        int16_t samples[512];
        for (AVAudioFrameCount at = 0; at < frames;) {
          const AVAudioFrameCount take = std::min<AVAudioFrameCount>(frames - at, 256);
          sound(samples, int(take));
          for (AVAudioFrameCount i = 0; i < take; ++i, ++at) {
            left[at] = samples[2 * i] / 32768.0f;
            right[at] = samples[2 * i + 1] / 32768.0f;
          }
        }
        return noErr;
      }];
  [g_engine attachNode:source];
  [g_engine connect:source to:g_engine.mainMixerNode format:format];
  // Headphones in or out: the engine stops, and is made again for the new device.
  g_engine_changed = [NSNotificationCenter.defaultCenter addObserverForName:AVAudioEngineConfigurationChangeNotification
      object:g_engine queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification*) {
        if (g_sound) {
          SetSound(false);
          SetSound(true);
        }
      }];
  if (![g_engine startAndReturnError:&error]) {
    Trace([@"no sound: " stringByAppendingString:error.localizedDescription ?: @"?"]);
  }
}

}  // namespace xbox
