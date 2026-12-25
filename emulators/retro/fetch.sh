#!/bin/bash
# Fetches everything build.sh needs that is not in this repository, so nothing has to be collected by hand:
#
#   - the libretro cores' iOS builds, and Manic EMU's shaders, palettes, icons and arcade cheat files, from Manic EMU's
#     repository at the commit below. Every core is checked against the SHA-256 that repository gives for it.
#   - librashader, from the PlayStation 2 part's build (run emulators/ps2/build.sh first)
#   - MoltenVK, from the copy of DolphiniOS in this repository
#   - Handy, ProSystem and ScummVM, built from their source by the scripts beside this one
#
#   fetch.sh [<folder>]            local/emulators/retro is the default, where build.sh looks
#   fetch.sh --sources <folder>    the cores' own source code instead: a clone of each from SOURCES.md
#
# What is there already is kept, so it can be started again after a broken connection. About 550 MB.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); T=$(cd "$HERE/../.." && pwd)
if [ "${1:-}" = --sources ]; then
  TO=${2:?where to}; mkdir -p "$TO"
  grep -oE '\(https://github.com/[^)]+\)' "$HERE/SOURCES.md" | tr -d '()' | grep -v ManicEMU | sort -u | while read -r url; do
    [ -d "$TO/$(basename "$url")" ] || git clone --depth 1 --recurse-submodules --shallow-submodules "$url" "$TO/$(basename "$url")"
  done
  exit
fi
OUT=${1:-$T/local/emulators/retro}; mkdir -p "$OUT/cores"; OUT=$(cd "$OUT" && pwd)
COMMIT=083254ea2be2195fec5035bdf88dbc61a8b67ead; REPO=Manic-EMU/ManicEMU
CORES="nestopia bsnes mgba bismuth snes9x mesen-s gambatte vbam gpsp melondsds desmume azahar pcsx.rearmed mednafen.psx.hw clownmdemu
  picodrive gearsystem mednafen.pce fbneo mame mupen64plus.next flycast mednafen.saturn yabause mednafen.wswan mednafen.ngp mednafen.vb
  stella dosbox.pure"
ICONS="airplay autorotate cheat controller core fastforward flex-fill hidecontrols importgamesave manuals online proportions quickload
  quit refresh retroachievements rewind rumble savestate screenshot shaders skin triggerpro viewsavestates volume"

# The files, with their large ones as pointers: a clone without contents, then only the folders used.
M=$OUT/manic-emu
export GIT_LFS_SKIP_SMUDGE=1
if [ ! -d "$M/.git" ]; then
  git init -q "$M"; git -C "$M" remote add origin "https://github.com/$REPO.git"
fi
git -C "$M" sparse-checkout set --no-cone /LICENSE /System.core/NESPalettes/ /System.core/Libretro/shaders/default/ \
  /System.core/Libretro/system/fbneo/cheats/ /System.core/Libretro/system/mame/cheat/ \
  /ManicEmu/ManicEmu/Resources/Assets.xcassets/Symbols/ $(for c in $CORES; do echo "/Cores/$c.libretro.framework/"; done)
if [ "$(git -C "$M" rev-parse -q --verify HEAD || true)" != $COMMIT ]; then
  git -C "$M" fetch -q --depth 1 --filter=blob:none origin $COMMIT
  git -C "$M" checkout -q FETCH_HEAD
fi

