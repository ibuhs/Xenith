#!/bin/bash
# Builds Xenith's original Xbox part: XenithXbox.framework (Xenith's own: part/) and XenithXboxCore.framework (xemu, from
# DukeX's source, core/), which the first loads with the first game.
#   usage: build.sh [iphoneos|iphonesimulator] [<out folder>]     default: iphoneos, local/emulators/ios (or sim)
# fetch.sh brings the source to local/emulators/xbox/src. It is only read: it is copied to local/emulators/xbox/source and
# changed there by stage.py. XENITH_EMULATOR_WORK moves the work folders (default: local/emulators), XBOX_JOBS the number
# of compile jobs. Needs Xcode, meson, ninja, pkg-config and glslang's own build tools (Homebrew: meson ninja pkgconf cmake).
# At run time MoltenVK.framework has to be beside them (the GameCube and Wii part brings it).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
SDK=${1:-iphoneos}
case $SDK in
  iphoneos) SYSTEM=ios TARGET=arm64-apple-ios26.0 PLATFORM=iPhoneOS ;;
  iphonesimulator) SYSTEM=sim TARGET=arm64-apple-ios26.0-simulator PLATFORM=iPhoneSimulator ;;
  *) echo "iphoneos or iphonesimulator"; exit 1 ;;
esac
WORK=${XENITH_EMULATOR_WORK:-$ROOT/local/emulators}/xbox; OUT=${2:-$ROOT/local/emulators/$SYSTEM}
[ -d "$WORK/src/DukeX" ] || "$HERE/fetch.sh" "$WORK/src"
mkdir -p "$OUT" "$WORK/part-$SYSTEM"; WORK=$(cd "$WORK" && pwd); OUT=$(cd "$OUT" && pwd)
python3 "$HERE/stage.py" "$WORK/src" "$WORK/source"
bash "$HERE/core/build-core.sh" "$SYSTEM" "$WORK"

# Xenith's side.
P=$WORK/part-$SYSTEM; SYSROOT=$(xcrun --sdk "$SDK" --show-sdk-path)
FLAGS="-target $TARGET -isysroot $SYSROOT"
for file in "$HERE"/part/*.mm "$HERE"/part/*.cpp; do echo "$file"; done | xargs -P 4 -I{} sh -c '
  arc=; case $1 in *.mm) arc=-fobjc-arc;; esac
  clang++ '"$FLAGS"' -std=c++23 $arc -O2 -Wall -Wextra -Wno-missing-field-initializers -fvisibility=hidden -c "$1" -o "'"$P"'/$(basename "$1").o"' _ {}
printf '%s\n' '_OBJC_CLASS_$_XenithXbox' '_OBJC_METACLASS_$_XenithXbox' > "$P/exports.txt"
clang++ $FLAGS -dynamiclib -o "$P/XenithXbox" "$P"/*.o -install_name @rpath/XenithXbox.framework/XenithXbox \
  -exported_symbols_list "$P/exports.txt" -dead_strip -Wl,-x -fobjc-arc -framework Foundation -framework UIKit -framework QuartzCore \
  -framework CoreGraphics -framework AVFoundation -framework GameController -framework CoreHaptics

plist() {  # plist <framework> <identifier> <name>
  cat > "$OUT/$1.framework/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$1</string>
  <key>CFBundleIdentifier</key><string>$2</string>
  <key>CFBundleName</key><string>$3</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>MinimumOSVersion</key><string>26.0</string>
  <key>CFBundleSupportedPlatforms</key><array><string>$PLATFORM</string></array>
</dict>
</plist>
PLIST
}
rm -rf "$OUT/XenithXbox.framework" "$OUT/XenithXboxCore.framework"
mkdir -p "$OUT/XenithXbox.framework/Licenses" "$OUT/XenithXboxCore.framework"
cp "$P/XenithXbox" "$OUT/XenithXbox.framework/XenithXbox"
cp "$WORK/build-$SYSTEM/libXenithXboxCore.dylib" "$OUT/XenithXboxCore.framework/XenithXboxCore"
install_name_tool -id @rpath/XenithXboxCore.framework/XenithXboxCore "$OUT/XenithXboxCore.framework/XenithXboxCore"
strip -x "$OUT/XenithXboxCore.framework/XenithXboxCore"
plist XenithXbox org.xenith.ios.xbox Xbox
plist XenithXboxCore org.xenith.ios.xboxcore "Xbox core"

# Licences, for Xenith's Licenses and Credits.
LIC=$OUT/XenithXbox.framework/Licenses; S=$WORK/source; L=$WORK/libs
VCPKG=$(ls -d "$L"/arm64-ios* | grep -v osx | head -1)
while IFS='|' read -r name file; do
  [ -f "$file" ] || { echo "no licence of $name at $file"; exit 1; }
  cp "$file" "$LIC/$name.txt"
done <<LICENCES
xemu, QEMU and DukeX (GPL-2.0)|$S/COPYING
QEMU, about its licences|$S/LICENSE
Berkeley SoftFloat 3 (BSD-3-Clause)|$S/subprojects/berkeley-softfloat-3/COPYING.txt
glslang|$S/subprojects/glslang/LICENSE.txt
libfdt (BSD-2-Clause)|$S/subprojects/dtc/BSD-2-Clause
nv2a_vsh_cpu (MIT)|$S/licenses/nv2a_vsh_cpu.license.txt
pixman (MIT)|$S/licenses/pixman.license.txt
SPIRV-Reflect (Apache-2.0)|$S/subprojects/SPIRV-Reflect/LICENSE
volk (MIT)|$S/subprojects/volk/LICENSE.md
VulkanMemoryAllocator (MIT)|$S/subprojects/VulkanMemoryAllocator/LICENSE.txt
xxHash (BSD-2-Clause)|$S/subprojects/xxHash-0.8.3/LICENSE
LICENCES
for port in "$VCPKG"/share/*/copyright; do
  name=$(basename "$(dirname "$port")")
  case $name in vcpkg-*) ;; *) cp "$port" "$LIC/$name.txt" ;; esac
done
cat > "$LIC/xemu, credits.txt" <<'TEXT'
xemu by Matt Borgerson and contributors (https://github.com/xemu-project/xemu), an original Xbox emulator made from QEMU
(https://www.qemu.org) and XQEMU, in the version for iOS by MaftyManicEMU: DukeX
(https://github.com/MaftyManicEMU/DukeX), commit 56898d11be3e. GPL-2.0. Changed for Xenith: see emulators/xbox/stage.py in
Xenith's source. Box art is fetched from the libretro thumbnail collection
(https://github.com/libretro-thumbnails/Microsoft_-_Xbox).
Xenith's Xbox part holds none of a console's own software: the boot ROM and the BIOS are the player's.
TEXT
echo "Xbox part: $(du -sh "$OUT/XenithXbox.framework" | cut -f1) and $(du -sh "$OUT/XenithXboxCore.framework" | cut -f1) (DukeX 56898d1)"
