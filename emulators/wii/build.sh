#!/bin/bash
# Builds Xenith's GameCube and Wii part from DolphiniOS's source: XenithWii.framework, which Xenith loads when it opens.
#   usage: build.sh [<out folder>]          default: local/emulators/ios
# DolphiniOS's source is in emulators/wii/DolphiniOS (tools/vendor_emulators.py copies it there), or DOLPHINIOS_SOURCE.
# It is only read: it is copied to local/emulators/wii/source and changed there by stage.py. XENITH_EMULATOR_WORK moves
# the work folders (default: local/emulators).
# Needs what DolphiniOS's own build needs: Xcode, CMake and Ninja. Xcode fetches two small Swift packages it names
# (AltKit, UICollectionViewLeftAlignedLayout) on the first build.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
SOURCE=${DOLPHINIOS_SOURCE:-$HERE/DolphiniOS}
WORK=${XENITH_EMULATOR_WORK:-$ROOT/local/emulators}/wii; OUT=${1:-$ROOT/local/emulators/ios}
mkdir -p "$WORK" "$OUT"; OUT=$(cd "$OUT" && pwd)
SOURCE=$(cd "$SOURCE" && pwd)
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

python3 "$HERE/stage.py" "$SOURCE" "$WORK/source"

# DolphiniOS's own app, as its CI builds it (non-jailbroken, release); its core is built with Ninja in
# source/build-iphoneos-Release by the Xcode project.
APP_DIR=$WORK/source/Source/iOS/App
xcodebuild -project "$APP_DIR/DolphiniOS.xcodeproj" -scheme "DiOS (NJB)" -configuration "Release (Non-Jailbroken)" \
  -sdk iphoneos -destination generic/platform=iOS -derivedDataPath "$WORK/build" \
  -clonedSourcePackagesDirPath "$WORK/packages" \
  DOL_PBID_ORGANIZATION_IDENTIFIER=org.xenith DOL_BUILD_SOURCE=unofficial IPHONEOS_DEPLOYMENT_TARGET=26.0 \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build > "$WORK/build.log" 2>&1 ||
  { grep -E "error:|FAILED|BUILD FAILED" "$WORK/build.log" | head -30; exit 1; }
APP=$(find "$WORK/build/Build/Products" -maxdepth 2 -name DolphiniOS.app | head -1)
[ -x "$APP/DolphiniOS" ] || { echo "no DolphiniOS.app in $WORK/build"; exit 1; }
# The command that linked it; kept, as a build that links nothing does not print it.
python3 "$HERE/relink.py" --find "$WORK/build.log" "$WORK/link-command.txt"

# The part: DolphiniOS's program plus the glue, exporting only the class Xenith asks for. DolphiniOS's main() stays
# inside, hidden and never called.
GLUE=$WORK/glue; mkdir -p "$GLUE"
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun clang++ -c -std=gnu++20 -fobjc-arc -fblocks -O2 -arch arm64 -isysroot "$SDK" -miphoneos-version-min=26.0 \
  -I "$ROOT/emulators" "$HERE/XenithWii.mm" -o "$GLUE/XenithWii.o"
CORE=$WORK/source/build-iphoneos-Release
ninja -C "$CORE" -t commands Source/iOS/Library/libdolphin.dylib | tail -1 > "$GLUE/core-link-command.txt"
python3 "$HERE/relink.py" "$WORK/link-command.txt" "$GLUE/XenithWii.o" "$GLUE/XenithWii" \
  "$GLUE/core-link-command.txt" "$CORE" > "$GLUE/link.sh"
bash "$GLUE/link.sh" > "$GLUE/link.log" 2>&1 || { tail -20 "$GLUE/link.log"; exit 1; }

FW=$OUT/XenithWii.framework
rm -rf "$FW"; mkdir -p "$FW"
cp "$GLUE/XenithWii" "$FW/XenithWii"
# DolphiniOS's storyboards, pictures, texts and Sys folder; not its program, signature, app icons or extensions.
for item in "$APP"/*; do
  case $(basename "$item") in
    DolphiniOS|Info.plist|_CodeSignature|embedded.mobileprovision|PlugIns|Extensions|Frameworks|Metadata.appintents|AppIcon*|PkgInfo|GoogleService-Info.plist) ;;
    *) cp -cRp "$item" "$FW/";;
  esac
done
# Its frameworks: libdolphin.dylib (its core) is linked into the part; MoltenVK, for its Vulkan renderer, goes next to
# the part in Xenith's Frameworks folder, where its loader looks (stage.py).
for item in "$APP"/Frameworks/*; do
  case $(basename "$item") in
    libdolphin.dylib) ;;
    MoltenVK.framework) rm -rf "$OUT/MoltenVK.framework"; cp -cRp "$item" "$OUT/";;
    *) echo "DolphiniOS.app has a framework the part does not carry: $(basename "$item")"; exit 1;;
  esac
done
# Licences, for Xenith's Licenses and Credits: Dolphin's own and those of the libraries linked into the part.
LIC=$FW/Licenses; mkdir -p "$LIC"; S=$WORK/source
cp "$S/COPYING" "$LIC/Dolphin and DolphiniOS (GPL-2.0-or-later).txt"
for file in "$S"/LICENSES/*; do cp "$file" "$LIC/License $(basename "$file")"; done
cp "$S/Externals/licenses.md" "$LIC/Dolphin's libraries.txt"
cp "$S/Externals/MoltenVK-iOS/LICENSE" "$LIC/MoltenVK.txt"
version=$(plutil -extract CFBundleShortVersionString raw "$APP/Info.plist")
build=$(plutil -extract CFBundleVersion raw "$APP/Info.plist")
core=$(plutil -extract DOLCoreVersion raw "$APP/Info.plist")
cat > "$FW/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>XenithWii</string>
  <key>CFBundleIdentifier</key><string>org.xenith.ios.wii</string>
  <key>CFBundleName</key><string>GameCube and Wii</string>
  <key>CFBundleDisplayName</key><string>Xenith</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$build</string>
  <key>DOLCoreVersion</key><string>$core</string>
  <key>DOLBuildSource</key><string>unofficial</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>MinimumOSVersion</key><string>26.0</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
</dict>
</plist>
PLIST
echo "GameCube and Wii part: $(du -sh "$FW" | cut -f1)"
