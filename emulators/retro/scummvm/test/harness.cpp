// A small libretro frontend without window and sound, to try the ScummVM core on a Mac. See run.sh.
//
//   harness <core> <system folder> <save folder> <pictures folder> <command>...
//
// Commands, in order (positions are in the picture's own pixels):
//   opt KEY=VALUE     a core option               detect PATH      prints what xenith_scummvm_detect answers
//   load PATH         init (on a new thread, as Xenith does), load; "load -" starts without a game; "try PATH" may fail
//   run N             N frames                    wait-text T N    up to N frames until a message holds T
//   tap X Y           a finger (pointer)          hold X Y         a long finger: right click
//   mouse X Y         moves the mouse there (relative, from where it is thought to be)
//   lclick, rclick    mouse buttons               key N[,CHAR]     one key (RETROK number)     ctrl N   with Ctrl
//   pad N             one pad button              shot NAME        writes NAME.png
//   changed N         fails when fewer than N % of the pixels, or none, differ from the last shot
//   sound             fails when no sound was heard since the last "sound" or load     quiet N   sleeps N seconds
//   autosave, menu    the core's own calls        states           fails when the core says it has save states
//   ended N           up to N frames until the core asks to be shut down; fails otherwise
//   unload            unload and deinit; a shutdown that nobody asked for fails
#include <dlfcn.h>
#include <pthread.h>
#include <unistd.h>
#include <zlib.h>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <map>
#include <string>
#include <vector>
#include "libretro.h"

static void* core;
static std::string systemDir, saveDir, picDir;
static std::map<std::string, std::string> options;
static bool optionsChanged, shutdownAsked, loaded;
static retro_keyboard_event_t keyboard;
static std::vector<unsigned char> frame, lastShot;  // RGB
static unsigned frameW, frameH;
static double aspect, sampleRate, fps;
static long samples, runs;
static int peak;
static std::string messages;
static bool xrgb;
static int pointerX, pointerY, pointerDown, mouseDX, mouseDY, mouseL, mouseR, mouseX = -1, mouseY = -1;
static unsigned padMask;

template <typename T> static T Fn(const char* name) {
  void* f = dlsym(core, name);
  if (!f) { fprintf(stderr, "FAIL no %s\n", name); _exit(1); }
  return (T)f;
}
static void Fail(const char* format, ...) {
  va_list a; va_start(a, format); printf("FAIL "); vprintf(format, a); printf("\n"); va_end(a); fflush(stdout); _exit(1);
}

static void Log(retro_log_level level, const char* format, ...) {
  if (level < RETRO_LOG_WARN && !getenv("LOUD")) return;
  va_list a; va_start(a, format); fputs("  core: ", stdout); vprintf(format, a); va_end(a);
}

static bool Environment(unsigned cmd, void* data) {
  switch (cmd) {
    case RETRO_ENVIRONMENT_GET_LOG_INTERFACE: ((retro_log_callback*)data)->log = Log; return true;
    case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY: *(const char**)data = systemDir.c_str(); return true;
    case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY: *(const char**)data = saveDir.c_str(); return true;
    case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT: xrgb = *(int*)data == RETRO_PIXEL_FORMAT_XRGB8888; return *(int*)data != 0;
    case RETRO_ENVIRONMENT_GET_CORE_OPTIONS_VERSION: *(unsigned*)data = 2; return true;
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2:
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2_INTL: {
      auto* v = cmd == RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2 ? (retro_core_options_v2*)data : ((retro_core_options_v2_intl*)data)->us;
      for (auto* d = v->definitions; d->key; ++d)
        if (!options.count(d->key)) options[d->key] = d->default_value ? d->default_value : d->values[0].value;
      return true;
    }
    case RETRO_ENVIRONMENT_GET_VARIABLE: {
      auto* v = (retro_variable*)data; auto it = options.find(v->key);
      v->value = it == options.end() ? nullptr : it->second.c_str();
      return v->value != nullptr;
    }
    case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE: *(bool*)data = optionsChanged; optionsChanged = false; return true;
    case RETRO_ENVIRONMENT_SET_KEYBOARD_CALLBACK: keyboard = ((retro_keyboard_callback*)data)->callback; return true;
    case RETRO_ENVIRONMENT_SHUTDOWN: shutdownAsked = true; return true;
    case RETRO_ENVIRONMENT_SET_MESSAGE: messages += ((retro_message*)data)->msg; printf("  message: %s\n", ((retro_message*)data)->msg); return true;
    case RETRO_ENVIRONMENT_GET_MESSAGE_INTERFACE_VERSION: *(unsigned*)data = 1; return true;
    case RETRO_ENVIRONMENT_SET_MESSAGE_EXT: messages += ((retro_message_ext*)data)->msg; printf("  message: %s\n", ((retro_message_ext*)data)->msg); return true;
    case RETRO_ENVIRONMENT_SET_GEOMETRY: aspect = ((retro_game_geometry*)data)->aspect_ratio; return true;
    case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO: aspect = ((retro_system_av_info*)data)->geometry.aspect_ratio; return true;
    case RETRO_ENVIRONMENT_SET_SUPPORT_NO_GAME:
    case RETRO_ENVIRONMENT_GET_INPUT_BITMASKS:
    case RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS: return true;
  }
  return false;
}

