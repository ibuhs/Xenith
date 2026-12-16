#!/bin/bash
# Builds Xenith's Switch emulator part from MeloNX's source: XenithMeloNX.framework, which Xenith loads when it opens,
# and the libraries MeloNX carries next to it (its C# core as Ryujinx.Library.dylib, MoltenVK, SDL3, FFmpeg).
#   usage: build.sh [<out folder>]          default: local/emulators/ios
# MeloNX's source is in emulators/switch/MeloNX (tools/vendor_emulators.py copies it there), or MELONX_SOURCE. It is
# only read: it is copied to local/emulators/switch/source and changed there by stage.py. XENITH_EMULATOR_WORK moves
# the work folders (default: local/emulators).
# Needs what MeloNX's own build needs: Xcode and the .NET 10 SDK (its C# core is compiled ahead of time for iOS; the
# first build fetches its NuGet packages, and Xcode fetches two small Swift packages).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
SOURCE=${MELONX_SOURCE:-$HERE/MeloNX}
WORK=${XENITH_EMULATOR_WORK:-$ROOT/local/emulators}/switch; OUT=${1:-$ROOT/local/emulators/ios}
mkdir -p "$WORK" "$OUT"; OUT=$(cd "$OUT" && pwd)
SOURCE=$(cd "$SOURCE" && pwd)
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/usr/local/share/dotnet"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1

python3 "$HERE/stage.py" "$SOURCE" "$WORK/source"
SRC=$WORK/source

# MeloNX's C# core, as its Xcode project expects it: one library made ahead of time for iOS.
LIB=$SRC/src/Ryujinx.Library/bin/Release/net10.0/ios-arm64/native/Ryujinx.Library.dylib
(cd "$SRC" && dotnet publish src/Ryujinx.Library/Ryujinx.Library.csproj -c Release -r ios-arm64) > "$WORK/publish.log" 2>&1 ||
  { grep -E " error " "$WORK/publish.log" | sort -u | head -20; exit 1; }
[ -f "$LIB" ] || { echo "no Ryujinx.Library.dylib after the C# build"; exit 1; }

# MeloNX's app, unsigned; then its program becomes the part.
DD=$WORK/dd
xcodebuild -project "$SRC/src/MeloNX/MeloNX.xcodeproj" -scheme MeloNX -configuration Release -sdk iphoneos \
  -destination generic/platform=iOS -derivedDataPath "$DD" CODE_SIGNING_ALLOWED=NO > "$WORK/xcode.log" 2>&1 ||
  { grep -E "error:" "$WORK/xcode.log" | sort -u | head -30; exit 1; }
APP=$DD/Build/Products/Release-iphoneos/MeloNX.app
[ -x "$APP/MeloNX" ] || { echo "no MeloNX.app in $DD"; exit 1; }
python3 "$HERE/relink.py" --find "$WORK/xcode.log" "$WORK/link-command.txt"
GLUE=$WORK/glue; mkdir -p "$GLUE"
python3 "$HERE/relink.py" "$WORK/link-command.txt" "$GLUE/XenithMeloNX" > "$GLUE/link.sh"
bash "$GLUE/link.sh" > "$GLUE/link.log" 2>&1 || { tail -20 "$GLUE/link.log"; exit 1; }

FW=$OUT/XenithMeloNX.framework
rm -rf "$FW"; mkdir -p "$FW"
cp "$GLUE/XenithMeloNX" "$FW/XenithMeloNX"
# MeloNX's resources and texts; not its program, signature, icons or extensions.
for item in "$APP"/*; do
  case $(basename "$item") in
    MeloNX|Info.plist|_CodeSignature|embedded.mobileprovision|PlugIns|Frameworks|Metadata.appintents|AppIcon*|PkgInfo) ;;
    *) cp -cRp "$item" "$FW/";;
  esac
done
# The libraries MeloNX carries, next to the part in Xenith's Frameworks folder (their names are their own: MoltenVK
# as libMoltenVK.dylib and SDL3 as SDL3.framework, apart from Xenith's MoltenVK.framework and libSDL3.0.dylib).
# BreakpointJIT (StikDebug's scripts) is not taken: Xenith's JIT is used.
BUNDLE=$OUT/bundle/Frameworks; mkdir -p "$BUNDLE"
for item in "$APP"/Frameworks/*; do
  case $(basename "$item") in
    BreakpointJIT.framework|libavcodec.dylib|libavutil.dylib|*.a) ;;  # the two .dylib are copies of the frameworks
    *) rm -rf "$BUNDLE/$(basename "$item")"; cp -cRp "$item" "$BUNDLE/";;
  esac
done
# Licences, for Xenith's Licenses and Credits.
LIC=$FW/Licenses; mkdir -p "$LIC"
cp "$SRC/LICENSE.txt" "$LIC/Ryujinx (MIT).txt"
printf 'MeloNX by Stossy11 and contributors (https://starforgejo.dev/projects/MeloNX), based on Ryujinx.\nIts README: "This software is licensed under the terms of the GPLv3 license."\n' > "$LIC/MeloNX (GPL-3.0).txt"
cp "$SRC/distribution/legal/THIRDPARTY.md" "$LIC/Third-party libraries.txt"
version=$(sed -n 's/^Describe: //p' "$SOURCE/UPSTREAM.txt" 2>/dev/null || true)
cat > "$FW/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>XenithMeloNX</string>
  <key>CFBundleIdentifier</key><string>org.xenith.ios.melonx</string>
  <key>CFBundleName</key><string>Switch</string>
  <key>CFBundleDisplayName</key><string>Xenith</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>${version:-1.0}</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>MinimumOSVersion</key><string>26.0</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
</dict>
</plist>
PLIST
echo "Switch part: $(du -sh "$FW" | cut -f1), libraries $(du -sh "$BUNDLE" | cut -f1) (MeloNX ${version:-?})"
