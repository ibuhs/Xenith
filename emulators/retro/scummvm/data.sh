#!/bin/bash
# data.sh <ScummVM's source, built once> <folder>: puts the data files (system) and the licence texts (licenses) there.
# Called by build.sh.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); S=${1:?}; OUT=${2:?}
rm -rf "${OUT:?}/system" "${OUT:?}/licenses"; mkdir -p "$OUT/system" "$OUT/licenses"
# What the backend's scripts/bundle_datafiles.sh takes, without the shaders, which only OpenGL uses. (That script leaves the
# themes out when grep is not GNU's.)
E=$OUT/system/scummvm/extra; TH=$OUT/system/scummvm/theme; mkdir -p "$E" "$TH"
cd "$S"
for f in $(cat dists/engine-data/engine_data*.mk | sed -n 's/^DIST_FILES_LIST += *//p') dists/soundfonts/Roland_SC-55.sf2 backends/vkeybd/packs/vkeybd_default.zip; do cp "$f" "$E/"; done
for f in $(sed -n 's/.*FILE.*"\(gui\/themes\/.*\)".*/\1/p' dists/scummvm.rc); do cp "$f" "$TH/"; done

L=$OUT/licenses; D=$S/backends/platform/libretro/deps
cp "$HERE"/licenses/*.txt "$L/"  # texts the bundled copies leave out
cp "$S/COPYING" "$L/ScummVM.txt"
cp "$S/COPYRIGHT" "$L/ScummVM (copyright holders).txt"
for f in "$S"/LICENSES/*; do n=$(basename "$f"); n=${n#COPYING.}; cp "$f" "$L/ScummVM ($(basename "$n" .txt)).txt"; done
cp "$S/common/lua/COPYRIGHT" "$L/Lua.txt"
cp "$S/graphics/tinygl/LICENSE" "$L/TinyGL.txt"
cp "$S/dists/soundfonts/COPYRIGHT.Roland_SC-55" "$L/Sound font.txt"
while read -r name file; do cp "$D/libretro-deps/$file" "$L/$name.txt"; done <<'LIST'
FluidLite fluidlite/LICENSE
libmad libmad/COPYRIGHT
libfaad libfaad/COPYING
libpng libpng/LICENSE
libjpeg-turbo libjpeg/LICENSE.md
libtheora theora/COPYING
libmpeg2 libmpeg2/COPYING
giflib giflib/COPYING
LIST
# These have it only at the head of their files.
head_of() { awk '/\*\//{print; if (NR > 5) exit; next} {print}' "$1"; }
head_of "$D/libretro-deps/libFLAC/bitreader.c" > "$L/libFLAC.txt"
sed -n '4,32p' "$D/libretro-deps/libz/zlib.h" > "$L/zlib.txt"
head_of "$D/libretro-deps/fribidi/fribidi.c" > "$L/fribidi.txt"
head_of "$D/libretro-common/streams/file_stream.c" > "$L/libretro-common.txt"
for f in "$L"/*.txt; do [ -s "$f" ] || { echo "empty: $f"; exit 1; }; done
