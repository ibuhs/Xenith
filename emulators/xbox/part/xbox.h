// What the files of the Xbox part share. The main thread's, except where it says otherwise. With automatic reference
// counting.
#pragma once

#import <GameController/GameController.h>
#import <UIKit/UIKit.h>

#include <algorithm>
#include <string>
#include <vector>

#import "../../XenithEmulatorPart.h"
#include "../core/XenithXboxCore.h"

__attribute__((visibility("default")))
@interface XenithXbox : NSObject <XenithEmulatorPart>
@end

namespace xbox {

NSString* Folder(NSString* parent, NSString* name);  // made when it is not there
void Trace(NSString* line);                          // to Xenith's log; any thread
UIWindowScene* ActiveScene();

// ---- The player's choices (part/settings.mm) ---
NSUserDefaults* Kept();
NSInteger Choice(NSString* key);  // XenithPicture, Scale, FPS, Wide, HD, Hz60, Language, Haptics, HideTouch, StartFilm
void Choose(NSString* key, NSInteger value);

// ---- The console (part/console.mm) ---
struct Start {
  std::string boot_rom, flash, hard_disk, eeprom, disc;
  uint64_t disc_offset = 0;
  std::string cache_folder;
  CAMetalLayer* layer = nil;
};
enum class State { kIdle, kRunning, kEnded };
// Takes the share of Xenith's room, asks for the debugger if that is not prepared yet, and starts. `failed` gets what
// went wrong before the start; `started` runs once the core has been told to begin. Neither after CancelStart.
void StartConsole(const Start& start, void (^status)(NSString*), void (^started)(void), void (^failed)(NSString*));
void CancelStart();
bool ConsoleRuns();
// Ends it, or clears up after it ended by itself. `done` gets why it had failed, or nil.
void EndConsole(void (^done)(NSString* error));
void PauseConsole(bool pause, bool wait);
int ConsoleState();  // XBOX_CORE_*
void ConsolePad(int port, const XboxPad* pad);
void ConsoleRate(float* shown, float* made);
void ConsoleScale(int scale);
void ConsolePicture(int mode);
void ConsoleDisc(NSString* path, uint64_t offset);
void ConsoleSaves(bool load, NSString* name, void (^done)(NSString* problem));
void SetSound(bool on);
// Main thread: a picture without the graphics chip, or nil when the chip's are back; and the controllers' motors.
extern id<XenithEmulatorHost> g_host;  // Xenith
extern void (^g_plain)(UIImage* picture);
extern void (^g_rumble)(int port, float weak, float strong);

// ---- Controllers (part/pads.mm) ---
struct Pads {
  int count = 0;
  XboxPad pads[4] = {};
  bool menu = false;  // LB, RB and Menu held together for a second
};
Pads ReadPads();  // once per picture
void Rumble(int port, float weak, float strong);
void StopRumble();

}  // namespace xbox

// ---- The gamepad on the screen (part/touch.mm) ---
// Upright: a whole gamepad on the case under the picture, with the player's skin (ios-app/pad_skins.h). Lying: the same
// keys, see-through, over the picture.
@interface XboxTouch : UIView
@property(nonatomic) BOOL upright;
@property(nonatomic) UIEdgeInsets safe;
@property(nonatomic, copy) void (^menu)(void);
- (XboxPad)pad;  // what is pressed now
- (void)letGo;
@end

// ---- The menu (part/menu.mm) ---
@interface XboxRow : NSObject
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSString* detail;  // smaller, below
@property(nonatomic, copy) NSString* value;   // on the right
@property(nonatomic, copy) NSString* symbol;
@property(nonatomic) BOOL heading;
@property(nonatomic) BOOL danger;
@property(nonatomic, strong) NSNumber* on;  // a switch
@property(nonatomic, copy) void (^action)(void);
+ (XboxRow*)heading:(NSString*)title;
+ (XboxRow*)title:(NSString*)title symbol:(NSString*)symbol value:(NSString*)value action:(void (^)(void))action;
@end

@interface XboxPage : NSObject
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSArray<XboxRow*>* (^rows)(void);
+ (XboxPage*)title:(NSString*)title rows:(NSArray<XboxRow*>* (^)(void))rows;
@end

@interface XboxMenu : UIView
- (instancetype)initWithPage:(XboxPage*)page closed:(void (^)(void))closed;
- (void)push:(XboxPage*)page;
- (void)pop;
- (void)close;
- (void)reload;
- (void)say:(NSString*)text;  // in place of the title, for a moment
- (void)pads:(const xbox::Pads&)pads;  // for a controller, once per picture
@end

namespace xbox {
// The settings, for the menu over a game and for the page in the library.
NSArray<XboxRow*>* PictureRows(XboxMenu* (^menu)(void), void (^changed)(void));
NSArray<XboxRow*>* ConsoleRows(XboxMenu* (^menu)(void));
}  // namespace xbox

// ---- The game's screen (part/screen.mm) ---
@interface XboxScreen : UIViewController
@property(nonatomic, readonly) CAMetalLayer* layer;
@property(nonatomic, copy) NSArray<XboxRow*>* (^menuRows)(XboxMenu* (^menu)(void));  // the game's own ones, first in its menu
@property(nonatomic, copy) void (^quit)(void);
@property(nonatomic) XboxPage* page;  // a page of settings instead of a game
@property(nonatomic, copy) void (^closed)(void);
- (void)playing:(BOOL)on;  // the console has started or is about to end
- (void)openMenu;
- (void)closeMenu;
- (void)resume;  // the app is in front again: on it goes, unless the menu is open
- (XboxMenu*)menu;
- (BOOL)showsPlain;  // a picture the console made without its graphics chip
- (void)say:(NSString*)text;  // a line at the top that goes by itself
@end
