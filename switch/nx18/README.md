# NX 18 games inside Xenith

[NX 18](https://github.com/kencalx/NX18) turns a Nintendo Switch or Switch 2 game into an iPhone app of its own. The two patches here make it build a **part of Xenith** instead: the game gets a tile in the library, plays in the same process, and gives the phone back when you leave, so the next game can start without closing Xenith.

> [!IMPORTANT]
> There are no games, keys or finished builds here, and this guide does not explain how to dump them. What you build contains your copy of the game: keep it to yourself.

## What a game gets

- **A tile** in the Switch or Switch 2 tab, with the name and the pictures you give it
- **Xenith's drawn controllers** when you hold the phone upright, with the same choice of styles as the other consoles
- **Stretch and Fill** upright on an open iPhone Duo, so the picture has no black bars above the controls
- **A Library tab** at the left edge (two taps), a row in the game's own menu, and L + R + plus held for 1.5 seconds on a controller. All three end the game cleanly
- **Backups** of its saves and recorded shaders to your network drive, like every other game

## What you need

- **An iPhone 18 or later, or an iPhone Duo**, on iOS 27.2 or later. The code uses instructions older chips do not have, and Xenith refuses to start it there
- An Apple silicon Mac on macOS 27.2 or later with Xcode 27.2 or later, and Python 3.12 or later
- Xenith on the phone, built with its [Switch part](../../README.md#4-add-nintendo-switch)
- Your own dump of the game, its update and your console's `prod.keys`
- Free space of about three times the game on an APFS drive

## Build a game

Run everything from Xenith's folder.

```sh
brew install xcodegen zstd ffmpeg
switch/nx18/setup.sh
echo "/path/to/prod.keys" > switch/ports/local/keys-path
```

`setup.sh` fetches NX 18 at the exact version the patches were made for and applies them. Then build, with the game's title ID and the version of its update (`v0` without one):

```sh
switch/nx18/build.sh <title ID> v131072 mac ~/Games/MyGame     # a test version for the Mac
switch/nx18/build.sh <title ID> v131072 ios ~/Games/MyGame     # the part for Xenith
```

The first build translates every shader of the game and takes from half an hour to several hours. The result is `switch/ports/local/frameworks/DmGame<title ID>.framework`.

**Name and pictures.** Add a line to `dm/ios/framework/games.tsv` in the engine (title ID, name, picture name, separated by tabs), and put `<picture name>-cover.jpg` (square) and `<picture name>-wide.jpg` (16:9) into `switch/ports/local/art-nx18`. Without them the game has its own name and no picture.

**Copy it to the phone.** Close Xenith first. The signing details are the ones [the Switch guide](../ports/README.md#set-up-once) describes.

```sh
python3 switch/ports/tools/push.py <title ID> --data
```

After a rebuild leave out `--data`. Xenith shows the game the next time it opens. For a game made of several programs, `push.py` sends only the files of the first one.

## The patches

| Patch | What it changes |
| --- | --- |
| [0001](patches/0001-games-inside-xenith.patch) | Everything a game needs to live inside Xenith (`dm/ios/framework`), and fixes to the engine found while bringing over about thirty games |
| [0002](patches/0002-bananza-and-frame-rate-steps.patch) | Donkey Kong Bananza: a warm phone no longer stays at 20 FPS, and the title fills the whole picture |

They hold **no profile or cheats of a single game**, apart from two settings for Donkey Kong Bananza and Super Mario Maker 2. NX 18 brings profiles for many games; [my Switch projects](../../README.md#switch-games-as-their-own-apps) have more, with their cheats. Those were made for older versions of NX 18, so their game patches may need some work to apply here.

The first patch also replaces NX 18's shader translator, a finished program in its repository, with one built from the changed source in the same patch.

### Leaving a game

An app of its own simply ends. Inside Xenith the game's threads, memory, files and Metal objects all have to go while the app lives on. `Reclaim.m` notes what the engine makes and takes it back in order. What it took to get there:

| Problem | Cause |
| --- | --- |
| The second game's menu crashed | The first game's end also freed buffers that belonged to iOS. Now only the engine's own are freed |
| Quitting worked on the Mac and not on the phone | iOS does not tell the names of its private functions, by which waiting threads were recognized. They are now known by address |
| Quitting during the first start closed Xenith | The graphics files of a first start were still being written. The end now waits up to 20 seconds |
| Hundreds of megabytes stayed behind | Unreal Engine makes memory zones of its own, which nobody removed |

If something still refuses to stop, the save is written, the log says what it was, and Xenith closes rather than going on half cleaned.

### Fixes to the engine

- Movies without sound, and black pictures where a command buffer names no descriptor pool (Assassin's Creed III Remastered)
- Players with missing parts (EA SPORTS FC 27): a shader's storage buffer offset lost its shift
- Empty stands (EA SPORTS FC 27): the limit on picture sizes also shrank two tables the game keeps in textures
- A GPU fault in shadows (DOOM Eternal): more mesh threadgroups than Metal allows at once
- Readers for two more kinds of shader archive

## Known limits

- **Memory.** Each start leaves more memory in use until Xenith is closed: about 40 to 460 MB, depending on the game, measured on a Mac.
- **First start.** A game prepares its graphics the first time, which can take minutes for a big one.
- **No emulated CPU, no JIT**, and so no other chip than those above.
- The patches fit exactly one version of NX 18. `setup.sh` stays on it.

NX 18 is under the [MIT License](https://github.com/kencalx/NX18/blob/x3-preview/LICENSE), and so are these patches.
