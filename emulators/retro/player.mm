// The core and the thread it runs on: options, picture, sound, saves, states, rewind, cheats.

#import "core_guard.h"
#import "discs.h"
#import "retro.h"

#include <dlfcn.h>
#include <pthread.h>

#include <cstdarg>
#include <set>

namespace xr {

Running* g_run = nullptr;

namespace {

std::map<std::string, Core> g_cores;  // stay loaded for the session

std::mutex g_options_lock;  // for the four below
std::vector<Option> g_options;
std::string g_options_core;
std::map<std::string, std::string> g_chosen;  // what the core is told, by key
std::set<std::string> g_words;                // texts a core was given: it may keep the pointers
bool g_options_changed = false;
std::map<std::string, std::string> g_fixed;   // what has to be so for the core to work here

// Before anyone chose, where the core's own would not do here.
const std::map<std::string, std::string> kPresets = {
    {"melonds_mic_input", "silence"},       // or Xenith would ask for the microphone in every game
    {"melonds_mic_input_active", "always"},
    {"melonds_firmware_username", "melonDS DS"},
    {"melonds_show_current_layout", "disabled"},
    {"melonds_show_mic_state", "disabled"},
    {"citra_resolution_factor", "2"},
    {"citra_input_type", "static_noise"},
    // As in Manic.
    {"picodrive_input1", "6 button pad"},
    {"picodrive_input2", "6 button pad"},
    {"beetle_psx_hw_renderer", "hardware_vk"},
    {"beetle_psx_hw_dither_mode", "disabled"},
    {"beetle_psx_hw_mdec_yuv", "enabled"},
    {"beetle_psx_hw_aspect_ratio", "4:3"},
    {"beetle_psx_hw_enable_memcard1", "disabled"},
    {"beetle_psx_hw_pgxp_mode", "memory only"},
    {"beetle_psx_hw_pgxp_nclip", "enabled"},
    {"beetle_psx_hw_pgxp_texture", "enabled"},
    {"beetle_psx_hw_internal_resolution", "2x"},
    {"mame_cheats_enable", "enabled"},
    {"reicast_cable_type", "VGA"},  // sharper, and most games know it
    {"reicast_vmu_sound", "disabled"},
    {"mupen64plus-parallel-rdp-upscaling", "2x"},
    {"mupen64plus-parallel-rdp-synchronous", "True"},
    {"dosbox_pure_mouse_input", "pad"},
    {"vb_color_mode", "black & red"},
};

}  // namespace

std::set<std::string> g_broken;

bool Broken(const std::string& core) { return g_broken.contains(core); }

NSString* CoreFile(const std::string& name) {
  return [NSBundle.mainBundle.privateFrameworksPath
      stringByAppendingFormat:@"/%s.libretro.framework/%s.libretro", name.c_str(), name.c_str()];
}

Core* LoadCore(const std::string& name) {
  if (Broken(name)) {
    return nullptr;
  }
  if (const auto found = g_cores.find(name); found != g_cores.end()) {
    return &found->second;
  }
  NSString* path = CoreFile(name);
  void* library = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
  if (!library) {
    Trace([NSString stringWithFormat:@"%s did not load: %s", name.c_str(), dlerror() ?: ""]);
    return nullptr;
  }
  Core core;
#define X(name)                                                                   \
  if (!(core.name = reinterpret_cast<decltype(core.name)>(dlsym(library, #name)))) { \
    Trace(@"a core has no " #name);                                               \
    return nullptr;                                                               \
  }
  CORE_FUNCTIONS(X)
#undef X
  core.library = library;
  GuardCore(reinterpret_cast<const void*>(core.retro_init));
  return &(g_cores[name] = core);
}

// ---- The core's options ----------------------------------------------------------------------------------------------

namespace {

const char* Or(const char* text, const char* other = "") { return text ? text : other; }

template <typename Values>
void TakeValues(Option& option, const Values& values) {
  for (const auto& value : values) {
    if (!value.value) {
      break;
    }
    option.values.emplace_back(value.value, Or(value.label, value.value));
  }
  if (option.preset.empty() && !option.values.empty()) {
    option.preset = option.values[0].first;
  }
}

void TakeOptions(std::vector<Option> options) {
  for (Option& option : options) {
    if (const auto own = kPresets.find(option.key); own != kPresets.end()) {
      for (const auto& value : option.values) {
        option.preset = value.first == own->second ? own->second : option.preset;
      }
    }
    // The part arranges the two screens itself.
    static const std::set<std::string> kOurs = {"scummvm_framerate", "scummvm_samplerate",  // which would start the game again
      
        "melonds_show_cursor", "melonds_cursor_timeout", "melonds_touch_mode", "melonds_number_of_screen_layouts", "melonds_hybrid_ratio",
        "melonds_hybrid_small_screen", "melonds_opengl_filtering", "melonds_screen_gap", "melonds_custom_layout_config", "melonds_jit_enable",
        "desmume_screens_layout", "desmume_screens_gap", "desmume_custom_layout_config", "desmume_pointer_mouse", "desmume_pointer_type",
        "citra_layout_option", "citra_swap_screen", "citra_swap_screen_mode", "citra_render_3d", "citra_factor_3d", "citra_large_screen_proportion", "citra_custom_layout_config", "citra_use_cpu_jit",
        "citra_use_shader_jit", "citra_analog_function", "citra_enable_mouse_touchscreen", "citra_enable_touch_touchscreen",
        "beetle_psx_hw_cpu_dynarec", "citra_enable_touch_pointer_timeout", "citra_motion_rotation", "citra_use_libretro_save_path"};
    // By how they begin: ours, or of a part of the core that is not used here (the N64's other ways to draw).
    static const char* const kNotHere[] = {
        "melonds_screen_layout", "mupen64plus-Enable", "mupen64plus-tx", "mupen64plus-43", "mupen64plus-169", "mupen64plus-aspect", "mupen64plus-angrylion",
        "mupen64plus-Overscan", "mupen64plus-Dithering", "mupen64plus-Bilinear", "mupen64plus-Hybrid", "mupen64plus-MultiSampling", "mupen64plus-FXAA",
        "mupen64plus-Background", "mupen64plus-Correct", "mupen64plus-GLide", "mupen64plus-Max", "mupen64plus-RDRAM", "mupen64plus-Threaded",
        "mupen64plus-cpucore", "mupen64plus-rdp-plugin", "mupen64plus-rsp-plugin", "mupen64plus-alt-map", "mupen64plus-u-c", "mupen64plus-d-c",
        "mupen64plus-l-c", "mupen64plus-r-c", "reicast_upnp", "reicast_dcnet", "reicast_network", "reicast_emulate_bba", "reicast_renderer",
        "reicast_per_content_vmus", "reicast_vmu2", "reicast_vmu3", "reicast_vmu4", "reicast_dump", "reicast_custom_textures", "reicast_oit",
        "reicast_allow_service", "reicast_force_freeplay", "reicast_analog_stick", "wswan_rotate_keymap", "vb_right_analog", "dosbox_pure_cpu_core",
        "dosbox_pure_savestate"};
    option.shown = !kOurs.contains(option.key) &&
                   std::none_of(std::begin(kNotHere), std::end(kNotHere), [&](const char* start) { return option.key.rfind(start, 0) == 0; });
  }
  std::lock_guard guard(g_options_lock);
  g_options = std::move(options);
}

void TakeOptions(const retro_core_options_v2* from) {
  std::vector<Option> options;
  std::map<std::string, std::string> categories;
  for (const auto* each = from ? from->categories : nullptr; each && each->key; ++each) {
    categories[each->key] = Or(each->desc);
  }
  for (const auto* each = from ? from->definitions : nullptr; each && each->key; ++each) {
    Option option;
    option.key = each->key;
    option.title = Or(each->desc_categorized, Or(each->desc, each->key));
    option.info = Or(each->info_categorized, Or(each->info));
    option.category = each->category_key ? categories[each->category_key] : "";
    option.preset = Or(each->default_value);
    TakeValues(option, each->values);
    options.push_back(std::move(option));
  }
  TakeOptions(std::move(options));
}

void TakeOptions(const retro_core_option_definition* from) {
  std::vector<Option> options;
  for (; from && from->key; ++from) {
    Option option;
    option.key = from->key;
    option.title = Or(from->desc, from->key);
    option.info = Or(from->info);
    option.preset = Or(from->default_value);
    TakeValues(option, from->values);
    options.push_back(std::move(option));
  }
  TakeOptions(std::move(options));
}

void TakeOptions(const retro_variable* from) {  // "Title; first|second|third"
  std::vector<Option> options;
  for (; from && from->key && from->value; ++from) {
    Option option;
    option.key = from->key;
    const std::string text = from->value;
    const size_t end = text.find("; ");
    option.title = text.substr(0, end);
    size_t at = end == std::string::npos ? text.size() : end + 2;
    while (at < text.size()) {
      const size_t bar = std::min(text.find('|', at), text.size());
      option.values.emplace_back(text.substr(at, bar - at), text.substr(at, bar - at));
      at = bar + 1;
    }
    if (!option.values.empty()) {
      option.preset = option.values[0].first;
    }
    options.push_back(std::move(option));
  }
  TakeOptions(std::move(options));
}

// With the options locked.
bool Answer(retro_variable& ask) {
  if (!strcmp(ask.key, "citra_custom_layout_config")) {
    // The 3DS core's other layouts give one pixel per pixel of the console, whatever it draws in. Two of ours at the
    // chosen resolution (at most four times the console's, more than a phone shows): the size, then x, y, width, height.
    retro_variable drawn{"citra_resolution_factor", nullptr};
    const int times = std::clamp(Answer(drawn) && drawn.value ? atoi(drawn.value) : 1, 1, 4);
    char text[96];
    snprintf(text, sizeof text, "0,0,%d,%d,0,%d,%d,%d", 400 * times, 240 * times, 240 * times, 320 * times, 240 * times);
    ask.value = g_words.insert(text).first->c_str();
    return true;
  }
  if (const auto fixed = g_fixed.find(ask.key); fixed != g_fixed.end()) {
    ask.value = g_words.insert(fixed->second).first->c_str();
    return true;
  }
  const auto chosen = g_chosen.find(ask.key);
  for (const Option& option : g_options) {
    if (option.key != ask.key) {
      continue;
    }
    const std::string* value = &option.preset;
    if (chosen != g_chosen.end()) {
      for (const auto& each : option.values) {  // one of an older core's would confuse this one
        value = each.first == chosen->second ? &chosen->second : value;
      }
    }
    ask.value = g_words.insert(*value).first->c_str();
    return true;
  }
  ask.value = nullptr;
  return false;
}

bool AnswerOption(retro_variable& ask) {
  std::lock_guard guard(g_options_lock);
  return ask.key && Answer(ask);
}

}  // namespace

std::vector<Option> Options() {
  std::lock_guard guard(g_options_lock);
  return g_options;
}

void ApplyOptions() {
  BorrowOptions(Setting([@"Core " stringByAppendingString:@(ChosenCore().id)]));
}

void BorrowOptions(NSDictionary* chosen) {
  std::lock_guard guard(g_options_lock);
  g_chosen.clear();
  for (NSString* key in chosen) {
    g_chosen[key.UTF8String] = [chosen[key] UTF8String];
  }
  g_options_changed = true;
}

void FixOption(const std::string& key, const std::string& value) {
  std::lock_guard guard(g_options_lock);
  if (value.empty()) {
    g_fixed.erase(key);
  } else {
    g_fixed[key] = value;
  }
  g_options_changed = true;
}

// Several cores keep a path in 256 bytes and do not look whether it fits (Nestopia, for one). An app's own folder takes 76 of
// them, one inside LiveContainer 140 and more, and the game ended the app as it opened. Such a core then gets the path from the
// app's folder on, which becomes the current folder. Those left out move the current folder themselves, or put one path behind
// another (melonDS), and take any length.
std::string CorePath(NSString* path, const Core* core) {
  const std::string whole = path.fileSystemRepresentation;
  static const std::string home = [] {
    const std::string documents = g_documents.fileSystemRepresentation;
    const size_t at = documents.rfind("/Documents/");
    return at == std::string::npos ? std::string() : documents.substr(0, at + 1);
  }();
  if (home.size() < 110 || !whole.starts_with(home)) {
    return whole;
  }
  for (const char* name : {"azahar", "mame", "dosbox.pure", "scummvm", "melondsds"}) {
    if (const auto found = g_cores.find(name); core && found != g_cores.end() && core == &found->second) {
      return whole;
    }
  }
  return chdir(home.c_str()) ? whole : whole.substr(home.size());
}

NSString* SystemFolder(const Machine& machine) {
  // The player may have files to put there; the older consoles have none but the palette, which is the part's.
  return machine.files ? Folder(Folder(g_documents, @"System"), @(machine.id)) : Folder(g_library, @"System");
}

void PreparePalette() {
  NSString* chosen = Setting(@"Palette file");
  NSString* from = [chosen hasPrefix:@"*"] ? [Folder(g_documents, @"Palettes") stringByAppendingPathComponent:[chosen substringFromIndex:1]]
                                           : [[Part().bundlePath stringByAppendingPathComponent:@"Palettes"] stringByAppendingPathComponent:chosen ?: @"-"];
  if (NSData* data = [NSData dataWithContentsOfFile:from]) {
    [data writeToFile:[Folder(g_library, @"System") stringByAppendingPathComponent:@"custom.pal"] atomically:YES];
  }
}

bool LearnOptions() {
  const std::string name = ChosenCore().id;
  if (g_run || g_options_core == name) {
    g_options_core = name;  // a running game's core has told them, or will as it loads
    return !Options().empty();
  }
  Core* core = LoadCore(name);
  if (!core) {
    return false;
  }
  TakeOptions(std::vector<Option>{});
  ApplyOptions();
  core->retro_set_environment(Environment);  // which is where a core tells them
  if (ChosenCore().late) {  // it has to load something, but no game is needed for it
    FixOption("melonds_jit_enable", "disabled");
    core->retro_init();
    core->retro_set_video_refresh([](const void*, unsigned, unsigned, size_t) {});
    core->retro_set_audio_sample([](int16_t, int16_t) {});
    core->retro_set_audio_sample_batch([](const int16_t*, size_t frames) { return frames; });
    core->retro_set_input_poll([] {});
    core->retro_set_input_state([](unsigned, unsigned, unsigned, unsigned) { return int16_t(0); });
    if (core->retro_load_game(nullptr)) {
      core->retro_unload_game();
    }
    core->retro_deinit();
  }
  g_options_core = name;
  return !Options().empty();
}

void BorrowCore(const Machine& machine, const std::function<void(Core&)>& ask) {
  const Machine* const before = g_machine;
  NSString* const game = g_game;
  const bool only_this = g_only_this;
  UseSettings(&machine, nil);
  if (Core* core = g_run ? nullptr : LoadCore(machine.cores[0]->id)) {
    TakeOptions(std::vector<Option>{});
    ApplyOptions();
    core->retro_set_environment(Environment);
    core->retro_init();
    ask(*core);
    core->retro_deinit();
    g_options_core.clear();  // the options are this core's now
  }
  UseSettings(before, game);
  g_only_this = only_this;
}

NSString* OptionValue(const Option& option) {
  NSDictionary* chosen = Setting([@"Core " stringByAppendingString:@(ChosenCore().id)]);
  return chosen[@(option.key.c_str())] ?: @(option.preset.c_str());
}

void SetOption(NSString* key, NSString* value) {
  NSString* name = [@"Core " stringByAppendingString:@(ChosenCore().id)];
  NSMutableDictionary* chosen = [Setting(name) mutableCopy] ?: [NSMutableDictionary dictionary];
  chosen[key] = value;
  SetSetting(name, chosen);
  ApplyOptions();
}

// ---- What the core asks and gives (the game's thread) ------------------------------------------------------------------

void Sound::Write(const int16_t* data, size_t frames) {
  if (muted || off) {
    return;
  }
  const uint64_t to = written.load(std::memory_order_relaxed), from = read.load(std::memory_order_acquire);
  frames = std::min<size_t>(frames, kFrames - 1 - size_t(to - from));
  for (size_t i = 0; i < frames; ++i) {
    const size_t slot = size_t((to + i) % kFrames) * 2;
    samples[slot] = float(data[i * 2]) / 32768.0f;
    samples[slot + 1] = float(data[i * 2 + 1]) / 32768.0f;
  }
  written.store(to + frames, std::memory_order_release);
}

// The device's rate from the core's. The speed gives way by at most half a percent, to keep about 50 ms in the ring:
// the game's clock and the sound device's never agree exactly.
void Sound::Read(float* left, float* right, size_t frames, double device_rate) {
  const uint64_t to = written.load(std::memory_order_acquire);
  uint64_t from = read.load(std::memory_order_relaxed);
  const double core_rate = rate * pace, wanted = core_rate * 0.05;
  if (double(to - from) > core_rate * 0.25) {  // far behind, after a pause: only the newest
    from = to - uint64_t(wanted);
  }
  const double step = core_rate / device_rate * (1 + std::clamp((double(to - from) - wanted) / wanted, -1.0, 1.0) * 0.005);
  if (waiting && double(to - from) >= wanted) {
    waiting = false;
  }
  for (size_t i = 0; i < frames; ++i) {
    if (waiting || double(to - from) < step + 2) {
      if (!waiting) {
        waiting = true;
        ++gaps;
      }
      left[i] = right[i] = 0;
      continue;
    }
    if (step > 1) {  // the mean of what the step passes over
      const size_t count = std::max<size_t>(1, size_t(at + step));
      double sum[2] = {};
      for (size_t k = 0; k < count; ++k) {
        const size_t slot = size_t((from + k) % kFrames) * 2;
        sum[0] += samples[slot];
        sum[1] += samples[slot + 1];
      }
      left[i] = float(sum[0] / double(count));
      right[i] = float(sum[1] / double(count));
    } else {
      const size_t a = size_t(from % kFrames) * 2, b = size_t((from + 1) % kFrames) * 2;
      const float share = float(at);
      left[i] = samples[a] + (samples[b] - samples[a]) * share;
      right[i] = samples[a + 1] + (samples[b + 1] - samples[a + 1]) * share;
    }
    at += step;
    const auto whole = uint64_t(at);
    from += whole;
    at -= double(whole);
  }
  read.store(from, std::memory_order_release);
}
namespace {

// melonDS shows a page of its own when it cannot start a game, and crashes when that is then unloaded.
std::atomic<bool> g_error_page = false;

void CoreLog(enum retro_log_level level, const char* format, ...) {
  if (level < RETRO_LOG_WARN) {
    return;
  }
  char text[512];
  va_list list;
  va_start(list, format);
  vsnprintf(text, sizeof(text), format, list);
  va_end(list);
  if (strstr(text, "Error screen initialized")) {
    g_error_page = true;
  }
  if (g_run && !strcmp(g_run->machine->id, "arcade")) {  // what FinalBurn Neo and MAME say of a file a set lacks
    char name[128] = "";
    if (const char* at = strstr(text, "with name "); at && strstr(text, "is required")) {
      sscanf(at + 10, "%127s", name);
    } else if (strstr(text, " NOT FOUND")) {
      sscanf(text, "%127s", name);
    }
    if (name[0] && std::find(g_run->missing.begin(), g_run->missing.end(), name) == g_run->missing.end()) {
      g_run->missing.push_back(name);
    }
  }
  Trace([[NSString stringWithFormat:@"core: %s", text] stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]);
}

void TakeGeometry(const retro_game_geometry& shape) {
  double aspect = shape.aspect_ratio;
  // The handhelds have square pixels; mGBA names the Super Game Boy's shape for the Game Boy.
  if (aspect <= 0 || strncmp(g_run->machine->id, "gb", 2) == 0 || g_run->machine->twin || !strcmp(g_run->machine->id, "ngp")) {
    aspect = shape.base_height ? double(shape.base_width) / shape.base_height : 4.0 / 3;
  }
  if (g_run->turn % 2 && aspect > 1) {
    aspect = 1 / aspect;  // an upright screen, whichever way the core says it
  }
  g_run->aspect = aspect;
}

// The picture turned to the left by quarters, for a machine whose screen stood upright. With the lock held.
void Turn() {
  static std::vector<uint32_t> turned;
  const unsigned width = g_run->width, height = g_run->height, turn = g_run->turn;
  turned.resize(size_t(width) * height);
  const uint32_t* from = g_run->picture.data();
  if (turn == 2) {
    std::reverse_copy(from, from + turned.size(), turned.begin());
  } else {
    for (unsigned y = 0; y < height; ++y) {
      for (unsigned x = 0; x < width; ++x) {
        const size_t to = turn == 1 ? size_t(width - 1 - x) * height + y : size_t(x) * height + (height - 1 - y);
        turned[to] = from[size_t(y) * width + x];
      }
    }
    g_run->width = height;
    g_run->height = width;
  }
  g_run->picture.swap(turned);
}

bool Rumble(unsigned port, enum retro_rumble_effect, uint16_t strength) {
  if (g_run && port == 0) {
    g_run->rumble = strength;
  }
  return true;
}

void TakePicture(const void* data, unsigned width, unsigned height, size_t pitch) {
  if (!data || !width || !height) {
    return;  // the same as before
  }
  if (data == RETRO_HW_FRAME_BUFFER_VALID) {
    HardwarePicture(width, height);
    return;
  }
  std::lock_guard guard(g_run->lock);
  g_run->picture.resize(size_t(width) * height);
  for (unsigned y = 0; y < height; ++y) {
    uint32_t* out = g_run->picture.data() + size_t(y) * width;
    const uint8_t* line = static_cast<const uint8_t*>(data) + size_t(y) * pitch;
    if (g_run->format == RETRO_PIXEL_FORMAT_XRGB8888) {
      memcpy(out, line, size_t(width) * 4);
      continue;
    }
    const auto* in = reinterpret_cast<const uint16_t*>(line);
    const bool six = g_run->format == RETRO_PIXEL_FORMAT_RGB565;
    for (unsigned x = 0; x < width; ++x) {
      const uint32_t p = in[x];
      const uint32_t r = six ? p >> 11 : (p >> 10) & 31, b = p & 31;
      const uint32_t g = six ? (p >> 5) & 63 : (p >> 5) & 31;
      out[x] = (r << 3 | r >> 2) << 16 | (six ? g << 2 | g >> 4 : g << 3 | g >> 2) << 8 | (b << 3 | b >> 2);
    }
  }
  g_run->width = width;
  g_run->height = height;
  if (g_run->turn) {
    Turn();
  }
  ++g_run->pictures;
}

void TakeSample(int16_t left, int16_t right) {
  const int16_t both[2] = {left, right};
  g_run->sound->Write(both, 1);
}
size_t TakeSamples(const int16_t* data, size_t frames) {
  g_run->sound->Write(data, frames);
  return frames;
}
void PollPads() {
  if (NetOn()) {
    return;  // both players' were set for this frame
  }
  for (size_t i = 0; i < 4; ++i) {
    g_run->polled[i] = g_run->pads[i];
  }
  for (size_t i = 0; i < g_run->sticks.size(); ++i) {
    g_run->polled_sticks[i] = g_run->sticks[i];
  }
  for (size_t i = 0; i < g_run->triggers.size(); ++i) {
    g_run->polled_triggers[i] = g_run->triggers[i];
  }
  g_run->polled_pens[0] = g_run->pen;
  for (size_t i = 0; i < g_run->fingers.size(); ++i) {
    g_run->polled_pens[i + 1] = g_run->fingers[i];
  }
  if (g_run->turn % 2 && !strcmp(g_run->machine->id, "ws")) {
    // The console is held upright: what the hands see as up is another button of it.
    static constexpr std::array<std::array<unsigned, 2>, 8> kTurned = {{
        {RETRO_DEVICE_ID_JOYPAD_UP, RETRO_DEVICE_ID_JOYPAD_R}, {RETRO_DEVICE_ID_JOYPAD_RIGHT, RETRO_DEVICE_ID_JOYPAD_L2},
        {RETRO_DEVICE_ID_JOYPAD_DOWN, RETRO_DEVICE_ID_JOYPAD_L}, {RETRO_DEVICE_ID_JOYPAD_LEFT, RETRO_DEVICE_ID_JOYPAD_R2},
        {RETRO_DEVICE_ID_JOYPAD_R2, RETRO_DEVICE_ID_JOYPAD_RIGHT}, {RETRO_DEVICE_ID_JOYPAD_R, RETRO_DEVICE_ID_JOYPAD_DOWN},
        {RETRO_DEVICE_ID_JOYPAD_L2, RETRO_DEVICE_ID_JOYPAD_LEFT}, {RETRO_DEVICE_ID_JOYPAD_L, RETRO_DEVICE_ID_JOYPAD_UP}}};
    const uint16_t held = g_run->polled[0];
    uint16_t mask = held & (Bit(RETRO_DEVICE_ID_JOYPAD_A) | Bit(RETRO_DEVICE_ID_JOYPAD_B) | Bit(RETRO_DEVICE_ID_JOYPAD_START));
    for (const auto& [from, to] : kTurned) {
      mask |= held >> from & 1 ? Bit(to) : 0;
    }
    g_run->polled[0] = mask;
  }
}
int16_t PadState(unsigned port, unsigned device, unsigned index, unsigned id) {
  if (port < 4 && (device & RETRO_DEVICE_MASK) == RETRO_DEVICE_ANALOG) {
    if (index == RETRO_DEVICE_INDEX_ANALOG_BUTTON) {
      if (id == RETRO_DEVICE_ID_JOYPAD_L2 || id == RETRO_DEVICE_ID_JOYPAD_R2) {
        if (const int16_t pulled = g_run->polled_triggers[port * 2 + (id == RETRO_DEVICE_ID_JOYPAD_R2)]) {
          return pulled;
        }
      }
      return id < 16 && (g_run->polled[port] >> id & 1) ? int16_t(0x7FFF) : int16_t(0);
    }
    return index <= RETRO_DEVICE_INDEX_ANALOG_RIGHT && id <= RETRO_DEVICE_ID_ANALOG_Y ? g_run->polled_sticks[port * 4 + index * 2 + id] : 0;
  }
  if (port == 0 && (device & RETRO_DEVICE_MASK) == RETRO_DEVICE_POINTER) {
    const auto& pens = g_run->polled_pens;
    const uint64_t pen = index < pens.size() ? pens[index] : 0;
    switch (id) {
      case RETRO_DEVICE_ID_POINTER_X: return int16_t(pen);
      case RETRO_DEVICE_ID_POINTER_Y: return int16_t(pen >> 16);
      case RETRO_DEVICE_ID_POINTER_PRESSED: return pen >> 32 & 1;
      case RETRO_DEVICE_ID_POINTER_COUNT: return int16_t(std::count_if(pens.begin(), pens.end(), [](uint64_t each) { return each >> 32 & 1; }));
      default: return 0;
    }
  }
  if (port == 0 && (device & RETRO_DEVICE_MASK) == RETRO_DEVICE_KEYBOARD) {
    return id < g_run->keys.size() && g_run->keys[id];
  }
  if (port >= 4 || (device & RETRO_DEVICE_MASK) != RETRO_DEVICE_JOYPAD) {
    return 0;
  }
  const uint16_t mask = g_run->polled[port];
  return id == RETRO_DEVICE_ID_JOYPAD_MASK ? int16_t(mask) : id < 16 ? (mask >> id) & 1 : 0;
}

}  // namespace

// Without a running game a core is only asked for its options.
bool Environment(unsigned command, void* data) {
  switch (command) {
    case RETRO_ENVIRONMENT_GET_CORE_OPTIONS_VERSION:
      *static_cast<unsigned*>(data) = 2;
      return true;
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2:
      TakeOptions(static_cast<const retro_core_options_v2*>(data));
      return true;
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2_INTL:
      TakeOptions(static_cast<const retro_core_options_v2_intl*>(data)->us);
      return true;
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS:
      TakeOptions(static_cast<const retro_core_option_definition*>(data));
      return true;
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_INTL:
      TakeOptions(static_cast<const retro_core_options_intl*>(data)->us);
      return true;
    case RETRO_ENVIRONMENT_SET_VARIABLES:
      TakeOptions(static_cast<const retro_variable*>(data));
      return true;
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_DISPLAY: {
      const auto& show = *static_cast<const retro_core_option_display*>(data);
      std::lock_guard guard(g_options_lock);
      for (Option& option : g_options) {
        if (show.key && option.key == show.key && !g_fixed.contains(option.key)) {
          option.shown = show.visible;
        }
      }
      return true;
    }
    case RETRO_ENVIRONMENT_GET_VARIABLE:
      return data && AnswerOption(*static_cast<retro_variable*>(data));
    case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE: {
      std::lock_guard guard(g_options_lock);
      *static_cast<bool*>(data) = g_options_changed;
      g_options_changed = false;
      return true;
    }
    case RETRO_ENVIRONMENT_GET_LOG_INTERFACE:
      static_cast<retro_log_callback*>(data)->log = CoreLog;
      return true;
    case RETRO_ENVIRONMENT_GET_CAN_DUPE:
      *static_cast<bool*>(data) = true;
      return true;
    case RETRO_ENVIRONMENT_GET_INPUT_BITMASKS:
    case RETRO_ENVIRONMENT_SET_SUPPORT_ACHIEVEMENTS:
    case RETRO_ENVIRONMENT_SET_SUPPORT_NO_GAME:
      return true;
    default:
      break;
  }
  if (!g_run) {
    static std::string folder;  // while a core is only asked for its options
    if (command == RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY && g_machine) {
      folder = CorePath(SystemFolder(*g_machine), nullptr);
      *static_cast<const char**>(data) = folder.c_str();
      return true;
    }
    if (command == RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY) {
      static const std::string saves = CorePath(Folder(g_library, @"Core Saves"), nullptr);
      *static_cast<const char**>(data) = saves.c_str();
      return true;
    }
    return command == RETRO_ENVIRONMENT_SET_PIXEL_FORMAT;
  }
  switch (command) {
    case RETRO_ENVIRONMENT_GET_SENSOR_INTERFACE:
    case RETRO_ENVIRONMENT_GET_MICROPHONE_INTERFACE:
      return g_run->machine->twin && Senses(command, data);
    case RETRO_ENVIRONMENT_GET_PREFERRED_HW_RENDER:
      *static_cast<unsigned*>(data) = RETRO_HW_CONTEXT_VULKAN;
      return true;
    case RETRO_ENVIRONMENT_SET_HW_RENDER:
      return HardwareAsked(static_cast<retro_hw_render_callback*>(data));
    case RETRO_ENVIRONMENT_GET_HW_RENDER_CONTEXT_NEGOTIATION_INTERFACE_SUPPORT: {
      auto& asked = *static_cast<retro_hw_render_context_negotiation_interface*>(data);
      const bool ours = asked.interface_type == RETRO_HW_RENDER_CONTEXT_NEGOTIATION_INTERFACE_VULKAN;
      asked.interface_version = ours ? 2 : 0;
      return true;
    }
    case RETRO_ENVIRONMENT_SET_HW_RENDER_CONTEXT_NEGOTIATION_INTERFACE:
      HardwareNegotiation(data);
      return true;
    case RETRO_ENVIRONMENT_GET_HW_RENDER_INTERFACE:
      *static_cast<const void**>(data) = HardwareInterface();
      return HardwareInterface() != nullptr;
    case RETRO_ENVIRONMENT_SET_ROTATION:
      g_run->turn = *static_cast<const unsigned*>(data) % 4;
      return true;
    case RETRO_ENVIRONMENT_GET_DISK_CONTROL_INTERFACE_VERSION:
      *static_cast<unsigned*>(data) = 1;
      return true;
    case RETRO_ENVIRONMENT_SET_DISK_CONTROL_INTERFACE: {
      const auto& drive = *static_cast<const retro_disk_control_callback*>(data);
      g_run->drive = {drive.set_eject_state, drive.get_eject_state, drive.get_image_index, drive.set_image_index, drive.get_num_images,
                      drive.replace_image_index, drive.add_image_index};
      return true;
    }
    case RETRO_ENVIRONMENT_SET_DISK_CONTROL_EXT_INTERFACE:
      g_run->drive = *static_cast<const retro_disk_control_ext_callback*>(data);
      return true;
    case RETRO_ENVIRONMENT_SET_MESSAGE:
      if (g_run->machine->files && static_cast<const retro_message*>(data)->msg) {
        NSString* text = @(static_cast<const retro_message*>(data)->msg);
        Trace([@"core says: " stringByAppendingString:text ?: @"?"]);
        dispatch_async(dispatch_get_main_queue(), ^{ [g_screen say:text picture:nil]; });
      }
      return true;
    case RETRO_ENVIRONMENT_GET_INPUT_DEVICE_CAPABILITIES:
      if (!g_run->machine->files) {
        return false;
      }
      *static_cast<uint64_t*>(data) = 1 << RETRO_DEVICE_JOYPAD | 1 << RETRO_DEVICE_ANALOG | 1 << RETRO_DEVICE_POINTER |
                                     (g_run->machine->desk ? 1 << RETRO_DEVICE_KEYBOARD : 0);
      return true;
    case RETRO_ENVIRONMENT_SET_KEYBOARD_CALLBACK:
      g_run->key_event = data ? static_cast<const retro_keyboard_callback*>(data)->callback : nullptr;
      return true;
    case RETRO_ENVIRONMENT_SHUTDOWN:  // the program was left from within
      Trace(@"the game ended itself");
      g_run->quit = true;
      return true;
    case RETRO_ENVIRONMENT_SET_MESSAGE_EXT: {
      if (!g_run->machine->files) {
        return false;
      }
      const auto& message = *static_cast<const retro_message_ext*>(data);
      if (message.type == RETRO_MESSAGE_TYPE_NOTIFICATION && message.target != RETRO_MESSAGE_TARGET_LOG && message.msg) {
        NSString* text = @(message.msg);
        Trace([@"core says: " stringByAppendingString:text]);
        dispatch_async(dispatch_get_main_queue(), ^{ [g_screen say:text picture:nil]; });
      }
      return true;
    }
    case RETRO_ENVIRONMENT_GET_MESSAGE_INTERFACE_VERSION:
      *static_cast<unsigned*>(data) = 1;
      return true;
    case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT:
      g_run->format = *static_cast<const enum retro_pixel_format*>(data);
      return true;
    case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
      *static_cast<const char**>(data) = g_run->system_folder.c_str();
      return true;
    case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY:
      *static_cast<const char**>(data) = g_run->core_saves.c_str();
      return true;
    case RETRO_ENVIRONMENT_GET_RUMBLE_INTERFACE:
      static_cast<retro_rumble_interface*>(data)->set_rumble_state = Rumble;
      return true;
    case RETRO_ENVIRONMENT_SET_MEMORY_MAPS: {
      const auto& map = *static_cast<const retro_memory_map*>(data);
      g_run->memory.assign(map.descriptors, map.descriptors + map.num_descriptors);
      return true;
    }
    case RETRO_ENVIRONMENT_SET_GEOMETRY:
      TakeGeometry(*static_cast<const retro_game_geometry*>(data));
      return true;
    case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO: {
      const auto& info = *static_cast<const retro_system_av_info*>(data);
      TakeGeometry(info.geometry);
      g_run->fps = info.timing.fps;
      g_run->sound->rate = info.timing.sample_rate;
      return true;
    }
    default:
      return false;
  }
}

// ---- Saves and states (the game's thread) -------------------------------------------------------------------------------

namespace {

bool Write(NSString* path, const std::vector<uint8_t>& bytes) {
  NSError* error = nil;
  if (![[NSData dataWithBytes:bytes.data() length:bytes.size()] writeToFile:path options:NSDataWritingAtomic error:&error]) {
    Trace([NSString stringWithFormat:@"%@ was not written: %@", path.lastPathComponent, error.localizedDescription]);
    return false;
  }
  return true;
}

std::vector<uint8_t> Read(NSString* path) {
  NSData* data = [NSData dataWithContentsOfFile:path];
  const auto* bytes = static_cast<const uint8_t*>(data.bytes);
  return {bytes, bytes + data.length};
}

NSString* StateFolder() { return Folder(Folder(g_documents, @"States"), @(g_run->machine->id)); }

// The states of the console's first core are named after the game, as they were when there was only that one; another
// core cannot read them, so its own say whose they are.
NSString* StateStem() {
  NSString* name = g_run->path.lastPathComponent.stringByDeletingPathExtension;
  return g_run->kind == g_run->machine->first ? name : [name stringByAppendingFormat:@"~%s", g_run->kind->id];
}
NSString* StateFile(NSString* what) {
  return [StateFolder() stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@.state", StateStem(), what]];
}

void LoadSave() {
  const size_t size = g_run->core->retro_get_memory_size(RETRO_MEMORY_SAVE_RAM);
  auto* data = static_cast<uint8_t*>(g_run->core->retro_get_memory_data(RETRO_MEMORY_SAVE_RAM));
  if (!data || !size) {
    return;
  }
  if (NSData* kept = [NSData dataWithContentsOfFile:SavePath()]; kept.length) {
    memcpy(data, kept.bytes, std::min<size_t>(size, kept.length));
    Trace([NSString stringWithFormat:@"save of %lu KB loaded", (unsigned long)(kept.length >> 10)]);
  }
  g_run->save.assign(data, data + size);  // written only once the game changes it
}

bool LoadGame() {
  g_run->file = CorePath(g_run->path, g_run->core);
  const retro_game_info game{g_run->file.c_str(), g_run->rom.bytes, g_run->rom.length, nullptr};
  if (!g_run->core->retro_load_game(&game)) {
    HardwareClose();
    return false;
  }
  if (!HardwareOpen()) {
    return false;
  }
  const auto& drive = g_run->drive;
  g_run->discs = drive.get_num_images ? int(drive.get_num_images()) : 0;
  g_run->disc = drive.get_image_index ? int(drive.get_image_index()) : 0;
  UseControllers();
  return true;
}

std::set<const Core*> g_started;  // those that are started only once
void StartCore(const Running& run) {
  if (!run.kind->once || g_started.insert(run.core).second) {
    run.core->retro_init();  // first: Mesen-S has nowhere to keep the rest before it
  }
}
void EndCore(const Running& run) {
  if (!run.kind->once) {
    run.core->retro_deinit();
  }
}

void UnloadGame() {
  HardwareLeave();
  if (!g_error_page.exchange(false)) {
    g_run->core->retro_unload_game();
  }
  HardwareClose();
}

void UseCheats() {
  g_run->core->retro_cheat_reset();
  unsigned index = 0;
  for (const std::string& code : g_run->cheats) {
    g_run->core->retro_cheat_set(index++, true, code.c_str());
  }
}

// Rewind: the newest state whole, and for each before it what is different, words that are equal left out.
struct Past {
  static constexpr size_t kLimit = size_t(96) << 20;
  std::vector<uint64_t> now;
  std::deque<std::vector<uint64_t>> steps;
  size_t held = 0;

  void Clear() {
    now.clear();
    steps.clear();
    held = 0;
  }
  void Push(const std::vector<uint8_t>& state) {
    std::vector<uint64_t> next((state.size() + 7) / 8);
    memcpy(next.data(), state.data(), state.size());
    if (now.size() != next.size()) {
      Clear();
      now = std::move(next);
      return;
    }
    std::vector<uint64_t> step;  // (words equal << 32 | words that follow), those words
    for (size_t at = 0; at < next.size();) {
      size_t from = at;
      while (from < next.size() && next[from] == now[from]) {
        ++from;
      }
      size_t to = from;
      while (to < next.size() && next[to] != now[to]) {
        ++to;
      }
      step.push_back(uint64_t(from - at) << 32 | (to - from));
      for (size_t i = from; i < to; ++i) {
        step.push_back(next[i] ^ now[i]);
      }
      at = to;
    }
    held += step.size() * 8;
    steps.push_back(std::move(step));
    while (held > kLimit) {
      held -= steps.front().size() * 8;
      steps.pop_front();
    }
    now = std::move(next);
  }
  bool Back() {
    if (steps.empty()) {
      return false;
    }
    size_t at = 0;
    const auto& step = steps.back();
    for (size_t i = 0; i < step.size();) {
      const uint64_t head = step[i++];
      at += head >> 32;
      for (uint32_t left = uint32_t(head); left; --left) {
        now[at++] ^= step[i++];
      }
    }
    held -= step.size() * 8;
    steps.pop_back();
    return true;
  }
};
Past g_past;

}  // namespace

// Code a core makes while it runs may leave other numbers in registers that belong to the caller (Mupen64Plus: the time
// of a picture was lost, and games ran as fast as they could). Naming them makes the compiler save them around the call.
__attribute__((noinline)) void RunCore(Core& core) {
  core.retro_run();
  __asm__ volatile("" : : : "d8", "d9", "d10", "d11", "d12", "d13", "d14", "d15", "memory");
}

std::vector<uint8_t> State() {
  std::vector<uint8_t> state(g_run->core->retro_serialize_size());
  if (state.empty()) {
    return {};
  }
  if (!g_run->core->retro_serialize(state.data(), state.size())) {
    if (strcmp(g_run->kind->id, "flycast") != 0) {
      return {};
    }
    // It can ask for a little less than it then writes (seen: 71 KB of 27 MB).
    state.assign(state.size() + (size_t(4) << 20), 0);
    if (!g_run->core->retro_serialize(state.data(), state.size())) {
      return {};
    }
  }
  return state;
}

bool LoadState(const std::vector<uint8_t>& state) {
  auto before = State();
  if (state.empty() || !g_run->core->retro_unserialize(state.data(), state.size())) {
    return false;
  }
  g_run->undo = std::move(before);
  g_run->can_undo = !g_run->undo.empty();
  g_past.Clear();
  UseCheats();
  AchievementsReset();
  return true;
}

// The cartridge's battery-kept memory, when the game changed it.
void KeepSave() {
  if (Visiting()) {
    return;
  }
  if (strcmp(g_run->machine->id, "scummvm") == 0) {
    if (const auto keep = reinterpret_cast<bool (*)()>(dlsym(g_run->core->library, "xenith_scummvm_autosave"))) {
      keep();
      for (int i = 0; i < 3; ++i) {  // it is done where the game may save, within its next frames
        RunCore(*g_run->core);
      }
    }
    return;
  }
  const size_t size = g_run->core->retro_get_memory_size(RETRO_MEMORY_SAVE_RAM);
  const auto* data = static_cast<const uint8_t*>(g_run->core->retro_get_memory_data(RETRO_MEMORY_SAVE_RAM));
  if (!data || !size || (g_run->save.size() == size && memcmp(g_run->save.data(), data, size) == 0)) {
    return;
  }
  std::vector<uint8_t> now(data, data + size);
  if (Write(SavePath(), now)) {
    g_run->save = std::move(now);
  }
}

void UseControllers() {
  if (strcmp(g_run->machine->id, "pce") == 0) {  // Beetle PCE has none plugged in by itself
    for (unsigned port = 0; port < unsigned(g_run->machine->players); ++port) {
      g_run->core->retro_set_controller_port_device(port, RETRO_DEVICE_JOYPAD);
    }
  }
  if (strcmp(g_run->kind->id, "mupen64plus.next") == 0) {  // it sees every port in use otherwise, and some games then ask for players
    for (unsigned port = 1; port < 4; ++port) {
      g_run->core->retro_set_controller_port_device(port, port < g_run->controllers ? RETRO_DEVICE_JOYPAD : RETRO_DEVICE_NONE);
    }
  }
  if (strcmp(g_run->machine->id, "ps1") == 0) {
    constexpr unsigned kDualShock = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_ANALOG, 1);  // the same number in both cores
    for (unsigned port = 0; port < 2; ++port) {
      g_run->core->retro_set_controller_port_device(port, g_run->analog ? kDualShock : RETRO_DEVICE_JOYPAD);
    }
  }
}

void KeyChanged(unsigned key, bool down, uint32_t text, uint16_t modifiers) {
  Later([=] {
    if (key < g_run->keys.size()) {
      g_run->keys[key] = down;
    }
    if (g_run->key_event) {
      g_run->key_event(down, key, text, modifiers);
    }
  });
}

// The drive is opened, and closed a second later with the other disc in it, as games look for that.
void ChangeDisc(int disc) {
  const auto& drive = g_run->drive;
  if (!drive.set_eject_state || !drive.set_image_index || disc < 0 || disc >= g_run->discs) {
    return;
  }
  if (!g_run->close_drive) {
    drive.set_eject_state(true);
  }
  if (drive.set_image_index(unsigned(disc))) {
    g_run->disc = disc;
  }
  g_run->close_drive = g_run->frames + 60;
}

bool Reload(bool same_place, const std::function<void()>& between) {
  const auto state = same_place ? State() : std::vector<uint8_t>{};
  if (same_place && state.empty()) {
    return false;  // it could not be put back
  }
  const int disc = g_run->disc;
  UnloadGame();
  if (between) {
    between();
  }
  if (strcmp(g_run->kind->id, "mame") == 0) {  // a second game without a new start stands still, or ends the app
    g_run->core->retro_deinit();
    g_run->core->retro_init();
  }
  if (!LoadGame()) {
    g_run->lost = g_run->quit = true;
    return false;
  }
  LoadSave();
  if (disc != g_run->disc && disc < g_run->discs) {
    g_run->drive.set_eject_state(true);
    g_run->drive.set_image_index(unsigned(disc));
    g_run->drive.set_eject_state(false);
    g_run->disc = disc;
  }
  if (same_place && !g_run->core->retro_unserialize(state.data(), state.size())) {
    Trace(@"the game started again: its state could not be put back");
  }
  UseCheats();
  g_past.Clear();
  return true;
}

// bsnes shows nobody its cartridge memory: it writes the .srm itself, and only as a game is unloaded. So that a save is
// on disk before iOS may end Xenith, the game is unloaded, loaded and put back where it was. False: it did not load.
bool KeepOwnSave() {
  if (!Visiting() && g_run->kind->saves == CoreKind::kAtUnload) {
    Reload(true);
  }
  return !g_run->lost;
}

// Why a game did not load, as far as its file tells.
namespace {
NSString* WhyNot(NSString* path) {
  if (strcmp(g_run->machine->id, "arcade") == 0) {
    const ArcadeSet* set = ArcadeNamed(path);
    NSString* name = path.lastPathComponent;
    if (g_run->missing.empty()) {
      return [NSString stringWithFormat:@"%@ is not a set %s knows, or it is damaged. Arcade sets have fixed names; do not rename them.", name, g_run->kind->name];
    }
    NSMutableArray* lacks = [NSMutableArray array];
    for (size_t i = 0; i < std::min<size_t>(g_run->missing.size(), 3); ++i) {
      [lacks addObject:@(g_run->missing[i].c_str())];
    }
    NSString* more = g_run->missing.size() > 3 ? [NSString stringWithFormat:@" and %zu more", g_run->missing.size() - 3] : @"";
    NSString* other = set && set->parent ? [NSString stringWithFormat:@" This set also needs %@.zip.", set->parent] : @"";
    return [NSString stringWithFormat:@"%@ lacks %@%@.%@ Some games need the files of their board too (neogeo.zip for Neo Geo), and a set has to be of the "
                                      @"version %s expects. Import what is missing the same way.",
                                      name, [lacks componentsJoinedByString:@", "], more, other, g_run->kind->name];
  }
  if (g_run->machine->desk) {
    return !strcmp(g_run->machine->id, "dos") ? @"DOSBox could not open this game. The .zip may be damaged." : @"ScummVM could not start this game. One of its files may be missing.";
  }
  if (IsDisc(path)) {
    return @"The emulator could not start this disc. The image may be damaged, or a file of it is missing.";
  }
  NSData* data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedAlways error:nil];
  const auto* bytes = static_cast<const uint8_t*>(data.bytes);
  size_t at = 0;
  if (data.length > 0x4000 && memcmp(bytes + 0x100, "NCSD", 4) == 0) {
    uint32_t start;
    memcpy(&start, bytes + 0x120, 4);
    at = size_t(start) * 0x200;
  }
  if (data.length > at + 0x200 && memcmp(bytes + at + 0x100, "NCCH", 4) == 0 && !(bytes[at + 0x18F] & 4)) {
    return @"This 3DS game is encrypted. Azahar plays only decrypted games: copy it from your console again, decrypted.";
  }
  return @"The emulator could not read this game. The file may be damaged.";
}
}  // namespace

// ---- The game's thread ---------------------------------------------------------------------------------------------------

static void Play() {
  Running& run = *g_run;
  Core& core = *run.core;
  g_past.Clear();
  @autoreleasepool {
    core.retro_set_environment(Environment);
    StartCore(run);
    core.retro_set_video_refresh(TakePicture);
    core.retro_set_audio_sample(TakeSample);
    core.retro_set_audio_sample_batch(TakeSamples);
    core.retro_set_input_poll(PollPads);
    core.retro_set_input_state(PadState);
    bool loaded = false;
    try {
      loaded = LoadGame();
    } catch (const std::exception& error) {  // Azahar's, when the graphics chip lacks something: what it left is not touched again
      Trace([NSString stringWithFormat:@"the core gave up: %s", error.what()]);
      Ended(@"The emulator could not start on this device.");
      return;
    }
    if (loaded && !strcmp(run.kind->id, "fbneo") && core.retro_serialize_size() == 0) {  // it shows a page that says what is wrong
      UnloadGame();
      loaded = false;
    }
    if (!loaded) {
      EndCore(run);
      if (!strcmp(run.machine->id, "arcade") && !Setting(@"Core")) {  // the other core may play it
        NSString* problem = WhyNot(run.path);
        ArcadeFailed(run.path, *run.kind);
        const CoreKind* other = ArcadeCore(run.path);
        Trace([NSString stringWithFormat:@"%s: %@", run.kind->id, problem]);
        run.again = other != nullptr;
        Ended(other ? nil : problem);
        return;
      }
      Ended(WhyNot(run.path));
      return;
    }
    retro_system_av_info info{};
    core.retro_get_system_av_info(&info);
    TakeGeometry(info.geometry);
    run.fps = info.timing.fps > 1 ? info.timing.fps : 60;
    run.sound->rate = info.timing.sample_rate;
    LoadSave();
    UseCheats();
    AchievementsStart();
    Trace([NSString stringWithFormat:@"%@ on %s: %.2f pictures a second, sound at %.0f Hz", run.path.lastPathComponent,
                                     run.kind->id, info.timing.fps, info.timing.sample_rate]);
  }
  const auto take_orders = [&run] {
    std::vector<std::function<void()>> orders;
    {
      std::lock_guard guard(run.lock);
      orders.swap(run.orders);
    }
    for (const auto& order : orders) {
      if (!run.lost) {
        order();
      }
    }
  };
  auto next = Clock::now();
  auto kept = next;
  while (!run.quit) {
    @autoreleasepool {
      take_orders();
      if (run.paused) {
        std::unique_lock guard(run.lock);
        run.changed.wait_for(guard, std::chrono::milliseconds(250), [&run] { return !run.orders.empty(); });
        next = Clock::now();
        continue;
      }
      const auto start = Clock::now();
      double pace = run.speed / run.slow;
      const bool rewinding = run.rewinding && run.rewind && !NetOn() && !Hardcore();
      if (NetOn()) {
        pace = 1;
        if (!NetFrame()) {
          continue;
        }
      } else if (rewinding) {
        pace = 0.75;  // a state is three frames older than the next: more than twice as fast as it was played
        if (g_past.Back()) {
          core.retro_unserialize(g_past.now.data(), core.retro_serialize_size());
          RunCore(core);
        }
      } else {
        if (run.close_drive && run.frames >= run.close_drive) {
          run.close_drive = 0;
          run.drive.set_eject_state(false);
        }
        HardwareNext();
        RunCore(core);
        AchievementsFrame();
      }
      ++run.frames;
      if (!rewinding) {
        MomentsFrame();
      }
      if (!rewinding && run.rewind && !NetOn() && run.frames % 3 == 0) {
        g_past.Push(State());
      }
      const auto now = Clock::now();
      run.busy += std::chrono::duration<double>(now - start).count();
      if (now - kept > std::chrono::seconds(2)) {
        kept = now;
        KeepSave();
      }
      next += std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(1 / (run.fps * pace)));
      if (now - next > std::chrono::milliseconds(100)) {
        next = now;  // too slow, or stopped for a while: no rush to catch up
      }
      std::this_thread::sleep_until(next);
      HardwareShow();
    }
  }
  if (run.broken) {  // a thread of the core's own said so
    longjmp(*t_core_out, 1);
  }
  @autoreleasepool {
    if (run.lost) {
      EndCore(run);
      Ended(@"The emulator stopped. The game's saves are kept.");
      return;
    }
    take_orders();
    KeepSave();
    KeepLast();
    UnloadGame();
    EndCore(run);
    Trace([NSString stringWithFormat:@"%llu frames, %.2f ms each, %u gaps in the sound", run.frames,
                                     run.frames ? run.busy / double(run.frames) * 1000 : 0, run.sound->gaps.load()]);
  }
  Ended(nil);
}

void RunGame() {
  pthread_setname_np("Xenith retro game");
  pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
  static jmp_buf out;  // one game at a time
  if (setjmp(out) == 0) {
    t_core_out = &out;
    Play();
    return;
  }
  // What the core left is not touched again, not even to end it.
  t_core_out = nullptr;
  g_run->broken = true;
  @autoreleasepool {
    HardwareForget();
    const std::string name = g_run->kind->id;
    Ended([NSString stringWithFormat:@"%s could not go on with this game and has stopped. Saves made in the game are kept.\n\nTo use %s again, close Xenith "
                                     @"in the app switcher and open it. If it happens with this game each time, %s does not support it.",
                                     g_run->kind->name, g_run->kind->name, g_run->kind->name]);
    dispatch_async(dispatch_get_main_queue(), ^{ g_broken.insert(name); });
  }
}

void Later(std::function<void()> order) {
  std::lock_guard guard(g_run->lock);
  g_run->orders.push_back(std::move(order));
  g_run->changed.notify_all();
}

void Order(std::function<bool()> order, void (^then)(bool)) {
  Later([order, then] {
    const bool worked = order();
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g_run) {
        then(worked);
      }
    });
  });
}

