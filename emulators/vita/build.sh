#!/bin/bash
# Builds Xenith's PS Vita emulator part from Hinoki's source: XenithVita.framework, which Xenith loads when it opens.
#   usage: build.sh [--free] [<out folder>]          default: local/emulators/ios
# --free builds it without psvpfstools, which has no licence: for an app given to others (tools/build-edition.sh). It
# then takes .vpk and .zip games, but no encrypted ones (.pkg).
# Hinoki's source is in emulators/vita/Hinoki (tools/vendor_emulators.py copies it there), or HINOKI_SOURCE, or what
# fetch.sh brought to local/emulators/vita/Hinoki. It is only read: it is copied to local/emulators/vita/source and
# changed there by stage.py. XENITH_EMULATOR_WORK moves the work folders (default: local/emulators), VITA_JOBS the number
# of compile jobs (default: all cores).
# Needs Xcode, CMake and glslangValidator (Homebrew: cmake glslang). The first build fetches, all with a fixed version:
# vcpkg with Boost, curl, OpenSSL and zlib, FFmpeg for iOS from Vita3K's ffmpeg-core, zstd, and MoltenVK 1.4.1.
set -euo pipefail
FREE=; if [ "${1:-}" = --free ]; then FREE=--free; shift; fi
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
WORK=${XENITH_EMULATOR_WORK:-$ROOT/local/emulators}/vita; OUT=${1:-$ROOT/local/emulators/ios}
SOURCE=${HINOKI_SOURCE:-$HERE/Hinoki}
[ -d "$SOURCE" ] || SOURCE=$ROOT/local/emulators/vita/Hinoki
[ -d "$SOURCE" ] || { echo "no Hinoki source: run $HERE/fetch.sh"; exit 1; }
mkdir -p "$WORK" "$OUT"; WORK=$(cd "$WORK" && pwd); OUT=$(cd "$OUT" && pwd); SOURCE=$(cd "$SOURCE" && pwd)
JOBS=${VITA_JOBS:-$(sysctl -n hw.ncpu)}
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

python3 "$HERE/stage.py" $FREE "$SOURCE" "$WORK/source"
SRC=$WORK/source

# The frame generation shaders, which Hinoki's own build compiles the same way.
for comp in "$SRC"/vita3k/shaders-builtin/vulkan/fg_*.comp; do
  [ "$comp.spv" -nt "$comp" ] || glslangValidator -V --target-env vulkan1.1 -o "$comp.spv" "$comp" > "$WORK/glslang.log" ||
    { cat "$WORK/glslang.log"; exit 1; }
done

# vcpkg at the version Hinoki's manifest names; its packages for the system Xenith asks for.
BASELINE=$(sed -n 's/.*"builtin-baseline": "\([0-9a-f]*\)".*/\1/p' "$SRC/vcpkg.json")
V=$WORK/vcpkg
[ -d "$V/.git" ] || git clone -q https://github.com/microsoft/vcpkg "$V"
git -C "$V" cat-file -e "$BASELINE^{commit}" 2>/dev/null || git -C "$V" fetch -q origin "$BASELINE"
[ "$(git -C "$V" rev-parse HEAD)" = "$BASELINE" ] || { git -C "$V" checkout -q "$BASELINE"; rm -f "$V/vcpkg"; }
[ -x "$V/vcpkg" ] || "$V/bootstrap-vcpkg.sh" -disableMetrics > "$WORK/vcpkg-bootstrap.log" 2>&1 || { tail -20 "$WORK/vcpkg-bootstrap.log"; exit 1; }
mkdir -p "$WORK/triplets" "$WORK/vcpkg-cache"
sed 's/VCPKG_OSX_DEPLOYMENT_TARGET 15.0/VCPKG_OSX_DEPLOYMENT_TARGET 26.0/' "$SRC/.ci/vcpkg-triplets/arm64-ios.cmake" > "$WORK/triplets/arm64-ios.cmake.new"
# Release only. pipe2 is new in iOS 27: curl's check finds it in a newer SDK, and iOS 26 does not have it.
cat >> "$WORK/triplets/arm64-ios.cmake.new" <<'TRIPLET'
set(VCPKG_BUILD_TYPE release)
set(VCPKG_CMAKE_CONFIGURE_OPTIONS "-DHAVE_PIPE2=0")
TRIPLET
cmp -s "$WORK/triplets/arm64-ios.cmake.new" "$WORK/triplets/arm64-ios.cmake" || cp "$WORK/triplets/arm64-ios.cmake.new" "$WORK/triplets/arm64-ios.cmake"
rm "$WORK/triplets/arm64-ios.cmake.new"
export VCPKG_BINARY_SOURCES="clear;files,$WORK/vcpkg-cache,readwrite" VCPKG_DISABLE_METRICS=1 VCPKG_MAX_CONCURRENCY=$JOBS

