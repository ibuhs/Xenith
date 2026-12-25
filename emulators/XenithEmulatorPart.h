// What Xenith and an emulator part know of each other. Each emulator is a framework of its own in
// Xenith's Frameworks folder (XenithXbox360.framework, XenithPS2.framework, XenithWiiU.framework, XenithWii.framework),
// loaded when Xenith opens, and
// exporting a single class that answers this protocol. Its code stays
// hidden from Xenith, the native games and the other emulators, and it keeps its own settings and files.
#pragma once

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Implemented by Xenith. Main thread.
@protocol XenithEmulatorHost <NSObject>
// `game` is the path of the file the game was started from.
- (void)emulatorGameStarts:(NSString*)game;
- (void)emulatorGameEnded:(NSString*)game;
// Something the player has to know, for example a game that did not start.
- (void)emulatorGame:(nullable NSString*)game needsAttention:(NSString*)text;
- (void)emulatorLog:(NSString*)line;
@optional
// While a game started by play: gets going: what is being done ("Turning on JIT…"). Xenith shows it over the
// emulator's screens; nil when the game's picture is up, or when the player has to see the emulator (a question,
// an error), and Xenith gets out of the way.
- (void)emulatorGame:(NSString*)game status:(nullable NSString*)status;
// Whether a file is one a native game plays from, which the emulator must not change or delete. Any thread.
- (BOOL)emulatorFileIsNative:(NSString*)path;
// JIT, shared by all emulators: Xenith asks the part that has the pairing, the on-device VPN and the debugger helper
// (see providesJIT) to attach the debugger to Xenith, then `done` runs on the main thread with whether it is
// attached, or what went wrong. The emulator then prepares its code region itself (StikJIT's universal script:
// brk #0xf00d with x16 = 1) and detaches (x16 = 0). One emulator at a time.
- (void)emulatorNeedsJIT:(void (^)(BOOL attached, NSString* _Nullable problem))done;
// The part's games changed outside refreshGames: (a cover came, a game was given its console). Xenith reads `games`
// again. Main thread.
- (void)emulatorGamesChanged;
@end

// One game of an emulator's library, as `games` lists them.
typedef NSString* XenithEmulatorGameKey NS_TYPED_ENUM;
static XenithEmulatorGameKey const XenithEmulatorGamePath = @"path";        // NSString, what `play` takes
static XenithEmulatorGameKey const XenithEmulatorGameTitle = @"title";      // NSString
static XenithEmulatorGameKey const XenithEmulatorGameID = @"id";            // NSString, the console's own ID
                                                                            // ("4541095D"), when known
static XenithEmulatorGameKey const XenithEmulatorGameIcon = @"icon";        // NSData of a picture, when there is one
static XenithEmulatorGameKey const XenithEmulatorGameDiscs = @"discs";      // NSNumber
static XenithEmulatorGameKey const XenithEmulatorGameExternal = @"external";  // NSNumber (BOOL): in a linked folder
static XenithEmulatorGameKey const XenithEmulatorGameConsole = @"console";    // NSString, when the part plays more
                                                                            // than one console ("gamecube", "wii");
                                                                            // the library's tab for the game
static XenithEmulatorGameKey const XenithEmulatorGameConsoleName = @"consoleName";  // NSString, the name on the tab
                                                                            // of a console Xenith has no name for
                                                                            // ("Nintendo 64")
// An entry with `setup` is not a game but a tile that imports something the emulator needs (keys, firmware): Xenith
// opens the file picker for these types (NSArray of UTType identifiers) and gives what is picked to
// addFile:forSetup:, with the entry's path. Its `note` (NSString) is shown under the title ("Not imported yet").
static XenithEmulatorGameKey const XenithEmulatorGameSetup = @"setup";
static XenithEmulatorGameKey const XenithEmulatorGameNote = @"note";

