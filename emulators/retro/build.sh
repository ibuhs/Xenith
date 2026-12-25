#!/bin/bash
# Builds Xenith's part for the small consoles (NES, SNES, Game Boy, Color, Advance, Nintendo DS and 3DS, PlayStation, Mega
# Drive, Master System, Game Gear, PC Engine, arcade, Nintendo 64, Dreamcast, Saturn, WonderSwan, Neo Geo Pocket, Virtual Boy,
# Atari 2600, 7800 and Lynx, DOS, ScummVM) and puts the libretro cores it uses beside it.
#
#   build.sh iphoneos|iphonesimulator <out> [<folder with the cores>]
#
# The cores are <name>.libretro.framework folders for iOS; local/emulators/retro/cores is the default. nestopia, bsnes and
# mgba have to be there; the others (CORES below) are offered in the menu when they are. For the simulator the same code is
# marked as the simulator's, for tests: the cores call only the system's libraries.
#
# azahar and melondsds make code while they run: core_jit.py has them take the memory for it from Xenith. azahar draws with
# Vulkan, for which local/emulators/retro/moltenvk/ios and sim hold MoltenVK.framework (1.2.8).
#
# local/emulators/retro/librashader: ios.a and sim.a, the RetroArch shader library (simulator_archive.py makes sim.a).
# libchdr: a copy of PPSSPP's (BSD licence), to look into .chd discs. arcade.tsv: the sets the arcade cores know.
# local/emulators/retro/manic: Shaders, Palettes, System (cheat files for arcade games) and icons of Manic EMU (AGPL-3.0, not part of this repository).
# Without them the part has Xenith's own controls, no built-in shaders or palettes, and the system's symbols.
# Files already in <out> are written over, nothing there is deleted.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); T=$(cd "$HERE/../.." && pwd)
SDK=${1:?iphoneos or iphonesimulator}; OUT=${2:?where to}; CORES=${3:-$T/local/emulators/retro/cores}
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
if [ "$SDK" = iphoneos ]; then TARGET=arm64-apple-ios26.0; PLATFORM=iPhoneOS
else TARGET=arm64-apple-ios26.0-simulator; PLATFORM=iPhoneSimulator; fi
FW=$OUT/XenithRetro.framework
LOCAL=$T/local/emulators/retro; MANIC=$LOCAL/manic
OBJ=$LOCAL/obj-$SDK
rm -rf "$FW/Licenses"; mkdir -p "$FW/Licenses" "$OBJ"
RC=$HERE/rcheevos
{
  for f in "$HERE"/*.mm; do echo "$f"; done
  find "$RC/src" -name '*.c'
  echo "$HERE/libchdr/unity.c"
} | while read -r f; do
  o=$OBJ/$(echo "${f#"$HERE"/}" | tr '/' '_').o
  # Again only when it, or a header, is newer.
  if [ ! -f "$o" ] || [ "$f" -nt "$o" ] || [ -n "$(find "$HERE" -name '*.h' -newer "$o" -print -quit)" ]; then printf '%s\0%s\0' "$f" "$o"; fi
done > "$OBJ/list"
export HERE_DIR=$HERE SDK_NAME=$SDK TARGET_NAME=$TARGET RC
xargs -0 -n 2 -P 6 bash -c '
  common=(xcrun --sdk "$SDK_NAME" clang -target "$TARGET_NAME" -O2 -fvisibility=hidden -I "$RC/include" -I "$RC/src" -I "$HERE_DIR")
  case $1 in
    *.mm) "${common[@]}" -std=c++20 -fobjc-arc -Wall -DRC_CLIENT_SUPPORTS_HASH -c "$1" -o "$2" ;;
    */libchdr/*) L=$HERE_DIR/libchdr
      "${common[@]}" -std=c11 -w -I "$L/include" -I "$L/deps/miniz-3.1.2" -I "$L/deps/zstd-1.5.7" -I "$L/deps/lzma-26.02/include" -c "$1" -o "$2" ;;
    *) "${common[@]}" -std=c11 -w -DRC_DISABLE_LUA -DRC_CLIENT_SUPPORTS_HASH -c "$1" -o "$2" ;;
  esac' _ < "$OBJ/list"
[ "$SDK" = iphoneos ] && SHADERS=$LOCAL/librashader/ios.a || SHADERS=$LOCAL/librashader/sim.a
xcrun --sdk "$SDK" clang++ -target $TARGET -dynamiclib "$OBJ"/*.o "$SHADERS" \
  -o "$FW/XenithRetro" -install_name @rpath/XenithRetro.framework/XenithRetro -Wl,-dead_strip \
  -Wl,-exported_symbol,_OBJC_CLASS_\$_XenithRetro -Wl,-exported_symbol,_OBJC_METACLASS_\$_XenithRetro \
  -framework UIKit -framework Foundation -framework QuartzCore -framework Metal -framework AVFoundation \
  -framework CoreGraphics -framework GameController -framework AudioToolbox -framework PDFKit -framework Security \
  -framework UniformTypeIdentifiers -framework CoreMotion -framework Accelerate -lz 2> >(grep -v "no platform load command" >&2)
cp "$HERE"/licenses/*.txt "$FW/Licenses/"
cp "$LOCAL/librashader/LICENSE.md" "$FW/Licenses/librashader (shaders).txt"
cp "$HERE/arcade.tsv" "$FW/"
rm -rf "$FW/Skins" "$FW/Licenses/Manic EMU (skins, icons, shaders).txt"  # of builds before 95
for d in Shaders Palettes System; do
  if [ -d "$MANIC/$d" ]; then rsync -a --delete "$MANIC/$d/" "$FW/$d/"; fi
done
if [ -d "$MANIC" ]; then cp "$MANIC/LICENSE" "$FW/Licenses/Manic EMU (icons, shaders, palettes).txt"; fi
if [ -d "$MANIC/icons" ]; then
  CATALOG=$OBJ/Icons.xcassets; mkdir -p "$CATALOG"
  rsync -a "$MANIC/icons/" "$CATALOG/"
  echo '{"info":{"author":"xcode","version":1}}' > "$CATALOG/Contents.json"
  xcrun actool "$CATALOG" --compile "$FW" --platform "$SDK" --minimum-deployment-target 26.0 --target-device iphone \
    --target-device ipad --output-format human-readable-text > "$OBJ/actool.log" || { cat "$OBJ/actool.log"; exit 1; }
fi
cat > "$FW/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>XenithRetro</string>
  <key>CFBundleIdentifier</key><string>org.xenith.ios.retro</string>
  <key>CFBundleName</key><string>Retro Consoles</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>MinimumOSVersion</key><string>26.0</string>
  <key>CFBundleSupportedPlatforms</key><array><string>$PLATFORM</string></array>
</dict>
</plist>
PLIST
if [ -d "$LOCAL/scummvm/scummvm.libretro.framework" ]; then  # scummvm/build.sh made it, with its data and licences
  mkdir -p "$FW/System/scummvm"; rsync -a --delete "$LOCAL/scummvm/system/scummvm/" "$FW/System/scummvm/"
  for f in "$LOCAL"/scummvm/licenses/ScummVM.txt "$LOCAL"/scummvm/licenses/*.txt; do
    [ "$f" = "$LOCAL/scummvm/licenses/ScummVM.txt" ] && [ -s "$OBJ/scummvm.txt" ] && [ -n "${SEEN:-}" ] && continue
    [ -n "${SEEN:-}" ] || : > "$OBJ/scummvm.txt"; SEEN=1
    printf '\n---- %s ----\n\n' "$(basename "$f" .txt)" >> "$OBJ/scummvm.txt"; cat "$f" >> "$OBJ/scummvm.txt"
  done
  cp "$OBJ/scummvm.txt" "$FW/Licenses/ScummVM (adventures).txt"
fi
CORES_THERE=()
for core in nestopia bsnes mgba bismuth snes9x mesen-s gambatte vbam gpsp melondsds desmume azahar pcsx.rearmed mednafen.psx.hw clownmdemu picodrive \
  gearsystem mednafen.pce fbneo mame mupen64plus.next flycast mednafen.saturn yabause mednafen.wswan mednafen.ngp mednafen.vb handy \
  stella prosystem dosbox.pure scummvm; do
  FROM=$CORES/$core.libretro.framework; [ $core != scummvm ] || FROM=$LOCAL/scummvm/$core.libretro.framework; TO=$OUT/$core.libretro.framework
  if [ ! -d "$FROM" ]; then
    case $core in nestopia|bsnes|mgba) echo "missing: $FROM"; exit 1 ;; *) continue ;; esac
  fi
  CORES_THERE+=("$TO")
  mkdir -p "$TO"
  cp "$FROM/Info.plist" "$TO/"
  if [ "$SDK" = iphoneos ]; then
    cp "$FROM/$core.libretro" "$TO/"
  else
    vtool -set-build-version iossim 14.0 26.0 -replace -output "$TO/$core.libretro" "$FROM/$core.libretro" 2>/dev/null
    plutil -replace CFBundleSupportedPlatforms -json '["iPhoneSimulator"]' "$TO/Info.plist"
  fi
  case $core in
    melondsds|azahar|mupen64plus.next|flycast|dosbox.pure) python3 "$HERE/core_jit.py" "$TO/$core.libretro" ;;
    pcsx.rearmed) python3 "$HERE/core_trace.py" "$TO/$core.libretro" ;;
  esac
  codesign -f -s - "$TO" 2>/dev/null  # Xenith's own signature follows when the app is signed
done
[ "$SDK" = iphoneos ] && VULKAN=$LOCAL/moltenvk/ios/MoltenVK.framework || VULKAN=$LOCAL/moltenvk/sim/MoltenVK.framework
if [ -d "$VULKAN" ] && [ ! -d "$OUT/MoltenVK.framework" ]; then  # the GameCube and Wii part brings the same one
  rsync -a "$VULKAN" "$OUT/"
  codesign -f -s - "$OUT/MoltenVK.framework" 2>/dev/null
fi
codesign -f -s - "$FW" 2>/dev/null
echo "retro part: $(du -shc "$FW" "${CORES_THERE[@]}" | tail -1 | cut -f1), ${#CORES_THERE[@]} cores"