static void Video(const void* data, unsigned w, unsigned h, size_t pitch) {
  if (!data) return;
  frame.resize(w * h * 3); frameW = w; frameH = h;
  for (unsigned y = 0; y < h; ++y)
    for (unsigned x = 0; x < w; ++x) {
      unsigned char* o = &frame[(y * w + x) * 3];
      const char* row = (const char*)data + y * pitch;
      if (xrgb) { unsigned p = ((const unsigned*)row)[x]; o[0] = p >> 16; o[1] = p >> 8; o[2] = p; }
      else { unsigned p = ((const unsigned short*)row)[x]; o[0] = (p >> 11) << 3; o[1] = ((p >> 5) & 63) << 2; o[2] = (p & 31) << 3; }
    }
}
static size_t Audio(const int16_t* data, size_t frames) {
  samples += frames;
  for (size_t i = 0; i < frames * 2; ++i) peak = std::max(peak, abs(data[i]));
  return frames;
}
static void AudioOne(int16_t l, int16_t r) { int16_t s[2] = {l, r}; Audio(s, 1); }
static void Poll() {}
static int16_t Input(unsigned port, unsigned device, unsigned, unsigned id) {
  if (port) return 0;
  if (device == RETRO_DEVICE_JOYPAD) return id == RETRO_DEVICE_ID_JOYPAD_MASK ? (int16_t)padMask : (padMask >> id) & 1;
  if (device == RETRO_DEVICE_POINTER) return id == RETRO_DEVICE_ID_POINTER_X ? pointerX : id == RETRO_DEVICE_ID_POINTER_Y ? pointerY :
                                             id == RETRO_DEVICE_ID_POINTER_PRESSED || id == RETRO_DEVICE_ID_POINTER_COUNT ? pointerDown : 0;
  if (device == RETRO_DEVICE_MOUSE) {
    int v = 0;
    if (id == RETRO_DEVICE_ID_MOUSE_X) { v = mouseDX; mouseDX = 0; }
    if (id == RETRO_DEVICE_ID_MOUSE_Y) { v = mouseDY; mouseDY = 0; }
    if (id == RETRO_DEVICE_ID_MOUSE_LEFT) v = mouseL;
    if (id == RETRO_DEVICE_ID_MOUSE_RIGHT) v = mouseR;
    return v;
  }
  return 0;
}

