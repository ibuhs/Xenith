# Where the small consoles' cores come from

The part in this folder is Xenith's own code around [libretro](https://www.libretro.com) cores. The cores are separate projects under their own
licences, and each is a framework of its own inside the app. Handy, ProSystem and ScummVM are built from their source by the scripts next to
this page. The others are the iOS builds that [Manic EMU](https://github.com/Manic-EMU/ManicEMU) ships. [`fetch.sh`](fetch.sh) gets
them all at fixed versions, and `fetch.sh --sources <folder>` clones the source of each instead. `core_jit.py` changes the copies of melonDS DS
and Azahar, and `core_trace.py` that of PCSX-ReARMed, as [the emulators' guide](../README.md#the-small-consoles-part) explains.

| Console | Core | Source | Licence | Released in |
| --- | --- | --- | --- | --- |
| NES | Nestopia | [libretro/nestopia](https://github.com/libretro/nestopia) | GPL-2.0 | main IPA |
| NES | Bismuth | see `licenses/Bismuth (NES).txt` | no commercial use | Wii U IPA |
| SNES | bsnes | [libretro/bsnes-libretro](https://github.com/libretro/bsnes-libretro) | GPL-3.0 | main IPA |
| SNES, Game Boy | Mesen-S | [libretro/Mesen-S](https://github.com/libretro/Mesen-S) | GPL-3.0 | main IPA |
| SNES | Snes9x | [snes9xgit/snes9x](https://github.com/snes9xgit/snes9x) | no commercial use | Wii U IPA |
| Game Boy, Color, Advance | mGBA | [libretro/mgba](https://github.com/libretro/mgba) | MPL-2.0 | main IPA |
| Game Boy, Color | Gambatte | [libretro/gambatte-libretro](https://github.com/libretro/gambatte-libretro) | GPL-2.0 | main IPA |
| Game Boy, Advance | VBA-M | [libretro/vbam-libretro](https://github.com/libretro/vbam-libretro) | GPL-2.0 | main IPA |
| Game Boy Advance | gpSP | [libretro/gpsp](https://github.com/libretro/gpsp) | GPL-2.0 | main IPA |
| Nintendo DS | melonDS DS | [JesseTG/melonds-ds](https://github.com/JesseTG/melonds-ds) | GPL-3.0 | main IPA |
| Nintendo DS | DeSmuME | [libretro/desmume](https://github.com/libretro/desmume) | GPL-2.0 | main IPA |
| Nintendo 3DS | Azahar | [azahar-emu/azahar](https://github.com/azahar-emu/azahar) | GPL-2.0-or-later | main IPA |
| Nintendo 64 | Mupen64Plus-Next | [libretro/mupen64plus-libretro-nx](https://github.com/libretro/mupen64plus-libretro-nx) | GPL-2.0 | main IPA |
| PlayStation | PCSX-ReARMed | [libretro/pcsx_rearmed](https://github.com/libretro/pcsx_rearmed) | GPL-2.0 | main IPA |
| PlayStation | Beetle PSX HW | [libretro/beetle-psx-libretro](https://github.com/libretro/beetle-psx-libretro) | GPL-2.0 | main IPA |
| Dreamcast | Flycast | [flyinghead/flycast](https://github.com/flyinghead/flycast) | GPL-2.0 | main IPA |
| Saturn | Beetle Saturn | [libretro/beetle-saturn-libretro](https://github.com/libretro/beetle-saturn-libretro) | GPL-2.0 | main IPA |
| Saturn | Yabause | [libretro/yabause](https://github.com/libretro/yabause) | GPL-2.0 | main IPA |
| Mega Drive | ClownMDEmu | [Clownacy/clownmdemu-libretro](https://github.com/Clownacy/clownmdemu-libretro) | AGPL-3.0 | main IPA |
| Master System, Game Gear | Gearsystem | [drhelius/Gearsystem](https://github.com/drhelius/Gearsystem) | GPL-3.0 | main IPA |
| Mega Drive, Master System, Game Gear | PicoDrive | [libretro/picodrive](https://github.com/libretro/picodrive) | no commercial use | Wii U IPA |
| PC Engine | Beetle PCE | [libretro/beetle-pce-libretro](https://github.com/libretro/beetle-pce-libretro) | GPL-2.0 | main IPA |
| Arcade | MAME | [libretro/mame](https://github.com/libretro/mame) | GPL-2.0-or-later | main IPA |
| Arcade | FinalBurn Neo | [libretro/FBNeo](https://github.com/libretro/FBNeo) | no commercial use | Wii U IPA |
| Neo Geo Pocket | Beetle NeoPop | [libretro/beetle-ngp-libretro](https://github.com/libretro/beetle-ngp-libretro) | GPL-2.0 | main IPA |
| WonderSwan | Beetle WonderSwan | [libretro/beetle-wswan-libretro](https://github.com/libretro/beetle-wswan-libretro) | GPL-2.0 | main IPA |
| Virtual Boy | Beetle VB | [libretro/beetle-vb-libretro](https://github.com/libretro/beetle-vb-libretro) | GPL-2.0 | main IPA |
| Atari Lynx | Handy | [libretro/libretro-handy](https://github.com/libretro/libretro-handy) | zlib | main IPA |
| Atari 2600 | Stella | [stella-emu/stella](https://github.com/stella-emu/stella) | GPL-2.0 | main IPA |
| Atari 7800 | ProSystem | [libretro/prosystem-libretro](https://github.com/libretro/prosystem-libretro) | GPL-2.0 | main IPA |
| DOS | DOSBox Pure | [schellingb/dosbox-pure](https://github.com/schellingb/dosbox-pure) | GPL-2.0 | main IPA |
| Adventure games | ScummVM | [scummvm/scummvm](https://github.com/scummvm/scummvm) | GPL-3.0 | main IPA |

The full licence texts are in [licenses](licenses) and in the app under Settings → **Licenses and Credits**. The four that forbid
commercial use, which the GPL of the others does not allow beside it in one distributed app, are in the Wii U IPA, which is non-commercial as a whole.
