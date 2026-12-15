#!/bin/bash
# Builds Xenith's Wii U part from EspressU's source: XenithWiiU.framework, which Xenith loads when it opens, and
# Cemu.framework, EspressU's core, which the part links and Xenith carries next to it.
#   usage: build.sh [<out folder>]          default: local/emulators/ios
# EspressU's source is in emulators/wiiu/EspressU (tools/vendor_emulators.py copies it there, with the libraries it
# keeps as git submodules), or ESPRESSU_SOURCE. It is only read: it is copied to local/emulators/wiiu/source and
# changed there by stage.py. XENITH_EMULATOR_WORK moves the work folders (default: local/emulators).
# Needs what EspressU's own build needs: Xcode with its Metal toolchain, CMake, Ninja, XcodeGen, pkg-config,
# autoconf, automake and libtool. The first build fetches vcpkg (at the commit EspressU uses) and, through it,
# the sources of the libraries the core links (Boost, SDL, OpenSSL, curl and others), and builds them: about 4
# minutes, then about a minute for the core.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
SOURCE=${ESPRESSU_SOURCE:-$HERE/EspressU}
WORK=${XENITH_EMULATOR_WORK:-$ROOT/local/emulators}/wiiu; OUT=${1:-$ROOT/local/emulators/ios}
VCPKG_COMMIT=9849e070ad4c3383890fb1c80ae0c54325e2484a  # EspressU's dependencies/vcpkg submodule
mkdir -p "$WORK" "$OUT"; OUT=$(cd "$OUT" && pwd); SOURCE=$(cd "$SOURCE" && pwd)

python3 "$HERE/stage.py" "$SOURCE" "$WORK/source"
S=$WORK/source

# vcpkg, as a whole clone: EspressU's CMake reads its history for the versions vcpkg.json asks for.
V=$WORK/vcpkg
if [ "$(git -C "$V" rev-parse HEAD 2>/dev/null)" != "$VCPKG_COMMIT" ]; then
  [ -d "$V/.git" ] || git clone -q https://github.com/microsoft/vcpkg "$V"
  git -C "$V" fetch -q origin "$VCPKG_COMMIT" 2>/dev/null || true
  git -C "$V" checkout -q "$VCPKG_COMMIT"
fi
ln -sfn "$V" "$S/dependencies/vcpkg"
# Libraries vcpkg has built are kept here, so a new work folder does not build them again.
export VCPKG_BINARY_SOURCES="clear;files,$WORK/vcpkg-cache,readwrite"; mkdir -p "$WORK/vcpkg-cache"

# The core, as EspressU's own scripts build it.
B=$S/build-ios
if [ ! -f "$B/build.ninja" ]; then
  cmake -S "$S" -B "$B" -G Ninja -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=17.4 -DVCPKG_TARGET_TRIPLET=arm64-ios -DBUILD_HEADLESS_DYLIB=ON \
    -DCMAKE_MACOSX_BUNDLE=OFF -DCMAKE_BUILD_TYPE=Release > "$WORK/configure.log" 2>&1 ||
    { tail -30 "$WORK/configure.log"; exit 1; }
fi
cmake --build "$B" --target CemuBin > "$WORK/core.log" 2>&1 || { grep -E "error:|FAILED" "$WORK/core.log" | head -30; exit 1; }
rm -rf "$B/out"; mkdir -p "$B/out"; cp -cR "$B/src/Cemu.framework" "$B/out/"

# EspressU's app, without its JIT helper and pairing (Xenith's are used).
(cd "$S/src/ios" && xcodegen generate --quiet)
xcodebuild -project "$S/src/ios/EspressU.xcodeproj" -scheme EspressU -configuration Release -sdk iphoneos \
  -derivedDataPath "$WORK/derived" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build \
  > "$WORK/build.log" 2>&1 || { grep -E "error:|FAILED|BUILD FAILED" "$WORK/build.log" | head -30; exit 1; }
APP=$WORK/derived/Build/Products/Release-iphoneos/EspressU.app
[ -x "$APP/EspressU" ] || { echo "no EspressU.app in $WORK/derived"; exit 1; }
# The command that linked it; kept, as a build that links nothing does not print it.
python3 "$HERE/relink.py" --find "$WORK/build.log" "$WORK/link-command.txt"

