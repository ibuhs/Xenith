#!/bin/bash
# Builds the Atari 7800 core (ProSystem, libretro's copy, GPL-2.0-or-later, unchanged) for iOS into
# local/emulators/retro/cores/prosystem.libretro.framework. An older build of it showed only black with games whose
# POKEY sound chip is at 0x450.
set -e
cd "$(dirname "$0")/../../.."
COMMIT=8a88014287c7a01cd568067e5a557d0a2b2a051f
WORK=local/emulators/retro/prosystem OUT=local/emulators/retro/cores/prosystem.libretro.framework
[ -d "$WORK/.git" ] || git clone -q https://github.com/libretro/prosystem-libretro "$WORK"
git -C "$WORK" checkout -qf $COMMIT
make -C "$WORK" platform=ios-arm64 clean > /dev/null
make -C "$WORK" platform=ios-arm64 -j6 > "$WORK/build.log" 2>&1 || { tail -20 "$WORK/build.log"; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT"
vtool -set-build-version ios 18.0 26.0 -replace -output "$OUT/prosystem.libretro" "$WORK/prosystem_libretro_ios.dylib" 2> /dev/null
install_name_tool -id @rpath/prosystem.libretro.framework/prosystem.libretro "$OUT/prosystem.libretro" 2> /dev/null
strip -x "$OUT/prosystem.libretro" 2> /dev/null
for key in CFBundleExecutable:prosystem.libretro CFBundleIdentifier:org.xenith.prosystem CFBundleName:ProSystem CFBundlePackageType:FMWK \
           CFBundleShortVersionString:1.3 CFBundleVersion:1 MinimumOSVersion:18.0; do
  plutil -replace "${key%%:*}" -string "${key#*:}" "$OUT/Info.plist" 2> /dev/null || { plutil -create xml1 "$OUT/Info.plist"; plutil -replace "${key%%:*}" -string "${key#*:}" "$OUT/Info.plist"; }
done
codesign -f -s - "$OUT" 2> /dev/null
echo "$OUT"