static void WritePNG(const std::string& path) {
  FILE* f = fopen(path.c_str(), "wb");
  if (!f) Fail("cannot write %s", path.c_str());
  auto be = [](unsigned v) { return std::string{(char)(v >> 24), (char)(v >> 16), (char)(v >> 8), (char)v}; };
  auto chunk = [&](std::string body) {
    std::string out = be(body.size() - 4) + body + be(crc32(0, (const Bytef*)body.data(), body.size()));
    fwrite(out.data(), 1, out.size(), f);
  };
  fwrite("\x89PNG\r\n\x1a\n", 1, 8, f);
  chunk("IHDR" + be(frameW) + be(frameH) + std::string("\x08\x02\0\0\0", 5));
  std::string raw;
  for (unsigned y = 0; y < frameH; ++y) { raw += '\0'; raw.append((char*)&frame[y * frameW * 3], frameW * 3); }
  uLongf n = compressBound(raw.size()); std::string z(n, 0);
  compress((Bytef*)z.data(), &n, (const Bytef*)raw.data(), raw.size()); z.resize(n);
  chunk("IDAT" + z); chunk("IEND"); fclose(f);
}

static void Run(int n) {
  static auto run = Fn<void (*)()>("retro_run");
  while (n-- > 0 && !shutdownAsked) { run(); ++runs; usleep(8000); }  // about 60 a second
}
static void Key(unsigned code, unsigned character, unsigned modifiers) {
  if (!keyboard) Fail("no keyboard callback");
  keyboard(true, code, character, modifiers); Run(6); keyboard(false, code, character, modifiers); Run(6);
}
static void PointAt(int x, int y) { pointerX = (2 * x + 1) * 0x7fff / (int)frameW - 0x7fff; pointerY = (2 * y + 1) * 0x7fff / (int)frameH - 0x7fff; }

static void OnThread(std::function<void()> work) {  // 8 MB of stack only for the main thread; this one has what threads get
  pthread_t t; auto* w = new std::function<void()>(std::move(work));
  pthread_create(&t, nullptr, [](void* p) -> void* { auto* f = (std::function<void()>*)p; (*f)(); delete f; return nullptr; }, w);
  pthread_join(t, nullptr);
}