# The two prebuilt libraries, put where Hinoki's CMake would download them to without looking at what it got.
B=$WORK/build; DL=$WORK/downloads; mkdir -p "$B/external" "$DL"
pinned() {  # pinned <file> <SHA-256> <url> <name in the build folder>
  [ -f "$DL/$1" ] || { curl -fsSL -o "$DL/$1.part" "$3" && mv "$DL/$1.part" "$DL/$1"; }
  local sum; sum=$(shasum -a 256 "$DL/$1" | cut -d' ' -f1)
  [ "$sum" = "$2" ] || { echo "$DL/$1 is not the file this part was written for (SHA-256 $sum, not $2)"; exit 1; }
  [ -z "$4" ] || cmp -s "$DL/$1" "$B/external/$4" || cp -c "$DL/$1" "$B/external/$4"
}
pinned MoltenVK-ios-1.4.1.tar 54336b90212c390ed5935c96460aed3bf651ad7d3c0f0e956586ce18e9c0b701 \
  https://github.com/KhronosGroup/MoltenVK/releases/download/v1.4.1/MoltenVK-ios.tar MoltenVK-ios.tar
pinned ffmpeg-core-eaf918c-copyright.txt b634ab5640e258563c536e658cad87080553df6f34f62269a21d554844e58bfe \
  https://raw.githubusercontent.com/Vita3K/ffmpeg-core/eaf918c/copyright ""
pinned ffmpeg-ios-arm64-eaf918c.zip 0336febb4a0f48bb47eb5430a585f4a56fc40d61d78c7d2c45d59cd4169b9270 \
  https://github.com/Vita3K/ffmpeg-core/releases/download/eaf918c/ffmpeg-ios-arm64.zip ffmpeg.zip

# Hinoki's app, unsigned; then its program becomes the part. xenith/prefix.h gives SDL's and Hinoki's Objective-C classes
# names of their own in every C-family file.
PREFIX="-include $SRC/xenith/prefix.h"
MODE=$(cat "$B/xenith-mode" 2>/dev/null || true)  # the two kinds have different lists of files
if [ ! -f "$B/Vita3K.xcodeproj/project.pbxproj" ] || [ "$MODE" != "$FREE" ]; then
  cmake -S "$SRC" -B "$B" -G Xcode -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_SYSTEM_PROCESSOR=arm64 \
    -DCMAKE_TOOLCHAIN_FILE="$V/scripts/buildsystems/vcpkg.cmake" -DVCPKG_TARGET_TRIPLET=arm64-ios \
    -DVCPKG_OVERLAY_TRIPLETS="$WORK/triplets" -DUSE_LTO=NEVER -DCMAKE_DISABLE_PRECOMPILE_HEADERS=ON \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_XCODE_GENERATE_SCHEME=OFF \
    -DCMAKE_C_FLAGS="$PREFIX" -DCMAKE_CXX_FLAGS="$PREFIX" -DCMAKE_OBJC_FLAGS="$PREFIX" -DCMAKE_OBJCXX_FLAGS="$PREFIX" \
    > "$WORK/cmake.log" 2>&1 || { grep -A8 -E "CMake Error|error:" "$WORK/cmake.log" | head -40; exit 1; }
  echo "$FREE" > "$B/xenith-mode"
fi
xcodebuild -project "$B/Vita3K.xcodeproj" -target vita3k -configuration Release -sdk iphoneos -parallelizeTargets -jobs "$JOBS" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= COMPILER_INDEX_STORE_ENABLE=NO -IDEBuildingContinueBuildingAfterErrors=YES build > "$WORK/xcode.log" 2>&1 ||
  { grep -E "error:|Error:|Undefined symbols|ld: " "$WORK/xcode.log" | sort -u | head -30; sed -n '/build commands failed/,$p' "$WORK/xcode.log" | head; exit 1; }
APP=$(find "$B" -type d -name Vita3K.app -path '*Release-iphoneos*' | head -1)
[ -n "$APP" ] && [ -x "$APP/Vita3K" ] || { echo "no Vita3K.app in $B"; exit 1; }
python3 "$HERE/relink.py" --find "$WORK/xcode.log" "$WORK/link-command.txt"
GLUE=$WORK/glue; mkdir -p "$GLUE"
python3 "$HERE/relink.py" "$WORK/link-command.txt" "$GLUE/XenithVita" > "$GLUE/link.sh"
bash "$GLUE/link.sh" > "$GLUE/link.log" 2>&1 || { tail -20 "$GLUE/link.log"; exit 1; }

