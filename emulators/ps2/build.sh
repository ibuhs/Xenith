#!/bin/bash
# Builds Xenith's PlayStation 2 part from ARMSX2's source: XenithPS2.framework, which Xenith loads when it opens.
#   usage: build.sh [<out folder>]          default: local/emulators/ios
# ARMSX2's source is in emulators/ps2/ARMSX2 (tools/vendor_emulators.py copies it there), or ARMSX2_SOURCE. It is
# only read: it is copied to local/emulators/ps2/source and changed there by stage.py. XENITH_EMULATOR_WORK moves the
# work folders (default: local/emulators).
# Needs what ARMSX2's own build needs: Xcode, CMake, Ninja and Rust (for librashader; the first build fetches it).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
SOURCE=${ARMSX2_SOURCE:-$HERE/ARMSX2}
WORK=${XENITH_EMULATOR_WORK:-$ROOT/local/emulators}/ps2; OUT=${1:-$ROOT/local/emulators/ios}
BUILD=$WORK/build; mkdir -p "$WORK" "$OUT"; OUT=$(cd "$OUT" && pwd)
SOURCE=$(cd "$SOURCE" && pwd)
if ! command -v cargo > /dev/null && [ -x "$HOME/.rustup/toolchains/stable-aarch64-apple-darwin/bin/cargo" ]; then
  export PATH="$HOME/.rustup/toolchains/stable-aarch64-apple-darwin/bin:$PATH"
fi

python3 "$HERE/stage.py" "$SOURCE" "$WORK/source"

# ARMSX2's own app, as its scripts build it, without its JIT pairing, tunnel and helper: Xenith's are used. Its
# core is built with Ninja in source/platforms/ios/build/core-device by the Xcode project.
# Again when a Swift file was added or removed, as the project lists them.
files=$(cd "$WORK/source/platforms/ios/Swift" && find . -name '*.swift' | sort)
if [ ! -d "$BUILD/ARMSX2iOS.xcodeproj" ] || [ "$files" != "$(cat "$WORK/swift-files.txt" 2>/dev/null)" ]; then
  cmake -S "$WORK/source/platforms/ios" -B "$BUILD" -G Xcode \
    -DCMAKE_SYSTEM_NAME=iOS -DARMSX2_REAL_DEVICE=ON -DARMSX2_DEVELOPER_CONNECTION=OFF \
    -DARMSX2_BUNDLE_IDENTIFIER=org.xenith.ios -DARMSX2_DISPLAY_NAME=Xenith \
    > "$WORK/configure.log" 2>&1 || { tail -30 "$WORK/configure.log"; exit 1; }
  printf '%s\n' "$files" > "$WORK/swift-files.txt"
fi
xcodebuild -project "$BUILD/ARMSX2iOS.xcodeproj" -scheme ARMSX2iOS -configuration Release -sdk iphoneos \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build > "$WORK/build.log" 2>&1 ||
  { grep -E "error:|FAILED|BUILD FAILED" "$WORK/build.log" | head -30; exit 1; }
APP=$(find "$BUILD" -maxdepth 3 -name ARMSX2iOS.app -path "*Release-iphoneos*" | head -1)
[ -x "$APP/ARMSX2iOS" ] || { echo "no ARMSX2iOS.app in $BUILD"; exit 1; }
# The command that linked it; kept, as a build that links nothing does not print it.
python3 "$HERE/relink.py" --find "$WORK/build.log" "$WORK/link-command.txt"

# The part: ARMSX2's program plus the glue, exporting only the class Xenith asks for. ARMSX2's main() stays inside,
# hidden and never called.
GLUE=$WORK/glue; mkdir -p "$GLUE"
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun clang++ -c -std=gnu++20 -fobjc-arc -fblocks -O2 -arch arm64 -isysroot "$SDK" -miphoneos-version-min=26.0 \
  -I "$ROOT/emulators" "$HERE/XenithPS2.mm" -o "$GLUE/XenithPS2.o"
