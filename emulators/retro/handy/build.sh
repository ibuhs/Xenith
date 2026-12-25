#!/bin/bash
# Builds the Atari Lynx core (Handy, libretro's copy, zlib licence) for iOS into
# local/emulators/retro/cores/handy.libretro.framework. One change: the address the picture is read from wraps at 64 KB,
# as the Lynx's does. With a flipped screen at address 0 the core read 4 GB past its memory and crashed.
set -e
cd "$(dirname "$0")/../../.."
COMMIT=bc55d462f0b2d6b073ea93dc552ebd73cec60fd1
WORK=local/emulators/retro/handy OUT=local/emulators/retro/cores/handy.libretro.framework
[ -d "$WORK/.git" ] || git clone -q https://github.com/libretro/libretro-handy "$WORK"
git -C "$WORK" checkout -qf $COMMIT
[ "$(grep -c 'mpRamPointer\[mLynxAddr\]' "$WORK/lynx/mikie.cpp")" -ge 12 ] || { echo "Handy has changed: look at mLynxAddr again"; exit 1; }
sed -i '' 's/mpRamPointer\[mLynxAddr\]/mpRamPointer[mLynxAddr \& 0xffff]/' "$WORK/lynx/mikie.cpp"
make -C "$WORK" platform=ios-arm64 clean > /dev/null
make -C "$WORK" platform=ios-arm64 -j6 > "$WORK/build.log" 2>&1 || { tail -20 "$WORK/build.log"; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT"
vtool -set-build-version ios 18.0 26.0 -replace -output "$OUT/handy.libretro" "$WORK/handy_libretro_ios.dylib" 2> /dev/null
install_name_tool -id @rpath/handy.libretro.framework/handy.libretro "$OUT/handy.libretro" 2> /dev/null
strip -x "$OUT/handy.libretro" 2> /dev/null
for key in CFBundleExecutable:handy.libretro CFBundleIdentifier:org.xenith.handy CFBundleName:Handy CFBundlePackageType:FMWK \
           CFBundleShortVersionString:0.97 CFBundleVersion:1 MinimumOSVersion:18.0; do
  plutil -replace "${key%%:*}" -string "${key#*:}" "$OUT/Info.plist" 2> /dev/null || { plutil -create xml1 "$OUT/Info.plist"; plutil -replace "${key%%:*}" -string "${key#*:}" "$OUT/Info.plist"; }
done
codesign -f -s - "$OUT" 2> /dev/null
echo "$OUT"
