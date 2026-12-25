# Emulators in Xenith

Xenith plays native ports, and next to them games that an emulator plays. Every emulator is a part of its own: a
framework in the app's `Frameworks` folder that exports one class answering
[`XenithEmulatorPart.h`](XenithEmulatorPart.h). Xenith's library lists the part's games with the others, marks each
card **Native** or **Emulated**, and starts them; the emulator keeps its own screens for everything else (its settings,
a game's settings, its in-game menu).

| Console | Folder | Emulator | Source |
|---|---|---|---|
| Xbox 360 | [`xbox360`](xbox360) | XeniOS (Xenia) | [`xbox360/X360iOS`](xbox360/X360iOS), a copy of [X360iOS](https://github.com/ibuhs/XeniOS), our build of XeniOS |
| Xbox | [`xbox`](xbox) | xemu, through DukeX | fetched by [`xbox/fetch.sh`](xbox/fetch.sh) into `local/` |
| PlayStation 2 | [`ps2`](ps2) | ARMSX2 (PCSX2) | [`ps2/ARMSX2`](ps2/ARMSX2), a copy of [ARMSX2](https://github.com/ARMSX2/ARMSX2) |
| Wii U | [`wiiu`](wiiu) | EspressU (Cemu) | [`wiiu/EspressU`](wiiu/EspressU), a copy of [EspressU](https://github.com/Amar-D3V/EspressU-Emu) |
| GameCube and Wii | [`wii`](wii) | DolphiniOS (Dolphin) | [`wii/DolphiniOS`](wii/DolphiniOS), a copy of [dolphin-ios-revamped](https://github.com/bward-dev1/dolphin-ios-revamped), a fork of DolphiniOS |
| PSP | [`psp`](psp) | PPSSPP | [`psp/PPSSPP`](psp/PPSSPP), a copy of [PPSSPP](https://github.com/hrydgard/ppsspp) |
| PlayStation Vita | [`vita`](vita) | Hinoki | fetched by [`vita/fetch.sh`](vita/fetch.sh) into `local/`, from [Hinoki](https://github.com/oledz-i/Hinoki), a Vita3K for iOS |
| Nintendo Switch | [`switch`](switch) | MeloNX (Ryujinx) | [`switch/MeloNX`](switch/MeloNX), a copy of [MeloNX](https://starforgejo.dev/projects/MeloNX) |
| NES, SNES, Game Boy, Color and Advance, Nintendo DS and 3DS, PlayStation, Mega Drive, Master System, Game Gear, PC Engine, arcade, Nintendo 64, Saturn, Dreamcast, Atari 2600, 7800 and Lynx, Neo Geo Pocket, WonderSwan, Virtual Boy, DOS, ScummVM | [`retro`](retro) | Libretro cores | [`retro`](retro), Xenith's own; the cores are not included |

Xenith shows each emulator under the name of the project it comes from (`kKnown` in `ios-app/emulators.mm`), so the Xbox
360 one is **XeniOS** in the library and in Settings, the PlayStation 2 one **ARMSX2**, the Wii U one **EspressU** and
the GameCube and Wii one **DolphiniOS**, the PSP one **PPSSPP** and the Switch one **MeloNX**. MeloNX's games share the
Switch tab with the Switch games built for Xenith (`switch/`), and carry the **Emulated** ribbon. A part that plays more than one console names each game's console
(`XenithEmulatorGameConsole`), so DolphiniOS's games are under two tabs, GameCube and Wii.

## The emulators' source

Each emulator's source is in this repository, so a build needs nothing from elsewhere but the tools and libraries the
emulator's own build fetches. `tools/vendor_emulators.py` makes the copies from a checkout of each project: the files
git tracks there, and new files it does not ignore, without the folders their builds never read (ARMSX2's Android
app, desktop app and tests; an unused sample library of X360iOS's; Dolphin's Android app, Windows installer and
libraries for other systems). Submodules are copied at the commits the project records, their own submodules too;
`not_used` in the script lists those no iOS build reads (Dolphin's Qt, FFmpeg, test and Android libraries). X360iOS's libraries were folded in from
submodules whose own `.gitignore` files hid a few of their files from its commit, so those are taken from the
checkout as well; without them it does not build. `UPSTREAM.txt` in each copy names the repository and commit, and
lists the files that differ from that commit. The copies are not changed by hand: Xenith's changes are made by each
part's `stage.py`, in a copy under `local/`.

To take a newer release:

```sh
python3 tools/vendor_emulators.py ps2 --ps2 /path/to/ARMSX2
bash emulators/ps2/build.sh
```

If `stage.py` stops, a text it changes is gone from the new release: find the new place and update the change. The
emulators' own `.gitignore` files would hide some of their files (sounds, a prebuilt library), so add a new copy with
`git add -f emulators/<console>/<name>`.

## What a part keeps to itself

- **Code.** It is linked with only its class exported, so its functions never meet those of a native game, of
  Xenith or of another emulator, even where they come from the same project (X360iOS and the native ports are both
  Xenia's descendants).
- **Settings.** Its own `NSUserDefaults` suite, `org.xenith.emulator.<console>`.
- **Files.** `Documents/Emulators/<console name>` for what the player sees in Files (its games, saves, profiles),
  `Library/Emulators/<console name>` for the rest (caches, settings files).
- **Signal handlers.** Xenith saves its own before an emulated game and puts them back after; what the emulator left
  changed is set again before its next game.

An emulator written as an app of its own gets all of this without changes to its sources: a header included before
every one of its Objective-C files (`xbox360/prefix.h`) points its defaults, folders and bundle at the part's, and its
app delegate becomes an object of the part's, created on first use.

## Starting and ending a game

Xenith calls `play:` and covers the emulator with a screen of its own (the game's art, what is being done, Cancel) for
as long as the part reports a status with `emulatorGame:status:`. The part reports nil once the game's picture is up,
or when the player has to see the emulator (a pairing prompt, an error), and Xenith's screen goes away. Ending
works the same way: "Closing…" stays up until `emulatorGameEnded:`, so the emulator's own library is never seen. Its
home screen is invisible whenever no game runs; its pages, alerts and sheets slide up over Xenith's library.

Xenith frees the emulator as soon as a game ends, so its pages open again at once. A page the part cannot open still
calls the `closed` block.

Emulated games are named `emu-<console>-<title ID>-<hash>`, where the hash is FNV-1a of the file's path inside
`Documents`. Play time and favourites therefore stay with a game across updates and reinstalls, which give the app's
data folder a new name.

## Adding an emulator

1. Add the emulator to `tools/vendor_emulators.py` and copy its source in. Then `emulators/<console>/stage.py` copies the emulator's source to `local/emulators/<console>/source` and changes it
   there. Every change names the text it replaces and stops when that text is gone, so a newer release of the
   emulator is staged completely or not at all. Keep the changes few; the ones the Xbox 360 part needed:
   - its app delegate, looked up through the part rather than `UIApplication`;
   - the moment a game ends and the moment one starts (also from its own pages), handed to the part;
   - no global appearance changes (`[UISwitch appearance]` and the like);
   - files a native game plays from are never changed or deleted.
2. `prefix.h` as above; `<Console>.mm` implements the protocol.
3. `build.sh` builds the emulator as its own build does, then links the part from the same objects without `main`,
   plus the glue, exporting only the class. What belongs in the app itself (app extensions, shared frameworks) goes
   to `local/emulators/ios/bundle`, which Xenith's build copies into the app.
4. Add the console to `kKnown` in `ios-app/emulators.mm`, and its tab to `Consoles()` in `ios-app/library.mm`.
5. Check: a native game, then an emulated one, then the native one again, in one process. Then two emulated games in
   a row, and the emulator's settings after a game.

Two things to watch for in an emulator that was an app:

- **What its `main` did.** The part is linked without it, so anything it did before `UIApplicationMain` belongs in the
  part's setup. X360iOS's `main` calls `SDL_SetMainReady`; without it SDL starts no gamepad support, and controllers
  do nothing in its games.
- **Listeners for changed defaults on the main queue.** X360iOS has one, so a defaults write on another thread
  waits for the main thread. Xenith never writes defaults while holding a lock the main thread may need: its play
  clock did, and quitting a native game after an emulated one froze the app.

## Which emulator takes a file

Each part's `takesFile:` looks inside the file, not only at its name, as several consoles use `.iso` and `.bin`. The
Xbox 360 part takes an `.iso` with the Xbox disc header (`MICROSOFT*XBOX*MEDIA`), a console package (a file without
an extension that starts with `CON `, `LIVE` or `PIRS`), `.zar`, `.xex` and extracted folders. The PlayStation 2 part
takes an ISO 9660 image whose system is `PLAYSTATION`, compressed images (`.chd`, `.cso`, `.zso`, `.gz`) and a BIOS
(a ROM image of 1 to 16 MB with a `RESET` entry in its ROM directory). The Wii U part takes `.wua`, `.wux` (by its
`WUX0` magic), `.wud` and `.iso` that start with `WUP-`, `.rpx` and `.elf` with the Wii U's ELF ABI, `.wuhb`, and
folders holding an extracted game. The GameCube and Wii part takes `.iso`, `.gcm` and `.bin` with the GameCube or Wii
disc's magic word, the compressed and packed images Dolphin reads (`.rvz`, `.wia`, `.gcz`, `.ciso`, `.wbfs`, `.nfs`,
`.tgc`, each by its own magic), `.wad` channels, `.dol` and PowerPC `.elf` programs. When Xenith opens, a file in one emulator's
folder that only another emulator takes is moved to that one (`GiveBackStrayGames` in `ios-app/emulators.mm`), which
puts right discs imported before an emulator could tell them apart. The Switch part takes `.nsp`, `.xci`, `.nro`, `.nca`
and `.pfs0`, a `.keys` file or a `.zip` with "key" in its name as keys, and a `.zip` with "firmware" in its name, or
starting with "fw", as firmware.

## Files a part needs first

A part can list tiles of its own among its games (`XenithEmulatorGameSetup`, with the file types it asks for, and
`XenithEmulatorGameNote` for the line under the title). Xenith shows them first, without a ribbon, and their button
reads **Import**: it opens the file picker for those types and hands each file to `addFile:forSetup:progress:done:`.
The part leaves a tile out once its file is in place. The Switch part has two, Keys and Firmware; new keys or firmware
can still be imported later from its settings page.

## Deleting a game

**Delete Game**, on a game's page or in the menu a long press on its cover opens, deletes the emulated game's file or
folder, the matching `.cue` or `.bin`, and its cover (`DeleteEmulatedGame` in `ios-app/emulators.mm`). Xenith deletes
only what lies inside the part's own `Documents` folder, and nothing while a game runs. Saves, settings and the
emulator's caches stay.

## Skins, upright

A part whose emulator brings touch controls of its own asks Xenith for their looks while its screen is upright:
`XenithPads` in [`ios-app/pad_skins.h`](../ios-app/pad_skins.h), found by name, so nothing links against the app. It
draws the case with its wells and every button for wherever the controls are (`dress:` for views, `deck:` and
`button:` for anything else), and says no when the player chose None; the controls then look as the emulator has
them. Touches stay with the emulator. `XenithPadSkinChanged` is posted when another skin is chosen.

`places:bottom:console:keys:` answers where each control goes, from [`ios-app/pad_places.h`](../ios-app/pad_places.h): one
arrangement per console, as large as the screen allows with room between all controls and at the edges. The PlayStation 2,
PSP, GameCube, Wii and Wii U parts put their controls there while the player has not moved them. `skinKey:` is the brush
that changes the skin; `dress:` adds it to a case where there is room, and a part that draws its own case adds it itself.

| Part | How |
| --- | --- |
| Xbox 360 | X360iOS lays its controls over a picture in the middle of the screen. With a skin, `XenithUprightPad.h` shows a whole gamepad in the lower half instead and the picture goes above it; its buttons and sticks are added to the overlay's own state. The player's layouts are used on its side, and upright without a skin |
| PlayStation 2 | `XenithPS2Skin.swift`: ARMSX2's own controls at Xenith's places, their art replaced. A layout the player made stays. A skin imported into ARMSX2 comes first |
| PSP | `XenithPSPPad.cpp`: drawn by PPSSPP itself in place of its looks, so its menus and layout editor stay over it; places and touches are PPSSPP's |
| PlayStation Vita | `XenithVitaSkin.swift`: Hinoki's own controls take the touches at Xenith's places, too faint to see, with the skin's pictures below them |
| GameCube, Wii | `XenithWiiUpright.h`: DolphiniOS's own controls take the touches at Xenith's places, with the drawn case below the picture: GameCube pad, Wii Remote with Nunchuk, sideways, Classic Controller. `stage.py` changes `TCDirectionalPad.swift` and `TCJoystick.swift` for it. It replaces a skin chosen in DolphiniOS |
| Wii U | `XenithWiiUSkin.swift`: Crema's own controls with their touch handling, drawn by the skin; the TV and GamePad pictures are sized to leave room for them |
| Switch | `XenithMeloNXPad.swift`: a gamepad of its own below the picture, as MeloNX's controls draw themselves; it drives the same virtual controller. A layout made in MeloNX's editor comes first |

## JIT, shared

All the emulators but those of the older consoles use JIT, which on an iPhone means a debugger attached to the app. The Xbox 360 part has the means:
the pairing, the on-device VPN and the helper extension. Rather than a second set, a part that needs JIT asks Xenith
(`emulatorNeedsJIT:` in [`XenithEmulatorPart.h`](XenithEmulatorPart.h)), and Xenith asks the part that declares
`providesJIT`. That part attaches the debugger and answers once it is attached; the asking emulator then prepares
its own code region with the debugger's help and lets it go. So the pairing is made once, in XeniOS's settings, and
serves all of them.

**Without Xenith's own helper.** LiveContainer runs no app extensions of its guests, and a free Apple ID cannot sign the
VPN. There, or when the player chooses it in Settings → JIT, Xenith asks the StikDebug app instead
(`ios-app/outside_jit.mm`): it opens StikDebug with its process and the script that prepares memory, and comes back.
The parts notice no difference.

**One room, one emulator at a time.** On iOS 27 the debugger reaches no higher than 8 GB, and what it has prepared can be
neither unmapped nor mapped over while the app runs (the kernel answers "Permission denied"). The space there is short:
the app's own images start at 4 GB, the system's shared cache at about 6 GB. Up to version 88 each emulator had a share
of its own for the session, and after a few of them there was none left for the next.

Prepared memory can be written, though, through a second, writable mapping of the same pages. So Xenith has one room of
at most 512 MB, taken as it starts, before the parts load and fill the space, and every emulator's code region begins at
the room's start (`ios-app/jit_room.cpp`):

- `XenithJITRoomBorrow` gives an emulator its region: as much as it asks for, down to the least it can run with. It gets
  the same one again later in the session.
- `XenithJITRoomPrepare` has the debugger prepare what no emulator had prepared before, in 64 MB pieces, each answer
  checked. Once the whole region is prepared, a game needs no debugger.
- Before another emulator's turn, the code the last one left there is put aside and what the next one had there is put
  back (`JITRoomTurn`; only pages that are not empty), so an emulator finds its code where it left it.

`tools/jit_room_test.cpp` plays 60 turns of eight emulators in changing order on a Mac, runs the code each one wrote, and
checks that every piece is asked for once. The parts call the room through [`XenithJITRoom.h`](XenithJITRoom.h). The log
has a line starting with `JIT room:` for each step.

What the parts change for it:

- **PlayStation 2.** ARMSX2 trusts the process's "debugged" flag, which stays set after another emulator had JIT.
  Preparing a region then, with no debugger attached, ends the app. The part counts JIT as available only while
  Xenith's helper is attached for it, or once its region is prepared.
- **Wii U.** Cemu asks for one large arena and, beside it, a few small regions, for which 16 MB of its region are kept.
  Cemu already tries smaller arenas in turn.
- **Never a region the debugger places itself.** Asked to choose, StikDebug puts it above 8 GB, where on iOS 27 it never
  answers and the game hangs on its loading screen.

Every step is written to EspressU's report (`Documents/Emulators/Wii U/Logs/EspressU-Report.txt`), lines starting
with `JIT:`, and a watchdog writes a line every 5 seconds while the debugger has not answered.

## The Xbox 360 part

`xbox360/build.sh` needs what X360iOS's own build needs: Xcode with its Metal toolchain, CMake, Ninja and Python 3.
The first build makes X360iOS's host shader compiler from the same source and fetches `slangc` with X360iOS's own
script (`XENIA_SHADER_CC` and `SLANGC_PATH` name ones you have). The compatibility lists, game patches and controller
mappings its build reads are in `xbox360/data_repos`. It brings the whole of X360iOS: its settings, profiles, patches, content, touch
controls, ZAR conversion, and its JIT setup with Developer Mode pairing and the on-device VPN, which run as two app
extensions of Xenith's (`org.xenith.ios.JITHelper`, `org.xenith.ios.Tunnel`). X360iOS's own background refresh of
compatibility data, its app icons and its Community links (Support XeniOS, Discord, GitHub, Website) are left out.

A disc of a native port can also be played with the emulator, from the game's page; it is read where it is, not
copied, and X360iOS refuses to convert or delete it.

## The PlayStation 2 part

`ps2/build.sh` builds ARMSX2's own app with its CMake project and Xcode, without its JIT pairing (Xenith's is used),
then links the part from the same objects. It needs Xcode, CMake, Ninja and Rust; ARMSX2's build clones librashader
and fetches its Rust crates the first time. Its `main` stays in the part, hidden and never called; the glue
(`ps2/XenithPS2.mm`) runs its app delegate's setup and its scene delegate's window setup itself, on Xenith's scene.

ARMSX2's menu runs hidden behind Xenith's library, so the part keeps it out of the way:

- its window is shown only for its settings, a game's settings and a running game; while it is hidden it takes no
  controller input, and Xenith's library keeps the controller;
- its menu music and startup sound are off, its "Use Controller Navigation?" question is not asked (the mode follows
  the input), and its Games, BIOS and Settings bar is not shown: Xenith opens one page at a time;
- its settings, files and bundle are the part's own, as with the Xbox 360 part, through the Swift and Objective-C
  changes in `stage.py` (`UserDefaults.xenithPS2`, `Bundle.xenithPS2` and the part's folders).

Xenith lists the games ARMSX2's library finds in `Documents/Emulators/PlayStation 2/iso`, with ARMSX2's covers. A
game without a BIOS does not start: Xenith says to import one.

## The Wii U part

`wiiu/build.sh` builds EspressU's core (`Cemu.framework`, Cemu built as a library with EspressU's iOS changes) with
CMake and vcpkg, then EspressU's app with XcodeGen and Xcode, and links the part from the app's objects without its
`main`, plus the glue (`wiiu/XenithWiiU.mm`, `wiiu/XenithWiiUPages.swift`). It needs Xcode with its Metal toolchain,
CMake, Ninja, XcodeGen, pkg-config, autoconf, automake and libtool. The first build fetches vcpkg at the commit
EspressU uses and builds the libraries the core links, about 4 minutes; vcpkg's built libraries are kept in
`local/emulators/wiiu/vcpkg-cache`. The core is carried in the app next to the part, which links it.

What the part changes in EspressU, besides its settings, bundle and folders:

- its JIT helper, pairing library and StikJIT are left out, as Xenith's are used;
- its in-game Menu and pause buttons stay on screen by default (they are the way back: **Menu → Quit game**);
- its external-display mode is off by default: iOS reports the second screen of a two-screen iPhone as an external
  display, and the Wii U TV picture went there while the touch controls and Menu stayed on the other screen;
- its Discord and community links are left out of its settings;
- the core gives Xenith a file from inside a game (`XenithWiiUMetaFile`), so the library shows the game's own TV
  picture (`meta/bootTvTex.tga`, 1280 x 720) behind its title.

EspressU's own files ask that a changed copy says so: every file `stage.py` changes gets a line below its header
naming Xenith and `stage.py`.

Xenith lists the games in EspressU's library (`Documents/Emulators/Wii U/Roms`). A game imported with **+** is moved
there, or copied when it lies outside Xenith's folder, and EspressU fetches its cover. Its cached list keeps full
paths, which iOS renames with each install, so the part moves them to the current folder when it opens, and asks
EspressU to read its folder again if a game is not found when Play is pressed.

## The GameCube and Wii part

`wii/build.sh` builds Dolphin's core with CMake and Ninja (DolphiniOS's own `BuildCore.sh`), then DolphiniOS's app
with Xcode, and links the part from the app's objects without its `main`, the core's libraries (which DolphiniOS's app
loads as `libdolphin.dylib`) and the glue (`wii/XenithWii.mm`, and `wii/XenithWiiPages.mm`, which is built inside the
app as it uses DolphiniOS's own classes). It needs Xcode, CMake and Ninja; Xcode fetches two small Swift packages
(AltKit and a collection layout). MoltenVK, for Dolphin's Vulkan renderer (Metal is its default), is carried next to
the part in Xenith's `Frameworks` folder.

What the part changes in DolphiniOS, besides its settings, bundle and folders (`wii/stage.py`):

- its code region is placed below 8 GB, in Xenith's JIT room (see "One room, one emulator at a time"), from 96 to
  288 MB, asked for on its first game and kept for the session. The ARM JIT's four code spaces (64 MB each in DolphiniOS) take a quarter of it, less 32 MB
  for the vertex loaders, in 16 MB steps. The debugger prepares the room in 64 MB pieces with StikJIT's universal
  script, as for the other parts, in place of DolphiniOS's own `brk #0x69` script, and is let go after;
- its Firebase analytics and crash reports, its update check and its app icon choice are left out;
- the Wii Remote pointer's questions before a game are asked for Wii games only;
- the picture spans the screen from edge to edge rather than the safe area, which on an iPhone Duo held sideways is
  84 points wider on one side and pushed the picture to the other;
- sound plays with the silent switch on (DolphiniOS's own default obeys it; its Sound settings keep the choice);
- its speed and FPS counters are in the top-left corner, beside its pull-down button.
- fmt's compile-time format check in one place is turned off, as the clang of Xcode 27 refuses it.

Dolphin asks that a changed file says what was changed and when: every file `stage.py` changes gets a line naming
Xenith, the month and `stage.py`.

Three things are done by Xenith's side (`wii/XenithWiiPages.mm`), without changing DolphiniOS's files:

- **Upright layout on a two-screen iPhone.** DolphiniOS's game screen puts the picture in the top half and the touch
  controls below it only in an iPhone's upright size class (compact width). An open iPhone Duo reports regular width
  when upright, as an iPad does, so the game screen is told it is compact width while the phone is upright.
- **Touch controls out to even margins.** Its touch controls are pinned to the safe area at two levels (each control
  layout, and each group of buttons inside it); where one side's inset is larger, both levels are moved out to the
  smaller one.
- **Controllers.** DolphiniOS plays with whatever device a port is mapped to, the touchscreen by default. When a
  controller is connected, before a game starts or during it, the first Wii Remote and GameCube pad get DolphiniOS's
  "Physical Controller" defaults for it and the touch controls are hidden; when none is left, they get the
  "Touchscreen" defaults again. A port mapped by hand to a controller keeps its mapping while a controller is there.

Xenith lists the games in DolphiniOS's library (`Documents/Emulators/GameCube and Wii/Software`), each under its own
console's tab, with the cover DolphiniOS fetches from GameTDB. A game imported with **+** is moved there, or copied
when it lies outside Xenith's folder. DolphiniOS's own screens are used for its settings, a game's properties and its
in-game bar (pull down from the top: **Stop** ends the game and returns to the library).

## The small consoles' part

`retro/build.sh iphoneos <out>` builds the part for NES, SNES, Game Boy, Game Boy Color, Game Boy
Advance, Nintendo DS, Nintendo 3DS, PlayStation, Mega Drive, Master System, Game Gear, PC Engine and arcade machines, all of it
Xenith's own code around libretro cores, each a framework of its own next to it. The first of each console is used
unless the player chooses another in the game's menu:

| Console | Cores |
|---|---|
| NES | Nestopia, Bismuth |
| SNES | bsnes, Snes9x, Mesen-S |
| Game Boy, Game Boy Color | mGBA, Gambatte, VBA-M, Mesen-S |
| Game Boy Advance | mGBA, VBA-M, gpSP |
| Nintendo DS | melonDS DS, DeSmuME |
| Nintendo 3DS | Azahar |
| PlayStation | PCSX-ReARMed, Beetle PSX HW |
| Mega Drive | ClownMDEmu, PicoDrive |
| Master System, Game Gear | Gearsystem, PicoDrive |
| PC Engine, PC Engine CD | Beetle PCE |
| Arcade | FinalBurn Neo, MAME (the first that knows the set) |

[SOURCES.md](retro/SOURCES.md) lists where every core comes from and its licence.

**Long paths.** Some cores keep a path in 256 bytes. The app's folder takes 76 of them, one inside LiveContainer more than 140, so
`CorePath` in `player.mm` makes the app's folder the current one there and gives the core a path from it on. The cores that
move the current folder themselves, or join paths, keep the whole one.

**What is not in this repository**, one command fetches, about 550 MB, into `local/emulators/retro`:

```sh
bash emulators/ps2/build.sh      # first, for librashader, if it has not been built yet
bash emulators/retro/fetch.sh
bash emulators/retro/build.sh iphoneos local/emulators/ios
```

`fetch.sh` takes everything at fixed versions and checks each core against its SHA-256:

- `cores`: the cores' iOS builds, `<name>.libretro.framework`, from [Manic EMU's repository](https://github.com/Manic-EMU/ManicEMU); Handy, ProSystem and ScummVM it builds from their source. Nestopia, bsnes and mGBA have to be there, the others may be left out.
- `manic`: Manic EMU's shaders (`shaders.txt` lists them), palettes and icons (AGPL-3.0), and in `System` the arcade cores' cheat files.
- `librashader`: the static library that runs the shaders, built from [librashader](https://github.com/SnowflakePowered/librashader) with the PlayStation 2 part.
- `moltenvk`: from the copy of DolphiniOS here.

`fetch.sh --sources <folder>` clones the source code of every core instead, for working on one.

| File | What it holds |
|---|---|
| `player.mm` | a game's thread, the core's callbacks, sound, saves, states, rewind, speed, cheats |
| `discs.mm` | discs, arcade sets and system files: what they are, and their import; `arcade.tsv` lists the sets, `libchdr/` reads `.chd` |
| `hardware.mm` | Vulkan, through MoltenVK, for Azahar and Beetle PSX; `vulkan/` holds its headers |
| `senses.mm` | motion sensors, the microphone, and the code region of the DS and 3DS cores |
| `picture.mm` | the picture on Metal, and librashader's shaders |
| `skins.mm` | Xenith's own skins, eleven styles for every console, drawn in code for the screen they are on and for where the player moved the buttons |
| `controls.mm` | skins (`.manicskin`, `.deltaskin`), the controls without one, extra buttons, the editor |
| `menu.mm` | the menu over a game and its pages; the library's settings page is made of the same |
| `settings.mm` | settings for a console, and for one game over them |
| `netplay.mm`, `achievements.mm` | two players in one network; RetroAchievements through `rcheevos` |
| `XenithRetro.mm` | the part itself: consoles, files, the window, controllers |

A core runs on a thread of its own, paced by the console's own frame rate; the sound's speed gives way by up to half a
percent to stay in step. Games are in `Documents/Emulators/Retro Consoles/ROMs`, cartridge saves in `Saves/<console>`,
save states in `States/<console>`; cores share a game's save, and each has its own states. Most cores show the
cartridge's memory, which is written within two seconds of a change. bsnes does not: it writes its save only when a game
is unloaded, so the part unloads the game and puts it back where it was each time the menu opens or Xenith leaves the
screen.

In netplay both devices run the game and send each other only the buttons, three frames ahead. The one that joins starts
from the other's state. Every 120 frames they compare the console's memory, and the first sends its state again if it
differs.

**Two screens.** The DS and 3DS cores draw both screens into one picture; the part cuts it in two and puts each where the
skin has it, or side by side, above each other, or alone with Xenith's own controls. The lower one takes touches. 3DS
games have to be decrypted, and Azahar has to be told where the screens go at the resolution chosen, or its picture has
one pixel for each of the console's.

**JIT for the DS and 3DS.** melonDS DS and Azahar ask the system for executable memory and tell the debugger themselves.
`core_jit.py` changes the copies of the two cores as the part is built: their calls go to Xenith's room instead (16 MB
and 256 MB), and their own `brk` instructions are taken out. It stops when a core is not the one it knows. Without JIT,
or with it turned off in the game's menu, both cores interpret, as DeSmuME always does here.

**Discs and arcade sets** are in folders of their own, `ROMs/ps1`, `ROMs/pce` and `ROMs/arcade`, as their endings belong to no
one console. A disc of several files has a folder, which goes when the game is deleted. The cores read these games from the
file, so the part never has them in memory. The consoles' own files are in `Documents/System/<console>` of the part.

What the new cores need of the part:

- FinalBurn Neo is started once in a session and kept, as a second start ends the app. MAME is shut down after every game:
  a second game without that stands still.
- PCSX-ReARMed asks to be traced (`ptrace(PT_TRACE_ME)`) as it starts. Then a signal stops the app for good instead of ending
  it, and no debugger can be attached for the other emulators' JIT. `core_trace.py` takes that one call out of the copy.
- Beetle PCE has no controller plugged in until it is told so.
- Beetle PSX draws into 16-bit Vulkan images, which `hardware.mm` widens. Its own JIT is off.

The cores' licenses are in `retro/licenses`. Snes9x, Bismuth, FinalBurn Neo and PicoDrive do not allow commercial use, and Snes9x's terms do not go
with the GPL's in one distributed app: leave any out of `cores` and the part does without it.

## The PlayStation Vita part

Hinoki is Vita3K with an iOS app around it. `vita/fetch.sh` fetches it and its submodules at fixed commits; the source is
not in this repository, because one library it needs, psvpfsparser, states no licence. `vita/stage.py` copies it and makes
the changes: only the running game's interface is kept, its folders are in `Documents/Emulators/PlayStation Vita`, and its Objective-C
classes get names of their own, as Xenith has another SDL. `vita/build.sh` builds the libraries with vcpkg at a fixed
version and `vita/relink.py` turns the app link into `XenithVita.framework`. Its JIT memory is a share of Xenith's room.
`vita/build.sh --free <folder>` leaves that library out (`vita/nopfs` answers in its place that nothing was decrypted), for an
app given to others: it takes `.vpk` and `.zip` games, not encrypted ones (`.pkg`).
Hinoki ends the process when a game's threads do not stop, which ends Xenith too.

## The PSP part

`psp/build.sh` builds PPSSPP's own iOS app with its CMake project and Ninja, as PPSSPP's README gives it, then links
the part from the same objects; the glue (`psp/XenithPSP.mm`, `psp/XenithPSPPad.cpp` for the upright skin, and `psp/XenithPSPScreens.cpp` for the two PPSSPP screens
it opens, as PPSSPP's C++ `UIScreen` and UIKit's cannot meet in one file) is compiled into that build by `stage.py`.
It needs Xcode, CMake and Ninja, and nothing fetched. PPSSPP's `main`, app delegate and scene delegate stay in the
part, hidden and never used: the glue does what they did (`NativeInit` once, PPSSPP's view controller in a window of
the part's, its sound and focus when Xenith goes to the background and back). Its Objective-C classes are renamed by a
header included before every file (`xenith/prefix.h`), its defaults are the suite `org.xenith.emulator.psp`, its
memory stick is `Documents/Emulators/PSP`, and it registers no external display scene (a Duo's second screen counts
as one).

JIT is all Xenith's. PPSSPP's own tricks for it (a ptrace child, the "debugged" flag) never run. On its first game of
a session the part takes its region of the room (64 MB), asks Xenith for the debugger, has it prepare the region, maps it a
second time as writable memory and lets the debugger go. All of PPSSPP's executable memory then comes from that
region: its two MIPS JITs (24 MB each, the PSP's CPU and its media engine) and its vertex decoder JIT, which write
through the writable address and run at the other (PPSSPP's Switch build works the same way). No memory protection
ever changes. Without the region (no room, or no debugger this time) a game starts on PPSSPP's IR interpreter, and
the JIT setting stays as it is for the next game.

Xenith lists the games in `Documents/Emulators/PSP/ISO`: `.iso` (ISO 9660 with `PSP GAME` as its system), `.cso`
(read through its compression to the same check) and `.pbp` (an EBOOT with a `PARAM.SFO`). The title and disc ID
come from the game's `PARAM.SFO`; the wide art behind it is the game's own `PIC1.PNG`; the cover comes from the
libretro thumbnail collection's GitHub copy, looked up by the file's name and then by the title with the region its
disc ID gives. PPSSPP's own screens are used for its settings, a game's page and its pause menu (**Exit to menu**
ends the game and returns to the library); a game started from its page is reported to Xenith as one Xenith started.

## The Switch part

`switch/build.sh` builds MeloNX as its own build does: its C# core (`src/Ryujinx.Library`) ahead of time for iOS with
the .NET 10 SDK, as one library, `Ryujinx.Library.dylib`, then its Swift app with Xcode, unsigned. `relink.py` takes
the app's link command and makes the part from the same objects, exporting only the class. The glue
(`XenithMeloNX.swift`, `XenithMeloNXStorage.swift`, `XenithMeloNXJIT.c`) is compiled into the app target by
`stage.py`. MeloNX's libraries (its core, MoltenVK, SDL3, FFmpeg) go next to the part in the app's `Frameworks`; its
StikDebug library does not, as the debugger is Xenith's. It needs Xcode and the .NET 10 SDK, and nothing else fetched.

MeloNX's `main` and app delegate stay in the part, unused; the glue does what they did (SDL ready, the core
initialised, its settings and controllers loaded). Its defaults are the suite `org.xenith.emulator.switch`, its games,
keys, firmware, saves and logs are in `Documents/Emulators/Switch`, its caches in `Library/Emulators/Switch`. On iOS the
core had ignored the folder it was given and used the app's `Documents`; `stage.py` changes `AppDataManager.cs` to use
it. Keys come as `prod.keys` and `title.keys` or in the `.zip` they came in; the part reads each and refuses a file
that is neither. Firmware is installed by MeloNX from a `.zip`, a folder or an `.xci`.

JIT is Xenith's. On its first game the part asks for its region of the room (up to 512 MB), has the debugger prepare it
in 64 MB pieces, maps it a second time as writable memory and lets the debugger go. MeloNX's code cache
(`DualMappedJitAllocator`) then takes its blocks from that region (`XenithMeloNXJITTake`), 16 MB less than all of it
for its other small regions. `stage.py` stops the core from asking StikDebug to detach, which Xenith has already done.

A game is left with a tab halfway down the left edge (the first tap opens it, the second returns to the library) or
LB + RB + Menu held for 1.5 seconds; MeloNX's own menu, a button in the top-left corner shown for 5 seconds after a
tap on the picture, also has **Exit**.

## Licences

The parts carry the notices of what they contain. The Xbox 360 part has `Acknowledgements.json`, XeniOS's list of
its libraries with their licences, and `DeveloperNotices`: StikJIT under MPL-2.0, idevice under MIT, the pairing
code from Lintra under GPL-2.0 and LocalDevVPN's licence, which asks for credit. `tools/prepare.py` collects both from
every part in `local/emulators/ios` into the app's `Licenses.json`, which Settings → Licenses and Credits shows. A new
part that ships the same two files appears there without changes, as does one with a `Licenses` folder of texts: the
PlayStation 2 part's holds ARMSX2's and PCSX2's GPL-3.0 and the licences of the 26 libraries linked into it
(`ps2/build.sh` collects them). Publishing a build with a part means publishing under those terms; for the
PlayStation 2 part that is the GPL-3.0 for the whole app. The Wii U part's `Licenses` folder holds the EspressU
Licence, the Crema Licence, the MPL-2.0 of Cemu and MuffinEMU and the licences of the libraries its core links. The
EspressU and Crema Licences allow non-commercial use only and do not let their files be relicensed, so they cannot be
combined with the GPL-3.0: an app given to others can carry the PlayStation 2 part or the Wii U part, not both. The
GameCube and Wii part's `Licenses` folder holds Dolphin's licences (GPL-2.0-or-later for Dolphin and DolphiniOS, and
the BSD, MIT and CC0 texts of its own files), the list of libraries Dolphin links and MoltenVK's Apache-2.0. It goes
with the PlayStation 2 part (the whole app under the GPL-3.0) but, like that part, not with the Wii U part.
The PSP part's `Licenses` folder holds PPSSPP's GPL-2.0-or-later and the licences of the libraries in its `ext`
folder that the part links (FFmpeg's LGPL-2.1 among them); the same holds for it as for the GameCube and Wii part.
The Switch part's `Licenses` folder holds Ryujinx's MIT licence, MeloNX's notice and the list of libraries MeloNX
uses. MeloNX's README says it is under the GPL-3.0, while its `LICENSE.txt` is Ryujinx's MIT text; taken as the
GPL-3.0, it goes with the PlayStation 2 part but not with the Wii U part.
The original Xbox part is under version 2 of the GPL only, as some of QEMU's files are, so it has an app of its own.
`tools/build-edition.sh` builds the three apps that together hold every part.