int main(int argc, char** argv) {
  setvbuf(stdout, nullptr, _IOLBF, 0);
  if (argc < 6) return 2;
  systemDir = argv[2]; saveDir = argv[3]; picDir = argv[4];
  core = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (!core) { puts(dlerror()); return 1; }
  std::vector<std::string> a(argv + 5, argv + argc);
  size_t i = 0;
  auto arg = [&] { if (i >= a.size()) Fail("missing argument"); return a[i++]; };
  auto num = [&] { return atoi(arg().c_str()); };
  auto init = [] {
    Fn<void (*)(retro_environment_t)>("retro_set_environment")(Environment);
    Fn<void (*)()>("retro_init")();
    Fn<void (*)(retro_video_refresh_t)>("retro_set_video_refresh")(Video);
    Fn<void (*)(retro_audio_sample_t)>("retro_set_audio_sample")(AudioOne);
    Fn<void (*)(retro_audio_sample_batch_t)>("retro_set_audio_sample_batch")(Audio);
    Fn<void (*)(retro_input_poll_t)>("retro_set_input_poll")(Poll);
    Fn<void (*)(retro_input_state_t)>("retro_set_input_state")(Input);
  };
  auto deinit = [] { Fn<void (*)()>("retro_deinit")(); keyboard = nullptr; };
  while (i < a.size()) OnThread([&] {
    while (i < a.size()) {
      const std::string c = arg();
      if (c == "opt") { std::string o = arg(); size_t e = o.find('='); options[o.substr(0, e)] = o.substr(e + 1); optionsChanged = true; }
      else if (c == "detect") {
        std::string path = arg(); char text[8192];
        if (!loaded) init();
        int n = Fn<int (*)(const char*, char*, size_t)>("xenith_scummvm_detect")(path.c_str(), text, sizeof text);
        printf("detect: %d\n%s", n, text);
        if (!loaded) { deinit(); return; }
      } else if (c == "load" || c == "try") {
        std::string path = arg(); shutdownAsked = false; samples = runs = peak = 0; messages.clear(); frame.clear(); mouseX = -1;
        init();
        retro_game_info game{path.c_str(), nullptr, 0, nullptr};
        if (!Fn<bool (*)(const retro_game_info*)>("retro_load_game")(path == "-" ? nullptr : &game)) {
          if (c == "load") Fail("load %s", path.c_str());
          printf("not loaded, as may be\n"); deinit(); return;
        }
        loaded = true;
        retro_system_av_info info{}; Fn<void (*)(retro_system_av_info*)>("retro_get_system_av_info")(&info);
        aspect = info.geometry.aspect_ratio; sampleRate = info.timing.sample_rate; fps = info.timing.fps;
        printf("loaded: %ux%u, %.0f Hz, %.2f frames a second\n", info.geometry.base_width, info.geometry.base_height, sampleRate, fps);
      } else if (c == "run") Run(num());
      else if (c == "wait-text") { std::string t = arg(); int n = num(); while (n-- > 0 && messages.find(t) == std::string::npos) Run(1); if (n < 0) Fail("no message with %s", t.c_str()); }
      else if (c == "tap" || c == "hold") { int x = num(), y = num(); PointAt(x, y); pointerDown = 1; Run(c == "tap" ? 6 : 60); pointerDown = 0; Run(12); }
      else if (c == "mouse") {
        int x = num(), y = num();
        if (mouseX < 0) { for (int k = 0; k < 40; ++k) { mouseDX = mouseDY = -100; Run(1); } mouseX = mouseY = 0; }
        while (mouseX != x || mouseY != y) {  // slowly: there is no speeding up then
          int dx = std::max(-4, std::min(4, x - mouseX)), dy = std::max(-4, std::min(4, y - mouseY));
          mouseDX = dx; mouseDY = dy; mouseX += dx; mouseY += dy; Run(1);
        }
      }
      else if (c == "lclick") { mouseL = 1; Run(5); mouseL = 0; Run(8); }
      else if (c == "rclick") { mouseR = 1; Run(5); mouseR = 0; Run(8); }
      else if (c == "key") { std::string k = arg(); size_t e = k.find(','); Key(atoi(k.c_str()), e == std::string::npos ? 0 : (unsigned char)k[e + 1], 0); }
      else if (c == "ctrl") Key(num(), 0, RETROKMOD_CTRL);
      else if (c == "pad") { padMask = 1u << num(); Run(6); padMask = 0; Run(6); }
      else if (c == "shot") { std::string name = arg(); if (frame.empty()) Fail("no picture"); WritePNG(picDir + "/" + name + ".png"); lastShot = frame; printf("%s: %ux%u, shape %.3f\n", name.c_str(), frameW, frameH, aspect); }
      else if (c == "changed") {
        int need = num(); size_t n = 0; bool same = frame == lastShot;
        if (frame.size() == lastShot.size()) { for (size_t k = 0; k < frame.size(); k += 3) n += memcmp(&frame[k], &lastShot[k], 3) != 0; n = n * 300 / frame.size(); } else n = 100;
        printf("changed: %zu %%\n", n); if (same || (int)n < need) Fail("the picture did not change");
      }
      else if (c == "sound") { printf("sound: %ld frames in %ld runs, peak %d\n", samples, runs, peak); if (!samples || peak < 200) Fail("no sound"); samples = runs = peak = 0; }
      else if (c == "quiet") sleep(num());
      else if (c == "autosave") printf("autosave: %d\n", Fn<bool (*)()>("xenith_scummvm_autosave")());
      else if (c == "menu") { Fn<void (*)()>("xenith_scummvm_menu")(); Run(20); }
      else if (c == "states") { size_t n = Fn<size_t (*)()>("retro_serialize_size")(); printf("save state size: %zu\n", n); if (n) Fail("save states"); }
      else if (c == "ended") { int n = num(); while (n-- > 0 && !shutdownAsked) Run(1); if (!shutdownAsked) Fail("it did not end"); printf("ended by itself\n"); }
      else if (c == "unload") {
        Fn<void (*)()>("retro_unload_game")(); deinit(); loaded = false; printf("unloaded\n"); return;
      } else Fail("unknown command %s", c.c_str());
      if (shutdownAsked && c != "ended" && c != "wait-text" && (i >= a.size() || a[i] != "ended")) Fail("it ended during %s", c.c_str());
    }
  });
  puts("OK");
}