// ---- States, as the player sees them ----------------------------------------------------------------------------------------

NSString* SavePath() {
  return [[Folder(Folder(g_documents, @"Saves"), @(g_run->machine->id))
      stringByAppendingPathComponent:g_run->path.lastPathComponent.stringByDeletingPathExtension]
      stringByAppendingPathExtension:@"srm"];
}

NSString* PictureOf(NSString* state) {
  return [state.stringByDeletingPathExtension stringByAppendingPathExtension:@"png"];
}

UIImage* PictureNow(int scale) {
  std::vector<uint32_t> copy;
  unsigned width, height;
  {
    std::lock_guard guard(g_run->lock);
    copy = g_run->picture;
    width = g_run->width;
    height = g_run->height;
  }
  if (!width || !height) {
    return nil;
  }
  const double aspect = g_run->aspect > 0 ? g_run->aspect.load() : double(width) / height;
  const size_t tall = size_t(height) * size_t(scale), wide = size_t(std::lround(double(tall) * aspect));
  CGColorSpaceRef colors = CGColorSpaceCreateDeviceRGB();
  CGDataProviderRef data = CGDataProviderCreateWithData(nullptr, copy.data(), copy.size() * 4, nullptr);
  CGImageRef small = CGImageCreate(width, height, 8, 32, size_t(width) * 4, colors,
                                   uint32_t(kCGBitmapByteOrder32Little) | uint32_t(kCGImageAlphaNoneSkipFirst), data, nullptr, false,
                                   kCGRenderingIntentDefault);
  CGContextRef out = CGBitmapContextCreate(nullptr, wide, tall, 8, 0, colors, uint32_t(kCGImageAlphaNoneSkipLast));
  CGContextSetInterpolationQuality(out, scale > 1 ? kCGInterpolationNone : kCGInterpolationDefault);
  CGContextDrawImage(out, CGRectMake(0, 0, double(wide), double(tall)), small);
  CGImageRef large = CGBitmapContextCreateImage(out);
  UIImage* picture = [UIImage imageWithCGImage:large];
  CGImageRelease(large);
  CGContextRelease(out);
  CGImageRelease(small);
  CGDataProviderRelease(data);
  CGColorSpaceRelease(colors);
  return picture;
}

