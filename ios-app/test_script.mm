// Plays a game without anybody at the phone, for tests. Does nothing unless the app was started from a Mac with
// XENITH_TEST_SCRIPT in its environment (together with --run <id>:<seconds>, once for each try):
//   XENITH_TEST_SCRIPT   commands separated by ';': "<control>[*<part>] [seconds]", "wait <seconds>", "shot <name>"
//   XENITH_TEST_OPTIONS  renderer options for each try, separated by '|'
// Every try works on a copy of the game's saves, so the player's own are not touched. Pictures: tmp/test/<try>-<name>.png
#import "test_script.h"

#include "edition.h"

#if XENITH_NATIVE
#include <SDL3/SDL.h>

#include <atomic>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <format>
#include <sstream>
#include <thread>

#import "host.h"
#import "play_menu.h"

namespace xenith {

namespace {

namespace fs = std::filesystem;
std::atomic<int> g_try{0};

fs::path TestFolder() { return fs::path(NSTemporaryDirectory().fileSystemRepresentation) / "test"; }

struct Control {
  const char* name;
  SDL_GamepadButton button;
};
constexpr Control kControls[] = {
    {"a", SDL_GAMEPAD_BUTTON_SOUTH}, {"b", SDL_GAMEPAD_BUTTON_EAST}, {"x", SDL_GAMEPAD_BUTTON_WEST}, {"y", SDL_GAMEPAD_BUTTON_NORTH},
    {"start", SDL_GAMEPAD_BUTTON_START}, {"back", SDL_GAMEPAD_BUTTON_BACK}, {"up", SDL_GAMEPAD_BUTTON_DPAD_UP},
    {"down", SDL_GAMEPAD_BUTTON_DPAD_DOWN}, {"left", SDL_GAMEPAD_BUTTON_DPAD_LEFT}, {"right", SDL_GAMEPAD_BUTTON_DPAD_RIGHT}};

struct Stick {
  const char* name;
  SDL_GamepadAxis axis;
  int direction;
};
constexpr Stick kSticks[] = {
    {"stick-up", SDL_GAMEPAD_AXIS_LEFTY, -1}, {"stick-down", SDL_GAMEPAD_AXIS_LEFTY, 1}, {"stick-left", SDL_GAMEPAD_AXIS_LEFTX, -1},
    {"stick-right", SDL_GAMEPAD_AXIS_LEFTX, 1}, {"look-up", SDL_GAMEPAD_AXIS_RIGHTY, -1}, {"look-down", SDL_GAMEPAD_AXIS_RIGHTY, 1},
    {"look-left", SDL_GAMEPAD_AXIS_RIGHTX, -1}, {"look-right", SDL_GAMEPAD_AXIS_RIGHTX, 1}};

void Play(int number, const std::string& script) {
  const auto rest = [](double seconds) { std::this_thread::sleep_for(std::chrono::duration<double>(seconds)); };
  while (g_try == number && !SDL_WasInit(SDL_INIT_GAMEPAD)) {
    rest(0.1);
  }
  SDL_VirtualJoystickDesc description;
  SDL_INIT_INTERFACE(&description);
  description.type = SDL_JOYSTICK_TYPE_GAMEPAD;
  description.naxes = SDL_GAMEPAD_AXIS_COUNT;
  description.nbuttons = SDL_GAMEPAD_BUTTON_COUNT;
  description.name = "Xenith Test Gamepad";
  const SDL_JoystickID id = SDL_AttachVirtualJoystick(&description);
  SDL_Joystick* pad = id ? SDL_OpenJoystick(id) : nullptr;
  Log(std::format("test {}: gamepad {}", number, pad ? "ready" : SDL_GetError()));
  std::istringstream commands(script);
  for (std::string command; g_try == number && pad && std::getline(commands, command, ';');) {
    std::istringstream words(command);
    std::string name, value;
    words >> name >> value;
    if (name == "wait") {
      rest(std::atof(value.c_str()));
    } else if (name == "shot") {
      const std::string file = (TestFolder() / std::format("{}-{}.png", number, value)).string();
      dispatch_async(dispatch_get_main_queue(), ^{
        SaveDriverPicture(@(file.c_str()), ^(bool written) { Log(std::format("test {}: picture {} {}", number, value, written ? "saved" : "FAILED")); });
      });
      rest(1);
    } else {
      // "<stick>*0.5 <seconds>" holds a stick half way.
      const size_t star = name.find('*');
      const double part = star == std::string::npos ? 1.0 : std::atof(name.c_str() + star + 1);
      for (const Stick& stick : kSticks) {
        if (name.substr(0, star) == stick.name) {
          SDL_SetJoystickVirtualAxis(pad, stick.axis, Sint16(32767 * part * stick.direction));
          rest(value.empty() ? 0.25 : std::atof(value.c_str()));
          SDL_SetJoystickVirtualAxis(pad, stick.axis, 0);
          rest(0.05);
        }
      }
      for (const Control& control : kControls) {
        if (name == control.name) {
          SDL_SetJoystickVirtualButton(pad, control.button, true);
          rest(value.empty() ? 0.25 : std::atof(value.c_str()));
          SDL_SetJoystickVirtualButton(pad, control.button, false);
          rest(0.05);
        }
      }
    }
  }
  Log(std::format("test {}: script done", number));
}

}  // namespace

void PrepareTest(const fs::path& game_folder, std::vector<std::string>& arguments) {
  const char* script = std::getenv("XENITH_TEST_SCRIPT");
  if (!script || !*script) {
    return;
  }
  const int number = ++g_try;
  std::string options;
  if (const char* all = std::getenv("XENITH_TEST_OPTIONS")) {
    std::istringstream list(all);
    for (int i = 0; i < number && std::getline(list, options, '|'); ++i) {
    }
    setenv("REX_METAL_OPTIONS", options.c_str(), 1);
    setenv("REX_METAL_PICTURE_CHECK", "1", 1);  // the log says whether a black screen is a black picture
  }
  std::error_code error;
  const fs::path root = TestFolder() / std::format("root{}", number);  // with its own log
  fs::remove_all(root, error);
  fs::create_directories(root, error);
  fs::copy(game_folder / "user", root / "user", fs::copy_options::recursive, error);
  for (std::string& argument : arguments) {
    if (argument.starts_with("--app.root=")) {
      argument = "--app.root=" + root.string();
    }
  }
  Log(std::format("test {}: options '{}', saves copied: {}", number, options, error ? error.message() : "yes"));
  std::thread(Play, number, std::string(script)).detach();
}

}  // namespace xenith
#else
namespace xenith {
void PrepareTest(const std::filesystem::path&, std::vector<std::string>&) {}
}  // namespace xenith
#endif