# The part: EspressU's app plus the glue, exporting only the class Xenith asks for. Its main() stays inside,
# hidden and never called.
GLUE=$WORK/glue; mkdir -p "$GLUE"
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun clang++ -c -std=gnu++20 -fobjc-arc -fblocks -O2 -arch arm64 -isysroot "$SDK" -miphoneos-version-min=17.4 \
  -I "$ROOT/emulators" "$HERE/XenithWiiU.mm" -o "$GLUE/XenithWiiU.o"
python3 "$HERE/relink.py" "$WORK/link-command.txt" "$GLUE/XenithWiiU.o" "$GLUE/XenithWiiU" > "$GLUE/link.sh"
bash "$GLUE/link.sh" > "$GLUE/link.log" 2>&1 || { tail -20 "$GLUE/link.log"; exit 1; }

FW=$OUT/XenithWiiU.framework
rm -rf "$FW"; mkdir -p "$FW"
cp "$GLUE/XenithWiiU" "$FW/XenithWiiU"
# EspressU's resources and texts; not its program, signature, app icons, core or the core's data.
for item in "$APP"/*; do
  case $(basename "$item") in
    EspressU|Info.plist|_CodeSignature|embedded.mobileprovision|PlugIns|Extensions|Frameworks|CemuData|\
    Metadata.appintents|AppIcon*|PkgInfo) ;;
    *) cp -cRp "$item" "$FW/";;
  esac
done
# The core, with its data (shared fonts and game profiles), which it looks for in its own bundle (stage.py).
CORE=$OUT/Cemu.framework
rm -rf "$CORE"; cp -cR "$APP/Frameworks/Cemu.framework" "$CORE"; rm -rf "$CORE/_CodeSignature"
cp -cR "$APP/CemuData" "$CORE/CemuData"
plutil -replace MinimumOSVersion -string 17.4 "$CORE/Info.plist"
plutil -replace CFBundleIdentifier -string org.xenith.ios.wiiu.core "$CORE/Info.plist"

# Licences, for Xenith's Licenses and Credits: EspressU's own, Cemu's, and those of every library in the core.
LIC=$FW/Licenses; rm -rf "$LIC"; mkdir -p "$LIC"
while IFS='|' read -r name file; do
  cp "$S/$file" "$LIC/$name.txt" || { echo "no licence for $name: $file"; exit 1; }
done <<LIST
EspressU (EspressU Licence)|LICENSES/EspressU-Licence.txt
Crema touch controls by EspressU (Crema Licence)|src/ios/App/Crema/LICENSE.txt
EspressU and Cemu (MPL-2.0)|LICENSE.txt
Dear ImGui|dependencies/imgui/LICENSE.txt
ZArchive|dependencies/ZArchive/LICENSE
metal-cpp|dependencies/metal-cpp/LICENSE.txt
xbyak_aarch64|dependencies/xbyak_aarch64/LICENSE
astc-encoder|dependencies/astc-encoder/LICENSE.txt
ih264d|dependencies/ih264d/NOTICE
LIST
for copyright in "$B"/vcpkg_installed/arm64-ios/share/*/copyright; do
  package=$(basename "$(dirname "$copyright")")
  case $package in
    boost-config) cp "$copyright" "$LIC/Boost.txt";;  # one licence for all of Boost's libraries
    boost*|vcpkg-*) ;;
    *) cp "$copyright" "$LIC/$package.txt";;
  esac
done
version=$(plutil -extract CFBundleShortVersionString raw "$APP/Info.plist")
cat > "$FW/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>XenithWiiU</string>
  <key>CFBundleIdentifier</key><string>org.xenith.ios.wiiu</string>
  <key>CFBundleName</key><string>Wii U</string>
  <key>CFBundleDisplayName</key><string>Xenith</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>MinimumOSVersion</key><string>17.4</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
</dict>
</plist>
PLIST
echo "Wii U part: $(du -sh "$FW" | cut -f1), core: $(du -sh "$CORE" | cut -f1)"
