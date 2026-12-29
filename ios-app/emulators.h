// Games that an emulator plays, beside the native ports. Each emulator is a part of its own
// (emulators/XenithEmulatorPart.h), a framework in the app's Frameworks folder, loaded
// when the library opens; its code stays hidden, and its games, settings and files are its own, in
// <Documents>/Emulators/<console name>. The emulator itself starts the first time one of its games or pages is opened.
#pragma once

#import <UIKit/UIKit.h>

#include <filesystem>
#include <functional>
#include <string>
#include <vector>

#include "importer.h"

namespace xenith {

// Posted on the main thread when an emulator's list of games has changed.
extern NSNotificationName const EmulatorGamesChanged;

struct Emulator {
  std::string console;  // as Game::console: "xbox360"
  NSString* name;       // "Xbox 360"
  NSString* maker;      // whose emulator it is: "XeniOS"
};

// Loads the emulator parts this build has and reads their games. Call before the library opens.
void OpenEmulators();
const std::vector<Emulator>& Emulators();
// Where the emulator keeps what the player sees in Files, saves included.
std::filesystem::path EmulatorFolder(const Emulator& emulator);
// Where it keeps the rest, such as the shaders it recorded.
std::filesystem::path EmulatorLibrary(const Emulator& emulator);

inline bool IsEmulated(const Game& game) { return !game.emulator.empty(); }
// The emulators' games that are not also a native port. The addresses stay valid.
const std::vector<const Game*>& EmulatedGames();
// A native port as an emulator plays it: the emulator's own copy if it has one, or else the port's disc. Null when no
// emulator here plays its console. The address stays valid.
const Game* EmulatedVersion(const Game& native);
// Its box art, or with `wide` the art behind it; nil until it is here (EmulatorGamesChanged follows).
UIImage* EmulatedPicture(const Game& game, bool wide);
NSString* EmulatorName(const Game& game);  // the one that plays it, as chosen

bool HasEmulator(const std::string& console);
// Installs a Switch's firmware (archives.h, HoldsFirmware) in MeloNX. Not on the main thread. Empty, or what went wrong.
std::string InstallFirmware(const std::filesystem::path& file, const std::function<void(double)>& progress);
// Whether the part with this name plays the console: an edition of the app may have it without some of its cores.
bool EmulatorPlays(const std::string& part, const std::string& console);
std::string PlayingEmulator(const Game& game);  // the console of the part that plays it

struct EmulatorEvents {
  std::function<void(const Game&)> starts;
  std::function<void(const Game&)> ended;
  std::function<void(const Game*, NSString*)> attention;
};
void SetEmulatorEvents(EmulatorEvents events);
void PlayEmulatedGame(const Game& game);
// From a moment of a clip (gallery_store.h), as if the player had chosen it in the library.
void PlayFromMoment(const Game& game, NSString* moments, double at);
bool PlaysFromMoment();  // the game that is being started does
void QuitEmulatedGame();
bool EmulatedGameRunning();
const Game* RunningEmulatedGame();  // or null
Class RunningEmulatorPart();         // the part that plays it (XenithEmulatorPart), or nil

// The emulator's own pages, over Xenith; `closed` runs when they have gone.
void OpenEmulatorSettings(const std::string& console, void (^closed)(void));
void OpenEmulatedGamePage(const Game& game, void (^closed)(void));
bool EmulatorPageIsOpen();

// Whether an emulator takes a file the player picked, which no native port is made from.
const Emulator* EmulatorFor(const std::filesystem::path& file);
// Adds it to that emulator's library; waits until it is done. `progress` gets a share from 0 to 1. Returns an empty
// text when it worked, or what went wrong. Not on the main thread. With `setup`, the file is for that setup tile of
// the emulator's (Game::setup), whatever its name.
std::string AddToEmulator(const Emulator& emulator, const std::filesystem::path& file,
                          const std::function<void(double)>& progress, const std::string& setup = "");
// The emulator a game or setup tile belongs to; main thread.
const Emulator* EmulatorOf(const Game& game);
// Reads the lists again, after an import; main thread.
void ReloadEmulatedGames();
// Deletes an emulated game's file (or folder) and what belongs to it (the other half of a .cue/.bin, the emulator's
// box art for it); its saves stay with the emulator. Only inside the emulator's own folder: a file in the linked
// folder, or a native game's disc, is never deleted. Returns an empty text when it worked; main thread, then
// ReloadEmulatedGames.
std::string DeleteEmulatedGame(const Game& game);
// Setting up JIT, by the part that turns it on for all (XenithEmulatorPart.h); nil without one.
NSDictionary<NSString*, id>* JITSetup(NSString* step, NSURL* file);
// As an emulator asks for it. Main thread.
void AskForJIT(void (^done)(BOOL attached, NSString* problem));
// Why JIT did not come up for the last game that asked, once; nil when it did.
NSString* TakeJITProblem();
// The file an emulator plays, with the other half of a .cue/.bin pair, for Export.
std::vector<std::filesystem::path> EmulatedGameFiles(const Game& game);

}  // namespace xenith
