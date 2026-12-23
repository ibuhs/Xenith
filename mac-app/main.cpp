// Test host for macOS: runs several games one after the other in one process, each loaded from its
// own library the way the iOS app loads it.
//
//   xenith-mac <folder with the games' data> <id>:<seconds>[:<renderer>] ...
//
// Each game runs for its number of seconds and is asked to stop; then the next one starts. Its picture
// is saved every 15 seconds and at the end (<job>-<id>-<seconds>.png). Everything is muted, windows do
// not come to the front, and a virtual gamepad presses Start and A every few seconds.

#include <SDL3/SDL.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <objc/message.h>
#include <objc/runtime.h>

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <string>
#include <thread>
#include <vector>

#include <rex/app/app.h>

namespace {

std::filesystem::path Folder() {
  char path[4096];
  uint32_t size = sizeof(path);
  _NSGetExecutablePath(path, &size);
  return std::filesystem::canonical(path).parent_path();
}

void Report(const char* when) {
  task_vm_info_data_t info = {};
  mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
  task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&info), &count);
  thread_act_array_t threads = nullptr;
  mach_msg_type_number_t thread_count = 0;
  task_threads(mach_task_self(), &threads, &thread_count);
  std::printf("xenith: %s: %llu MB, %u threads\n", when, info.phys_footprint >> 20, thread_count);
  std::fflush(stdout);
}

// A window behind others would otherwise run its sleeps at a fraction of their rate.
void PreventAppNap() {
  const auto cls = [](const char* name) { return reinterpret_cast<id>(objc_getClass(name)); };
  const id info = reinterpret_cast<id (*)(id, SEL)>(objc_msgSend)(cls("NSProcessInfo"), sel_registerName("processInfo"));
  const id reason = reinterpret_cast<id (*)(id, SEL, const char*)>(objc_msgSend)(
      cls("NSString"), sel_registerName("stringWithUTF8String:"), "game running");
  const id activity = reinterpret_cast<id (*)(id, SEL, uint64_t, id)>(objc_msgSend)(
      info, sel_registerName("beginActivityWithOptions:reason:"), 0xFF00FFFFFFULL, reason);
  reinterpret_cast<id (*)(id, SEL)>(objc_msgSend)(activity, sel_registerName("retain"));
}

void SavePicture(const std::filesystem::path& folder, const std::string& renderer, const std::string& target) {
  if (void* driver = dlopen((folder / ("librexgpu-xenos-" + renderer + ".dylib")).c_str(), RTLD_NOLOAD | RTLD_LAZY)) {
    if (auto* save = reinterpret_cast<bool (*)(const char*)>(dlsym(driver, "RexMetalSaveGuestPicture"))) {
      save(target.c_str());
    }
    dlclose(driver);
  }
}

struct Pad {
  SDL_JoystickID id = 0;
  SDL_Joystick* stick = nullptr;

  void Attach() {
    SDL_VirtualJoystickDesc description;
    SDL_INIT_INTERFACE(&description);
    description.type = SDL_JOYSTICK_TYPE_GAMEPAD;
    description.naxes = SDL_GAMEPAD_AXIS_COUNT;
    description.nbuttons = SDL_GAMEPAD_BUTTON_COUNT;
    description.name = "Xenith Test Gamepad";
    id = SDL_AttachVirtualJoystick(&description);
    stick = id ? SDL_OpenJoystick(id) : nullptr;
  }
  void Set(int button, bool down) {
    if (stick) {
      SDL_SetJoystickVirtualButton(stick, button, down);
    }
  }
  void Detach() {
    if (stick) {
      SDL_CloseJoystick(stick);
      SDL_DetachVirtualJoystick(id);
    }
  }
};

}  // namespace