python3 "$HERE/relink.py" "$WORK/link-command.txt" "$GLUE/XenithPS2.o" "$GLUE/XenithPS2" > "$GLUE/link.sh"
bash "$GLUE/link.sh" > "$GLUE/link.log" 2>&1 || { tail -20 "$GLUE/link.log"; exit 1; }

FW=$OUT/XenithPS2.framework
rm -rf "$FW"; mkdir -p "$FW"
cp "$GLUE/XenithPS2" "$FW/XenithPS2"
# ARMSX2's shaders, resources, texts and notices; not its program, signature, app icons or extensions.
for item in "$APP"/*; do
  case $(basename "$item") in
    ARMSX2iOS|Info.plist|_CodeSignature|embedded.mobileprovision|PlugIns|Extensions|Metadata.appintents|AppIcon*|PkgInfo) ;;
    *.dat) ;;  # the Metal compiler's dependency lists, with the build's paths
    *) cp -cRp "$item" "$FW/";;
  esac
done
# Licences, for Xenith's Licenses and Credits: ARMSX2's own and those of the libraries linked into the part.
LIC=$FW/Licenses; mkdir -p "$LIC"; S=$WORK/source; V=platforms/android/app/src/main/cpp/3rdparty
while IFS='|' read -r name file; do
  cp "$S/$file" "$LIC/$name.txt" || { echo "no licence for $name: $file"; exit 1; }
done <<LIST
ARMSX2 and PCSX2 (GPL-3.0)|COPYING.GPLv3
SDL|$V/sdl3/LICENSE.txt
librashader|platforms/ios/build/core-device/_deps/librashader_src-src/LICENSE.md
VIXL|3rdparty/vixl/LICENCE
fmt|3rdparty/fmt/LICENSE
Dear ImGui|3rdparty/imgui/LICENSE.txt
libchdr|3rdparty/libchdr/LICENSE.txt
libzip|3rdparty/libzip/LICENSE
LZMA SDK|3rdparty/lzma/LICENSE.txt
cubeb|3rdparty/cubeb/LICENSE
cpuinfo|3rdparty/cpuinfo/LICENSE
discord-rpc|3rdparty/discord-rpc/LICENSE
plutovg|3rdparty/plutovg/LICENSE
plutosvg|3rdparty/plutosvg/LICENSE
rcheevos|3rdparty/rcheevos/LICENSE
SimpleIni|3rdparty/simpleini/LICENCE.txt
SoundTouch|3rdparty/soundtouch/COPYING.TXT
FreeSurround|3rdparty/freesurround/GPL.txt
GNU demangler|3rdparty/demangler/DemanglerLicenseGPL.txt
zstd|$V/zstd/LICENSE
FreeType|$V/freetype/LICENSE.TXT
libjpeg-turbo|$V/libjpeg-turbo/LICENSE.md
libpng|$V/libpng/LICENSE.md
libwebp|$V/libwebp/COPYING
LZ4|$V/lz4/LICENSE
LIST
# Two carry no licence file in ARMSX2's copy; what their sources and upstream say.
printf 'ccc, the Chaos Compiler Collection by chaoticgd (https://github.com/chaoticgd/ccc), as used in PCSX2.\nMIT License: SPDX-License-Identifier: MIT in its sources.\n' > "$LIC/ccc.txt"
printf 'rapidyaml by Joao Paulo Magalhaes (https://github.com/biojppm/rapidyaml).\nMIT License, as published upstream; ARMSX2'"'"'s copy carries no licence text.\n' > "$LIC/rapidyaml.txt"
version=$(plutil -extract CFBundleShortVersionString raw "$APP/Info.plist")
cat > "$FW/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>XenithPS2</string>
  <key>CFBundleIdentifier</key><string>org.xenith.ios.ps2</string>
  <key>CFBundleName</key><string>PlayStation 2</string>
  <key>CFBundleDisplayName</key><string>Xenith</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>MinimumOSVersion</key><string>26.0</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
</dict>
</plist>
PLIST
echo "PlayStation 2 part: $(du -sh "$FW" | cut -f1)"