std::vector<Kept_State> States() {
  std::vector<Kept_State> found;
  NSString* folder = StateFolder();
  NSString* stem = [StateStem() stringByAppendingString:@"."];
  for (NSString* name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil]) {
    if (![name hasPrefix:stem] || ![name.pathExtension isEqualToString:@"state"]) {
      continue;
    }
    NSString* what = [name substringWithRange:NSMakeRange(stem.length, name.length - stem.length)].stringByDeletingPathExtension;
    if ([what containsString:@"."]) {
      continue;  // another game's, whose name starts with this one's
    }
    NSString* path = [folder stringByAppendingPathComponent:name];
    NSDate* date = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileModificationDate ?: NSDate.distantPast;
    const bool now = [what isEqualToString:@"last"], before = [what isEqualToString:@"before"];
    NSString* title = now ? @"This Session" : before ? @"Last Session" : what.length == 1 ? [@"Slot " stringByAppendingString:what] : @"Save State";
    found.push_back({path, title, date, now || before});
  }
  std::sort(found.begin(), found.end(), [](const Kept_State& a, const Kept_State& b) { return [a.date compare:b.date] > 0; });
  return found;
}

void SaveNow(void (^then)(bool)) {
  NSDateFormatter* format = [NSDateFormatter new];
  format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  format.dateFormat = @"yyyyMMdd-HHmmss-SSS";
  NSString* path = StateFile([format stringFromDate:NSDate.date]);
  Order([path] {
    const auto state = State();
    if (state.empty() || !Write(path, state)) {
      return false;
    }
    [UIImagePNGRepresentation(PictureNow(1)) writeToFile:PictureOf(path) atomically:YES];
    return true;
  }, then);
}

