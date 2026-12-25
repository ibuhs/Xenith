#!/bin/bash
# Builds ScummVM (GPL-3.0-or-later) as a libretro core for Xenith's retro part.
#
#   build.sh            the framework for iOS, the data files, the licences: local/emulators/retro/scummvm
#   build.sh macosx     the same core for this Mac, for test/run.sh: local/emulators/retro/scummvm/work/mac/scummvm.libretro
#
# The source is ScummVM's own release with its own libretro backend, at the commit below, changed by scummvm.patch and
# with libretro-xenith.cpp added (NOTES.md says what and why). It brings its libraries itself (libretro-deps and libretro-common, at the commits its dependencies.mk
# names); only the system's libraries are linked. No OpenGL: every picture is drawn in software, and the engines that need
# OpenGL (HPL1, TWP) are not in it. SCUMMVM_JOBS: compile jobs, 6 when not given.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); T=$(cd "$HERE/../../.." && pwd)
COMMIT=7d2709da5136866589f7602f5f5a7b17de03420e  # v2026.4.0
VERSION=2026.4.0
MIN_IOS=15.0
PLATFORM=${1:-iphoneos}; JOBS=${SCUMMVM_JOBS:-6}
OUT=$T/local/emulators/retro/scummvm; WORK=$OUT/work; SRC=$WORK/src
mkdir -p "$WORK"

if [ "$(git -C "$SRC" rev-parse HEAD 2>/dev/null || true)" != $COMMIT ]; then
  rm -rf "${SRC:?}"; git init -q "$SRC"
  git -C "$SRC" remote add origin https://github.com/scummvm/scummvm
  git -C "$SRC" fetch -q --depth 1 origin $COMMIT
  git -C "$SRC" checkout -q FETCH_HEAD
fi

case $PLATFORM in
  iphoneos) TREE=$WORK/ios; SDK=iphoneos; TARGET=arm64-apple-ios$MIN_IOS; KIND=ios-arm64 ;;
  macosx) TREE=$WORK/mac; SDK=macosx; TARGET=arm64-apple-macos13.0; KIND=osx ;;
  *) echo "iphoneos or macosx"; exit 1 ;;
esac
# A copy of its own for each platform (a clone, which takes no room), made again when the patch is another one.
STAMP="$COMMIT $(cat "$HERE/scummvm.patch" "$HERE"/libretro-xenith.* | shasum | cut -d' ' -f1)"
if [ "$(cat "$TREE/.xenith" 2>/dev/null || true)" != "$STAMP" ]; then
  rm -rf "${TREE:?}"; cp -c -R "$SRC" "$TREE"
  git -C "$TREE" checkout -q -f . ; git -C "$TREE" clean -fdxq
  git -C "$TREE" apply "$HERE/scummvm.patch"
  cp "$HERE/libretro-xenith.h" "$TREE/backends/platform/libretro/include/"
  cp "$HERE/libretro-xenith.cpp" "$TREE/backends/platform/libretro/src/"
  echo "$STAMP" > "$TREE/.xenith"
fi
cd "$TREE/backends/platform/libretro"
# The backend fetches its libraries as soon as make reads its files. Two of them take TARGET_OS_MAC, which means any Apple
# system now, for a Mac before Mac OS X.
make -n platform=$KIND FORCE_OPENGLNONE=1 clean > /dev/null 2> "$WORK/$PLATFORM.log" || { tail "$WORK/$PLATFORM.log"; exit 1; }
for f in libpng/pngpriv.h freetype/src/gzip/zconf.h; do
  ! grep -q TARGET_OS_MAC deps/libretro-deps/$f || sed -i '' 's/defined(TARGET_OS_MAC)/defined(MAC_OS_CLASSIC)/' deps/libretro-deps/$f
done
SYSROOT=$(xcrun --sdk $SDK --show-sdk-path)
# exit, abort and a failed assert within the core end the game, not the app: libretro-xenith.cpp has functions for them, and
# the linker gives them the names. Names of our own source folders must not be in the binary.
make -j"$JOBS" platform=$KIND FORCE_OPENGLNONE=1 HAVE_NEON=1 TARGET_64BIT=1 DEBUG_ALLOW_DIRTY_SUBMODULES=1 IOSSDK="$SYSROOT" MINVERSION= TARGET=scummvm.libretro \
  CC="$(xcrun --sdk $SDK -f clang) -target $TARGET -isysroot $SYSROOT -ffile-prefix-map=$TREE=scummvm ${SCUMMVM_FLAGS:-}" \
  CXX="$(xcrun --sdk $SDK -f clang++) -target $TARGET -isysroot $SYSROOT -ffile-prefix-map=$TREE=scummvm ${SCUMMVM_FLAGS:-}" \
  LDFLAGS="-dynamiclib -install_name @rpath/scummvm.libretro.framework/scummvm.libretro -Wl,-dead_strip -Wl,-x \
    -Wl,-exported_symbols_list,$HERE/exports.txt \
    -Wl,-alias,_xenith_core_exit,_exit -Wl,-alias,_xenith_core_abort,_abort -Wl,-alias,_xenith_core_assert,___assert_rtn" \
  "${@:2}" > "$WORK/$PLATFORM.log" 2>&1 || { grep -n "error:\|Error \|Undefined\|duplicate symbol" "$WORK/$PLATFORM.log" | cut -c1-300 | head -12; echo "failed: $WORK/$PLATFORM.log"; exit 1; }
CORE=$PWD/scummvm.libretro
if otool -L "$CORE" | tail -n +3 | grep -v "^	/usr/lib/\|^	/System/Library/"; then echo "a library that is not the system's"; exit 1; fi
if strings -a "$CORE" | grep -m1 -F "$HOME/"; then echo "a path of this Mac in the core"; exit 1; fi
if [ $PLATFORM = macosx ]; then rm -f "$WORK/mac/scummvm.libretro"; cp "$CORE" "$WORK/mac/scummvm.libretro"; ls -lh "$WORK/mac/scummvm.libretro"; exit; fi

FW=$OUT/scummvm.libretro.framework
rm -rf "${FW:?}"; mkdir -p "$FW"
xcrun strip -x -o "$FW/scummvm.libretro" "$CORE"
cat > "$FW/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>scummvm.libretro</string>
  <key>CFBundleIdentifier</key><string>scummvm.libretro</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>scummvm.libretro</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>MinimumOSVersion</key><string>$MIN_IOS</string>
</dict>
</plist>
PLIST
codesign -f -s - "$FW"
bash "$HERE/data.sh" "$TREE" "$OUT"
du -sh "$FW" "$OUT/system" "$OUT/licenses"
