<div align="center">

# Xenith

**Every console you grew up with, in one iPhone library: 34 systems, 92 native Xbox 360 ports, Nintendo Switch games, cloud gaming and your TV.**

[![Status](https://img.shields.io/badge/status-stable-2ea44f)](#status)
[![Release](https://img.shields.io/github/v/release/ibuhs/Xenith?color=8BE836&label=release)](https://github.com/ibuhs/Xenith/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/ibuhs/Xenith/total?color=8BE836)](https://github.com/ibuhs/Xenith/releases)
[![Check](https://github.com/ibuhs/Xenith/actions/workflows/check.yml/badge.svg)](https://github.com/ibuhs/Xenith/actions/workflows/check.yml)
[![Discord](https://img.shields.io/badge/Discord-join-5865F2?logo=discord&logoColor=white)](https://discord.gg/Y5zKSrMETU)
[![Ko-fi](https://img.shields.io/badge/Ko--fi-support%20my%20work-FF5E5B?logo=kofi&logoColor=white)](https://ko-fi.com/ibuhs)

![Platform](https://img.shields.io/badge/platform-iOS%2026-black)
![Systems](https://img.shields.io/badge/systems-34-blue)
![Native ports](https://img.shields.io/badge/native%20Xbox%20360%20ports-92-107C10)
![Graphics](https://img.shields.io/badge/graphics-Metal-orange)
[![LiveContainer](https://img.shields.io/badge/LiveContainer-supported-9b59b6)](#inside-livecontainer)
[![Contributions welcome](https://img.shields.io/badge/contributions-welcome-8BE836)](CONTRIBUTING.md)

<img src="docs/overview.webp" alt="Five screens of Xenith on an iPhone: the welcome tour with console photographs, the library with tabs, the library with rows, the achievements and Discover. Games are shown with plain covers drawn for these pictures" width="1000">

**[⬇️ Download](#download-emulators-only)** · [Install](#install) · [LiveContainer](#inside-livecontainer) · [JIT](#jit) · [Consoles](#every-console) · [Features](#features) · [Switch](#nintendo-switch) · [NX 18 ports](#switch-games-as-their-own-apps) · [Emulators](#emulated-games) · [Games](#games) · [More Xbox 360 ports](#more-xbox-360-ports-as-their-own-apps) · [Build](#build) · [Contribute](#contribute) · [Discord](https://discord.gg/Y5zKSrMETU)

</div>

Xenith is one app for playing the games you own on an iPhone or iPad, whichever console they came from. Bring your own game, press Play, and **Quit** takes you back to choose the next one. Everything sits in the same library, with one look, one set of saves and one place for your achievements.

- **Native Xbox 360 ports.** 92 games, nearly all from my [native iOS ports](https://github.com/ibuhs/NativeiOSPorts), a collection of 103 so far. Each is a static recompilation: its PowerPC code was translated to C++ ahead of time with [ReXGlue](https://github.com/rexglue/rexglue-sdk) and compiled for the phone, so no CPU is emulated. Graphics go straight to Metal through the [XeniOS](https://github.com/xenios-jp/XeniOS) renderer.
- **Nintendo Switch and Switch 2 games**, built by you from your own files. Switch code already is ARM64, so it runs directly on the phone.
- **Emulators** for everything else, from the Atari 2600 to the Wii U: [the whole list](#every-console). They share one JIT setup, and a ribbon on each cover says **Native** or **Emulated**.
- **Streaming**: Xbox Cloud Gaming, GeForce NOW and Amazon Luna, and PlayStation Remote Play from your own PS4 or PS5.
- **Your other games**: games and apps installed from the App Store get a tile of their own and open from Xenith.

This product includes work by EspressU (https://espressu.dev). This product includes Crema by EspressU (https://espressu.dev).

> [!IMPORTANT]
> This repository holds the launcher's source code. It contains no games, no game code and no console keys. You build the full app yourself and bring games you own.

## Download: emulators only

> [!WARNING]
> **The IPAs in [Releases](https://github.com/ibuhs/Xenith/releases/latest) are JUST THE EMULATORS.**
> They contain **no native Xbox 360 ports, no Nintendo Switch games and no games of any kind**, and no BIOS, keys or firmware.
> The 89 native ports and the Switch games are **never** offered as a download: they are built from your own discs and game files, only by building Xenith yourself ([Build](#build)). A single port can also be [built by GitHub from your own disc](#build-a-port-without-a-mac), without a Mac.

| IPA | What is inside | License |
| --- | --- | --- |
| [**`Xenith-Emulators-Only.ipa`**](https://github.com/ibuhs/Xenith/releases/latest/download/Xenith-Emulators-Only.ipa) | 31 of the 34 systems: Xbox 360, PlayStation 1 and 2, PSP, PlayStation Vita, Switch, GameCube, Wii, Nintendo 64, DS, 3DS, Dreamcast, Saturn and all the smaller ones, plus Xbox Cloud Gaming, GeForce NOW, Amazon Luna and PlayStation Remote Play | GPL-3.0 as a whole |
| [**`Xenith-WiiU-Emulators-Only.ipa`**](https://github.com/ibuhs/Xenith/releases/latest/download/Xenith-WiiU-Emulators-Only.ipa) | Wii U (EspressU) and Xbox 360 (XeniOS), and the non-commercial cores for NES, SNES, Mega Drive, Master System, Game Gear and arcade | Non-commercial, under the EspressU Licence |
| [**`Xenith-Xbox-Emulators-Only.ipa`**](https://github.com/ibuhs/Xenith/releases/latest/download/Xenith-Xbox-Emulators-Only.ipa) | The original Xbox (xemu) and Xbox 360 (XeniOS) | GPL-2.0 as a whole |

### What is in each IPA

| | `Xenith-Emulators-Only` | `Xenith-WiiU-Emulators-Only` | `Xenith-Xbox-Emulators-Only` |
| --- | --- | --- | --- |
| **Microsoft** | Xbox 360 | Xbox 360 | **Xbox**, Xbox 360 |
| **Sony** | PlayStation, PlayStation 2, PSP, PlayStation Vita | – | – |
| **Nintendo** | NES, SNES, Nintendo 64, GameCube, Wii, Switch, Game Boy, Game Boy Color, Game Boy Advance, DS, 3DS, Virtual Boy | **Wii U**, NES, SNES | – |
| **Sega** | Master System, Mega Drive, Game Gear, Saturn, Dreamcast | Master System, Mega Drive, Game Gear | – |
| **Atari** | 2600, 7800, Lynx | – | – |
| **Others** | PC Engine, Neo Geo Pocket, WonderSwan, Arcade (MAME), DOS, ScummVM | Arcade (FinalBurn Neo) | – |
| **Streaming** | Xbox Cloud Gaming, GeForce NOW, Amazon Luna, PlayStation Remote Play | Xbox Cloud Gaming, GeForce NOW, Amazon Luna | Xbox Cloud Gaming, GeForce NOW, Amazon Luna |

**Together they hold every emulator of Xenith and every core.** Only the native Xbox 360 ports and native Switch games are never in a download. The three can be installed side by side; each keeps its own games and saves. There are three because the emulators' licenses do not all go together: the Wii U emulator and four small cores (Snes9x, Bismuth, FinalBurn Neo, PicoDrive) may not be used commercially, which the GPL does not allow beside it, and the original Xbox emulator is under version 2 of the GPL only. The PlayStation Vita emulator in the IPA opens decrypted games (`.vpk`, `.zip`); encrypted ones (`.pkg`) need an app you build yourself, as the library that decrypts them states no license.

### Install

1. You need **iOS 26 or newer**. The IPAs are not signed for you: your sideloading tool signs them with your own Apple ID.
2. Open the IPA in [SideStore](https://sidestore.io), [AltStore](https://altstore.io) or [Sideloadly](https://sideloadly.io), or put it into [LiveContainer](#inside-livecontainer).
3. Open Xenith. A short tour shows every console, and **+** adds your first game.
4. For the bigger consoles, set up [JIT](#jit) once.

Updating keeps your games and saves, as long as you install over the old version with the same tool and Apple ID.

**To get new versions by themselves**, add this source to AltStore or SideStore once:

```
https://raw.githubusercontent.com/ibuhs/Xenith/main/altstore.json
```

From 0.3.7 on, Xenith also says when a new one is out, and Settings → **Updates** adds the source with a tap. It looks on GitHub once a day, sends nothing about you or your games, and can be turned off there.

> [!TIP]
> With a free Apple ID, three apps can be installed at a time, and Xenith's own JIT setup cannot be signed. Use [LiveContainer](#inside-livecontainer) or StikDebug then.

### Inside LiveContainer

Xenith runs inside [LiveContainer](https://github.com/LiveContainer/LiveContainer), which takes up only one of your three app places. **Earlier versions did not work there.** 0.3.0 fixes two faults that closed the app:

- The runtime of the native ports, which the emulator apps never needed, brought its own memory functions and clashed with LiveContainer's. It is no longer in these IPAs.
- Several emulator cores keep a file's path in 256 characters. Inside LiveContainer the folders are longer than that, and the game closed the app as it started. Xenith now hands those cores a short path.

How to set it up:

1. In LiveContainer's settings, import the certificate from SideStore or AltStore. On iOS 26 and newer it is needed to run any app.
2. Tap **+** in LiveContainer and choose `Xenith-Emulators-Only.ipa`.
3. Open Xenith. The consoles that need no JIT play at once.
4. For the ones that need it, install [StikDebug](https://github.com/StephenDev0/StikDebug) and pair it once. When a game needs JIT, Xenith opens StikDebug by itself and comes back. If you turn on **Launch with JIT** for Xenith in LiveContainer, there is no detour at all.

LiveContainer does not run a guest's app extensions, so Xenith's own VPN cannot be used there, and a guest gets LiveContainer's memory permissions rather than its own. Extended virtual addressing is not among them, and the Xbox 360 emulator asks for it.

### JIT

Emulators of the bigger consoles translate the game's code while it runs, and iOS allows that only with a debugger attached. Xenith takes care of it. **Settings → JIT** chooses how:

| | Xenith's own | StikDebug |
| --- | --- | --- |
| **For** | A paid developer account | A free Apple ID, or LiveContainer |
| **Set up once** | Settings → JIT Setup leads through each step and tests it at the end: with iOS 27 on the phone itself, with iOS 26 from a pairing record | Install and pair the StikDebug app, then choose it in JIT Setup (inside LiveContainer it is chosen for you) |
| **Each time** | Nothing to do: Xenith turns JIT on in the background | StikDebug opens for a moment and returns to the game |

Xenith's own way works only under the bundle ID the app was built with. If a sideloading tool signed your copy under another one, or without its extensions, JIT Setup says so and Xenith uses StikDebug.

Set it up once, and it serves **every** emulator. The debugger can only prepare memory below 8 GB, so Xenith reserves one room there as it starts and the emulators take turns in it: any of them, in any order, in one session.

## Every console

<table>
<tr>
<td width="300"><img src="docs/consoles.webp" alt="The welcome tour's grid of consoles, with a photograph of each" width="280"></td>
<td>

| System | Played by | JIT | You also need |
| --- | --- | :---: | --- |
| **Xbox 360** | [89 native ports](#games) | no | |
| | [XeniOS](https://github.com/xenios-jp/XeniOS) | yes | |
| **Xbox** ³ | [xemu](https://xemu.app), as in DukeX | yes | Boot ROM and BIOS |
| **PlayStation** | PCSX-ReARMed, Beetle PSX | no | BIOS for a few games |
| **PlayStation 2** | [ARMSX2](https://github.com/ARMSX2/ARMSX2) | yes | BIOS |
| **PSP** | [PPSSPP](https://www.ppsspp.org) | faster | |
| **PlayStation Vita** ¹ | [Hinoki](https://github.com/oledz-i/Hinoki) | yes | Firmware |
| **Switch** | [Your own native builds](#nintendo-switch) | no | |
| | [MeloNX](https://starforgejo.dev/projects/MeloNX) | yes | Keys and firmware |
| **Switch 2** ⁴ | [Your own native builds](#nintendo-switch) | no | |
| **Wii U** ² | [EspressU](https://espressu.dev) | yes | |
| **Wii, GameCube** | [DolphiniOS](https://github.com/bward-dev1/dolphin-ios-revamped) | yes | |
| **Nintendo 64** | Mupen64Plus-Next | faster | |
| **Nintendo DS** | melonDS DS, DeSmuME | faster | |
| **Nintendo 3DS** | Azahar | faster | Decrypted games |

</td>
</tr>
</table>

| System | Played by | JIT | You also need |
| --- | --- | :---: | --- |
| **NES** | Nestopia, Bismuth | no | |
| **SNES** | bsnes, Mesen-S, Snes9x | no | |
| **Game Boy, Game Boy Color** | mGBA, Gambatte, VBA-M, Mesen-S | no | |
| **Game Boy Advance** | mGBA, VBA-M, gpSP | no | |
| **Virtual Boy** | Beetle VB | no | |
| **Dreamcast** | Flycast | yes | |
| **Saturn** | Yabause, Beetle Saturn | no | BIOS for Beetle Saturn |
| **Mega Drive** | ClownMDEmu, PicoDrive | no | |
| **Master System, Game Gear** | Gearsystem, PicoDrive | no | |
| **PC Engine** and CD | Beetle PCE | no | System Card for CD games |
| **Neo Geo Pocket** | Beetle NeoPop | no | |
| **WonderSwan** | Beetle WonderSwan | no | |
| **Atari 2600, 7800, Lynx** | Stella, ProSystem, Handy | no | |
| **Arcade** | MAME, FinalBurn Neo | no | |
| **DOS** | DOSBox Pure | no | |
| **ScummVM** adventures | ScummVM | no | |

*faster*: plays without JIT, and faster with it. ¹ Decrypted games only in the IPA. ² In the Wii U IPA. ³ In the Xbox IPA. ⁴ iPhone 18 or later, or iPhone Duo.
System files and keys come from your own consoles; Xenith has none. [What each emulator takes and can do](#emulated-games).

## Features

### At a glance

| | |
| --- | --- |
| 📚 **Library** | Tabs or rows, covers found for you, favorites, collections, search, Shortcuts, Spotlight and Siri |
| ✨ **Discover** | *What Should I Play?*, collections that fill themselves, notes and stars |
| 🏆 **Achievements** | Levels, medals and a trail for each game, for native ports and classic consoles alike |
| 🎮 **Controls** | Eleven drawn skins for every console, a layout editor, any controller, turning the phone to aim |
| 📺 **On the TV** | AirPlay or cable, with the iPhone as the controller |
| ⏪ **Classic consoles** | Rewind, fast forward, save states with pictures, shaders, cheats, netplay, RetroAchievements |
| 📸 **Gallery** | Screenshots and clips, kept by game |
| 🛍️ **Store** | Free games from their makers, and your own collection on your drive as a shelf with covers |
| 🌐 **Network drives** | SMB, FTP and WebDAV: download, also as `.zip`, `.7z` or `.rar`, upload, automatic backup |
| 💾 **Saves** | One `.zip` for all consoles, earlier copies, sync between devices |
| 🩺 **Care** | Health Check, storage helper, play statistics, performance history |
| ☁️ **Streaming** | Xbox Cloud Gaming, GeForce NOW, Amazon Luna, PlayStation Remote Play |

### The library

<div align="center">
<img src="docs/duo.webp" alt="The library on an open iPhone Duo held upright, with tabs on the left and rows on the right" width="800">
</div>

<table>
<tr>
<td width="300" valign="top"><img src="docs/settings.webp" alt="Settings, with TV Mode, the gallery, network drives, backups and Health Check, and a page of the welcome tour" width="280"></td>
<td>

**A library that looks like one**<br>
Full-screen art from the game's own disc, upright or on its side, by touch or with a controller.

**Import your discs**<br>
Pick an `.iso` and Xenith works out which game it is, checks the revision and puts it in place. It also takes the install files from games that came on two discs.

**One linked folder**<br>
Keep your images in one folder, also on a USB drive. Xenith finds every game in it and plays from there without copying.

**Store** (＋ → Store, or in Discover)<br>
*Free Games* offers games for the classic consoles whose makers let anyone pass them on, each with pictures, its maker and its license. One tap fetches a game from its maker's page or from [Homebrew Hub](https://hh.gbdev.io), checks that it is the right file and puts it in its console's tab. *My Collection* shows the games in a folder of your own network drive, sorted by console, with covers and a search; a tap copies one to the phone, and holding it takes it off again while its saves stay.

**Copy games from a network drive**<br>
Add a shared folder (SMB) of a NAS or computer, an FTP server (also encrypted, FTPS) or a WebDAV address such as Nextcloud, browse it and tap the games you want. They are copied to the phone one after the other and imported by themselves; a copy can be paused, and goes on where it stopped after a lost connection or a restart. While anything is on its way, the library shows it with a ring, the percentage and the speed; a tap opens the queue. The tracks a `.cue` names come with it. A game in a `.zip`, `.7z` or `.rar`, also one in several parts, is unpacked on the phone, added to the library, and the archive's copy on the phone is then deleted; the one on the drive stays. Xenith first checks that the phone has room for the archive and what is in it, and keeps the archive when something goes wrong. Archives picked in Files are unpacked too. Once a game is backed up to a drive from one device, your other device offers it for download from the same drive. The password is kept in the phone's keychain.

**Send games to a network drive**<br>
Pick any number of games from a list of what is on the phone, with their sizes, and the folder on the drive they go to, or make a new one there. They go through the same queue, with pause and resume. A game of several files gets a folder of its own, and a file that is already on the drive is never replaced by a different one. Games that were sent, or came from a drive, are marked with the drive's name the next time, and one button picks the rest. To a WebDAV server a file that was interrupted is sent from its start. The games stay on the phone until you free their space yourself.

**Get a backup on your other device**<br>
With sync on, each device tells the others which of its games are on a network drive. A game that is not on this phone but on that drive then has a *Download from* button on its page, and *Games on Your Drive* (Settings → Network Drives) lists all of them, native Switch games included. Nothing is copied by itself. A drive this phone does not know yet comes with its name and address filled in; its password never leaves the other device, so you type it once.

**Find your next game**<br>
Search, favorites (the star next to Play) with a tab of their own, filters, and sorting by recent, A–Z or most played. A long press on a cover opens its page or deletes the game. Change Cover (a long press on a cover, or the photo button on a game's page) looks up pictures by the game's name in GameTDB, the libretro thumbnail collection, Steam and Wikipedia; the one you tap is trimmed and set, with a wide picture behind the library when Steam has one. A picture from Photos works too, and a game without a cover shows its title. A collection you make is a tab of its own next to the consoles; hold the tab to rename or delete it. Home Screen shortcuts, Spotlight and Siri open a game directly.

**Back up by itself**<br>
Choose a drive in Settings and Xenith sends new games and changed saves there while it is open, by default only on Wi-Fi and on the charger. The queue lists the games that come next, in order, and why they wait when they do; tap one to send it first or to leave it out. *Check My Backups* reads what is on the drive and says which games are safe there; before Storage takes a game off the phone, it asks the drive whether the copy is there and the same. A game's page says for the game and for its saves whether they are backed up. The shaders recorded while you played go along with a game and come back with it, so it does not have to learn them again; PlayStation 2 and original Xbox games have none.

**From one iPhone to another, or from a computer**<br>
Hold a game and choose *Send to Another iPhone*: it goes straight to the other phone over Wi-Fi with its save, encrypted, once you type the code the other phone shows. If the way breaks off, it goes on where it stopped. For a computer, *From a Computer* in the import menu shows an address and a code: open it in any browser on the same Wi-Fi and drop your files there.

**Themes**<br>
Settings → Library → Theme has 17 colors that match the app icons, or lets each game's cover color the library, with its art, soft light, a plain color or your own photo behind it.

**On the Home Screen**<br>
The *Continue* widget has your last games with a picture of where you stopped; a tap plays. While games are copied or backed up, the Lock Screen and the Dynamic Island show how far it is. The widgets come with an app you build yourself; the released IPAs do not have them.

**Tabs or rows**<br>
The library has a tab for each console, in any order you like: hold a tab, or open Settings → Library → Order of Tabs. Settings → Library → Home Screen turns it into rows instead: *Continue* on top with your last games and a picture of where you stopped, then a row for each console and collection. A row's title opens all of its games. Continue can be shown above the tabs too. Consoles without games come last, each with a picture and a button to add some. The first start shows a short welcome with every console Xenith plays; Settings → Help → Welcome Tour opens it again.

**Screenshots and clips**<br>
Settings → Screenshots and Clips puts a small camera at the left edge while you play, for pictures and clips, and can keep the last 15 seconds for when something great just happened. Every game keeps its own together, on its page, in Discover and in Settings → Gallery, to look at, share or delete; they can go to Photos as well. The scissors below a clip cut it, add the game's title and make it upright or square for TikTok, Reels and Shorts; the clip you began with stays.

**Play from a clip**<br>
In the classic consoles a clip remembers the game itself. Stop it anywhere, tap *Play from Here* and you are in that moment with the controls in your hands. Your own save is not touched. Not for clips recorded in hardcore mode or netplay, and not on Nintendo 3DS, Dreamcast, DOS and ScummVM, whose states are too large to keep every second.

**Where was I?**<br>
Start a game you have not played for three weeks and Xenith first shows your last picture, your note, what you achieved last and your clips. It is also on the game's page, and Settings → Library turns it off.

**Play on the TV**<br>
Connect with AirPlay or a cable and the game moves to the television, while the iPhone becomes the controller. Settings → TV Mode has Fit or Fill and the margin for older sets. This needs iOS 27; before that, and in games that cannot be moved, the TV shows what the phone shows.

**Discover** (the sparkles at the top)<br>
*What Should I Play?* picks a game that is ready, by how much time you have and whether you want a surprise, something new or to carry on, and says why. Below it are collections that fill themselves, such as Never Played, Almost Finished, Pick Up Again, Quick Sessions, Two Players, Runs Cool and Under 2 GB; any of them can be kept as a tab.

**Say where you are**<br>
Mark a game as Up Next, Playing, Finished or Dropped, give it stars and leave yourself a note for the next time. The mark shows on its cover, and the note on its page.

**See how you play**<br>
Play time counts only while the game is on screen. Statistics show your week, your streak and your year, *Year in Review* sums the year up on a picture to share, and a game's page keeps the frame rate, heat and memory of its past sessions.

**Look after your library**<br>
Health Check looks at every game's files for ones that are missing, cut off or damaged, and at what the emulators still need, with a button to fix each. Storage shows what every game takes, suggests large games you have not touched in months and takes them off the phone while their saves stay. A game that came from a network drive can be copied again with one tap.

**Report a Problem**, in Settings and after a game closes unexpectedly, fills in a report for this repository: the game, the iPhone, the version and the end of that game's log. You see all of it first, and submit it on GitHub with your own account. Lines that name other games, drives or folders are left out.

**Look after your saves**<br>
Export the saves of all games, whichever console they came from, to one `.zip` and restore them from it. Xenith also keeps earlier copies of its own.

**Sync.** Your devices can share saves, achievements, play time, favorites, collections, skins, button places, settings, covers and recorded shaders through a folder you choose, in iCloud Drive for example (Settings → Saves). Each game has one save on all of them, the one you played last: before a game starts, Xenith gets a newer save from your other device, and what is replaced is kept in the earlier copies. An emulator that keeps all its games' saves together, such as the PlayStation 2's, syncs them together. One device is the main one, whose settings the others follow. Every device writes only its own part of the folder, and shaders are only ever added. Games are not sent, only the list of those on your network drives, with each drive's name and address (its user name only through the app's own iCloud, never its password). Settings an emulator keeps in files of its own stay on each device. An app signed with an iCloud container of its own uses that instead of a folder. The classic consoles sync game by game, with the place where you stopped: start the game on the other device and it offers to carry on from there. Nintendo 3DS and ScummVM games bring their saves without that place.

**Move in from the separate apps**<br>
Already using one of the ports as its own app? Xenith takes over its discs and saves.

</td>
</tr>
</table>

### In a game

<div align="center">
<img src="docs/in-game.webp" alt="The touch controls of an Xbox 360 game, over a plain background" width="900">
</div>

- **Game Menu** in every native Xbox 360 game: a screenshot to Photos, a frame limit of 60, 40 or 30, Fit or Fill, MetalFX upscaling, controls, players and achievements. It opens from the game's settings, or with LB + RB + Menu held on a controller.
- **Touch controls** you can rearrange for each game, with a small tap you can feel. They disappear when a controller connects.
- **Your own controls**, for all native Xbox 360 games or for one: what each button does, dead zones, look speed, swapped sticks, and aiming by turning the phone.
- **Several players** on one screen, each with a controller, in games that have split screen or take turns.
- **Achievements**, the cup at the top of the library: your level, medals from bronze to platinum, the latest ones and what is within reach. Each game has a trail that turns gold as you earn, with secret ones hidden until you ask. Native Xbox 360 games show their whole list before the first start; NES, PlayStation, DS and the other classic games join once they have been played signed in to RetroAchievements. The lists come from your own game files through `tools/achievements/all.py`; a build without games has none.
- **App Icon**: Settings has 35 icons for the Home Screen: the glowing mark in ten colors, and clean, metal, retro and special ones.
- **Upright Skins**: a game held upright gets a drawn gamepad below the picture, in eleven styles or none, on every iPhone and iPad: the native Xbox 360 games and those in the Xbox 360, PlayStation 2, PSP, GameCube, Wii, Wii U and Switch emulators, and the native Switch games, each console with a choice of its own. The brush on the skin goes to the next style and lists them all when held; Settings → Upright Skins has the same choice. On its side a game keeps its see-through controls.
- **Upright play on iPhone Duo**, with the picture in the upper half and the gamepad in the lower half.
- **Live figures** for frame rate, CPU, GPU, memory and heat. They can be turned off.
- **Fit or Fill** for the picture, and **Zoom** when playing upright. The native Switch games have **Stretch** too, which also fills the upper half of an open iPhone Duo held upright.
- **Shaders prepared before you play** in most games, so what has been recorded does not pause the game later.
- **Settings for every game at once**, or for one game in its own panel.
- **If a game crashes**, Xenith names it the next time it opens and offers to share the log.

### Streaming

More tiles sit next to the games, under their own tabs: the cloud services under **Cloud Gaming**, PlayStation under **Remote Play**.

- **Xbox Game Pass** opens Xbox Cloud Gaming. A tab on the left edge, or LB + RB + Menu held on a controller, takes you back to the library.
- **GeForce NOW** opens NVIDIA's cloud gaming service, which streams games you own on PC stores such as Steam and Epic Games. The way back to the library is the same as for Xbox.
- **Amazon Luna** opens Amazon's cloud gaming service, with the same way back.
- **Continue**: a game streamed from one of these three gets a card of its own in the *Continue* row after about 20 seconds, with its name, the service and a picture from the stream, which is also the library's background. A tap on it starts the game again in its service, without looking for it there first. Hold the card to take it off. Names and pictures stay on the phone.
- **Picture**: the services send a 16:9 picture, which leaves black bars on a taller screen. **Fit** shows all of it, **Fill** stretches it over the whole screen and **Zoom** keeps its shape and cuts off its edges. Choose in Settings → Cloud Gaming, or during play with the button under the opened Library tab.
- **Touch Controls**: an Xbox gamepad on the screen for the streamed games. Held upright, the game is above and the gamepad below it, on an open iPhone Duo with the fold between them, in the same drawn skins as the other consoles (Settings → Upright Skins → Cloud Gaming, or the brush on the case). On its side the gamepad is see-through over the picture. **Auto** shows it while a game runs and no controller is connected, **On** always, and **Off** leaves the screen to a game with touch controls of its own. Choose in Settings → Cloud Gaming, or during play beside the opened Library tab.
- **PlayStation Remote Play** streams from your own PS4 or PS5, at home or over the internet, with touch controls or a controller. Pair the console once with the code it shows. The streaming engine is [Pylux](https://github.com/ForWard-Technologies-LLC/Pylux), based on Chiaki. This tile needs iOS 26.

You sign in with your own accounts. Xbox Cloud Gaming needs a subscription that includes it, GeForce NOW an NVIDIA account, Amazon Luna an Amazon account.

### App Store games

The **App Store** tab holds games and apps you installed from the App Store, such as Assassin's Creed Mirage, Resident Evil or Death Stranding. iOS does not let an app see what else is installed, so you add them yourself:

1. Tap the **+** tile. A page lists well-known console and PC games on the App Store, and finds any other app as you type its name.
2. Tap the ones you have. Each gets a tile with its App Store icon. Tap again to take one off; **Done** closes the page.
3. **Open** on a tile starts the app.

An app that is not in the App Store can be added with **Add by Shortcut**: make a shortcut in the Shortcuts app whose only action is Open App, then give its name. Holding a tile, or the minus button on its page, removes it from Xenith; the app itself stays on the phone. The icons come from Apple's public App Store listings when you add a game, so this repository holds none.

### Nintendo Switch

Xenith also runs Nintendo Switch games that you build yourself from your own files. They sit in the same library, with a tab for each console, and have their own settings, saves, touch controls and cheats.

A Switch game already is ARM64 code, so it runs directly on the phone. There are two engines, and their games sit side by side:

| | [nxnative with NX2Apple](switch/ports/README.md) | [NX 18](switch/nx18/README.md) |
| --- | --- | --- |
| **Phone** | iOS 26 or later | iPhone 18 or later, or iPhone Duo, on iOS 27.2 or later |
| **Games** | Switch | Switch and Switch 2 |
| **How to build** | [Guide](switch/ports/README.md) | [Guide](switch/nx18/README.md) |

Played inside Xenith on an iPhone Duo with NX 18, among others: Donkey Kong Bananza, Crysis Remastered, Super Mario Maker 2, Hollow Knight: Silksong, Pokémon Brilliant Diamond, Subnautica, LEGO Harry Potter Collection and WWE 2K18. You can go from one to the next, or to an Xbox 360 port, without closing Xenith.

Upright, both kinds have Xenith's drawn controllers. **Picture** in a game's settings has Fit and Stretch, in most games Fill too; the last two also remove the black bars above the controls on an open iPhone Duo held upright. **Remove Game Data** on a game's page frees its data and compiled shaders and keeps its saves, cheats and settings.

The NX 18 games can be built as apps of their own as well: [Switch games as their own apps](#switch-games-as-their-own-apps).

Switch games you dumped yourself can also be played with the MeloNX emulator, below; they sit in the same tab with the **Emulated** ribbon.

### Emulated games

<div align="center">
<img src="docs/skins.webp" alt="Drawn skins for the Game Boy Advance, Mega Drive, Atari 7800 and Nintendo 64, each with a free homebrew game or test program" width="900">
<br><sub>The Original skin of four consoles, playing free homebrew and test programs.</sub>
</div>

Import a disc with **+** like any other: Xenith looks inside the file and hands it to the emulator it belongs to. An Xbox 360 disc goes to XeniOS, a PlayStation 2 disc to ARMSX2, a Wii U game to EspressU, a GameCube or Wii disc to DolphiniOS, a PSP game to PPSSPP, a Switch game to MeloNX.

- **One JIT setup for all of them**: [JIT](#jit).
- **All of each emulator's settings**, under Settings → XeniOS Settings, ARMSX2 Settings, EspressU Settings, DolphiniOS Settings, PPSSPP Settings and MeloNX Settings, and for each game on its page.
- **Delete Game** on a game's page, or in the menu a long press on its cover opens, deletes the game's file and cover. Saves and settings stay.

The Xbox 360 emulator XeniOS also brings conversion to ZAR, profiles, patches, downloadable content and touch controls. A disc of one of the ports can be played with it too, from the game's page; it is read where it is, never changed or copied.

The PlayStation 2 emulator ARMSX2 needs a BIOS dumped from your own PlayStation 2. Import it with **+** as well: Xenith recognises the file and puts it in ARMSX2's BIOS folder. Covers come from the [ps2-covers](https://github.com/xlenore/ps2-covers) collection, as in ARMSX2's own app.

The Wii U emulator EspressU takes `.wua`, `.wud`, `.wux`, `.iso`, `.rpx`, `.wuhb` and `.elf` files and extracted game folders. It brings its touch controls (Crema touch controls by EspressU (https://espressu.dev)), per-game settings and its in-game menu: **Menu → Quit game** returns to the library. Behind a Wii U game's title, the library shows the game's own TV picture from its files.

The GameCube and Wii emulator DolphiniOS takes disc images (`.iso`, `.gcm`, `.rvz`, `.wia`, `.gcz`, `.ciso`, `.wbfs`, `.nfs`, `.tgc`), `.wad` channels and `.dol` and `.elf` programs, and its games appear under GameCube and Wii tabs. It brings its touch controls for the Wii Remote, the Wii Remote held sideways, the Classic Controller and the GameCube controller. When a controller is connected, Xenith maps it to the first player and hides the touch controls; without one, the touch controls come back. It also brings DolphiniOS's per-game settings and its in-game bar: pull down from the top, **Stop** returns to the library. Held upright, the picture is in the upper half and the controls below it. Sound plays with the silent switch on, as in the rest of Xenith; DolphiniOS's Sound settings can change that. Covers come from GameTDB, as in DolphiniOS's own app.

The PSP emulator PPSSPP takes `.iso`, `.cso` and `.pbp` files. The title comes from the game itself, the art behind it is the game's own background picture, and covers come from the libretro thumbnail collection. PPSSPP's pause menu has **Exit to menu**, which returns to the library.

NES, SNES, Game Boy, Game Boy Color and Game Boy Advance games need no JIT. Import `.nes`, `.sfc`, `.smc`, `.gb`, `.gbc` or `.gba` files, a `.zip` with them, or a whole folder; each console gets its own tab. The menu button, or LB + RB + Menu held on a controller, has save states with pictures, fast forward, slow motion, rewind, shaders, color palettes, cheats, a choice of emulator cores with all their settings, extra touch buttons, controller mapping, RetroAchievements, netplay in the same Wi-Fi network (NES and SNES) and **Quit**. Settings hold for a console or for one game only. The controls are one of Xenith's own eleven skins for every console (Original, which looks like the console itself, Classic, Neon, Clear, Metal, Sunset, Pixel, Walnut, Carbon, Candy and Blueprint, drawn for the shape of your screen), a `.manicskin` or `.deltaskin` file you import, or plain buttons without a skin. Menu → **Skins** sets the one for a console, **Edit Layout** moves and sizes its buttons and screens; the brush in the row under the game goes to the next. A game's own saves are kept as `.srm` files and are part of Xenith's save backups.

Nintendo DS (`.nds`, also in a `.zip`) and Nintendo 3DS (`.3ds`, `.cci`, `.cxi`, `.3dsx` and Azahar's compressed forms; decrypted games only) have the same menu, and play with JIT. The lower screen is touched on the phone's; **Screens** places the two one above the other, side by side, or shows one alone, and **Swap Screens** exchanges them. No system files are needed; your own console's can be added under **System Files**.

PlayStation, Mega Drive (`.md`, `.gen`, `.smd`, `.bin`), Master System (`.sms`), Game Gear (`.gg`), PC Engine (`.pce`, `.sgx`) and arcade games have the same menu too, and need no JIT.

- **Discs** (PlayStation and PC Engine CD) come as `.chd`, as `.cue` or `.ccd` with their other files, or as `.pbp` for the PlayStation. Choose all files of a disc together, their folder, or a `.zip`. Discs of one game whose names end in `(Disc 1)`, `(Disc 2)` become one game, and **Change Disc** in the menu puts the next one in.
- **PlayStation** games start without a system file; a few need the one of your own console, and so does the second core, Beetle PSX, which draws at a higher resolution. **Analog Sticks** in the menu, or the skin's own button, plugs in the controller with sticks. PC Engine CD games need your console's System Card, `syscard3.pce`. System files are imported like games.
- **Arcade** sets keep the name they have (`mslug.zip`, also `.7z`). Files a set shares with others, such as `neogeo.zip`, are imported the same way and are not shown as games. When a set lacks something, Xenith names it. FinalBurn Neo plays the sets it knows and MAME the others.

Nintendo 64 (`.z64`, `.n64`, `.v64`), Atari 2600 (`.a26`) and 7800 (`.a78`), Atari Lynx (`.lnx`), Neo Geo Pocket (`.ngp`, `.ngc`), WonderSwan (`.ws`, `.wsc`), Virtual Boy (`.vb`), Saturn, Dreamcast, DOS and ScummVM games are played the same way, each with skins of its own.

- **Saturn and Dreamcast** discs come as `.chd` or as `.cue` with their other files, Dreamcast discs also as `.gdi` and `.cdi`. Many Saturn games start without a system file; the exact core, Beetle Saturn, needs the one of your own console. Dreamcast games need JIT.
- **DOS** programs come as a `.zip` or a folder. A start menu lists the programs in it, and the keyboard button brings up the keys.
- **ScummVM** games come as their folder or a `.zip`; Xenith asks ScummVM which game it is. The finger moves the arrow.
- **Rewind and fast forward** have keys on the skins of the consoles that can do both.

The Xbox emulator, xemu in the iPhone version of [DukeX](https://github.com/MaftyManicEMU/DukeX), takes `.iso` and `.xiso` discs. It needs the boot ROM and the BIOS of your own Xbox, which its two tiles ask for, and JIT. Each game gets a hard disk of its own with its saves.

The PlayStation Vita emulator, [Hinoki](https://github.com/oledz-i/Hinoki), an iOS app around Vita3K, takes `.vpk`, `.zip` and `.pkg` files (a `.pkg` needs its license as well). It needs JIT and the firmware of your own console: the **Import Firmware** tile takes its `.PUP` file. The app in the released IPA takes decrypted games only (`.vpk`, `.zip`).

The Switch emulator MeloNX takes `.nsp`, `.xci` and `.nro` files. It needs the keys and firmware of your own Switch: the Switch tab shows an **Import Keys** and an **Import Firmware** tile until both are in place, and takes `prod.keys` and `title.keys` or the `.zip` they came in, and the firmware as a `.zip`. A firmware `.zip` dropped into Xenith's folder in Files is recognized as well, and firmware files that ended up among the games are found and installed. New keys or firmware can be imported later from MeloNX Settings. During a game, a tab halfway down the left edge, or LB + RB + Menu held on a controller, takes you back to the library.

Starting and closing a game shows Xenith's own screen, with the game's art and a Cancel button, until the picture is up or the library is back.

## Games

| Genre | Games |
| --- | --- |
| **Shooter** | [Battlefield 3](https://github.com/ibuhs/Battle3iOS) · [Battlefield 4](https://github.com/ibuhs/Battle4iOS) · [Battlefield Hardline](https://github.com/ibuhs/BattlefieldHardlineiOS) · [Battlefield: Bad Company](https://github.com/ibuhs/BadCompanyiOS) · [Battlefield: Bad Company 2](https://github.com/ibuhs/BadCompany2iOS) · [Call of Duty: Advanced Warfare](https://github.com/ibuhs/CODAdvancedWarfareiOS) · [Call of Duty: Black Ops II](https://github.com/ibuhs/CODBlackOPSIIiOS) · [Call of Duty: Ghosts](https://github.com/ibuhs/CODGhostsiOS) · [Call of Duty: Modern Warfare 3](https://github.com/ibuhs/CODMW3iOS) · [Crysis 2](https://github.com/ibuhs/cry2iOS) · [Crysis 3](https://github.com/ibuhs/CryiOS) · [Ghost Recon: Future Soldier](https://github.com/ibuhs/GhostReconFutureSoldieriOS) · [Left 4 Dead 2](https://github.com/ibuhs/Left4Dead2iOS) · [Max Payne 3](https://github.com/ibuhs/MPayne3iOS) · [PAYDAY 2](https://github.com/ibuhs/Payday2iOS) · [Spec Ops: The Line](https://github.com/ibuhs/SpecOpsiOS) · [Terminator Salvation](https://github.com/ibuhs/TerminatorSalvationiOS) · [Wolfenstein](https://github.com/ibuhs/WolfensteiniOS) |
| **Open world** | [The Amazing Spider-Man](https://github.com/ibuhs/AmazingSpidermaniOS) · [The Amazing Spider-Man 2](https://github.com/ibuhs/AmazingSpiderman2iOS) · [Assassin's Creed Brotherhood](https://github.com/ibuhs/AssassinsCreedBrotherhoodiOS) · [Assassin's Creed II](https://github.com/ibuhs/AssassinsCreed2iOS) · [Assassin's Creed III](https://github.com/ibuhs/AssassinsCreed3iOS) · [Assassin's Creed Revelations](https://github.com/ibuhs/AssassinCreedRevelationsiOS) · [Batman: Arkham City](https://github.com/ibuhs/BatmanACiOS) · [Grand Theft Auto IV](https://github.com/ibuhs/GTAIViOS) · [Grand Theft Auto V](https://github.com/ibuhs/GTAViOS) · [The Incredible Hulk](https://github.com/ibuhs/IncredibleHulkiOS) · [Prototype 2](https://github.com/ibuhs/Prototype2iOS) · [Saints Row: The Third](https://github.com/ibuhs/SaintsRow3iOS) · [Saints Row IV](https://github.com/ibuhs/SaintsRow4iOS) · [Sleeping Dogs](https://github.com/ibuhs/SleepingDogsiOS) · [Spider-Man 3](https://github.com/ibuhs/Spiderman3iOS) · [Spider-Man: Web of Shadows](https://github.com/ibuhs/SpidermanWOSiOS) · [Watch Dogs](https://github.com/ibuhs/WatchDogsiOS) |
| **Sports** | [All-Pro Football 2K8](https://github.com/ibuhs/APF2K8iOS) · [FIFA 19](https://github.com/ibuhs/Fifa19iOS) · [FIFA Street](https://github.com/ibuhs/FSTREETiOS) · [FIFA Street 3](https://github.com/ibuhs/FStreet3iOS) · [Fight Night Round 3](https://github.com/ibuhs/FightNight3iOS) · [NCAA Football 14](https://github.com/ibuhs/NCA14iOS) · [Skate 3](https://github.com/ibuhs/Skate3iOS) · [WWE 2K17](https://github.com/ibuhs/WWE2K17iOS) |
| **Action** | [Captain America: Super Soldier](https://github.com/ibuhs/CaptainAmericaiOS) · [Darksiders](https://github.com/ibuhs/DarksidersiOS) · [Darksiders II](https://github.com/ibuhs/Darksiders2iOS) · [Devil May Cry 4](https://github.com/ibuhs/DevilMayCry4iOS) · [Dishonored](https://github.com/ibuhs/DishonorediOS) · [Green Lantern: Rise of the Manhunters](https://github.com/ibuhs/LanterniOS) · [Harry Potter and the Deathly Hallows: Part 1](https://github.com/ibuhs/HPDH1iOS) · [Harry Potter and the Deathly Hallows: Part 2](https://github.com/ibuhs/HPDH2iOS) · [Iron Man](https://github.com/ibuhs/ironManiOS) · [Iron Man 2](https://github.com/ibuhs/IronMan2iOS) · [Peter Jackson's King Kong](https://github.com/ibuhs/KongiOS) · [Pirates of the Caribbean: At World's End](https://github.com/ibuhs/PiratesAtWorldsEndiOS) · [Spider-Man: Edge of Time](https://github.com/ibuhs/SpidermanEOTiOS) · [Spider-Man: Friend or Foe](https://github.com/ibuhs/SpidermanFOFiOS) · [Spider-Man: Shattered Dimensions](https://github.com/ibuhs/SpidermanSDiOS) · [Splinter Cell: Blacklist](https://github.com/ibuhs/SplinterCellBlacklistiOS) · [The Evil Within](https://github.com/ibuhs/EvilWithiniOS) · [Tom Clancy's H.A.W.X](https://github.com/ibuhs/HAWXiOS) · [Tom Clancy's H.A.W.X 2](https://github.com/ibuhs/HAWX2iOS) · [X-Men Origins: Wolverine](https://github.com/ibuhs/WolverineiOS) · [X-Men: The Official Game](https://github.com/ibuhs/XMenOfficialGameiOS) |
| **Role-playing** | [Deus Ex: Human Revolution](https://github.com/ibuhs/DeusExHumanRevolutioniOS) · [Fable II](https://github.com/ibuhs/Fable2iOS) · [Fable III](https://github.com/ibuhs/Fable3iOS) · [Fallout 3](https://github.com/ibuhs/Fallout3iOS) · [Marvel: Ultimate Alliance](https://github.com/ibuhs/MarvelUltimateiOS) · Mass Effect 2 · [Mass Effect 3](https://github.com/ibuhs/MEffect3iOS) · [The Last Remnant](https://github.com/ibuhs/LastRemnantiOS) |
| **Racing** | [Forza Horizon 2](https://github.com/ibuhs/Horizon2iOS) · [GRID](https://github.com/ibuhs/RaceDriverGRIDiOS) · [GRID 2](https://github.com/ibuhs/GRID2iOS) · [GRID Autosport](https://github.com/ibuhs/GRIDAutosportiOS) · [Need for Speed Rivals](https://github.com/ibuhs/RivalsiOS) · [Need for Speed: Most Wanted](https://github.com/ibuhs/NFSMWiOS) · [Need for Speed: Most Wanted (2012)](https://github.com/ibuhs/NFSMostWanted2012iOS) · [Need for Speed: The Run](https://github.com/ibuhs/NFSRuniOS) |
| **Fighting** | [Injustice: Gods Among Us](https://github.com/ibuhs/InjusticeiOS) · [Marvel vs. Capcom 3](https://github.com/ibuhs/MVC3) · [Mortal Kombat](https://github.com/ibuhs/MKombatiOS) · [Naruto Shippuden: Ultimate Ninja Storm Revolution](https://github.com/ibuhs/NarutoStormRevolutioniOS) · [Tekken 6](https://github.com/ibuhs/TKNiOS) · [Ultra Street Fighter IV](https://github.com/ibuhs/UltraStreetFighter4iOS) |
| **Adventure** | [Harry Potter and the Half-Blood Prince](https://github.com/ibuhs/HPHBPiOS) · [Harry Potter and the Order of the Phoenix](https://github.com/ibuhs/HPOPiOS) · [LEGO Harry Potter: Years 1-4](https://github.com/ibuhs/LegoHarryPotter14iOS) · [LEGO Harry Potter: Years 5-7](https://github.com/ibuhs/LegoHarryPotter57iOS) · [Prince of Persia: The Forgotten Sands](https://github.com/ibuhs/POPTFSiOS) · [The Chronicles of Narnia: Prince Caspian](https://github.com/ibuhs/PrinceCaspianiOS) |

A link leads to the port's own repository, with its measured performance, known issues and the disc revision it needs. Games without a link have no public repository.

## More Xbox 360 ports as their own apps

These ports are not in Xenith's library. Each is an **app of its own**, made the same way as the ones above, with its own repository, build guide and list of what was tested.

| Game | On an iPhone Duo | State |
| --- | --- | --- |
| [**Halo 4**](https://github.com/ibuhs/Halo4iOS) | Not played there. About 30 FPS on a Mac | Unfinished: opening Infinity sometimes crashes |
| [**Halo: Reach**](https://github.com/ibuhs/HaloReachiOS) | 28.4 FPS on average after the menus on a hot phone | Unfinished: the picture breaks up in three later missions |
| [**Halo Wars**](https://github.com/ibuhs/HaloWarsiOS) | 29.1 to 30.0 FPS in menus and film, 29.2 as the first mission starts | Played for 89 seconds |
| [**The Lord of the Rings: Conquest**](https://github.com/ibuhs/LOTRConquestiOS) | 29.6 to 30 FPS | Played for 2 minutes |
| [**The Lord of the Rings: The Battle for Middle-earth II**](https://github.com/ibuhs/BattleForMiddleEarth2iOS) | 30 FPS as the first mission starts | Played for under 2 minutes |
| [**The Lord of the Rings: War in the North**](https://github.com/ibuhs/WarInTheNorthiOS) | 30 FPS, and 15.7 to 27.5 while new shaders are built | Played in Bree, the start of the story |
| [**Metal Gear Solid HD Collection**](https://github.com/ibuhs/MetalGearSolidHDiOS) | Never run there | Unfinished: the iPhone app was never built. The three games start on a Mac |
| [**Metal Gear Solid V: The Phantom Pain**](https://github.com/ibuhs/MetalGearSolid5iOS) | Not played there. 23 to 27 FPS on average on a busy Mac | Unfinished: played up to parts of Episode 1 on a Mac |
| [**Naruto Shippuden: Ultimate Ninja Storm 2**](https://github.com/ibuhs/NarutoStorm2iOS) | 29.9 FPS on average | Played for 4.5 minutes |
| [**Naruto Shippuden: Ultimate Ninja Storm 3 Full Burst**](https://github.com/ibuhs/NarutoStorm3iOS) | 29.8 FPS on average | Played for 4 minutes |

## Build a port without a Mac

No Mac? GitHub can build a port for you, from your phone's browser. You get an **unsigned IPA** of one game as an app of its own, made from your own disc, and sign it with SideStore, AltStore or Sideloadly.

| | What it is for |
| --- | --- |
| [**xbox360-ipa**](https://github.com/ibuhs/xbox360-ipa) | The builder for 75 of my ports. Its [phone guide](https://ibuhs.github.io/xbox360-ipa/) takes you through it: choose a game ([Halo 4](https://ibuhs.github.io/xbox360-ipa/#Halo4iOS), for example), take the files it needs out of your disc image in the browser, and let GitHub Actions build the app |
| [**ac3ios**](https://github.com/ibuhs/ac3ios) | The same for Assassin's Creed III alone, with [a guide of its own](https://ibuhs.github.io/xex-extractor/guide.html). It is also the template for adapting another port |

- **Keep your copy private.** The builder needs a few files from your disc, and everyone who can open the repository can download them. Never put them into a public one.
- A private build uses your GitHub account's macOS minutes, which can cost money: check your [Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions) first.
- The finished IPA is kept for three days, and the game still needs your disc image to play.
- The list says that a port's layout fits the builder, not that every one has been built and played. The guide's [compatibility notes](https://github.com/ibuhs/xbox360-ipa#compatibility) say which were.

This builds single games. Xenith with your ports inside is [built on a Mac](#build).

## Switch games as their own apps

These Nintendo Switch games run on [NX 18](https://github.com/kencalx/NX18), and each repository builds an **app of its own**. The same engine can also build a game [as a part of Xenith](switch/nx18/README.md). Every repository has the patches, the build tools, a step-by-step guide and a write-up of each fix. You bring your own game files.

| Game | On an iPhone Duo | Built-in cheats |
| --- | --- | --- |
| [**Assassin's Creed III Remastered**](https://github.com/ibuhs/AssassinsCreed3RemasterediOS) (with Liberation) | 59.1 FPS on average on a warm phone | None |
| [**Crysis 2 Remastered**](https://github.com/ibuhs/Crysis2RemasterediOS) | 59.5 FPS on average on a warm phone, 29.9 on a hot one | 4 |
| [**Crysis 3 Remastered**](https://github.com/ibuhs/Crysis3RemasterediOS) | 59.8 FPS on average on a cool to warm phone, 39.6 then 29.5 on a hot one | 6 |
| [**Crysis Remastered**](https://github.com/ibuhs/CrysisRemasterediOS) | 30.0 FPS on average on a hot phone | 13 |
| [**Cricket 24**](https://github.com/ibuhs/Cricket24iOS) | 29.9 FPS on average, the game's own rate | None |
| [**DOOM Eternal**](https://github.com/ibuhs/DoomEternaliOS) | 50 to 57 FPS on average on a warm phone, a steady 30 on a hot one | 29 |
| [**EA SPORTS FC 24**](https://github.com/ibuhs/FC24iOS) | 59.9 FPS on average on a cool phone | None |
| [**EA SPORTS FC 27**](https://github.com/ibuhs/FC27iOS) | 58.9 FPS on average on a slightly warm phone, 30.0 on a hot one | None |
| [**Hogwarts Legacy**](https://github.com/ibuhs/HogwartsiOS) | 54.7 FPS on average on a warm phone, 27.8 on a hot one | 27 |
| [**Hyrule Warriors: Age of Calamity**](https://github.com/ibuhs/AgeOfCalamityiOS) | 59 to 60 FPS for most of a short session on a cool phone | 126 |
| [**LEGO Harry Potter Collection**](https://github.com/ibuhs/LegoHarryPotterCollectioniOS) | 60 FPS on a cool phone | 2 |
| [**Mario Kart World**](https://github.com/ibuhs/MarioKartWorldiOS) (Switch 2) | 54.1 FPS on average on a warm phone, a steady 30 on a hot one | None |
| [**Need for Speed: Hot Pursuit Remastered**](https://github.com/ibuhs/HotPursuitRemasterediOS) | 59.9 FPS on average on a warm phone | None |
| [**Pokémon Pokopia**](https://github.com/ibuhs/PokopiaiOS) (Switch 2) | Played for 14 minutes on a warm phone. 59 to 60 FPS on a Mac | None |
| [**PRAGMATA**](https://github.com/ibuhs/PragmataiOS) (Switch 2) | **Untested and incomplete.** 49 to 52 FPS on average on a Mac, start of the game only | None |
| [**Stray**](https://github.com/ibuhs/StrayiOS) | 58.3 FPS on average on a warm phone, 29.6 on a hot one | 13 |
| [**Super Smash Bros. Ultimate**](https://github.com/ibuhs/SmashUltimateiOS) | 59.6 FPS on average on a warm phone | 25 |
| [**The Legend of Zelda: Breath of the Wild**](https://github.com/ibuhs/BreathOfTheWildiOS) | 59 to 60 FPS in play with 1.9.0, cool or warm | 157 |
| [**The Legend of Zelda: Tears of the Kingdom**](https://github.com/ibuhs/TearsOfTheKingdomiOS) | 58 to 60 FPS on a cool phone, a steady 30 on a hot one | 122 |
| [**The Witcher 3: Wild Hunt**](https://github.com/ibuhs/WildHuntiOS) (3.7, US release) | 59 to 60 FPS in a short session on a cool phone | 9 |
| [**The Witcher 3: Wild Hunt, Complete Edition**](https://github.com/ibuhs/Witcher3iOS) | 59.6 FPS on average on a cool to warm phone, a steady 30 on a hot one | 10 |
| [**Wolfenstein II: The New Colossus**](https://github.com/ibuhs/Wolfenstein2iOS) | 29.9 FPS on average on a warm phone, the game's own rate | 10 |

They need an iPhone 18 or later, or an iPhone Duo, on iOS 27.2 or later. To open one from Xenith, add it to the App Store tab with [**Add by Shortcut**](#app-store-games).

## Status

Xenith is **stable**. Single games and emulators still have limits, listed under [Known issues](#known-issues). What has been measured:

| Area | Result |
| --- | --- |
| Importing | 42 games taken over from their separate apps on one iPhone Duo. Nearly all came with their saves |
| Playing | Grand Theft Auto V on an iPhone Duo, opened, closed and turned upright during a 161-second session on a cool phone: 30.0 FPS in 12 of 14 measurements, 29.8 and 30.2 in the other two, longest frame 129 ms |
| Switching games | The Amazing Spider-Man, Grand Theft Auto V, Battlefield 4 and Batman: Arkham City each played on the iPhone Duo and returned to the library |
| Nintendo Switch | Ori and the Blind Forest on an iPhone Duo, 5.3 minutes on a slightly warm phone: 60.0 FPS in 58 of 62 measurements, none below 59.0. Cuphead, 2.8 minutes: 60.0 FPS in 24 of 30, with one pause of 2.7 seconds. Both returned to the library |
| Emulator | Darksiders on an iPhone Duo with the built-in emulator, in sessions of 16 seconds to 2.2 minutes, each returning to the library. In one session, The Amazing Spider-Man's disc was played with the emulator and then twice as the native port, and every game returned to the library |
| PlayStation 2 | Five discs imported on an iPhone Duo, each with its cover. Starting a game turned JIT on through the Xbox 360 emulator's pairing in about 2 seconds |
| Wii U | New Super Mario Bros. U on an iPhone Duo with EspressU, JIT turned on through the Xbox 360 emulator's pairing. An 8.5-minute session on a cool phone, with an 8BitDo controller: 59.9 FPS on average, 100 of 103 measurements at 59.5 or more, lowest 48.3. The touch controls were also used. Ending a game by installing a new build counts for EspressU as a failed run, and after two it keeps a game on one CPU core: in a 2-minute session after that, 51.1 FPS on average, lowest 24.5 |
| GameCube and Wii | New Super Mario Bros. Wii (Wii) and Super Smash Bros. Melee (GameCube) on an iPhone Duo with DolphiniOS, in sessions of 14 seconds to 1.5 minutes, each returning to the library. Title and menu screens at 59.3 to 60.0 FPS on Dolphin's own counter. JIT turned on through the Xbox 360 emulator's pairing; the debugger prepared the code region below 8 GB, 96 to 256 MB depending on the launch, in 66 to 144 ms per 64 MB piece |
| Classic consoles | 17 free homebrew games on 17 kinds of cartridge and disc, from the Atari 2600 to the Dreamcast, started and quit one after the other in one session inside LiveContainer, in the iPhone simulator on a Mac. Every one returned to the library |
| Size | The app with all 92 ports, the Switch games and the emulators is 12.4 GB, without discs: the ports take about 6 GB and the Switch games 3.7 GB. A disc image is 7.8 to 8.7 GB |

### Known issues

- Some memory stays in use after a game ends: 479 MB after a 93-second session of Grand Theft Auto V on an iPhone Duo.
- Battlefield 3 crashed once on macOS while loading its first mission. Three later starts were fine, and the cause is not yet diagnosed.
- Remote Play has no sound while the app is in the background.
- The linked folder and the Game Menu do not cover Nintendo Switch games, or games played with an emulator. Those have their own settings.
- NX 18 games leave memory in use after each start, about 40 to 460 MB depending on the game (measured on a Mac), until Xenith is closed.
- A frame limit slows down games that count time in pictures. Choose Off there.
- On a two-screen iPhone, EspressU's own external-display mode (the Wii U TV picture on the second screen) is off in Xenith, as its touch controls and Menu stayed on the other screen. It can be turned on again in EspressU's settings.
- On an iPhone Duo held sideways, the screen's safe area is 84 points wider on one side, and DolphiniOS's touch controls on that side stood that far in from the edge.
- Once, the GameCube and Wii emulator found no room below 8 GB for the JIT's code and the app ended. Xenith now takes one room there when it starts, which all emulators use in turn; without room it asks to restart it instead of starting the game.
- Archives with a password, `.rar` files made by RAR 2.x or older, and those in the newest format of RAR 7 (only used for dictionaries over 4 GB) are not unpacked; Xenith says so before copying one.
- One free Nintendo 64 homebrew game, Sblobber 64, closed the app in 2 of 18 starts in the simulator, by reading an invalid address in the emulator's translated code. Another did not in 18 starts. Two more, Vlak 64 and Driving Strikers 64, cannot run in this core; Xenith says so and returns to the library.
- PlayStation Vita: Need for Speed: Most Wanted draws glass, distant objects and tunnel shadows wrongly.

## How it works

```mermaid
flowchart LR
    L[Xenith library] -->|Play| G[libgame_gta-v.dylib<br/>one library per game]
    G -->|Quit to Library| L
    D[Your disc image] --> G
    G --> R[ReXGlue runtime<br/>kernel, files, audio, input]
    G --> M[Shared Metal driver]
    M --> P[iPhone GPU]
```

Every game is its own library inside the app, linked from the code its port has already compiled. Pressing Play loads that library and runs the game's entry point. Quitting returns from it.

- **One visible symbol per game.** Translated functions are named after their address, so different games share thousands of names. Each library exports only its entry point, or one game could end up running another's code.
- **A world of its own for each game.** Settings, saves, caches and shaders are kept apart, so a game behaves as it does in its separate app ([game-host/prefix.h](game-host/prefix.h)).
- **The ports stay untouched.** [tools/prepare.py](tools/prepare.py) copies their iOS sources and makes Xenith's few changes in the copies.
- **An emulator is a part of its own.** It is a framework that exports one class, with its own settings, folders and signal handlers, loaded when Xenith opens. Its source is copied and changed in the copy, as with the ports. More consoles can be added the same way: [emulators](emulators/README.md) shows how.

| Folder | Contents |
| --- | --- |
| [ios-app](ios-app) | The library, importer, storage, saves, Game Menu, controls and settings |
| [game-host](game-host) | What Xenith adds to each game: the way back, upright play, its own settings |
| [metal-driver](metal-driver) | The Metal driver the games share, with its renderer patches |
| [runtime-patches](runtime-patches) | Patches to Xenith's own copy of the ReXGlue runtime |
| [mac-app](mac-app) | A macOS host that runs several games in one process, for testing |
| [apps](apps) | Xbox Cloud Gaming, GeForce NOW, Amazon Luna and PlayStation Remote Play |
| [switch](switch) | Nintendo Switch: the part Xenith loads, and the tools that build games for it, [with NX2Apple's engine](switch/ports) or [with NX 18](switch/nx18) |
| [emulators](emulators) | Emulators as parts of Xenith: the interface, and each part with its source or the script that fetches it |
| [network](network) | Network drives: builds libsmb2 |
| [tools](tools) | Staging, disc artwork and tests |
| [games.json](games.json) | The list of games |

## Build

You do not need all 92 ports. **Xenith builds with the ones you have**, and one is enough to start.

No Mac? GitHub can [build a single port as an app of its own](#build-a-port-without-a-mac).

### What you need

- An Apple Silicon Mac with Xcode, CMake, Ninja and Python 3.9 or later
- An iPhone with iOS 26 and your own development signing
- At least one port from the list above, with a disc image of that game

### 1. Build a port

Clone Xenith and the port next to each other. The port's folder has to be named after the game's `id` in [games.json](games.json), for example `gta-v`:

```sh
mkdir recompilations && cd recompilations
git clone https://github.com/ibuhs/Xenith.git xenith
git clone https://github.com/ibuhs/GTAViOS.git gta-v
```

Then follow the port's README up to and including its iOS app, built in `local/build-ios`. This also gives you the ReXGlue SDK and the patched iOS runtime, which Xenith uses as well.

### 2. Build the Metal driver

Xenith's driver is the ports' driver with a few additions. It needs the same XeniOS build you made for the port.

```sh
cd xenith
export REXGLUE_SDK='/path/to/extracted/rexglue-sdk'
export REXGLUE_SOURCE="$PWD/../gta-v/local/rexglue-source"
XENIOS_SOURCE='/path/to/XeniOS' \
XENIOS_BUILD='/path/to/XeniOS/ios-release-build' \
  metal-driver/build-ios.sh
```

`REXGLUE_IOS_LIB_DIR` names the folder of the iOS runtime's libraries if they are not in `out/ios-arm64` of that source.

For renderer work, `REX_METAL_PASS_TIMES=1` makes the driver time and label every render pass ([pass_timer.h](metal-driver/pass_timer.h)); it does nothing otherwise.

A second renderer, [Xenalloy](https://github.com/ibuhs/Xenalloy), is optional. It is a newer XeniOS renderer as a driver of its own; build it with its `build.sh` and pass it in step 6 with `-DXENITH_XENALLOY_DRIVER=/path/to/librexgpu-xenos-xenalloy.dylib`. A game marked with `"secondRenderer": "xenalloy"` in `games.json`, so far X-Men Origins: Wolverine, then starts on it, and its settings have a **Renderer** choice between Xenalloy and Original. Without the library that game runs on the original renderer.

### 3. Build the streaming apps

This step is optional. Without it the library has no streaming tiles.

```sh
bash apps/playstation/Vendor/Chiaki/rebuild.sh
bash tools/build-apps.sh iphoneos local/build-apps/ios
```

The first line downloads and builds the Remote Play engine. It needs `protoc` and Python's `protobuf` module. Leave it out to build the cloud services alone.

### 4. Add Nintendo Switch

This step is optional too. Without it the library has no Switch games. It needs [XcodeGen](https://github.com/yonaskolb/XcodeGen) and Python's `fonttools` module.

```sh
bash switch/build.sh iphoneos local/switch/ios
```

It downloads NX2Apple at a fixed version, makes Xenith's changes in a copy and builds the part that runs the games. If `fonttools` is in another Python, name it with `FONT_PY=/path/to/python3`. The games come from your own files: [with NX2Apple's engine](switch/ports/README.md), or [with NX 18](switch/nx18/README.md).

### 5. Add the emulators

This step is optional as well. Without it the library has no emulated games. Their source is in this repository: [X360iOS](emulators/xbox360/X360iOS), our build of XeniOS, [ARMSX2](emulators/ps2/ARMSX2), [EspressU](emulators/wiiu/EspressU), [DolphiniOS](emulators/wii/DolphiniOS), [PPSSPP](emulators/psp/PPSSPP) and [MeloNX](emulators/switch/MeloNX). Each copy's `UPSTREAM.txt` says which commit it is.

```sh
bash emulators/xbox360/build.sh
bash emulators/ps2/build.sh
bash emulators/wiiu/build.sh
bash emulators/wii/build.sh
bash emulators/psp/build.sh
bash emulators/switch/build.sh
bash emulators/xbox/build.sh iphoneos   # fetches its source; after the GameCube and Wii part, whose MoltenVK it uses
bash emulators/vita/build.sh            # PlayStation Vita; fetches its source
bash emulators/retro/fetch.sh           # the classic consoles: fetches their cores (after the PlayStation 2 part)
bash emulators/retro/build.sh iphoneos local/emulators/ios
```

Each copies its emulator's source to `local/emulators`, makes Xenith's changes there and builds the part. They need Xcode with its Metal toolchain, CMake, Ninja and Python 3, the PlayStation 2 part also [Rust](https://rustup.rs), and the Wii U part XcodeGen, pkg-config, autoconf, automake and libtool. The GameCube and Wii part needs only Xcode, CMake and Ninja; Xcode fetches two small Swift packages for it (AltKit and a collection layout). The PSP part needs Xcode, CMake and Ninja, the Switch part Xcode and the [.NET 10 SDK](https://dotnet.microsoft.com), whose NuGet restore fetches the C# libraries MeloNX uses. The first build of each fetches a few things the emulators' own builds fetch: X360iOS's script downloads `slangc` from Slang's releases, ARMSX2's build clones librashader and its Rust crates, and EspressU's fetches vcpkg and builds the libraries its core links (Boost, SDL, OpenSSL, curl and others). The Xbox 360 part also builds its host shader compiler from the same source the first time. Expect the first builds to take a long time.

The classic consoles' part is Xenith's own code around libretro cores. The cores are not in this repository (MAME alone would double its size), but nothing has to be collected by hand: `fetch.sh` downloads all of them at fixed versions and checks them. [Its guide](emulators/README.md#the-small-consoles-part) says what goes where, and [SOURCES.md](emulators/retro/SOURCES.md) where each core comes from.

The Xbox 360 part's JIT setup, which the other emulator parts use too, brings two app extensions, `org.xenith.ios.Tunnel` (a packet tunnel) and `org.xenith.ios.JITHelper`. Signing them needs App IDs of their own. The app then needs the extended virtual addressing, increased memory limit, increased debugging memory limit and Network Extension entitlements.

### 6. Build Xenith

```sh
bash network/build.sh iphoneos   # libsmb2, for network drives
python3 tools/prepare.py
cmake -S ios-app -B local/build-ios -G Ninja \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 \
  -DCMAKE_BUILD_TYPE=Release \
  -DREXGLUE_SDK="$REXGLUE_SDK" -DREXGLUE_IOS_SOURCE="$REXGLUE_SOURCE" \
  -DXENITH_METAL_DRIVER="$PWD/local/xenios-gpu/ios/librexgpu-xenos-metal.dylib"
cmake --build local/build-ios --parallel 8
bash tools/build-widget.sh iphoneos local/build-ios/xenith.app   # optional: the widgets, before signing
```

Xenith can link its own copy of the runtime libraries with the patches in [runtime-patches](runtime-patches/README.md) (GTA V's sound decoder speed-up needs 0018): build them as that page says and add `-DREXGLUE_IOS_LIB_DIR=<folder with the libraries>` to the `cmake` line.

`prepare.py` lists the games it found and the ones it left out. It looks for the ports next to this folder, then in the folders listed in `XENITH_PORTS_DIRS` (separated by `:`), which it only reads. Run it again after adding or rebuilding a port.

For a **PC** tab with apps of your own that are not in the App Store (your own ports, for example), list them in `local/pc-apps.json`, one entry each: `id`, `title`, `year`, `launch` (the bundle ID) and optionally `cover` and `backdrop`, file names in `local/pc-art`. An entry with `"console": "switch"` or `"switch2"` shows in that tab instead, for a Switch port built as an app of its own, and `"native": true` gives its tile the Native ribbon. That list stays out of git and out of the IPAs. A long press on such a tile, or the minus button on its page, takes it off the library; Settings → Library → Removed Apps brings them back.

For an app icon, put an asset catalog with an `AppIcon.appiconset` at `local/AppIcon.xcassets`. The library also shows it in its top corner. `tools/app_icons.swift` draws the other icons Settings offers from it. The streaming tiles take theirs from `local/app-icons/xbox.png`, `geforce.png`, `luna.png` and `playstation.png`, or get a plain symbol.

### 7. Install and play

1. Sign `local/build-ios/xenith.app`, including the libraries and frameworks in `Frameworks` and, with the emulator, the extensions in `PlugIns` and `Extensions`, with your development identity and install it. The bundle ID is `org.xenith.ios`.
2. Open Xenith, tap **+** and pick your disc image.
3. Press **Play**. The gear button in a game opens its settings, with **Quit to Library** at the end.

Everything generated lands in `local/`, which git ignores. The finished app contains compiled game code, so keep it to yourself.

### An app with only the emulators

```sh
bash emulators/vita/build.sh --free local/emulators/vita-free   # PlayStation Vita without the library that has no license
bash tools/build-edition.sh xenith   # 31 systems, GPL-3.0
bash tools/build-edition.sh wiiu     # Wii U, Xbox 360 and the four non-commercial cores
bash tools/build-edition.sh xbox     # Xbox and Xbox 360, GPL-2.0
```

These build an app without any port, Switch game or disc art, from the emulator parts and streaming apps of steps 5 and 3, and pack it as an IPA in `local/editions`: the ones in [Releases](https://github.com/ibuhs/Xenith/releases). They are signed ad hoc, only so that sideloading tools see which entitlements the app asks for. The bundle IDs are `org.xenith.app`, `org.xenith.wiiu` and `org.xenith.xbox`, and each uses three App IDs (the app, the VPN and the JIT helper).

The script leaves out the ports' runtime (`-DXENITH_EMULATORS_ONLY=ON`), which lets the app run inside LiveContainer, and the parts and cores whose licenses do not allow them there. `MELONX_FRAMEWORKS` names a folder with MeloNX's core and libraries when they are not among the parts.

## Contribute

**Xenith is a big library and a small project, and help is very welcome.** You do not have to write code.

| If you… | You can… |
| --- | --- |
| 🎮 **play games** | Report how a game runs on your iPhone, and how far you got |
| 🐛 **find a bug** | Open an issue with the steps and the log |
| 💻 **write Objective-C++ or C++** | Improve the library, the importer or the upright layout |
| 🔺 **know Metal or the Xbox 360** | Fix rendering faults and speed up the driver |
| 🕹️ **want another game in here** | Port it and add it to the list |
| 🎨 **care about design** | Suggest better touch layouts for a game |

[CONTRIBUTING.md](CONTRIBUTING.md) has the details, including good first tasks. For questions, or to show what you are working on, come to [Discord](https://discord.gg/Y5zKSrMETU).

Please follow the [code of conduct](CODE_OF_CONDUCT.md), and report security problems [privately](SECURITY.md).

If you like the project, a ⭐ helps others find it.

## Credits

- [nxnative](https://github.com/seedds/nxnative), [NX2Apple](https://github.com/LNPANDY/NX2Apple) and [d2r-mobile](https://github.com/jhaizhou-ops/d2r-mobile), which run the Nintendo Switch games
- [NX 18](https://github.com/kencalx/NX18) by kencalx and contributors, the engine of the Switch 2 games and of many Switch games
- [ReXGlue](https://github.com/rexglue/rexglue-sdk), the recompiler and runtime every port is built on
- [XeniOS](https://github.com/xenios-jp/XeniOS) and [Xenia](https://xenia.jp), whose renderer draws the games and whose emulator plays the emulated Xbox 360 games
- [ARMSX2](https://github.com/ARMSX2/ARMSX2) and [PCSX2](https://pcsx2.net), the PlayStation 2 emulator
- EspressU (https://espressu.dev), the Wii U emulator, with its Crema touch controls, built on [Cemu](https://cemu.info) and first based on MuffinEMU. Its source, as used here: [emulators/wiiu/EspressU](emulators/wiiu/EspressU)
- [Dolphin](https://dolphin-emu.org) and [DolphiniOS](https://github.com/OatmealDome/dolphin-ios) by OatmealDome, in the [fork by bward-dev1](https://github.com/bward-dev1/dolphin-ios-revamped), the GameCube and Wii emulator
- [xemu](https://xemu.app) and [QEMU](https://www.qemu.org), in the iPhone version of DukeX, the Xbox emulator
- [libretro](https://www.libretro.com) and the authors of the [cores for the classic consoles](emulators/retro/SOURCES.md), and [Manic EMU](https://github.com/Manic-EMU/ManicEMU), for the iOS builds of most of them and its shaders, palettes and icons
- [Homebrew Hub](https://hh.gbdev.io) and the makers of the free games in the Store, each named on its game's page
- [RetroAchievements](https://retroachievements.org) and [rcheevos](https://github.com/RetroAchievements/rcheevos), and [librashader](https://github.com/SnowflakePowered/librashader) for the shaders
- [Hinoki](https://github.com/oledz-i/Hinoki) and [Vita3K](https://vita3k.org), the PlayStation Vita emulator
- [LiveContainer](https://github.com/LiveContainer/LiveContainer) and [StikDebug](https://github.com/StephenDev0/StikDebug), which Xenith works with
- [PPSSPP](https://www.ppsspp.org) by Henrik Rydgård and contributors, the PSP emulator
- [MeloNX](https://starforgejo.dev/projects/MeloNX) by Stossy11 and contributors, built on [Ryujinx](https://github.com/Ryujinx/Ryujinx), the Switch emulator
- [LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) by the SideStore Team, Stossy11 and Magesh K, [StikJIT](https://github.com/StephenDev0/StikDebug) and [idevice](https://github.com/jkcoxson/idevice), which turn on JIT on the phone, with pairing code from [Lintra](https://github.com/ibuhs/Lintra)
- [Pylux](https://github.com/ForWard-Technologies-LLC/Pylux) and Chiaki, the engine behind Remote Play
- [SDL](https://www.libsdl.org), for windows and input

## License

Xenith's own code is under the [Mozilla Public License 2.0](LICENSE). You may use, change and share it, also inside a larger app under other terms; whoever passes on an app made with Xenith's files, changed or not, has to offer the source of those files under the same license.

> This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

That covers every file here that does not come from another project. These parts keep their own licenses, described below:

- the emulators' source in `emulators/<console>/<name>`, and in `emulators/retro` the folders `libchdr`, `rcheevos`, `vulkan` and `licenses` and the headers of libretro and librashader
- `emulators/retro/scummvm`, a change to ScummVM, under the GPL-3.0-or-later, and `emulators/xbox/core`, which is linked into xemu and QEMU, under the GPL-2.0
- `apps/playstation`, under the AGPL-3.0
- `metal-driver`, which is made from XeniOS and Xenia's code, and the patches in `runtime-patches`, `switch/ports/patches`, `switch/nx18/patches` and `metal-driver/patches`: each has the license of the project it belongs to or changes
- the console photographs in `ios-app/consoles` and the texts in `third-party`
- any file that names another license itself

An app built from all this also has to follow the licenses of the parts in it. The license does not cover the name Xenith or its icon: please give an app of your own a name and an icon of its own.

The pictures of consoles come from Wikimedia Commons, most of them by Evan-Amos; [credits.json](ios-app/consoles/credits.json) names the photographer, license and page of each.

Settings → **Licenses and Credits** in the app lists every project Xenith is built from, with its license in full.

The Metal driver is built from XeniOS and Xenia sources, and its stand-in headers mirror theirs; their [license notice](third-party/XeniOS-LICENSE) is included, as is [ReXGlue's](third-party/ReXGlue-LICENSE). Xenalloy is based on XeniOS too and has the same license, with [a notice of its own](third-party/Xenalloy-LICENSE).

The reader for `.rar` archives in `ios-app/unpack` is made from libretro-common's, under the MIT License, parts of which follow libarchive, under the BSD license ([both notices](third-party/RAR-reader-LICENSE)). It has no code from unRAR.

The Nintendo Switch part is built from NX2Apple and nxnative, which are under the [MIT License](third-party/NX2Apple-LICENSE).

The Xbox 360 emulator part is built from XeniOS and Xenia under the BSD license, and from the libraries its own acknowledgements list. Its JIT setup uses LocalDevVPN, StikJIT under the MPL-2.0 and idevice under the MIT License, with pairing code adapted from Lintra under the GPL-2.0. Anyone who passes on an app that contains the part has to follow those licenses. Its source in [emulators/xbox360/X360iOS](emulators/xbox360/X360iOS) keeps its own [license](emulators/xbox360/X360iOS/LICENSE) and the licenses of its third-party code.

The PlayStation 2 emulator part is built from ARMSX2 and PCSX2, which are under the [GPL-3.0](emulators/ps2/ARMSX2/COPYING.GPLv3), and from the libraries it links, whose licenses Settings → Licenses and Credits lists. Its source in [emulators/ps2/ARMSX2](emulators/ps2/ARMSX2) stays under those licenses. Anyone who passes on an app that contains the part has to follow the GPL-3.0, which covers the whole app.

The Wii U emulator part is built from EspressU and Cemu. EspressU's own files are under the [EspressU Licence](emulators/wiiu/EspressU/LICENSES/EspressU-Licence.txt), its touch controls under the [Crema Licence](emulators/wiiu/EspressU/src/ios/App/Crema/LICENSE.txt), and the files from Cemu and MuffinEMU under the [MPL-2.0](emulators/wiiu/EspressU/LICENSE.txt); the libraries its core links keep their own licenses. Its source in [emulators/wiiu/EspressU](emulators/wiiu/EspressU) stays under those licenses, and every file Xenith's build changes says so below its header. The EspressU and Crema Licences allow non-commercial use only, ask that an app containing EspressU is published with its complete source under an open license, and ask for the credits "EspressU (https://espressu.dev)" and "Crema touch controls by EspressU (https://espressu.dev)" in the app, the README and the release notes, and for the lines "This product includes work by EspressU (https://espressu.dev)." and "This product includes Crema by EspressU (https://espressu.dev)." wherever the app's features are advertised. They do not allow those files to be relicensed, so they cannot come under the GPL-3.0: an app that contains both the Wii U part and the PlayStation 2 part cannot be passed on under both licenses. Build only one of the two into an app you give to others.

The GameCube and Wii emulator part is built from Dolphin and DolphiniOS, which are under the [GPL-2.0-or-later](emulators/wii/DolphiniOS/LICENSES/GPL-2.0-or-later.txt), with some of Dolphin's own files under the BSD-3-Clause, MIT and CC0-1.0 licenses in the [same folder](emulators/wii/DolphiniOS/LICENSES), and from the libraries Dolphin links ([listed with their licenses](emulators/wii/DolphiniOS/Externals/licenses.md)) and MoltenVK under the Apache-2.0. Its source in [emulators/wii/DolphiniOS](emulators/wii/DolphiniOS) stays under those licenses, and every file Xenith's build changes says so, with the date, as the GPL asks. Anyone who passes on an app that contains the part has to follow the GPL, which covers the whole app. It goes together with the PlayStation 2 part, with the whole app under the GPL-3.0, but, like that part, not with the Wii U part.

The PSP emulator part is built from PPSSPP, which is under the [GPL-2.0-or-later](emulators/psp/PPSSPP/LICENSE.TXT), and from the libraries in its `ext` folder that the part links, which keep their own licenses (FFmpeg's LGPL-2.1 among them). Its source in [emulators/psp/PPSSPP](emulators/psp/PPSSPP) stays under those licenses, and every file Xenith's build changes says so, with the date. As for the GameCube and Wii part, the GPL covers the whole app: it goes with the PlayStation 2 part but not with the Wii U part.

The Switch emulator part is built from MeloNX and Ryujinx. Ryujinx's code is under the [MIT License](emulators/switch/MeloNX/LICENSE.txt); MeloNX's README says MeloNX is under the GPL-3.0. Its libraries are listed with their licenses in [THIRDPARTY.md](emulators/switch/MeloNX/distribution/legal/THIRDPARTY.md). Its source in [emulators/switch/MeloNX](emulators/switch/MeloNX) stays under those licenses, and every file Xenith's build changes says so, with the date. Taken as the GPL-3.0, it covers the whole app: it goes with the PlayStation 2 part but not with the Wii U part.

The classic consoles' part is Xenith's own code around libretro cores, which keep their own licenses: [SOURCES.md](emulators/retro/SOURCES.md) lists each with its source, and [licenses](emulators/retro/licenses) has the texts. Its shaders, palettes and icons are Manic EMU's, under the AGPL-3.0. Most cores are under the GPL, so it goes with the PlayStation 2 part but not with the Wii U part. Snes9x, Bismuth, FinalBurn Neo and PicoDrive forbid commercial use: they are in the Wii U IPA, not in the one under the GPL.

The original Xbox part (xemu and QEMU, GPL-2.0) and the PlayStation Vita part (Vita3K, GPL-2.0) are fetched by their build scripts. xemu has an IPA of its own, as QEMU is under version 2 of the GPL only; its source is attached to the same release. The PlayStation Vita part is in the main IPA without psvpfstools, which states no license.

PlayStation Remote Play in [apps/playstation](apps/playstation) is built on Pylux and Chiaki and is licensed under the [AGPL-3.0 with an OpenSSL exception](apps/playstation/Vendor/Chiaki/AGPL-3.0-only-OpenSSL.txt). Anyone who passes on an app that contains it has to follow that license. The engine's own dependencies have their licenses in [Vendor/Chiaki/Licenses](apps/playstation/Vendor/Chiaki/Licenses).

All games, names, logos and artwork are the property of their respective owners. This project is not affiliated with or endorsed by them or by Microsoft, Sony or Nintendo. Neither this repository nor its release files contain game art: the screenshots show games with plain covers drawn for them, or free homebrew, a build takes its covers from the builder's own discs, and the emulators fetch theirs from the sources named above. It ships none of the games' code and requires games you own.