void LoadFrom(NSString* path, void (^then)(bool)) {
  Order([path] { return LoadState(Read(path)); }, then);
}

void KeepLast() {
  if (Visiting() || g_run->machine->heavy || strcmp(g_run->machine->id, "scummvm") == 0) {
    return;  // hundreds of megabytes; or none at all, as the game saves itself
  }
  const auto state = State();
  NSString* path = StateFile(@"last");
  if (!state.empty() && Write(path, state)) {
    [UIImagePNGRepresentation(PictureNow(1)) writeToFile:PictureOf(path) atomically:YES];
  }
}

NSString* BeforeState() { return StateFile(@"before"); }

void KeepBefore() {
  NSString *last = StateFile(@"last"), *before = StateFile(@"before");
  NSFileManager* files = NSFileManager.defaultManager;
  if (![files fileExistsAtPath:last]) {
    return;
  }
  for (NSString* name in @[ @"", @"png" ]) {
    NSString* from = name.length ? PictureOf(last) : last;
    NSString* to = name.length ? PictureOf(before) : before;
    [files removeItemAtPath:to error:nil];
    [files moveItemAtPath:from toPath:to error:nil];
  }
}

// ---- Cheats and speed -------------------------------------------------------------------------------------------------------

void ApplyCheats() {
  std::vector<std::string> codes;
  if (!Hardcore()) {
    for (NSDictionary* cheat in Setting(@"Cheats")) {
      if (![cheat[@"on"] boolValue]) {
        continue;
      }
      NSMutableArray* lines = [NSMutableArray array];
      for (NSString* line in [cheat[@"code"] componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString* clean = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].uppercaseString;
        if (clean.length) {
          [lines addObject:clean];
        }
      }
      if (lines.count) {
        codes.push_back([lines componentsJoinedByString:@"+"].UTF8String);
      }
    }
  }
  Later([codes] {
    g_run->cheats = codes;
    UseCheats();
  });
}

