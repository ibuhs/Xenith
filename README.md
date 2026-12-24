<div align="center">

# Xenith

**One iPhone library for your own games: native Xbox 360 ports, Nintendo Switch games, built-in emulators and console streaming.**

![Platform](https://img.shields.io/badge/platform-iOS%2026-black)
![Native ports](https://img.shields.io/badge/native%20Xbox%20360%20ports-75-107C10)
![Consoles](https://img.shields.io/badge/consoles-Xbox%20360%20%C2%B7%20Switch%20%C2%B7%20PS2%20%C2%B7%20PSP%20%C2%B7%20GameCube%20%C2%B7%20Wii%20%C2%B7%20Wii%20U-blue)
![Graphics](https://img.shields.io/badge/graphics-Metal-orange)
![Status](https://img.shields.io/badge/status-experimental-yellow)
[![Contributions welcome](https://img.shields.io/badge/contributions-welcome-8BE836)](CONTRIBUTING.md)
[![Check](https://github.com/ibuhs/Xenith/actions/workflows/check.yml/badge.svg)](https://github.com/ibuhs/Xenith/actions/workflows/check.yml)
[![Discord](https://img.shields.io/badge/Discord-join-5865F2?logo=discord&logoColor=white)](https://discord.gg/Y5zKSrMETU)

<img src="docs/library-duo.webp" alt="The All tab of the Xenith library on an open iPhone Duo, with Grand Theft Auto V selected, next to the Remote Play and Xbox Cloud Gaming tiles and native and emulated games, all shown as title cards" width="900">

[Download](#download-emulators-only) · [Features](#features) · [Switch](#nintendo-switch) · [NX 18 ports](#switch-games-as-their-own-apps) · [Emulators](#emulated-games) · [Games](#games) · [More Xbox 360 ports](#more-xbox-360-ports-as-their-own-apps) · [Build](#build) · [Contribute](#contribute) · [Discord](https://discord.gg/Y5zKSrMETU)

</div>

Xenith is one app for playing the games you own on an iPhone, whichever console they came from. Pick a game, import your own disc image, press Play. When you are done, **Quit to Library** takes you back to choose the next one. Every game sits in the same library, with a tab for each console.

- **Native Xbox 360 ports.** The 75 games of my [native iOS ports](https://github.com/ibuhs/NativeiOSPorts), each a static recompilation: its PowerPC code was translated to C++ ahead of time with [ReXGlue](https://github.com/rexglue/rexglue-sdk) and compiled for the phone, so no CPU is emulated. Graphics go straight to Metal through the [XeniOS](https://github.com/xenios-jp/XeniOS) renderer.
- **Nintendo Switch games**, built by you from your own files. Switch code already is ARM64, so it runs directly on the phone.
- **Emulators** for games without a port: [XeniOS](https://github.com/xenios-jp/XeniOS) for Xbox 360, [ARMSX2](https://github.com/ARMSX2/ARMSX2) for PlayStation 2, [EspressU](https://espressu.dev) for Wii U, [DolphiniOS](https://github.com/bward-dev1/dolphin-ios-revamped) for GameCube and Wii, [PPSSPP](https://github.com/hrydgard/ppsspp) for PSP, libretro cores for NES, SNES, Game Boy, Game Boy Color, Game Boy Advance, Nintendo DS, Nintendo 3DS, PlayStation, Mega Drive, Master System, Game Gear, PC Engine and arcade games, and [MeloNX](https://starforgejo.dev/projects/MeloNX) for Switch games you dumped. They share one JIT setup on the phone, and a ribbon on each cover says **Native** or **Emulated**. The source of the emulators is in this repository, except for the libretro cores.
- **Streaming**: Xbox Cloud Gaming, GeForce NOW and Amazon Luna, and PlayStation Remote Play from your own PS4 or PS5.
- **Your other games**: games and apps installed from the App Store get a tile of their own and open from Xenith.

This product includes work by EspressU (https://espressu.dev). This product includes Crema by EspressU (https://espressu.dev).

> [!IMPORTANT]
> This repository holds the launcher's source code. It contains no games, no game code and no console keys. You build the full app yourself and bring games you own.

## Download: emulators only

> [!WARNING]
> **The IPAs in [Releases](https://github.com/ibuhs/Xenith/releases) are JUST THE EMULATORS.**
> They contain **no native Xbox 360 ports, no Nintendo Switch games and no games of any kind**, and no BIOS, keys or firmware.
> The 70 native ports and the Switch games are **never** offered as a download: they are built from your own discs and game files, only by building Xenith yourself ([Build](#build)).

| IPA | What is inside | License |
| --- | --- | --- |
| `Xenith-Emulators-Only.ipa` | Emulators only: XeniOS (Xbox 360), ARMSX2 (PlayStation 2), DolphiniOS (GameCube and Wii), PPSSPP (PSP), MeloNX (Switch), plus Xbox Cloud Gaming, GeForce NOW, Amazon Luna and PlayStation Remote Play | GPL-3.0 as a whole |
| `Xenith-WiiU-Emulators-Only.ipa` | Emulators only: XeniOS (Xbox 360), EspressU (Wii U), plus Xbox Cloud Gaming, GeForce NOW and Amazon Luna | Non-commercial, under the EspressU Licence |

Install with a sideloading tool such as Sideloadly, AltStore or SideStore. iOS 26 or newer. Bring your own games, and the BIOS, keys and firmware the emulators need, dumped from your own consoles.

## Features

<table>
<tr>
<td width="300"><img src="docs/library-iphone.webp" alt="The library on an upright iPhone 16 Pro, with games shown as title cards" width="280"></td>
<td>

**A library that looks like one**<br>
Full-screen art from the game's own disc, upright or on its side, by touch or with a controller.

**Import your discs**<br>
Pick an `.iso` and Xenith works out which game it is, checks the revision and puts it in place. It also takes the install files from games that came on two discs.

**One linked folder**<br>
Keep your images in one folder, also on a USB drive. Xenith finds every game in it and plays from there without copying.

**Find your next game**<br>
Search, favourites, filters, and sorting by recent, A–Z or most played. A long press on a cover opens its page or deletes the game. Any game's cover can be replaced with a picture from Photos (the photo button on its page); a game without a cover shows its title. A collection you make is a tab of its own next to the consoles; hold the tab to rename or delete it. Home Screen shortcuts, Spotlight and Siri open a game directly.

**See how you play**<br>
Play time counts only while the game is on screen. Statistics show your week, your streak and your year, and a game's page keeps the frame rate, heat and memory of its past sessions.

**Look after your saves**<br>
Export the saves of all games, whichever console they came from, to one `.zip` and restore them from it. Xenith also keeps earlier copies of its own, and can sync saves between devices through a folder in iCloud Drive or another cloud. The storage page shows what each game takes.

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
- **Achievements** with their pictures and points on each native Xbox 360 game's page, once the game has been started.
- **Upright play on iPhone Duo**, with the picture in the upper half and the gamepad in the lower half.
- **Live figures** for frame rate, CPU, GPU, memory and heat. They can be turned off.
- **Fit or Fill** for the picture, and **Zoom** when playing upright.
- **Shaders prepared before you play** in most games, so what has been recorded does not pause the game later.
- **Settings for every game at once**, or for one game in its own panel.
- **If a game crashes**, Xenith names it the next time it opens and offers to share the log.

### Streaming

More tiles sit next to the games, under their own tabs: the cloud services under **Cloud Gaming**, PlayStation under **Remote Play**.

- **Xbox Game Pass** opens Xbox Cloud Gaming. A tab on the left edge, or LB + RB + Menu held on a controller, takes you back to the library.
- **GeForce NOW** opens NVIDIA's cloud gaming service, which streams games you own on PC stores such as Steam and Epic Games. The way back to the library is the same as for Xbox.
- **Amazon Luna** opens Amazon's cloud gaming service, with the same way back.
- **Picture**: the services send a 16:9 picture, which leaves black bars on a taller screen. **Fit** shows all of it, **Fill** stretches it over the whole screen and **Zoom** keeps its shape and cuts off its edges. Choose in Settings → Cloud Gaming, or during play with the button under the opened Library tab.
- **PlayStation Remote Play** streams from your own PS4 or PS5, at home or over the internet, with touch controls or a controller. Pair the console once with the code it shows. The streaming engine is [Pylux](https://github.com/ForWard-Technologies-LLC/Pylux), based on Chiaki. This tile needs iOS 27.

You sign in with your own accounts. Xbox Cloud Gaming needs a subscription that includes it, GeForce NOW an NVIDIA account, Amazon Luna an Amazon account.

### App Store games

The **App Store** tab holds games and apps you installed from the App Store, such as Assassin's Creed Mirage, Resident Evil or Death Stranding. iOS does not let an app see what else is installed, so you add them yourself:

1. Tap the **+** tile. A page lists well-known console and PC games on the App Store, and finds any other app as you type its name.
2. Tap the ones you have. Each gets a tile with its App Store icon. Tap again to take one off; **Done** closes the page.
3. **Open** on a tile starts the app.

An app that is not in the App Store can be added with **Add by Shortcut**: make a shortcut in the Shortcuts app whose only action is Open App, then give its name. Holding a tile, or the minus button on its page, removes it from Xenith; the app itself stays on the phone. The icons come from Apple's public App Store listings when you add a game, so this repository holds none.

### Nintendo Switch

<div align="center">
<img src="docs/library-switch.webp" alt="The Switch tab of the Xenith library on an open iPhone Duo, with Metroid Dread selected" width="900">
</div>

Xenith also runs Nintendo Switch games that you build yourself from your own files. They sit in the same library, with a tab for each console, and have their own settings, saves, touch controls and cheats.

A Switch game already is ARM64 code, so it runs directly on the phone. The engine is [nxnative](https://github.com/seedds/nxnative) with the changes of [NX2Apple](https://github.com/LNPANDY/NX2Apple) and a few of our own. [switch/ports](switch/ports/README.md) explains how to build a game. **Remove Game Data** on a game's page frees its data and compiled shaders and keeps its saves, cheats and settings.

Twenty-one more Switch games are ready to build as apps of their own: [Switch games as their own apps](#switch-games-as-their-own-apps).

Switch games you dumped yourself can also be played with the MeloNX emulator, below; they sit in the same tab with the **Emulated** ribbon.

### Emulated games

<div align="center">
<img src="docs/library-ps2.webp" alt="The PlayStation 2 tab of the Xenith library on an open iPhone Duo, with God of War selected" width="900">
<br><br>
<img src="docs/library-wiiu.webp" alt="The Wii U tab of the Xenith library on an open iPhone Duo, with New Super Mario Bros. U selected" width="900">
</div>

Import a disc with **+** like any other: Xenith looks inside the file and hands it to the emulator it belongs to. An Xbox 360 disc goes to XeniOS, a PlayStation 2 disc to ARMSX2, a Wii U game to EspressU, a GameCube or Wii disc to DolphiniOS, a PSP game to PPSSPP, a Switch game to MeloNX.

- **JIT on the phone itself, set up once for all of them.** Pair in XeniOS's settings (Developer Connection): with iOS 27 through Developer Mode on the phone, with iOS 26 from a pairing record. After that, Xenith turns JIT on through its built-in VPN each time an emulated game starts, for any of the emulators. The debugger can only prepare memory below 8 GB, so Xenith reserves one room there as it starts, and the emulators take turns in it: any of them, in any order, in one session.
- **All of each emulator's settings**, under Settings → XeniOS Settings, ARMSX2 Settings, EspressU Settings, DolphiniOS Settings, PPSSPP Settings and MeloNX Settings, and for each game on its page.
- **Delete Game** on a game's page, or in the menu a long press on its cover opens, deletes the game's file and cover. Saves and settings stay.

The Xbox 360 emulator XeniOS also brings conversion to ZAR, profiles, patches, downloadable content and touch controls. A disc of one of the ports can be played with it too, from the game's page; it is read where it is, never changed or copied.

The PlayStation 2 emulator ARMSX2 needs a BIOS dumped from your own PlayStation 2. Import it with **+** as well: Xenith recognises the file and puts it in ARMSX2's BIOS folder. Covers come from the [ps2-covers](https://github.com/xlenore/ps2-covers) collection, as in ARMSX2's own app.

The Wii U emulator EspressU takes `.wua`, `.wud`, `.wux`, `.iso`, `.rpx`, `.wuhb` and `.elf` files and extracted game folders. It brings its touch controls (Crema touch controls by EspressU (https://espressu.dev)), per-game settings and its in-game menu: **Menu → Quit game** returns to the library. Behind a Wii U game's title, the library shows the game's own TV picture from its files.

The GameCube and Wii emulator DolphiniOS takes disc images (`.iso`, `.gcm`, `.rvz`, `.wia`, `.gcz`, `.ciso`, `.wbfs`, `.nfs`, `.tgc`), `.wad` channels and `.dol` and `.elf` programs, and its games appear under GameCube and Wii tabs. It brings its touch controls for the Wii Remote, the Wii Remote held sideways, the Classic Controller and the GameCube controller. When a controller is connected, Xenith maps it to the first player and hides the touch controls; without one, the touch controls come back. It also brings DolphiniOS's per-game settings and its in-game bar: pull down from the top, **Stop** returns to the library. Held upright, the picture is in the upper half and the controls below it. Sound plays with the silent switch on, as in the rest of Xenith; DolphiniOS's Sound settings can change that. Covers come from GameTDB, as in DolphiniOS's own app.

The PSP emulator PPSSPP takes `.iso`, `.cso` and `.pbp` files. The title comes from the game itself, the art behind it is the game's own background picture, and covers come from the libretro thumbnail collection. PPSSPP's pause menu has **Exit to menu**, which returns to the library.

NES, SNES, Game Boy, Game Boy Color and Game Boy Advance games need no JIT. Import `.nes`, `.sfc`, `.smc`, `.gb`, `.gbc` or `.gba` files, a `.zip` with them, or a whole folder; each console gets its own tab. The menu button, or LB + RB + Menu held on a controller, has save states with pictures, fast forward, slow motion, rewind, shaders, color palettes, cheats, a choice of emulator cores with all their settings, extra touch buttons, controller mapping, RetroAchievements, netplay in the same Wi-Fi network (NES and SNES) and **Quit**. Settings hold for a console or for one game only. The controls are Xenith's own, or a skin: `.manicskin` and `.deltaskin` files can be imported. A game's own saves are kept as `.srm` files and are part of Xenith's save backups.

Nintendo DS (`.nds`, also in a `.zip`) and Nintendo 3DS (`.3ds`, `.cci`, `.cxi`, `.3dsx` and Azahar's compressed forms; decrypted games only) have the same menu, and play with JIT. The lower screen is touched on the phone's; **Screens** places the two one above the other, side by side, or shows one alone, and **Swap Screens** exchanges them. No system files are needed; your own console's can be added under **System Files**.

PlayStation, Mega Drive (`.md`, `.gen`, `.smd`, `.bin`), Master System (`.sms`), Game Gear (`.gg`), PC Engine (`.pce`, `.sgx`) and arcade games have the same menu too, and need no JIT.

- **Discs** (PlayStation and PC Engine CD) come as `.chd`, as `.cue` or `.ccd` with their other files, or as `.pbp` for the PlayStation. Choose all files of a disc together, their folder, or a `.zip`. Discs of one game whose names end in `(Disc 1)`, `(Disc 2)` become one game, and **Change Disc** in the menu puts the next one in.
- **PlayStation** games start without a system file; a few need the one of your own console, and so does the second core, Beetle PSX, which draws at a higher resolution. **Analog Sticks** in the menu, or the skin's own button, plugs in the controller with sticks. PC Engine CD games need your console's System Card, `syscard3.pce`. System files are imported like games.
- **Arcade** sets keep the name they have (`mslug.zip`, also `.7z`). Files a set shares with others, such as `neogeo.zip`, are imported the same way and are not shown as games. When a set lacks something, Xenith names it. FinalBurn Neo plays the sets it knows and MAME the others.

The Switch emulator MeloNX takes `.nsp`, `.xci` and `.nro` files. It needs the keys and firmware of your own Switch: the Switch tab shows an **Import Keys** and an **Import Firmware** tile until both are in place, and takes `prod.keys` and `title.keys` or the `.zip` they came in, and the firmware as a `.zip`. New keys or firmware can be imported later from MeloNX Settings. During a game, a tab halfway down the left edge, or LB + RB + Menu held on a controller, takes you back to the library.

Starting and closing a game shows Xenith's own screen, with the game's art and a Cancel button, until the picture is up or the library is back.

## Games

| Genre | Games |
| --- | --- |
| **Shooter** | [Battlefield 3](https://github.com/ibuhs/Battle3iOS) · [Battlefield 4](https://github.com/ibuhs/Battle4iOS) · [Battlefield Hardline](https://github.com/ibuhs/BattlefieldHardlineiOS) · [Battlefield: Bad Company](https://github.com/ibuhs/BadCompanyiOS) · [Battlefield: Bad Company 2](https://github.com/ibuhs/BadCompany2iOS) · [Call of Duty: Advanced Warfare](https://github.com/ibuhs/CODAdvancedWarfareiOS) · [Call of Duty: Black Ops II](https://github.com/ibuhs/CODBlackOPSIIiOS) · [Call of Duty: Ghosts](https://github.com/ibuhs/CODGhostsiOS) · [Call of Duty: Modern Warfare 3](https://github.com/ibuhs/CODMW3iOS) · [Crysis 2](https://github.com/ibuhs/cry2iOS) · [Crysis 3](https://github.com/ibuhs/CryiOS) · [Left 4 Dead 2](https://github.com/ibuhs/Left4Dead2iOS) · [Max Payne 3](https://github.com/ibuhs/MPayne3iOS) · [PAYDAY 2](https://github.com/ibuhs/Payday2iOS) · [Spec Ops: The Line](https://github.com/ibuhs/SpecOpsiOS) · [Terminator Salvation](https://github.com/ibuhs/TerminatorSalvationiOS) · [Wolfenstein](https://github.com/ibuhs/WolfensteiniOS) |
| **Open world** | [The Amazing Spider-Man](https://github.com/ibuhs/AmazingSpidermaniOS) · [The Amazing Spider-Man 2](https://github.com/ibuhs/AmazingSpiderman2iOS) · [Assassin's Creed Brotherhood](https://github.com/ibuhs/AssassinsCreedBrotherhoodiOS) · [Assassin's Creed II](https://github.com/ibuhs/AssassinsCreed2iOS) · [Assassin's Creed III](https://github.com/ibuhs/AssassinsCreed3iOS) · [Assassin's Creed Revelations](https://github.com/ibuhs/AssassinCreedRevelationsiOS) · [Batman: Arkham City](https://github.com/ibuhs/BatmanACiOS) · [Grand Theft Auto IV](https://github.com/ibuhs/GTAIViOS) · [Grand Theft Auto V](https://github.com/ibuhs/GTAViOS) · [The Incredible Hulk](https://github.com/ibuhs/IncredibleHulkiOS) · [Prototype 2](https://github.com/ibuhs/Prototype2iOS) · [Saints Row: The Third](https://github.com/ibuhs/SaintsRow3iOS) · [Saints Row IV](https://github.com/ibuhs/SaintsRow4iOS) · [Sleeping Dogs](https://github.com/ibuhs/SleepingDogsiOS) · [Spider-Man 3](https://github.com/ibuhs/Spiderman3iOS) · [Watch Dogs](https://github.com/ibuhs/WatchDogsiOS) |
| **Sports** | [All-Pro Football 2K8](https://github.com/ibuhs/APF2K8iOS) · [FIFA 19](https://github.com/ibuhs/Fifa19iOS) · [FIFA Street](https://github.com/ibuhs/FSTREETiOS) · [FIFA Street 3](https://github.com/ibuhs/FStreet3iOS) · [Fight Night Round 3](https://github.com/ibuhs/FightNight3iOS) · [NCAA Football 14](https://github.com/ibuhs/NCA14iOS) · [Skate 3](https://github.com/ibuhs/Skate3iOS) · [WWE 2K17](https://github.com/ibuhs/WWE2K17iOS) |
| **Action** | [Captain America: Super Soldier](https://github.com/ibuhs/CaptainAmericaiOS) · [Devil May Cry 4](https://github.com/ibuhs/DevilMayCry4iOS) · [Green Lantern: Rise of the Manhunters](https://github.com/ibuhs/LanterniOS) · [Harry Potter and the Deathly Hallows: Part 1](https://github.com/ibuhs/HPDH1iOS) · [Harry Potter and the Deathly Hallows: Part 2](https://github.com/ibuhs/HPDH2iOS) · [Iron Man](https://github.com/ibuhs/ironManiOS) · [Iron Man 2](https://github.com/ibuhs/IronMan2iOS) · [Peter Jackson's King Kong](https://github.com/ibuhs/KongiOS) · [Pirates of the Caribbean: At World's End](https://github.com/ibuhs/PiratesAtWorldsEndiOS) · [Spider-Man: Shattered Dimensions](https://github.com/ibuhs/SpidermanSDiOS) · [Splinter Cell: Blacklist](https://github.com/ibuhs/SplinterCellBlacklistiOS) · [The Evil Within](https://github.com/ibuhs/EvilWithiniOS) · [X-Men Origins: Wolverine](https://github.com/ibuhs/WolverineiOS) · [X-Men: The Official Game](https://github.com/ibuhs/XMenOfficialGameiOS) |
| **Role-playing** | [Fallout 3](https://github.com/ibuhs/Fallout3iOS) · [Marvel: Ultimate Alliance](https://github.com/ibuhs/MarvelUltimateiOS) · Mass Effect 2 · [Mass Effect 3](https://github.com/ibuhs/MEffect3iOS) · [The Last Remnant](https://github.com/ibuhs/LastRemnantiOS) |
| **Racing** | [Forza Horizon 2](https://github.com/ibuhs/Horizon2iOS) · [Need for Speed Rivals](https://github.com/ibuhs/RivalsiOS) · [Need for Speed: Most Wanted](https://github.com/ibuhs/NFSMWiOS) · [Need for Speed: The Run](https://github.com/ibuhs/NFSRuniOS) |
| **Fighting** | [Injustice: Gods Among Us](https://github.com/ibuhs/InjusticeiOS) · [Marvel vs. Capcom 3](https://github.com/ibuhs/MVC3) · [Mortal Kombat](https://github.com/ibuhs/MKombatiOS) · [Naruto Shippuden: Ultimate Ninja Storm Revolution](https://github.com/ibuhs/NarutoStormRevolutioniOS) · [Tekken 6](https://github.com/ibuhs/TKNiOS) |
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

## Switch games as their own apps

These Nintendo Switch games run on another engine, [NX 18](https://github.com/kencalx/NX18), and each is an **app of its own** rather than a part of Xenith. Every repository has the patches, the build tools, a step-by-step guide and a write-up of each fix. You bring your own game files.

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

Xenith is experimental. What has been measured so far:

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
| Size | The app with all 75 ports, 22 Switch games and the six emulators is 10.5 GB, without discs: the ports take about 6 GB, the Switch games 3.7 GB, the emulators about 0.35 GB. A disc image is 7.8 to 8.7 GB |

### Known issues

- Some memory stays in use after a game ends: 479 MB after a 93-second session of Grand Theft Auto V on an iPhone Duo.
- Battlefield 3 crashed once on macOS while loading its first mission. Three later starts were fine, and the cause is not yet diagnosed.
- Remote Play has no sound while the app is in the background.
- Upright play, the linked folder, the Game Menu and Xenith's controls do not cover Nintendo Switch games, or games played with an emulator. Those have their own settings.
- A frame limit slows down games that count time in pictures. Choose Off there.
- On a two-screen iPhone, EspressU's own external-display mode (the Wii U TV picture on the second screen) is off in Xenith, as its touch controls and Menu stayed on the other screen. It can be turned on again in EspressU's settings.
- On an iPhone Duo held sideways, the screen's safe area is 84 points wider on one side, and DolphiniOS's touch controls on that side stood that far in from the edge.
- Once, the GameCube and Wii emulator found no room below 8 GB for the JIT's code and the app ended. Xenith now takes one room there when it starts, which all emulators use in turn; without room it asks to restart it instead of starting the game.
- Compressed archives (`.7z`, `.zip`, `.rar`) have to be unpacked before importing.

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
| [switch](switch) | Nintendo Switch: the part Xenith loads, and the tools that build games for it |
| [emulators](emulators) | Emulators as parts of Xenith: the interface, and the Xbox 360, PlayStation 2, Wii U and GameCube and Wii parts with their source |
| [tools](tools) | Staging, disc artwork and tests |
| [games.json](games.json) | The list of games |

## Build

You do not need all 75 ports. **Xenith builds with the ones you have**, and one is enough to start.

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

It downloads NX2Apple at a fixed version, makes Xenith's changes in a copy and builds the part that runs the games. If `fonttools` is in another Python, name it with `FONT_PY=/path/to/python3`. The games come [from your own files](switch/ports/README.md).

### 5. Add the emulators

This step is optional as well. Without it the library has no emulated games. Their source is in this repository: [X360iOS](emulators/xbox360/X360iOS), our build of XeniOS, [ARMSX2](emulators/ps2/ARMSX2), [EspressU](emulators/wiiu/EspressU), [DolphiniOS](emulators/wii/DolphiniOS), [PPSSPP](emulators/psp/PPSSPP) and [MeloNX](emulators/switch/MeloNX). Each copy's `UPSTREAM.txt` says which commit it is.

```sh
bash emulators/xbox360/build.sh
bash emulators/ps2/build.sh
bash emulators/wiiu/build.sh
bash emulators/wii/build.sh
bash emulators/psp/build.sh
bash emulators/switch/build.sh
```

Each copies its emulator's source to `local/emulators`, makes Xenith's changes there and builds the part. They need Xcode with its Metal toolchain, CMake, Ninja and Python 3, the PlayStation 2 part also [Rust](https://rustup.rs), and the Wii U part XcodeGen, pkg-config, autoconf, automake and libtool. The GameCube and Wii part needs only Xcode, CMake and Ninja; Xcode fetches two small Swift packages for it (AltKit and a collection layout). The PSP part needs Xcode, CMake and Ninja, the Switch part Xcode and the [.NET 10 SDK](https://dotnet.microsoft.com), whose NuGet restore fetches the C# libraries MeloNX uses. The first build of each fetches a few things the emulators' own builds fetch: X360iOS's script downloads `slangc` from Slang's releases, ARMSX2's build clones librashader and its Rust crates, and EspressU's fetches vcpkg and builds the libraries its core links (Boost, SDL, OpenSSL, curl and others). The Xbox 360 part also builds its host shader compiler from the same source the first time. Expect the first builds to take a long time.

The Xbox 360 part's JIT setup, which the other emulator parts use too, brings two app extensions, `org.xenith.ios.Tunnel` (a packet tunnel) and `org.xenith.ios.JITHelper`. Signing them needs App IDs of their own. The app then needs the extended virtual addressing, increased memory limit, increased debugging memory limit and Network Extension entitlements.

### 6. Build Xenith

```sh
python3 tools/prepare.py
cmake -S ios-app -B local/build-ios -G Ninja \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 \
  -DCMAKE_BUILD_TYPE=Release \
  -DREXGLUE_SDK="$REXGLUE_SDK" -DREXGLUE_IOS_SOURCE="$REXGLUE_SOURCE" \
  -DXENITH_METAL_DRIVER="$PWD/local/xenios-gpu/ios/librexgpu-xenos-metal.dylib"
cmake --build local/build-ios --parallel 8
```

Xenith can link its own copy of the runtime libraries with the patches in [runtime-patches](runtime-patches/README.md) (GTA V's sound decoder speed-up needs 0018): build them as that page says and add `-DREXGLUE_IOS_LIB_DIR=<folder with the libraries>` to the `cmake` line.

`prepare.py` lists the games it found and the ones it left out. It looks for the ports next to this folder, then in the folders listed in `XENITH_PORTS_DIRS` (separated by `:`), which it only reads. Run it again after adding or rebuilding a port.

For a **PC** tab with apps of your own that are not in the App Store (your own ports, for example), list them in `local/pc-apps.json`, one entry each: `id`, `title`, `year`, `launch` (the bundle ID) and optionally `cover` and `backdrop`, file names in `local/pc-art`. An entry with `"console": "switch"` or `"switch2"` shows in that tab instead, for a Switch port built as an app of its own, and `"native": true` gives its tile the Native ribbon. That list stays out of git and out of the IPAs. A long press on such a tile, or the minus button on its page, takes it off the library; Settings → Library → Removed Apps brings them back.

For an app icon, put an asset catalog with an `AppIcon.appiconset` at `local/AppIcon.xcassets`. The library also shows it in its top corner. The streaming tiles take theirs from `local/app-icons/xbox.png`, `geforce.png`, `luna.png` and `playstation.png`, or get a plain symbol.

### 7. Install and play

1. Sign `local/build-ios/xenith.app`, including the libraries and frameworks in `Frameworks` and, with the emulator, the extensions in `PlugIns` and `Extensions`, with your development identity and install it. The bundle ID is `org.xenith.ios`.
2. Open Xenith, tap **+** and pick your disc image.
3. Press **Play**. The gear button in a game opens its settings, with **Quit to Library** at the end.

Everything generated lands in `local/`, which git ignores. The finished app contains compiled game code, so keep it to yourself.

### An app with only the emulators

`tools/build-edition.sh xenith` or `tools/build-edition.sh wiiu` builds an app without any port, Switch game or disc art, from the emulator parts and streaming apps built in steps 5 and 3, and packs it as an IPA in `local/editions` (the ones in [Releases](https://github.com/ibuhs/Xenith/releases)) for sideloading tools such as AltStore, SideStore or Sideloadly, which sign it with your own Apple ID. As the emulators' licenses do not all go together, there are two: **Xenith** (`org.xenith.app`) with XeniOS, ARMSX2, DolphiniOS, PPSSPP, MeloNX, Xbox Cloud Gaming, GeForce NOW, Amazon Luna and Remote Play, and **Xenith Wii U** (`org.xenith.wiiu`) with XeniOS, EspressU, Xbox Cloud Gaming, GeForce NOW and Amazon Luna. They need iOS 26. Each uses three App IDs (the app, the VPN and the JIT helper).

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
- [NX 18](https://github.com/kencalx/NX18) by kencalx and contributors, the engine of the Switch games that are apps of their own
- [ReXGlue](https://github.com/rexglue/rexglue-sdk), the recompiler and runtime every port is built on
- [XeniOS](https://github.com/xenios-jp/XeniOS) and [Xenia](https://xenia.jp), whose renderer draws the games and whose emulator plays the emulated Xbox 360 games
- [ARMSX2](https://github.com/ARMSX2/ARMSX2) and [PCSX2](https://pcsx2.net), the PlayStation 2 emulator
- EspressU (https://espressu.dev), the Wii U emulator, with its Crema touch controls, built on [Cemu](https://cemu.info) and first based on MuffinEMU. Its source, as used here: [emulators/wiiu/EspressU](emulators/wiiu/EspressU)
- [Dolphin](https://dolphin-emu.org) and [DolphiniOS](https://github.com/OatmealDome/dolphin-ios) by OatmealDome, in the [fork by bward-dev1](https://github.com/bward-dev1/dolphin-ios-revamped), the GameCube and Wii emulator
- [PPSSPP](https://www.ppsspp.org) by Henrik Rydgård and contributors, the PSP emulator
- [MeloNX](https://starforgejo.dev/projects/MeloNX) by Stossy11 and contributors, built on [Ryujinx](https://github.com/Ryujinx/Ryujinx), the Switch emulator
- [LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) by the SideStore Team, Stossy11 and Magesh K, [StikJIT](https://github.com/StephenDev0/StikDebug) and [idevice](https://github.com/jkcoxson/idevice), which turn on JIT on the phone, with pairing code from [Lintra](https://github.com/ibuhs/Lintra)
- [Pylux](https://github.com/ForWard-Technologies-LLC/Pylux) and Chiaki, the engine behind Remote Play
- [SDL](https://www.libsdl.org), for windows and input

## License

Settings → **Licenses and Credits** in the app lists every project Xenith is built from, with its license in full.

The Metal driver is built from XeniOS and Xenia sources, and its stand-in headers mirror theirs; their [license notice](third-party/XeniOS-LICENSE) is included, as is [ReXGlue's](third-party/ReXGlue-LICENSE). Xenalloy is based on XeniOS too and has the same license, with [a notice of its own](third-party/Xenalloy-LICENSE).

The Nintendo Switch part is built from NX2Apple and nxnative, which are under the [MIT License](third-party/NX2Apple-LICENSE).

The Xbox 360 emulator part is built from XeniOS and Xenia under the BSD license, and from the libraries its own acknowledgements list. Its JIT setup uses LocalDevVPN, StikJIT under the MPL-2.0 and idevice under the MIT License, with pairing code adapted from Lintra under the GPL-2.0. Anyone who passes on an app that contains the part has to follow those licenses. Its source in [emulators/xbox360/X360iOS](emulators/xbox360/X360iOS) keeps its own [license](emulators/xbox360/X360iOS/LICENSE) and the licenses of its third-party code.

The PlayStation 2 emulator part is built from ARMSX2 and PCSX2, which are under the [GPL-3.0](emulators/ps2/ARMSX2/COPYING.GPLv3), and from the libraries it links, whose licenses Settings → Licenses and Credits lists. Its source in [emulators/ps2/ARMSX2](emulators/ps2/ARMSX2) stays under those licenses. Anyone who passes on an app that contains the part has to follow the GPL-3.0, which covers the whole app.

The Wii U emulator part is built from EspressU and Cemu. EspressU's own files are under the [EspressU Licence](emulators/wiiu/EspressU/LICENSES/EspressU-Licence.txt), its touch controls under the [Crema Licence](emulators/wiiu/EspressU/src/ios/App/Crema/LICENSE.txt), and the files from Cemu and MuffinEMU under the [MPL-2.0](emulators/wiiu/EspressU/LICENSE.txt); the libraries its core links keep their own licenses. Its source in [emulators/wiiu/EspressU](emulators/wiiu/EspressU) stays under those licenses, and every file Xenith's build changes says so below its header. The EspressU and Crema Licences allow non-commercial use only, ask that an app containing EspressU is published with its complete source under an open license, and ask for the credits "EspressU (https://espressu.dev)" and "Crema touch controls by EspressU (https://espressu.dev)" in the app, the README and the release notes, and for the lines "This product includes work by EspressU (https://espressu.dev)." and "This product includes Crema by EspressU (https://espressu.dev)." wherever the app's features are advertised. They do not allow those files to be relicensed, so they cannot come under the GPL-3.0: an app that contains both the Wii U part and the PlayStation 2 part cannot be passed on under both licenses. Build only one of the two into an app you give to others.

The GameCube and Wii emulator part is built from Dolphin and DolphiniOS, which are under the [GPL-2.0-or-later](emulators/wii/DolphiniOS/LICENSES/GPL-2.0-or-later.txt), with some of Dolphin's own files under the BSD-3-Clause, MIT and CC0-1.0 licenses in the [same folder](emulators/wii/DolphiniOS/LICENSES), and from the libraries Dolphin links ([listed with their licenses](emulators/wii/DolphiniOS/Externals/licenses.md)) and MoltenVK under the Apache-2.0. Its source in [emulators/wii/DolphiniOS](emulators/wii/DolphiniOS) stays under those licenses, and every file Xenith's build changes says so, with the date, as the GPL asks. Anyone who passes on an app that contains the part has to follow the GPL, which covers the whole app. It goes together with the PlayStation 2 part, with the whole app under the GPL-3.0, but, like that part, not with the Wii U part.

The PSP emulator part is built from PPSSPP, which is under the [GPL-2.0-or-later](emulators/psp/PPSSPP/LICENSE.TXT), and from the libraries in its `ext` folder that the part links, which keep their own licenses (FFmpeg's LGPL-2.1 among them). Its source in [emulators/psp/PPSSPP](emulators/psp/PPSSPP) stays under those licenses, and every file Xenith's build changes says so, with the date. As for the GameCube and Wii part, the GPL covers the whole app: it goes with the PlayStation 2 part but not with the Wii U part.

The Switch emulator part is built from MeloNX and Ryujinx. Ryujinx's code is under the [MIT License](emulators/switch/MeloNX/LICENSE.txt); MeloNX's README says MeloNX is under the GPL-3.0. Its libraries are listed with their licenses in [THIRDPARTY.md](emulators/switch/MeloNX/distribution/legal/THIRDPARTY.md). Its source in [emulators/switch/MeloNX](emulators/switch/MeloNX) stays under those licenses, and every file Xenith's build changes says so, with the date. Taken as the GPL-3.0, it covers the whole app: it goes with the PlayStation 2 part but not with the Wii U part.

PlayStation Remote Play in [apps/playstation](apps/playstation) is built on Pylux and Chiaki and is licensed under the [AGPL-3.0 with an OpenSSL exception](apps/playstation/Vendor/Chiaki/AGPL-3.0-only-OpenSSL.txt). Anyone who passes on an app that contains it has to follow that license. The engine's own dependencies have their licenses in [Vendor/Chiaki/Licenses](apps/playstation/Vendor/Chiaki/Licenses).

All games, names, logos and artwork are the property of their respective owners. This project is not affiliated with or endorsed by them or by Microsoft, Sony or Nintendo. Neither this repository nor its release files contain game art: the screenshots show games as title cards, a build takes its covers from the builder's own discs, and the emulators fetch theirs from the sources named above. It ships none of the games' code and requires games you own.