int main(int argc, char** argv) {
  if (argc < 3) {
    return 2;
  }
  if (std::getenv("XENITH_IMAGES")) {
    _dyld_register_func_for_add_image([](const mach_header* header, intptr_t) {
      Dl_info info{};
      dladdr(header, &info);
      std::printf("image %p %s\n", static_cast<const void*>(header), info.dli_fname);
      std::fflush(stdout);
    });
  }
  setenv("SDL_MAC_BACKGROUND_APP", "1", 1);
  setenv("SDL_WINDOW_ACTIVATE_WHEN_SHOWN", "0", 1);
  setenv("SDL_WINDOW_ACTIVATE_WHEN_RAISED", "0", 1);
  setenv("SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS", "1", 1);
  PreventAppNap();
  const std::filesystem::path data = argv[1];
  const std::filesystem::path folder = Folder();
  // Kept loaded between games, as in the app (KeepWindowModule in ios-app/host.mm).
  if (!dlopen((folder / "librexui-sdl3.dylib").c_str(), RTLD_LAZY | RTLD_LOCAL)) {
    std::printf("xenith: window module: %s\n", dlerror());
  }
  const char* given = std::getenv("REX_METAL_OPTIONS");
  const std::string options = given ? given : "";
  for (int i = 2; i < argc; ++i) {
    const std::string job = argv[i];
    const std::string id = job.substr(0, job.find(':'));
    const int seconds = std::atoi(job.c_str() + job.find(':') + 1);
    // <id>:<seconds>[:<renderer>], metal unless named
    const size_t named = job.find(':', job.find(':') + 1);
    const std::string renderer = named == std::string::npos ? "metal" : job.substr(named + 1);
    Report(("before " + id).c_str());
    setenv("REX_METAL_OPTIONS", options.c_str(), 1);
    setenv("REX_METAL_CACHE", (data / id / (renderer == "metal" ? "cache" : "cache-" + renderer)).c_str(), 1);

    void* library = dlopen((folder / ("libgame_" + id + ".dylib")).c_str(), RTLD_NOW | RTLD_LOCAL);
    auto* entry = library ? reinterpret_cast<int (*)(int, char**)>(dlsym(library, "main")) : nullptr;
    if (!entry) {
      std::printf("xenith: %s\n", dlerror());
      return 1;
    }
    std::vector<std::string> arguments{id, "--app.root=" + (data / id).string(), "--gpu.driver=" + renderer,
                                       "--apu.mute=true", "--ui.fullscreen=false",
                                       "--hid.shared_pads=true", "--kernel.headless=true"};
    // The play disc: a game's other discs have longer names ("<name> Disc 1.iso").
    std::string disc;
    for (const auto& file : std::filesystem::directory_iterator(data / id)) {
      const std::string path = file.path().string();
      if (file.path().extension() == ".iso" && (disc.empty() || path.size() < disc.size())) {
        disc = path;
      }
    }
    if (!disc.empty()) {
      arguments.push_back("--title.game_root=" + disc);
    }
    std::ifstream extra(data / id / "settings.txt");
    for (std::string line; std::getline(extra, line);) {
      arguments.push_back(line);
    }
    std::vector<char*> pointers;
    for (std::string& argument : arguments) {
      pointers.push_back(argument.data());
    }
    pointers.push_back(nullptr);

    std::atomic<bool> ended = false;
    std::thread timer([&] {
      const std::string picture = (data / (std::to_string(i - 1) + "-" + id + "-")).string();
      Pad pad;
      bool attached = false;
      for (int step = 0; step < seconds * 10 && !ended; ++step) {
        std::this_thread::sleep_for(std::chrono::milliseconds(100));
        if (!attached && SDL_WasInit(SDL_INIT_JOYSTICK)) {
          attached = true;
          pad.Attach();
        }
        // From second 12 on: Start, then A three times, one press every 2.5 seconds, 0.3 s long.
        const int press = step >= 120 ? (step - 120) / 25 : -1, part = (step - 120) % 25;
        if (press >= 0 && (part == 0 || part == 3)) {
          pad.Set(press % 4 == 0 ? SDL_GAMEPAD_BUTTON_START : SDL_GAMEPAD_BUTTON_SOUTH, part == 0);
        }
        if (step % 150 == 149) {
          SavePicture(folder, renderer, picture + std::to_string((step + 1) / 10) + ".png");
        }
      }
      if (ended) {
        return;
      }
      pad.Detach();
      Report(("running " + id).c_str());
      rex::app::RequestShutdown(0);
    });
    const auto start = std::chrono::steady_clock::now();
    const int code = entry(static_cast<int>(arguments.size()), pointers.data());
    ended = true;
    timer.join();
    std::printf("xenith: %s returned %d after %lld s\n", id.c_str(), code,
                std::chrono::duration_cast<std::chrono::seconds>(std::chrono::steady_clock::now() -
                                                                 start).count());
    Report(("after " + id).c_str());
  }
  return 0;
}