void ApplySpeed() {
  if (!g_run) {
    return;
  }
  g_run->sound->off = !On(@"Volume");
#if TARGET_OS_SIMULATOR
  if (![NSProcessInfo.processInfo.arguments containsObject:@"--sound"]) {
    g_run->sound->off = true;  // tests are silent on the Mac unless they ask for sound
  }
#endif
  g_run->sound->muted = g_run->speed != 1 || g_run->rewinding;
  g_run->sound->pace = 1 / g_run->slow;
  g_run->rewind = On(@"Rewind") && !g_run->machine->heavy && !g_run->machine->large_states;
}

// ---- Sound -------------------------------------------------------------------------------------------------------------------

namespace {
AVAudioEngine* g_engine;
id g_engine_changed;
}  // namespace

void StopSound() {
  if (g_engine) {
    [NSNotificationCenter.defaultCenter removeObserver:g_engine_changed];
    [g_engine stop];
    g_engine = nil;
  }
}

void StartSound() {
  NSError* error = nil;
  if (!g_engine) {
    AVAudioSession* session = AVAudioSession.sharedInstance;
    [session setCategory:AVAudioSessionCategoryPlayback error:nil];
    [session setActive:YES error:nil];
    g_engine = [AVAudioEngine new];
    const double rate = [g_engine.outputNode outputFormatForBus:0].sampleRate ?: 48000;
    AVAudioFormat* format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:rate channels:2];
    const std::shared_ptr<Sound> sound = g_run->sound;
    AVAudioSourceNode* source = [[AVAudioSourceNode alloc] initWithFormat:format
        renderBlock:^OSStatus(BOOL*, const AudioTimeStamp*, AVAudioFrameCount frames, AudioBufferList* out) {
          sound->Read(static_cast<float*>(out->mBuffers[0].mData), static_cast<float*>(out->mBuffers[1].mData), frames, rate);
          return noErr;
        }];
    [g_engine attachNode:source];
    [g_engine connect:source to:g_engine.mainMixerNode format:format];
    // Headphones in or out: the engine stops, and is made again for the new device.
    g_engine_changed = [NSNotificationCenter.defaultCenter addObserverForName:AVAudioEngineConfigurationChangeNotification
        object:g_engine queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification*) {
          StopSound();
          if (g_run && !g_run->paused) {
            StartSound();
          }
        }];
  }
  if (!g_engine.running && ![g_engine startAndReturnError:&error]) {
    Trace([@"no sound: " stringByAppendingString:error.localizedDescription ?: @"?"]);
  }
}

void PauseSound() { [g_engine pause]; }

}  // namespace xr
