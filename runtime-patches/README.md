# Runtime patches carried by Xenith

Xenith builds on ReXGlue 0.13.1 with the iOS runtime patches 0001–0017 that every port uses. Patches here
are applied on top of that, to Xenith's own copy of the runtime only; the ports' shared runtime is not changed.

| Patch | Library | What it does |
| --- | --- | --- |
| 0018-xma-decoder-reuse-tables | `librexkernel.dylib` | ReXGlue reopens FFmpeg's XMA decoder for every new sound, and every open rebuilt the same MDCT, FFT and Huffman tables. They are now built once and copied. In GTA V on a Mac, the sound thread's time spent opening decoders fell from 15.6% to 1.2%. A check of 56 table sizes found the copied tables byte-identical to fresh ones. `REX_XMA_REUSE_TABLES=0` restores the old behaviour, and GTA V's "Sound decoder speed-up" setting sets it. |
| 0019-local-players | `librexxam.dylib` | ReXGlue signs in one user, so a game on one screen saw nobody at the other controllers. `REX_LOCAL_PLAYERS=<2 to 4>` signs in guests next to the profile, with a name and ID of their own. They read its console settings and save nothing. Without the variable nothing changes. |

Apply with `patch -p1` in the runtime source, then build `rexkernel` and `rexxam` for iOS (configure as in the porting
guide; `REXGLUE_IOS_MOLTENVK_LIBRARY` may name an empty placeholder file, as only the Vulkan library links it).
Check `nm -gU` and `nm -u` against the unpatched library: both must match, except that 0019 also imports `atoi` and `getenv`.
