// What the files of the small consoles' part share. Everything here is used on the main thread, except what is marked
// as the game's thread's. Built with automatic reference counting.
#pragma once

#import <AVFoundation/AVFoundation.h>
#import <GameController/GameController.h>
#import <UIKit/UIKit.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#import "../XenithEmulatorPart.h"
#include "libretro.h"

@interface XenithRetro : NSObject <XenithEmulatorPart>
@end

@class RetroMenu;

// The game's screen: picture, controls, menu.
@interface RetroScreen : UIViewController
- (void)openMenu;
- (void)toggleKeyboard;  // of a computer
- (void)closeMenu;
- (void)lookChanged;                         // skin, scaling, shaders, orientation: laid out again
- (void)say:(NSString*)text picture:(UIImage*)picture;  // a line at the top that goes away by itself
- (void)editLayout;
@end

namespace xr {

using Clock = std::chrono::steady_clock;

// ---- The consoles --------------------------------------------------------------------------------------------------

struct CoreKind {
  const char* id;    // <id>.libretro.framework
  const char* name;
  enum Saves : uint8_t { kHere, kAtUnload, kItself } saves;  // who writes the cartridge's save, and when
  // For the DS's and the 3DS's:
  bool by_path = false;        // it opens the file itself
  bool late = false;           // it tells its options only as it loads something
  int code_mb = 0;             // its region for code, when it makes some (JIT)
  const char* code_name = "";  // whose that is in Xenith's room
  bool once = false;           // it can be started only once in a session, and is then kept
  bool needs_code = false;     // it is far too slow, or ends, without that region
};
// Two screens in one picture: where each is in it (parts of the whole), and its shape. The second one is touched.
struct Twin {
  struct Part {
    double x, y, width, height, aspect;
  };
  Part parts[2];
};
struct Machine {
  const char* id;  // the library's tab
  const char* name;
  std::array<const CoreKind*, 4> cores;  // the first is used unless the player chose another
  std::array<const char*, 10> endings;
  const char* covers;    // its folder in the libretro thumbnail collection
  bool shoulders, four;  // L and R; X and Y
  int players;
  unsigned achievements;  // RetroAchievements' number for the console
  const Twin* twin = nullptr;
  bool sticks = false;    // two sticks, and ZL and ZR
  bool heavy = false;     // its states are too large to be made all the time
  size_t largest = size_t(64) << 20;  // of its games
  bool files = false;     // it may need files of the console's own (System Files), and its games are in a folder of theirs
  bool large_states = false;  // tens of megabytes: kept when a game is left, but not many times a second (Rewind)
  bool desk = false;      // a computer: with a keyboard, and the picture is touched as with a mouse
  const CoreKind* first = nullptr;  // of all its cores, also when this app does not have that one: states are named by it
};
const Machine* MachineFor(NSString* file);
const Machine* MachineNamed(NSString* id);
// Those this app has a core for, each with only the cores that are there: an edition may leave some out.
const std::vector<Machine>& Machines();

extern NSString* g_documents;  // Documents/Emulators/Retro Consoles: ROMs, Saves, States, Skins, Shaders, Manuals
extern NSString* g_library;    // Library/Emulators/Retro Consoles: covers
extern id<XenithEmulatorHost> g_host;

NSString* Folder(NSString* parent, NSString* name);  // made when it is not there
struct Core;
NSString* CoreFile(const std::string& name);  // the core's program in this app, whether or not it is there
std::string CorePath(NSString* path, const Core* core);  // as a core is told it: short where the app's own folder is not
void Trace(NSString* line);
NSBundle* Part();                                    // this framework, with skins, shaders and palettes
NSString* TitleOf(NSString* path);

struct Packed {
  NSString* name;   // with its folders
  size_t start, packed, size;
  int method;
};
std::vector<Packed> FilesInZip(NSData* zip);
NSData* Unpack(NSData* zip, const Packed& file);
bool UnpackTo(NSData* zip, const Packed& file, NSString* path);
bool UnpackAll(NSURL* file, NSString* to);  // a .zip (or skin) or a folder into the folder `to`

// ---- Settings ------------------------------------------------------------------------------------------------------

// Whose settings are read and written: a console's, or one game's, which has the console's until it has its own.
extern const Machine* g_machine;
extern NSString* g_game;     // the game's path, or nil
extern bool g_only_this;     // changes are for this game only
extern uint64_t g_changes;   // counts them, for who keeps a copy

NSUserDefaults* Kept();
void UseSettings(const Machine* machine, NSString* game);
id Setting(NSString* key);
void SetSetting(NSString* key, id value);      // nil: back to what it was before anyone chose
void SetForGame(NSString* key, id value);      // what only a game has: cheats, its manual's page
NSInteger Number(NSString* key);
bool On(NSString* key);
const CoreKind& ChosenCore();
void Haptic();

// ---- The core's own options --------------------------------------------------------------------------------------------

struct Option {
  std::string key, title, info, category, preset;
  std::vector<std::pair<std::string, std::string>> values;  // what the core reads, what the player reads
  bool shown = true;
};
std::vector<Option> Options();  // as the core last told them
bool LearnOptions();            // asks the chosen core, when no game runs
struct Core;
// A core without a game, asked something while none runs (the main thread).
void BorrowCore(const Machine& machine, const std::function<void(Core&)>& ask);
NSString* OptionValue(const Option& option);
void SetOption(NSString* key, NSString* value);  // nil: the core's own
void ApplyOptions();                             // the settings' choices to the core
void BorrowOptions(NSDictionary* chosen);         // somebody else's, until ApplyOptions
void FixOption(const std::string& key, const std::string& value);  // whatever was chosen; empty: no more
void PreparePalette();                           // the player's palette to where Nestopia looks for it

// ---- The running game ------------------------------------------------------------------------------------------------

struct Sound {  // from the game's thread to the system's: a ring with one writer and one reader
  static constexpr size_t kFrames = 1 << 16;
  std::vector<float> samples = std::vector<float>(kFrames * 2);
  std::atomic<uint64_t> written{0}, read{0};
  double at = 0;        // the reader's place between two frames
  bool waiting = true;  // for enough to play from
  std::atomic<double> rate{48000}, pace{1};
  std::atomic<bool> off{false}, muted{false};  // by the player; by fast forward and rewind
  std::atomic<uint32_t> gaps{0};
  void Write(const int16_t* data, size_t frames);
  void Read(float* left, float* right, size_t frames, double device_rate);
};

#define CORE_FUNCTIONS(X)                                                                                          \
  X(retro_set_environment) X(retro_set_video_refresh) X(retro_set_audio_sample) X(retro_set_audio_sample_batch)    \
  X(retro_set_input_poll) X(retro_set_input_state) X(retro_init) X(retro_deinit) X(retro_get_system_av_info)       \
  X(retro_load_game) X(retro_unload_game) X(retro_run) X(retro_reset) X(retro_serialize_size) X(retro_serialize)   \
  X(retro_unserialize) X(retro_get_memory_data) X(retro_get_memory_size) X(retro_cheat_reset) X(retro_cheat_set)  \
  X(retro_set_controller_port_device)
struct Core {
#define X(name) decltype(&::name) name = nullptr;
  CORE_FUNCTIONS(X)
#undef X
  void* library = nullptr;  // for what only one core has
};
Core* LoadCore(const std::string& name);

struct Running {
  NSString* path;
  const Machine* machine = nullptr;
  const CoreKind* kind = nullptr;
  Core* core = nullptr;
  NSData* rom;  // some cores keep the pointer
  std::thread thread;
  std::atomic<bool> quit{false}, paused{false}, again{false};  // again: started anew when it has ended (another core)
  std::atomic<int> speed{1};      // fast forward
  std::atomic<double> slow{1};    // slow motion: how many times slower
  std::atomic<bool> rewind{false}, rewinding{false};
  std::atomic<double> fps{60}, aspect{0};
  std::array<std::atomic<uint16_t>, 4> pads{};
  std::array<uint16_t, 4> polled{};  // what the core sees during one frame
  std::array<std::atomic<int16_t>, 16> sticks{};  // for each of four players: left x and y, right x and y; down is positive
  unsigned controllers = 1;         // plugged in as the game started
  std::atomic<bool> analog{false};  // PlayStation: the controller with sticks is plugged in
  std::atomic<uint64_t> pen{0};  // on the touched screen: down << 32 | y << 16 | x, over the whole picture
  std::array<std::atomic<uint64_t>, 3> fingers{};  // the same for more of them (Machine::desk), without a gap
  std::array<std::atomic<int16_t>, 8> triggers{};  // for each player: L2 and R2 of a controller, as far as they are pulled
  std::array<int16_t, 16> polled_sticks{};
  std::array<int16_t, 8> polled_triggers{};
  std::array<uint64_t, 4> polled_pens{};
  retro_keyboard_event_t key_event = nullptr;  // the core wants to hear of keys
  std::array<bool, RETROK_LAST> keys{};        // the game's thread
  bool jit = false;
  std::shared_ptr<Sound> sound = std::make_shared<Sound>();

