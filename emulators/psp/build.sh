#!/bin/bash
# Builds Xenith's PSP part from PPSSPP's source: XenithPSP.framework, which Xenith loads when it opens.
#   usage: build.sh [<out folder>]          default: local/emulators/ios
# PPSSPP's source is in emulators/psp/PPSSPP (tools/vendor_emulators.py copies it there), or PPSSPP_SOURCE. It is only
# read: it is copied to local/emulators/psp/source and changed there by stage.py. XENITH_EMULATOR_WORK moves the work
# folders (default: local/emulators).
# Needs what PPSSPP's own iOS build needs: Xcode, CMake and Ninja.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
SOURCE=${PPSSPP_SOURCE:-$HERE/PPSSPP}
WORK=${XENITH_EMULATOR_WORK:-$ROOT/local/emulators}/psp; OUT=${1:-$ROOT/local/emulators/ios}
mkdir -p "$WORK" "$OUT"; OUT=$(cd "$OUT" && pwd)
SOURCE=$(cd "$SOURCE" && pwd)
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

python3 "$HERE/stage.py" "$SOURCE" "$WORK/source"
SRC=$WORK/source; BUILD=$WORK/build

# PPSSPP's version, which its CMake takes from git (the copy has no .git): from the checkout, or from UPSTREAM.txt.
if [ -e "$SOURCE/.git" ]; then VERSION=$(git -C "$SOURCE" describe --always --tags 2>/dev/null || true)
else VERSION=$(sed -n 's/^Describe: //p' "$SOURCE/UPSTREAM.txt" 2>/dev/null || true); fi
mkdir -p "$BUILD"
if [ -n "$VERSION" ] && ! grep -q "\"$VERSION\"" "$BUILD/git-version.cpp" 2>/dev/null; then
  printf 'const char *PPSSPP_GIT_VERSION = "%s";\n\n// If you don'"'"'t want this file to update/recompile, change to 1.\n#define PPSSPP_GIT_VERSION_NO_UPDATE 1\n' \
    "$VERSION" > "$BUILD/git-version.cpp"
fi

# PPSSPP's own iOS build (its CMake, as its README gives it), with its Objective-C classes renamed (xenith/prefix.h).
PREFIX="-include $SRC/xenith/prefix.h"
if [ ! -f "$BUILD/build.ninja" ]; then
  cmake -S "$SRC" -B "$BUILD" -G Ninja -DCMAKE_TOOLCHAIN_FILE="$SRC/cmake/Toolchains/ios.cmake" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_FLAGS="$PREFIX" -DCMAKE_CXX_FLAGS="$PREFIX" > "$WORK/configure.log" 2>&1 ||
    { tail -30 "$WORK/configure.log"; exit 1; }
fi
ninja -C "$BUILD" PPSSPP > "$WORK/build.log" 2>&1 || { grep -E "error:|FAILED" "$WORK/build.log" | head -30; exit 1; }
APP=$BUILD/PPSSPP.app
[ -d "$APP/assets" ] || { echo "no PPSSPP.app with assets in $BUILD"; exit 1; }

# The part: PPSSPP's program with the glue in it, exporting only the class Xenith asks for.
GLUE=$WORK/glue; mkdir -p "$GLUE"
ninja -C "$BUILD" -t commands PPSSPP | tail -1 > "$GLUE/link-command.txt"
(cd "$BUILD" && python3 "$HERE/relink.py" "$GLUE/link-command.txt" "$GLUE/XenithPSP") > "$GLUE/link.sh"
(cd "$BUILD" && bash "$GLUE/link.sh") > "$GLUE/link.log" 2>&1 || { tail -20 "$GLUE/link.log"; exit 1; }

FW=$OUT/XenithPSP.framework
rm -rf "$FW"; mkdir -p "$FW"
cp "$GLUE/XenithPSP" "$FW/XenithPSP"
cp -cRp "$APP/assets" "$FW/assets"
# Licences, for Xenith's Licenses and Credits: PPSSPP's own and those of the libraries linked into the part.
LIC=$FW/Licenses; mkdir -p "$LIC"
cp "$SRC/LICENSE.TXT" "$LIC/PPSSPP (GPL-2.0-or-later).txt"
for lib in aemu_postoffice armips cityhash cpu_features ffmpeg gason glslang libchdr libdeflate miniupnp rcheevos \
           snappy SPIRV-Cross udis86 zstd; do
  file=$(ls "$SRC/ext/$lib" 2>/dev/null | grep -iE '^(license|copying)' | grep -v checker | head -1 || true)
  [ -n "$file" ] && cp "$SRC/ext/$lib/$file" "$LIC/$lib.txt"
done
version=${VERSION#v}
cat > "$FW/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>XenithPSP</string>
  <key>CFBundleIdentifier</key><string>org.xenith.ios.psp</string>
  <key>CFBundleName</key><string>PSP</string>
  <key>CFBundleDisplayName</key><string>Xenith</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>PPSSPPVersion</key><string>${version:-unknown}</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>MinimumOSVersion</key><string>15.0</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
</dict>
</plist>
PLIST
echo "PSP part: $(du -sh "$FW" | cut -f1) (PPSSPP ${version:-?})"