@protocol XenithEmulatorPart <NSObject>
// Called once, before anything else. `documents` is where the part keeps what the player sees in Files,
// `library` what they do not; the part owns both.
+ (void)openWithDocuments:(NSURL*)documents library:(NSURL*)library host:(id<XenithEmulatorHost>)host;
// Whether a game of this console needs JIT to run.
+ (BOOL)needsJIT;
// The games as last seen, quickly; `refresh` looks again, off the main thread, and then calls `done` on it.
+ (NSArray<NSDictionary<XenithEmulatorGameKey, id>*>*)games;
+ (void)refreshGames:(void (^)(void))done;
// The game's box art, or with `wide` art for behind it; `done` gets nil when there is none. The part may fetch it
// first; `done` runs on the main thread.
+ (void)pictureOf:(NSString*)game wide:(BOOL)wide done:(void (^)(UIImage* _Nullable picture))done;
// Whether the emulator takes a file the player picked, and adding it to its library (copied, unless it is
// already in the part's documents). `done` gets nil when it worked, or what went wrong; main thread.
+ (BOOL)takesFile:(NSURL*)file;
+ (void)addFile:(NSURL*)file progress:(void (^)(double done))progress done:(void (^)(NSString* _Nullable problem))done;
+ (void)play:(NSString*)game;
// Ends the running game; emulatorGameEnded follows.
+ (void)quit;
+ (BOOL)isRunning;
// 0 while no game runs.
+ (UIInterfaceOrientationMask)orientations;
// The emulator's own settings, for all games, shown over Xenith in the part's own window; `closed` runs
// when they have gone. An emulator's settings may need the emulator itself, so they are not a page of Xenith's.
+ (void)openSettingsClosed:(void (^)(void))closed;
// The emulator's page for one game (its patches, content, conversions and so on), in the same way.
+ (void)openGame:(NSString*)game closed:(void (^)(void))closed;
@optional
// Of a part with several consoles: whether this app has what plays this one. Without it, it plays all of its consoles.
+ (BOOL)playsConsole:(NSString*)console;
// Whether this part holds Xenith's JIT setup: the pairing record, the VPN and the helper extension. One part does.
+ (BOOL)providesJIT;
// Attaches the debugger to the app for another emulator, even when this one's JIT is already set up; `done` on the
// main thread once a debugger is attached (or with what went wrong). The other emulator then detaches it.
+ (void)attachJIT:(void (^)(BOOL attached, NSString* _Nullable problem))done;
// For Xenith's page that sets JIT up (ios-app/jit_page.mm): does one step, "pair", "cancel", "record" (with the file), "vpn"
// or "look" (asks iOS for the VPN's state), or none, and returns how things stand: paired, pairing, code, canPair, vpn,
// connecting, status and pairStatus. Main thread.
+ (NSDictionary<NSString*, id>*)jitSetup:(nullable NSString*)step file:(nullable NSURL*)file;
// A file picked from one of the part's setup tiles (see XenithEmulatorGameSetup), taken as what the tile imports
// whatever its name; as addFile otherwise.
+ (void)addFile:(NSURL*)file
       forSetup:(NSString*)item
       progress:(void (^)(double done))progress
           done:(void (^)(NSString* _Nullable problem))done;
// TV mode (ios-app/tv_mode.h): the game's picture on a television, and the phone as its controller. A part takes one of
// two ways. Without either, the television shows what the phone shows while a game of the part's runs.
// 1. The part has a view with nothing but the picture in it: Xenith moves it to the television and back to where it
//    was, with its frame, scale and constraints. Nil while there is no picture. The view then has another size and
//    contentScaleFactor, which the renderer has to follow; pictureViewChanged tells after each move.
+ (nullable UIView*)pictureView;
+ (void)pictureViewChanged;
// The picture's width by its height; 0, or without the method, when the part keeps the shape inside its view.
+ (CGFloat)pictureShape;
// 2. The part places its picture itself: `place` is an empty view on the television, `fill` whether the picture is to
//    fill it rather than keep its shape. Again after each change; nil when the picture has to be back on the phone
//    before the method returns, as the television may be gone. A pictureView beside it is only for the gallery.
+ (void)showPictureIn:(nullable UIView*)place fill:(BOOL)fill;
// Opens the part's own menu over the running game, for the panel on the phone. Without it the panel has no Menu.
+ (void)openMenu;
// The running game's picture alone, without controls, for the gallery; nil when there is none. `done` on the main
// thread. Without it Xenith takes what the game's view shows.
+ (void)takePicture:(void (^)(UIImage* _Nullable picture))done;
// Playing from a moment of a clip. While one is recorded the part keeps states of the game: of the last so many `seconds`
// (INFINITY: all), or none with 0. writeMoments puts those between two times of CACurrentMediaTime into a file beside the
// clip: a binary property list with version, machine, core, game and states, each {at: seconds from the clip's start,
// state: data}. A game played from there leaves the player's own save and last state alone.
+ (void)keepMoments:(double)seconds;
+ (void)writeMomentsFrom:(double)from to:(double)to file:(NSString*)file done:(void (^)(BOOL worked))done;
+ (void)play:(NSString*)game from:(NSString*)moments at:(double)seconds;
@end

NS_ASSUME_NONNULL_END