  std::mutex lock;  // for the picture and the orders
  std::vector<uint32_t> picture;
  unsigned width = 0, height = 0;
  uint64_t pictures = 0;
  std::vector<std::function<void()>> orders;
  std::condition_variable changed;

  enum retro_pixel_format format = RETRO_PIXEL_FORMAT_0RGB1555;
  std::string file, system_folder, core_saves;
  bool lost = false;               // the game could not be loaded again
  std::atomic<bool> broken = false;  // the core gave up: nothing of it is called any more
  unsigned turn = 0;               // quarter turns to the left the core's picture needs (upright arcade games)
  std::vector<std::string> missing;  // files of an arcade set the core did not find
  retro_disk_control_ext_callback drive{};
  std::atomic<int> discs{0}, disc{0};
  uint64_t close_drive = 0;        // the frame in which the new disc is in
  std::vector<uint8_t> save;       // as it is on disk
  std::vector<uint8_t> undo;       // the state before the last one loaded
  std::atomic<bool> can_undo{false};
  std::vector<std::string> cheats;  // the game's thread's copy
  std::vector<retro_memory_descriptor> memory;  // what the core said of the console's memory
  std::atomic<int> rumble{0};
  uint64_t frames = 0;
  double busy = 0;
};
extern Running* g_run;  // set and cleared on the main thread, while no game thread runs

void Later(std::function<void()> order);  // for the game's thread, between two frames
// The same, and `then` with what it said, on the main thread.
void Order(std::function<bool()> order, void (^then)(bool worked));
void RunGame();
void Ended(NSString* problem);
void WatchEnd();  // the main thread, once the game is to end: the player hears of a core that does not come back
bool Broken(const std::string& core);  // it gave up earlier, and works again only in a new start of Xenith

// The picture of a core that draws with the graphics chip (hardware.mm); the game's thread.
bool HardwareAsked(retro_hw_render_callback* asked);
void HardwareNegotiation(const void* interface);
const void* HardwareInterface();
bool HardwareOpen();
void HardwareLeave();
void HardwareClose();
void HardwareForget();  // the core gave up
void HardwareNext();
void HardwareShow();
void HardwarePicture(unsigned width, unsigned height);

// Motion, microphone and memory for code (senses.mm).
bool Senses(unsigned command, void* data);
void StopSenses();
bool CodeReady(const CoreKind& kind);
bool CodeRoom(const CoreKind& kind);
bool PrepareCode(const CoreKind& kind);
void LetDebuggerGo();

// For the game's thread:
void RunCore(Core& core);  // one picture, with the registers kept that a core may leave changed
std::vector<uint8_t> State();
bool LoadState(const std::vector<uint8_t>& state);
// Unload and load the game; same_place: go on where it was; between: done while it is not loaded.
bool Reload(bool same_place, const std::function<void()>& between = {});
void ChangeDisc(int disc);
void UseControllers();         // the kind plugged in
void KeyChanged(unsigned key, bool down, uint32_t text, uint16_t modifiers);  // of a keyboard; any thread
void KeepSave();
bool KeepOwnSave();
bool Environment(unsigned command, void* data);

// ---- States and saves ---

struct Kept_State {
  NSString* path;
  NSString* title;
  NSDate* date;
  bool automatic;
};
NSString* SavePath();
NSString* BeforeState();                 // where the last session ended, once KeepBefore ran
std::vector<Kept_State> States();        // of the game and the core, the newest first
NSString* PictureOf(NSString* state);    // the .png beside it
void SaveNow(void (^then)(bool worked));  // a new state with its picture
void LoadFrom(NSString* state, void (^then)(bool worked));
void KeepLast();                         // where this session is; also while Xenith leaves the front
void KeepBefore();                       // where the last session ended is put aside
void OfferToCarryOn();                   // when that was on another device (ios-app/save_history.mm)
UIImage* PictureNow(int scale);          // what the game shows

void ApplyCheats();
void ApplySpeed();
void StartSound();
void StopSound();
void PauseSound();

// ---- Moments of a clip, to play on from (moments.mm) ---

void KeepMoments(double seconds);  // the last so many seconds, or INFINITY; 0: none
void MomentsFrame();               // the game's thread, after each picture
void WriteMoments(double from, double to, NSString* file, void (^done)(bool worked));  // times of CACurrentMediaTime
bool BeginVisit(NSString* game, NSString* file, double at, NSString** problem);  // before the game is started
bool Visiting();  // the game was begun from a clip: nothing of the player's own is written
const CoreKind* VisitCore();
void EndVisit();

// ---- What the player can call up -----------------------------------------------------------------------------------------

struct Function {
  NSString* id;
  NSString* title;
  NSString* symbol;  // the system's picture
  NSString* icon;    // Manic's
};
const std::vector<Function>& Functions();  // all; which a game has says Offered
const Function* FunctionNamed(NSString* id);
bool Offered(NSString* id);
UIImage* IconOf(const Function& function, CGFloat size);
NSString* StateOf(NSString* id);           // "On", "2×": what its button says besides its name, or nil
void Perform(NSString* id);                // as if chosen in the menu: at once, or its page
void Hold(NSString* id, bool down);        // fast forward and rewind, while a button is held
bool Holds(NSString* id);

// ---- Controls ---

constexpr uint16_t Bit(unsigned id) { return uint16_t(1u << id); }
struct Key {
  NSString* name;  // as in skins: "a", "up", "start"
  NSString* title;
  unsigned id;
};
const std::vector<Key>& Keys();   // the buttons of the console whose settings are used, without a second name for any
const Key* KeyOf(unsigned id);    // nullptr: it has no such button
inline bool Direction(unsigned id) { return id >= RETRO_DEVICE_ID_JOYPAD_UP && id <= RETRO_DEVICE_ID_JOYPAD_RIGHT; }
uint16_t MaskOf(NSString* name);
// A second set of directions that is made of buttons (Virtual Boy, WonderSwan, the N64's C buttons), or nullptr: up, down,
// left, right.
const std::array<unsigned, 4>* SecondPad();
extern uint16_t g_touched;  // by the controls on the screen
extern std::array<int16_t, 4> g_pushed;  // the sticks on the screen
NSString* SystemFolder(const Machine& machine);  // where a core looks for the console's own files
NSArray<GCExtendedGamepad*>* Pads();
NSString* TargetOf(NSString* button);  // what the player gave a controller's button: a key, "turbo a", a function
uint16_t PadMask(GCExtendedGamepad* pad);  // as the player set it; its other buttons call functions
uint16_t MenuMask(GCExtendedGamepad* pad);  // as it is, for the menu

// ---- The screens ---

extern RetroScreen* g_screen;
extern UIWindow* g_window;
extern bool g_menu;     // it is open, or the layout is being changed: the game waits
UIWindowScene* ActiveScene();
void UsePause();

// ---- Achievements (achievements.mm) ---

void AchievementsStart();   // the game's thread, once the game is loaded
void AchievementsFrame();   // the game's thread
void AchievementsReset();   // the game's thread
void AchievementsStop();    // the main thread, after the game's has ended
bool Hardcore();            // no states, rewind, slow motion or cheats
NSString* AchievementsUser();

// ---- Two players on two devices (netplay.mm) ---

bool NetOn();
bool NetFrame();   // the game's thread, instead of retro_run; false: alone again
void NetStop();

}  // namespace xr
