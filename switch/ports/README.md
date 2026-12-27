# Switch games for Xenith

These tools build a Nintendo Switch game from your own files into a part that Xenith can run. Everything is built from source, so a game can be changed, fixed and tuned.

A Switch game's ARM64 code runs as it is. The engine, [nxnative](https://github.com/seedds/nxnative) with [NX2Apple's](https://github.com/LNPANDY/NX2Apple) changes, rewrites the few instructions Apple's systems refuse, stands in for the console's system and draws the game with Metal.

For Switch 2 games, and games of NX 18, there is [another guide](../nx18/README.md).

> [!IMPORTANT]
> There are no games, keys or finished builds here, and this guide does not explain how to dump them. You need a game you own and the keys of your own console. What you build contains the game's code and shaders, so keep it to yourself.

## What you need

- An Apple Silicon Mac with Xcode, its iOS SDK and its Metal toolchain
- [Homebrew](https://brew.sh) and Python 3.14
- An iPhone with iOS 26 or later and your own development signing. Larger games also need the `com.apple.developer.kernel.increased-memory-limit` entitlement, which requires an App ID of your own with that capability
- Xenith on that phone, built with its Switch part ([step 4 of Xenith's build](../../README.md#4-add-nintendo-switch))
- Your game's `.nsp` or `.xci` files, with the update the engine expects, and your console's `prod.keys`
- Free space for a full copy of the game and several GB of shaders, on an APFS drive rather than ExFAT

Look the game up in [NX2Apple's list](https://github.com/LNPANDY/NX2Apple/blob/main/GAMES.md) first. A game in it has a profile and says which update it needs. Without a profile the build examines the game and guesses one, which may take a lot more work.

## Set up once

Run everything from this folder, `switch/ports`.

```sh
brew install xcodegen zstd spirv-cross glslang python@3.14
tools/engine.sh setup
```

`setup` fetches the engine at the exact version named in [upstream.txt](../upstream.txt), applies our [patches](patches) and makes a Python environment. It all goes to `local/`, which git ignores.

Then say where your keys are. The file itself stays where it is:

```sh
echo "/path/to/prod.keys" > local/keys-path
```

To copy games to the phone, the tools read your signing details from `local/signing.json` in **Xenith's** folder, not this one:

```json
{
  "identity": "SHA-1 of your Apple Development certificate",
  "device": "UDID of your iPhone"
}
```

`security find-identity -v -p codesigning` shows the first, `xcrun devicectl list devices` the second. Sign the games with the same identity as Xenith.

## Build a game

`<ID>` is the game's title ID, 16 hexadecimal digits in capitals.

**1. Try it on the Mac.**

```sh
tools/build.sh mac <ID> "/path/to/the game's folder"
tools/run-mac.sh <ID> 120 &
tools/pad.sh <ID> title A~0.4 "sleep 5"
```

`run-mac.sh` runs the game for 120 seconds without a window or sound, on a copy of the save. `pad.sh` holds A for 0.4 seconds, waits, takes a picture and prints where it is. The first start prepares shaders and can stand still for more than a minute.

**2. Build it for the iPhone.**

```sh
tools/build.sh ios <ID> "/path/to/the game's folder"
```

The result is `local/frameworks/DmGame<ID>.framework`. A picture at `local/art/<ID>.jpg` becomes the game's background in the library. A square `local/art/<ID>-icon.png` becomes its cover, for a game whose own icon was not extracted.

**3. Copy it to the phone.** Close Xenith first.

```sh
python3 tools/push.py <ID> --data
```

This sends the game, its shaders, its data and its DLC. After a rebuild, leave out `--data`. Xenith shows the game the next time it opens.

**4. Play, then quit to the library, and read the log.**

```sh
python3 tools/phone-log.py my-session
```

The logs land in `local/phone-logs/`. `xenith.log` should have an `end switch-…` line after the game's `start` line: a game can play well and still crash on quitting.

**5. Clean up.**

```sh
tools/finish.sh <ID>
```

It keeps the framework and its shaders and deletes the game's work folder, which is many gigabytes.

To put a game into the app itself, copy its framework to `local/switch/ios/` in Xenith's folder before the next Xenith build. Its shaders and data stay on the phone.

## Tools

| File | What it does |
| --- | --- |
| [engine.sh](tools/engine.sh) | `setup` makes the engine's source tree, `save` writes your commits there to `patches/`, `status` lists them |
| [build.sh](tools/build.sh) | Builds one game for `mac` or `ios`. Further options go to the engine's own build script |
| [run-mac.sh](tools/run-mac.sh), [pad.sh](tools/pad.sh) | Run the Mac build silently, press buttons, take pictures |
| [push.py](tools/push.py) | Signs a game and copies it into the installed Xenith. `--device=<UDID>` picks another phone; `--no-shaders` sends the framework alone (a new icon), when the phone has this build's shaders already |
| [phone-log.py](tools/phone-log.py) | Copies the logs of the last Switch session from the phone |
| [finish.sh](tools/finish.sh) | Deletes a game's work folder |
| [il2cpp_names.py](tools/il2cpp_names.py) | Lists the function names and addresses of a Unity game, to find the place a patch has to change |

## Change the engine

The engine is a git repository of its own in `local/nx2apple/engine`. The tag `xenith-base` is the version Xenith's Switch part is made from. Its `AGENTS.md` and `docs/` explain how it works.

1. Change it there. What concerns one game goes into `dm/games/<ID>/`; a change in `dm/host` or `dm/gfx` reaches every game.
2. Measure before and after, and keep the change only if it helps.
3. Commit it there, then run `tools/engine.sh save`. That updates `patches/`, which is what this repository keeps.

| Patch | Change |
| --- | --- |
| 0001 | `NX_BUILD_SEED=0` keeps a build in its own work folder |
| 0002 | Picture setting: Fit or Fill |
| 0003 | Fixes a crash on quitting a game, when a thread's stack was freed while the thread was still leaving |
| 0004 | `DM_CHEATS_BAKED_ONLY=1` tests built-in cheats on the Mac the way the iPhone runs them |
| 0005 | Cheats that keep their own code in the empty rest of a game's last code page can be built in |
| 0006 | Pokémon Shining Pearl 1.0.0 passes the check of its game data |
| 0007 | Cheats and the 60 FPS option no longer share a memory page, which stopped a game at launch |
| 0008 | Donkey Kong Country Returns HD 1.0.0 fits the iPhone's address space |
| 0009 | The Legend of Zelda: Ocarina of Time (Switch 2) takes NX 18's settings for it: a memory region twice as large (NX 18 found the smaller one ran out after long sessions) and its frame presentation |
| 0010 | Ocarina of Time leaves that region's size to the engine, which uses NX 18's size when the iPhone allows it and the smaller one when not |

Every game has to match the engine version of Xenith's Switch part. Moving to a newer one means changing [upstream.txt](../upstream.txt), running `setup` again without the old `local/nx2apple`, and building both Xenith and the games again.

## Cheats

The iPhone cannot change a game's code while it runs. Cheats that do so have to be built in: put an Atmosphère cheat list at `local/cheats/<ID>/<build ID>.txt` before building. Cheats that only change data also work later, from the cheat page in Xenith.

Check that a list is for exactly your version of the game. Lists are sometimes published under the wrong version, and then they change the wrong places.

## When something goes wrong

| What you see | Reason |
| --- | --- |
| "missing Metal Toolchain" | Run `xcodebuild -downloadComponent MetalToolchain`. `build.sh` already clears Xcode's outdated path to it |
| Xenith asks for the game's data although it is there | The shaders do not belong to this build. Run `push.py` again |
| RED in the build's "address regions" line | The game reserves more address space than the iPhone has. `stdalloc_cap` in its `game.tsv` can limit it, as in patch 0008 |
| Built-in cheats are refused on the Mac | Start the game with `DM_CHEATS_BAKED_ONLY=1` |

## License

nxnative and NX2Apple are under the MIT License, and so are our patches to them. The notices are in [third-party/NX2Apple-LICENSE](../../third-party/NX2Apple-LICENSE).