# A pointer names the file's SHA-256; the file comes from GitHub and counts only when it matches.
real() {  # <path in the repository> <where to>
  local from=$M/$1 sum
  if ! head -c 40 "$from" | grep -q "^version https://git-lfs"; then cp "$from" "$2"; return; fi
  sum=$(sed -n 's/^oid sha256://p' "$from")
  if [ -f "$2" ] && [ "$(shasum -a 256 "$2" | cut -c1-64)" = "$sum" ]; then return; fi
  curl -fsSL --retry 3 -o "$2.part" "https://media.githubusercontent.com/media/$REPO/$COMMIT/$1"
  if [ "$(shasum -a 256 "$2.part" | cut -c1-64)" != "$sum" ]; then echo "$1 did not arrive whole" >&2; rm -f "$2.part"; return 1; fi
  mv "$2.part" "$2"
}
core() {
  local name=$1.libretro; mkdir -p "$OUT/cores/$name.framework"
  real "Cores/$name.framework/Info.plist" "$OUT/cores/$name.framework/Info.plist"
  real "Cores/$name.framework/$name" "$OUT/cores/$name.framework/$name"; chmod +x "$OUT/cores/$name.framework/$name"
  echo "core $1"
}
export -f real core; export M OUT REPO COMMIT
echo $CORES | tr ' ' '\n' | xargs -P 6 -I {} bash -c 'set -euo pipefail; core {}'

mkdir -p "$OUT"/manic/{Shaders,Palettes,icons,System/fbneo,System/mame}
L=$M/System.core/Libretro
cp "$M/LICENSE" "$OUT/manic/"
rsync -a "$M/System.core/NESPalettes/" "$OUT/manic/Palettes/"
while read -r f; do
  for kind in slang glsl ""; do
    [ -n "$kind" ] || { echo "shader $f is missing" >&2; exit 1; }
    if [ -f "$L/shaders/default/$kind/$f" ]; then mkdir -p "$OUT/manic/Shaders/$(dirname "$f")"; cp "$L/shaders/default/$kind/$f" "$OUT/manic/Shaders/$f"; break; fi
  done
done < "$HERE/shaders.txt"
rsync -a "$L/system/fbneo/cheats" "$OUT/manic/System/fbneo/"; rsync -a "$L/system/mame/cheat" "$OUT/manic/System/mame/"
for i in $ICONS; do rsync -a "$M/ManicEmu/ManicEmu/Resources/Assets.xcassets/Symbols/${i}_icon.symbols.symbolset/" "$OUT/manic/icons/manic-$i.symbolset/"; done
(cd "$M" && grep -rlI "^version https://git-lfs" System.core ManicEmu 2>/dev/null || true) | while read -r f; do  # large ones among them
  case $f in
    System.core/NESPalettes/*) to=Palettes/${f#System.core/NESPalettes/};;
    System.core/Libretro/system/*) to=System/${f#System.core/Libretro/system/};; *) continue;;
  esac
  real "$f" "$OUT/manic/$to"
done
echo "shaders, palettes, icons, cheat files"

V=$T/emulators/wii/DolphiniOS/Externals/MoltenVK-iOS/MoltenVK.xcframework
for pair in ios:ios-arm64 "sim:$(cd "$V" && ls -d *simulator | head -1)"; do
  mkdir -p "$OUT/moltenvk/${pair%%:*}"; rsync -a "$V/${pair#*:}/MoltenVK.framework" "$OUT/moltenvk/${pair%%:*}/"
done
echo "MoltenVK"

B=$T/local/emulators/ps2/source/platforms/ios/build/core-device
if [ -f "$B/3rdparty/librashader/cargo/aarch64-apple-ios/release/liblibrashader_capi.a" ]; then
  mkdir -p "$OUT/librashader"
  cp "$B/3rdparty/librashader/cargo/aarch64-apple-ios/release/liblibrashader_capi.a" "$OUT/librashader/ios.a"
  cp "$B"/_deps/librashader_src-src/{include/librashader.h,LICENSE.md,LICENSE-GPL.md} "$OUT/librashader/"
  python3 "$HERE/simulator_archive.py" "$OUT/librashader/ios.a" "$OUT/librashader/sim.a"
  echo "librashader"
else
  echo "librashader is missing: run emulators/ps2/build.sh, then this again" >&2; exit 1
fi
if [ "$OUT" = "$T/local/emulators/retro" ]; then
  cd "$T"; for c in handy prosystem scummvm; do bash "$HERE/$c/build.sh"; echo "core $c"; done
fi
echo "ready: bash emulators/retro/build.sh iphoneos local/emulators/ios"
