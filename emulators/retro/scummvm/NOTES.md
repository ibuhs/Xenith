# ScummVM core

ScummVM 2026.4.0 (GPL-3.0-or-later, commit in `build.sh`) with its own libretro backend, 111 engines, drawn in software.

    build.sh           local/emulators/retro/scummvm: scummvm.libretro.framework, system/, licenses/   (about 15 minutes)
    build.sh macosx    the same core for this Mac
    test/run.sh        tries the Mac core with three freeware games (fetched from scummvm.org into local/)

`scummvm.patch` and `libretro-xenith.*` are our changes; `exports.txt` is what the framework shows.

## Folders

- **System folder** (`GET_SYSTEM_DIRECTORY`): the one that holds `scummvm/`, so the `system` folder as built. Only read.
- **Save folder** (`GET_SAVE_DIRECTORY`): saves (`<target>.s04`, `<target>.003`, … by engine) and `scummvm.ini`, flat. It must
  exist. One folder for all games works; a folder for each game keeps them apart. Keep `scummvm.ini` with the saves: the names
  of the saves begin with the target in it. The game is found in it again by engine, game, version and the *name* of its folder,
  so moving the container is fine and renaming the game's folder can make a new target, which does not see the old saves.

## Starting a game

`retro_load_game` takes a path (`need_fullpath`; `data` is not used):

- a **folder**, or any file directly in it: ScummVM looks at the files and takes the first game it knows;
- a **`.scummvm` file inside the game's folder**: one line, `engine:game` or `game` (`queen:queen`), with `#2` at the end for the
  second match (`lure:lure#2`: the EGA version). A target in `scummvm.ini` works too. ScummVM's own launcher is `NULL`.

False: no game ScummVM knows, with a message for the player. Load on the thread that runs the game or any other, one at a time;
`retro_deinit` / `retro_init` and the next game in the same process are fine.

**What is in a folder**, without starting it: after `retro_init` (environment set) and while no game is loaded,

    int xenith_scummvm_detect(const char *folder, char *out, size_t size);

gives one line per game, best first, fields with tabs between: `engine:game`, title with version, language, platform, extra,
level (`stable testing unstable unsupported warning`), notes (`addon`, `unknown`: files of a version ScummVM does not know, or
nothing). Returns the number, 0 for none, -1 if it cannot be asked now. It reads parts of the files, not subfolders beyond what
engines ask for: give it the folder that holds the game's files. Call it from one thread, never beside a running game: core
state is global.

## What the frontend must have

- **`RETRO_ENVIRONMENT_SHUTDOWN`** (not handled in `player.mm` yet): Quit, Return to Launcher, and an error in the game. Stop
  calling `retro_run`, then `retro_unload_game` and `retro_deinit` as always. The core never calls `exit` or `abort` while a game
  runs: those, failed asserts and `error()` end only the game, after a message "The game stopped: …" (`SET_MESSAGE_EXT` or
  `SET_MESSAGE`). Such a game's memory is not given back.
- **`RETRO_ENVIRONMENT_SET_KEYBOARD_CALLBACK`** (not handled yet): keys for games and for names of saves. RETROK codes, `character`
  for text, the modifiers. Without it only the pad's mapped keys and ScummVM's drawn keyboard (Select) are there.
- **Input**, port 0, chosen by the option `scummvm_pointer_device`:
  - `pointer`: `RETRO_DEVICE_POINTER`, for touch. The pointer goes to the finger; a short tap is a left click, holding still for
    40 frames a right click, a tap and then a drag a left drag. Coordinates are over the picture alone, and must stay the last
    ones in the frame after letting go.
  - `mouse`: `RETRO_DEVICE_MOUSE`, relative, left and right button.
  - `retropad`: the default. The pad works in all three: D-pad and left stick move the pointer, L and R click, A Space, B Return,
    X F5, Y Escape, Start ScummVM's menu, Select the drawn keyboard, R2 slow (`scummvm_mapper_*`).
- Pixel format RGB565. The size changes while running (320x200, 640x480, …): `SET_GEOMETRY` and, when larger than before,
  `SET_SYSTEM_AV_INFO`. Use its `aspect_ratio`.
- 48000 Hz stereo and 60 frames a second. Sound follows the clock, not the frames, at most 1024 frames a call and **nothing at
  all while it is silent**: the player must take that as silence. One `retro_run` takes 8 ms or more, also when there is nothing to do.
- To pause, do not call `retro_run`: the game's clock stops too (after a quarter of a second).

## Calls and options of ours

    bool xenith_scummvm_autosave(void);   saves into the autosave slot now; false when the game cannot be saved at this moment
    void xenith_scummvm_menu(void);       ScummVM's menu over the game: load, save, options, quit

Both between two `retro_run`, on the same thread. Call the first when the app goes to the background and before leaving a game.
With the option `scummvm_resume_autosave` = `enabled` the next start goes on there, if the engine can (most; else the game
starts as usual). `scummvm_aspect_correction` (`enabled`) shows 320x200 and 640x400 as 4:3.

`scummvm_framerate` and `scummvm_samplerate` **start the game again** when changed: do not offer them during a game.

## Limits

- No save states (`retro_serialize_size` is 0), so no rewind and no run-ahead; no cheats, no memory maps, no achievements.
- Not in it: HPL1 (Penumbra: Overture) and TWP (Thimbleweed Park), which need OpenGL shaders, and the engines ScummVM itself
  marks as unfinished. The 3D engines (Grim Fandango, Myst III, The Longest Journey, …) draw in software and need more of the CPU.
- No Musepack (some music of the qdengine games) and no VP8/VP9 films. No network, no cloud.
- An engine that does not listen when asked to quit is left after 5 seconds, unsaved.
- Leaving a game does not save it: call `xenith_scummvm_autosave` first.
