# Contributing to Xenith

Thank you for helping. Reports, ideas and code are all welcome, and a first contribution can be small. If you are unsure about something, ask on [Discord](https://discord.gg/Y5zKSrMETU) or open an issue before you put much time into it.

## One rule: no game content

Never attach or commit anything that comes from a game:

- disc images, executables, install packages or extracted files
- generated C++ code and finished apps, which contain the game's code
- recorded shaders (`.xsh`, `.xpso`), which are the game's own shader code
- Nintendo Switch games (`.nsp`, `.xci` and the like) and console keys

Links to such files are removed as well, except for the [free games of the Store](#add-a-free-game-to-the-store), whose makers allow it. Screenshots that show a problem are fine.

## Report how a game runs

This is the most useful thing you can do without writing code. Open a [game report](https://github.com/ibuhs/Xenith/issues/new?template=game_report.yml) and include:

- your iPhone model and iOS version
- Xenith's version or the commit you built
- how far you played and for how long
- the frame rate and heat from the performance panel
- what went wrong, if anything: the steps, and a screenshot or recording

After a crash, Xenith offers **Share Log** the next time it opens. The log is also at `Documents/xenith.log` in the app's folder in Files. Look through it before posting, as it contains the names of the files you imported.

If the same thing happens in the game's separate app, report it in that port's repository. The fix belongs there, and Xenith gets it with the next build.

## Good first tasks

- Play from a USB drive. The Linked Folder page shows how fast the drive reads: report those figures and how the game ran.
- Tune the touch layout for a game you know well. Most games share one general layout.
- Find out where the memory goes that is still in use after a game ends.
- Help diagnose the Battlefield 3 crash listed in the [README](README.md#known-issues).

## Change the code

1. Build Xenith with one port, as described in the [README](README.md#build).
2. Keep the change to one subject and follow the style of the code around it.
3. Try it on a phone, upright and on its side, by touch and with a controller if it touches the interface.
4. Run `python3 tools/check_repo.py`. It finds game files, builds and private details before they are published. GitHub runs it as well.
5. Open a pull request that says what changed, why, and what you tested it on. Say what you did not test, too.

Where things are:

| To change | Look in |
| --- | --- |
| The library's screen | `ios-app/library.mm` |
| Recognising and importing discs | `ios-app/importer.cpp` |
| The linked folder | `ios-app/linked_folder.mm` |
| Backing up and restoring saves | `ios-app/save_archive.cpp`, with a test in `tools/save_test.mm` |
| Automatic save copies and sync | `ios-app/save_history.mm`, and `ios-app/save_sets.cpp` with tests in `tools/save_sets_test.cpp` and `tools/classic_saves_test.cpp` |
| Report a Problem | `ios-app/report_page.mm`; what a report may hold is in `ios-app/report_rules.h`, tested by `tools/report_rules_test.cpp` |
| New versions | `ios-app/updates.mm` reads `altstore.json`, which `tools/make_source.py` writes after a release |
| The order of the tabs, and Year in Review | `ios-app/tab_order.mm` and `ios-app/year_review.mm`; their rules have a test in `tools/library_rules_test.cpp` |
| Widgets and Live Activities | `widget`, built by `tools/build-widget.sh`, and `ios-app/widget_feed.mm` |
| The Game Menu | `ios-app/play_menu.mm` |
| Controls, turning to aim and players | `ios-app/pads.cpp` and `ios-app/controls_page.mm`; the rules are in `ios-app/pad_rules.cpp`, with a test in `tools/pad_rules_test.cpp` |
| Achievements | `ios-app/achievements.mm` |
| Collections, statistics, performance history | `ios-app/collections.mm`, `ios-app/statistics.mm`, `ios-app/performance.cpp` |
| Shortcuts, Spotlight and Siri | `ios-app/launch_requests.mm` |
| Starting a game and returning from it | `ios-app/host.mm` |
| Upright play | `game-host/upright_layout.h` |
| Rendering in all Xbox 360 games | `metal-driver` |
| Nintendo Switch games in the library | `ios-app/switch_games.mm`, and `switch` for the part it loads |
| Building and fixing a Switch game | `switch/ports`, and `switch/nx18` for games on NX 18 |
| The drawn controllers and the upright picture of Switch games | `ios-app/switch_pad.mm`, and `dm/ios/framework` in the engine for games on NX 18 |
| Emulated games in the library | `ios-app/emulators.mm`, and `emulators` for the parts it loads |
| The Xbox 360 emulator inside Xenith | `emulators/xbox360` (its source changes are in `stage.py`) |
| The PlayStation 2 emulator inside Xenith | `emulators/ps2` (its source changes are in `stage.py`) |
| The emulators' own code | `emulators/xbox360/X360iOS` and `emulators/ps2/ARMSX2` are copies of upstream: send fixes to those projects, or change them through `stage.py` |
| The classic consoles | `emulators/retro`, with a map of its files in [its guide](emulators/README.md#the-small-consoles-part) |
| The home screen's rows, the welcome tour | `ios-app/rows_view.mm`, `ios-app/welcome.mm` |
| Playing on a TV, screenshots and clips | `ios-app/tv_mode.mm`, `ios-app/capture.mm`, `ios-app/clip_editor.mm` |
| Playing on from a moment of a clip | `emulators/retro/moments.mm`, and `play:from:at:` in `emulators/XenithEmulatorPart.h` for other parts |
| Unpacking archives | `ios-app/unpack`, which has no part of iOS's user interface in it, with a test in `tools/unpack_test.py`; `ios-app/archives.mm` picks out the games |
| Files from a browser or another iPhone | `ios-app/web_door.mm`, `ios-app/phone_link.mm`; their rules have a test in `tools/door_test.cpp` |
| Themes | `ios-app/theme.mm` |
| The JIT setup page | `ios-app/jit_page.mm`, and `setup` in `emulators/xbox360/stage.py` |
| JIT from StikDebug, and LiveContainer | `ios-app/outside_jit.mm`; `ios-app/edition.h` has what an app with only emulators does differently |
| Licenses and Credits | `ios-app/settings.mm`, collected by `licenses()` in `tools/prepare.py` |
| Xbox Cloud Gaming, GeForce NOW, Amazon Luna and Remote Play | `apps` |
| The cloud pages' Fit, Fill and Zoom | `apps/cloud/CloudPicture.swift`, compiled into each cloud page |
| The cloud pages' touch controls | `apps/cloud/CloudPad.swift`: a gamepad for the page, and where the page and the controls go |
| Streamed games in the Continue row | `apps/cloud/CloudGame.swift` finds the game in the page, `ios-app/cloud_games.mm` keeps it |
| The App Store tab and its Add App page | `ios-app/added_apps.mm`, suggestions in `ios-app/suggested_apps.json` |
| Opening another app from a tile | `OpenOtherApp` in `ios-app/app_page.mm` |

You need no port to work on the library or the emulators: `tools/build-edition.sh` builds an app with only the emulators ([how](README.md#an-app-with-only-the-emulators)). To check that a change keeps working inside LiveContainer, remember that the app's folder there has a path more than 140 characters long, that it gets LiveContainer's entitlements instead of its own, and that its extensions do not run.

`tools/autotest.py` starts games on the Mac, switches to another and back, and records frame rates and pictures. It needs finished Mac builds of the ports in `local/build-mac`, and takes the shared runtime from `nfs-rivals` and `amazing-spider-man`, so those two have to be there as well.

## License of what you send in

Xenith's own code is under the [Mozilla Public License 2.0](LICENSE), and what you contribute to it comes under the same license. A change to code from another project stays under that project's license; the [README](README.md#license) says which parts those are. Say so in the pull request when something you send in was taken from elsewhere.

## Add a game

1. Make the port first, as a project of its own. The [existing ports](https://github.com/ibuhs/NativeiOSPorts) show the structure Xenith expects: a `disc-manifest.json`, an `ios-app` folder and a finished build in `local/build-ios`. Xenith runs on ReXGlue 0.13.1. For a port made with a newer version, run `python3 tools/convert_port.py <folder>`: it builds the game again for 0.13.1 in a copy under `local/ports`, and the port stays as it is.
2. Add it to [games.json](games.json). `id` is the name of the port's folder, `program` its executable, and `image` the file name under which the game opens its disc. `artFocus` says which part of the wide artwork an upright screen keeps, from 0 (left) to 1 (right).
3. Run `tools/prepare.py`. It stops with an explanation when the port's sources are not what it expects.
4. Build, play it, quit to the library, start another game and come back. That round trip finds most problems.
5. Add the game to the README's table and raise the number of games there. `python3 tools/check_repo.py` says what is missing.

Games played with an emulator are not in `games.json` either: the emulator lists them. To bring in another emulator (Wii, PlayStation 3 and others), follow [emulators/README.md](emulators/README.md).

Nintendo Switch games are not in `games.json`: Xenith finds them by itself. [switch/ports](switch/ports/README.md) describes how to build one and how to send in a fix to the engine.

## Add a free game to the Store

The Store's *Free Games* are listed in [ios-app/free_games.json](ios-app/free_games.json); no game is kept in this repository. A game can be added when its maker's own page or source names a license that lets anyone pass it on, and when it starts in Xenith. Give its title, console, maker, license, a sentence or two about it, its page, the address of its file and one to three screenshots, then run `python3 tools/check_free_games.py --fill`, which writes the file's size and SHA-256 and checks the rest. Commercial games, and hacks or fan games of them, are not taken.