FW=$OUT/XenithVita.framework
rm -rf "$FW"; mkdir -p "$FW"
cp "$GLUE/XenithVita" "$FW/XenithVita"
# Hinoki's data, shaders and texts; not its program, signature or icons.
for item in "$APP"/*; do
  case $(basename "$item") in
    Vita3K|Info.plist|_CodeSignature|embedded.mobileprovision|PlugIns|Frameworks|Metadata.appintents|AppIcon*|Assets.car|PkgInfo) ;;
    *) cp -cRp "$item" "$FW/";;
  esac
done
rm -rf "$FW"/icons/*.svg "$FW/data/gui-configs"  # of Vita3K's desktop window, which is not in here
rmdir "$FW/data" 2>/dev/null || true
# Licences, for Xenith's Licenses and Credits.
LIC=$FW/Licenses; mkdir -p "$LIC"
cp "$SRC/COPYING.txt" "$LIC/Hinoki and Vita3K (GPL-2.0-or-later).txt"
E=$SRC/external
while IFS='|' read -r name file; do
  [ -f "$file" ] || { echo "no licence of $name at $file"; exit 1; }
  cp "$file" "$LIC/$name.txt"
done <<LICENCES
Boost (BSL-1.0)|$E/boost/LICENSE_1_0.txt
Capstone (BSD-3-Clause)|$E/capstone/LICENSE.TXT
Capstone, LLVM parts|$E/capstone/LICENSE_LLVM.TXT
concurrentqueue (BSD-2-Clause)|$E/concurrentqueue/LICENSE.md
cubeb (ISC)|$E/cubeb/LICENSE
ddspp (MIT)|$E/ddspp/LICENSE
dynarmic (0BSD)|$E/dynarmic/LICENSE.txt
fmt (MIT)|$E/fmt/LICENSE
glslang|$E/glslang/LICENSE.txt
libb64 (public domain)|$E/psvpfstools/libb64/LICENSE
LibAtrac9 (MIT)|$E/LibAtrac9/LICENSE
libfat16 (MIT)|$E/libfat16/LICENSE
mcl (MIT)|$E/dynarmic/externals/mcl/LICENSE
miniz (MIT)|$E/miniz/LICENSE
oaknut (MIT)|$E/dynarmic/externals/oaknut/LICENSE
printf (MIT)|$E/printf/LICENSE
psp2rela (MIT)|$E/vita-toolchain/psp2rela/LICENSE
pugixml (MIT)|$E/pugixml/LICENSE.md
robin-map (MIT)|$E/dynarmic/externals/robin-map/LICENSE
SDL 3 (Zlib)|$E/sdl/LICENSE.txt
spdlog (MIT)|$E/spdlog/LICENSE
SPIRV-Cross (Apache-2.0)|$E/SPIRV-Cross/LICENSE
stb (MIT)|$E/stb/LICENSE
substitute|$E/substitute/LICENSE.txt
Tracy (BSD-3-Clause)|$E/tracy/LICENSE
vita-toolchain (MIT)|$E/vita-toolchain/COPYING
VulkanMemoryAllocator-Hpp (CC0-1.0)|$E/VulkanMemoryAllocator-Hpp/LICENSE
xxHash (BSD-2-Clause)|$E/xxHash/LICENSE
yaml-cpp (MIT)|$E/yaml-cpp/LICENSE
LICENCES
tar xOf "$B/external/MoltenVK-ios.tar" MoltenVK/LICENSE > "$LIC/MoltenVK (Apache-2.0).txt"
cp "$DL/ffmpeg-core-eaf918c-copyright.txt" "$LIC/FFmpeg (LGPL-2.1-or-later).txt"
for port in curl openssl zlib; do
  cp "$B/vcpkg_installed/arm64-ios/share/$port/copyright" "$LIC/$port.txt"
done
cat > "$LIC/Hinoki, credits.txt" <<'TEXT'
Hinoki by oledz-i (https://github.com/oledz-i/Hinoki), commit 13f420fb9a85, a version of Vita3K (https://vita3k.org) for
iOS, under the GPL-2.0-or-later. Changed for Xenith: see emulators/vita/stage.py in Xenith's source.
Its JIT region pool, guest memory reservation and audio session come from Tsubomi by 125hz
(https://github.com/125hz/Tsubomi), also a version of Vita3K; its repository holds the GPL's version 2 and the files used
here say "either version 2 of the License, or (at your option) any later version". Some game fixes come from Vita3K-Plus by
nckstwrt. dlmalloc by Doug Lea (public domain). FFmpeg as built by https://github.com/Vita3K/ffmpeg-core (eaf918c).
psvpfsparser by motoharu-gosuto (https://github.com/motoharu-gosuto/psvpfstools), used by Vita3K; its authors state no
licence. libzRIF, in the same folder, is based on PkgDecrypt by weaknespase and St4rk
(https://github.com/st4rk/PkgDecrypt), which is under this licence:

MIT License

Copyright (c) 2016 st4rk

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
TEXT
cat > "$FW/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>XenithVita</string>
  <key>CFBundleIdentifier</key><string>org.xenith.ios.vita</string>
  <key>CFBundleName</key><string>PlayStation Vita</string>
  <key>CFBundleDisplayName</key><string>Xenith</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>3.0.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>MinimumOSVersion</key><string>26.0</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
</dict>
</plist>
PLIST
echo "PS Vita part: $(du -sh "$FW" | cut -f1) (Hinoki 13f420f)"
