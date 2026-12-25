#include "pads.h"
#include "edition.h"

#if XENITH_NATIVE
#include <SDL3/SDL.h>
#include <rex/settings_registry.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <map>
#include <mutex>
#include <optional>

namespace xenith {

namespace {

static_assert(kInputRight == int(SDL_GAMEPAD_BUTTON_DPAD_RIGHT) && kInputLeftShoulder == int(SDL_GAMEPAD_BUTTON_LEFT_SHOULDER) &&
              kRightPull == int(SDL_GAMEPAD_AXIS_RIGHT_TRIGGER));

using Clock = std::chrono::steady_clock;
constexpr Uint32 kOwn = 0x58454E49;  // in the reserved field of the events made here
constexpr auto kMenuHold = std::chrono::milliseconds(1500);

struct Pad {
  PadState raw;   // what the player does
  PadState sent;  // what the game was told
  bool touch = false;
  bool quiet = false;  // after the menu: nothing until every button is let go
  std::optional<Clock::time_point> menu_since;
};

// SDL calls the filter with its own locks held, and sending an event takes them. So nothing is sent with this one held.
std::mutex g_mutex;
PadsSetup g_setup;
std::map<SDL_JoystickID, Pad> g_pads;
std::vector<SDL_JoystickID> g_order;  // players, without the touch controls
SDL_JoystickID g_last = 0;            // the pad used last gets the phone's turning
Turn g_turn;
bool g_running = false, g_blocked = false;
SDL_EventFilter g_filter_before = nullptr;
void* g_filter_before_data = nullptr;

SDL_Event Own(Uint32 type) {
  SDL_Event event;
  SDL_zero(event);
  event.type = type;
  event.common.reserved = kOwn;
  return event;
}

Sint16 Value(float axis) { return Sint16(std::lround(std::clamp(axis, -1.0f, 1.0f) * SDL_JOYSTICK_AXIS_MAX)); }

// The events that bring the game from what it was told to what it should see. With the lock.
void Update(SDL_JoystickID id, Pad& pad, std::vector<SDL_Event>& events) {
  if (pad.quiet && std::ranges::none_of(pad.raw.buttons, [](bool down) { return down; })) {
    pad.quiet = false;
  }
  const PadState now = g_blocked || pad.quiet ? PadState{} : Shape(g_setup.rules, pad.raw, id == g_last ? g_turn : Turn{});
  for (int i = 0; i < kInputButtons; ++i) {
    if (now.buttons[size_t(i)] != pad.sent.buttons[size_t(i)]) {
      SDL_Event event = Own(now.buttons[size_t(i)] ? SDL_EVENT_GAMEPAD_BUTTON_DOWN : SDL_EVENT_GAMEPAD_BUTTON_UP);
      event.gbutton.which = id;
      event.gbutton.button = Uint8(i);
      event.gbutton.down = now.buttons[size_t(i)];
      events.push_back(event);
    }
  }
  for (int i = 0; i < kAxisCount; ++i) {
    if (Value(now.axes[size_t(i)]) != Value(pad.sent.axes[size_t(i)])) {
      SDL_Event event = Own(SDL_EVENT_GAMEPAD_AXIS_MOTION);
      event.gaxis.which = id;
      event.gaxis.axis = Uint8(i);
      event.gaxis.value = Value(now.axes[size_t(i)]);
      events.push_back(event);
    }
  }
  pad.sent = now;
}

void Send(std::vector<SDL_Event>& events) {
  for (SDL_Event& event : events) {
    SDL_PushEvent(&event);
  }
}

void UpdateAll() {
  std::vector<SDL_Event> events;
  {
    std::lock_guard lock(g_mutex);
    for (auto& [id, pad] : g_pads) {
      Update(id, pad, events);
    }
  }
  Send(events);
}

// With the lock.
Pad& Known(SDL_JoystickID id) {
  auto [found, fresh] = g_pads.try_emplace(id);
  if (fresh) {
    found->second.touch = SDL_IsJoystickVirtual(id);
    if (!found->second.touch) {
      g_order.push_back(id);
    }
  }
  return found->second;
}

// False keeps the event from the game.
bool SDLCALL Filter(void*, SDL_Event* event) {
  if (event->common.reserved == kOwn) {
    return true;
  }
  std::vector<SDL_Event> events;
  std::function<void()> touched;
  switch (event->type) {
    case SDL_EVENT_GAMEPAD_ADDED: {
      std::lock_guard lock(g_mutex);
      Known(event->gdevice.which);
      g_last = g_last ? g_last : event->gdevice.which;  // turning the phone works before the first press
      return true;
    }
    case SDL_EVENT_GAMEPAD_REMOVED: {
      std::lock_guard lock(g_mutex);
      g_pads.erase(event->gdevice.which);
      std::erase(g_order, event->gdevice.which);
      return true;
    }
    case SDL_EVENT_GAMEPAD_AXIS_MOTION: {
      if (event->gaxis.axis >= kAxisCount) {
        return true;
      }
      std::lock_guard lock(g_mutex);
      Pad& pad = Known(event->gaxis.which);
      pad.raw.axes[event->gaxis.axis] = std::max(-1.0f, float(event->gaxis.value) / SDL_JOYSTICK_AXIS_MAX);
      g_last = event->gaxis.which;
      Update(event->gaxis.which, pad, events);
      break;
    }
    case SDL_EVENT_GAMEPAD_BUTTON_DOWN:
    case SDL_EVENT_GAMEPAD_BUTTON_UP: {
      std::lock_guard lock(g_mutex);
      if (event->gbutton.button >= kInputButtons) {
        return !g_blocked;  // paddles and the like, which have no rule
      }
      Pad& pad = Known(event->gbutton.which);
      pad.raw.buttons[event->gbutton.button] = event->gbutton.down;
      g_last = event->gbutton.which;
      const auto& down = pad.raw.buttons;
      if (!down[kInputLeftShoulder] || !down[kInputRightShoulder] || !down[kInputStart]) {
        pad.menu_since.reset();
      } else if (!pad.menu_since) {
        pad.menu_since = Clock::now();
      }
      if (pad.touch && event->gbutton.down) {
        touched = g_setup.touched;
      }
      Update(event->gbutton.which, pad, events);
      break;
    }
    default:
      return true;
  }
  if (touched) {
    touched();
  }
  Send(events);
  return false;
}

// Takes every controller from the runtime and hands them back in order: it numbers its players that way.
void HandOut() {
  std::vector<SDL_Event> events;
  {
    std::lock_guard lock(g_mutex);
    for (const SDL_JoystickID id : g_order) {
      SDL_Event event = Own(SDL_EVENT_GAMEPAD_REMOVED);
      event.gdevice.which = id;
      events.push_back(event);
    }
    int player = 0;
    for (const SDL_JoystickID id : g_order) {
      SDL_Event event = Own(SDL_EVENT_GAMEPAD_ADDED);
      event.gdevice.which = id;
      events.push_back(event);
      g_pads[id].sent = {};  // the runtime starts from an untouched pad
      if (SDL_Gamepad* pad = SDL_GetGamepadFromID(id)) {
        SDL_SetGamepadPlayerIndex(pad, player);
      }
      ++player;
    }
  }
  Send(events);
  UpdateAll();
}

void Share(bool shared) { std::ignore = rex::GetSettingsRegistry().SetText(rex::SettingLayer::kRuntime, "hid.shared_pads", shared ? "true" : "false"); }

}  // namespace

void StartPads(PadsSetup setup) {
  {
    std::lock_guard lock(g_mutex);
    g_setup = std::move(setup);
    g_pads.clear();
    g_order.clear();
    g_last = 0;
    g_turn = {};
    g_blocked = false;
    g_running = true;
  }
  if (!SDL_GetEventFilter(&g_filter_before, &g_filter_before_data)) {
    g_filter_before = nullptr;
  }
  SDL_SetEventFilter(&Filter, nullptr);
}

void StopPads() {
  g_running = false;
  SDL_SetEventFilter(g_filter_before, g_filter_before_data);
  std::lock_guard lock(g_mutex);
  g_setup = {};
  g_pads.clear();
  g_order.clear();
}

void SetPadRules(const PadRules& rules) {
  {
    std::lock_guard lock(g_mutex);
    g_setup.rules = rules;
  }
  UpdateAll();
}

void BlockPads(bool blocked) {
  {
    std::lock_guard lock(g_mutex);
    if (g_blocked && !blocked) {
      for (auto& [id, pad] : g_pads) {
        pad.quiet = true;
      }
    }
    g_blocked = blocked;
  }
  UpdateAll();
}

void TurnPads(Turn turn) {
  std::vector<SDL_Event> events;
  {
    std::lock_guard lock(g_mutex);
    g_turn = turn;
    if (const auto pad = g_pads.find(g_last); g_running && pad != g_pads.end()) {
      Update(pad->first, pad->second, events);
    }
  }
  Send(events);
}

void PadsTick() {
  if (!g_running) {
    return;
  }
  // SDL forgets the filter when the game closes and opens its event system.
  SDL_EventFilter now = nullptr;
  if (!SDL_GetEventFilter(&now, nullptr) || now != &Filter) {
    SDL_SetEventFilter(&Filter, nullptr);
  }
  std::function<void()> menu;
  {
    std::lock_guard lock(g_mutex);
    for (auto& [id, pad] : g_pads) {
      if (pad.menu_since && !g_blocked && Clock::now() - *pad.menu_since >= kMenuHold) {
        pad.menu_since.reset();
        menu = g_setup.menu;
      }
    }
  }
  if (menu) {
    menu();
  }
}

std::vector<PadName> ConnectedPads() {
  std::vector<SDL_JoystickID> order;
  {
    std::lock_guard lock(g_mutex);
    order = g_order;
  }
  std::vector<PadName> pads;
  for (const SDL_JoystickID id : order) {
    const char* name = SDL_GetGamepadNameForID(id);
    pads.push_back({id, name ? name : "Controller"});
  }
  return pads;
}

bool OwnPlayers() {
  std::lock_guard lock(g_mutex);
  return g_setup.own_players;
}

void SetOwnPlayers(bool own) {
  {
    std::lock_guard lock(g_mutex);
    g_setup.own_players = own;
  }
  Share(!own);
  HandOut();
}

void MakePlayer(unsigned id, size_t player) {
  {
    std::lock_guard lock(g_mutex);
    const auto pad = std::ranges::find(g_order, SDL_JoystickID(id));
    if (pad == g_order.end() || player >= g_order.size()) {
      return;
    }
    std::swap(*pad, g_order[player]);
  }
  HandOut();
}

}  // namespace xenith

#else  // no native games and no SDL

namespace xenith {
static PadsSetup g_setup;
#if XENITH_PREVIEW
static std::vector<PadName> g_shown{{1, "Xbox Wireless Controller"}, {2, "DualSense Wireless Controller"}};
#else
static std::vector<PadName> g_shown;
#endif
void StartPads(PadsSetup setup) { g_setup = std::move(setup); }
void StopPads() {}
void SetPadRules(const PadRules&) {}
void BlockPads(bool) {}
void TurnPads(Turn) {}
void PadsTick() {}
std::vector<PadName> ConnectedPads() { return g_shown; }
bool OwnPlayers() { return g_setup.own_players; }
void SetOwnPlayers(bool own) { g_setup.own_players = own; }
void MakePlayer(unsigned id, size_t player) {
  for (PadName& pad : g_shown) {
    if (pad.id == id && player < g_shown.size()) {
      return std::swap(pad, g_shown[player]);
    }
  }
}
}  // namespace xenith

#endif
