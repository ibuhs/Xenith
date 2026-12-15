#!/bin/bash
# Builds Xenith's Xbox 360 part from X360iOS's source: XenithXbox360.framework, which Xenith loads when an
# emulated game starts.
#   usage: build.sh [<out folder>]          default: local/emulators/ios
# X360iOS's source is in emulators/xbox360/X360iOS (tools/vendor_emulators.py copies it there), or X360IOS_SOURCE.
# It is only read: it is copied to local/emulators/xbox360/source and changed there by stage.py.
# Needs what X360iOS's own build needs: Xcode, CMake, Ninja and Python 3. Its host shader compiler is built from the
# same source the first time (or XENIA_SHADER_CC), and slangc is fetched by X360iOS's own script (or SLANGC_PATH).
# XENITH_EMULATOR_WORK moves the work folders (default: local/emulators), for a build from scratch beside the usual.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
SOURCE=${X360IOS_SOURCE:-$HERE/X360iOS}
WORK=${XENITH_EMULATOR_WORK:-$ROOT/local/emulators}/xbox360; OUT=${1:-$ROOT/local/emulators/ios}
BUILD=$WORK/build; mkdir -p "$WORK" "$OUT"; OUT=$(cd "$OUT" && pwd)
SOURCE=$(cd "$SOURCE" && pwd)

python3 "$HERE/stage.py" "$SOURCE" "$WORK/source"
# X360iOS's build reads the compatibility lists, game patches and controller mappings its own build fetches once;
# they are in emulators/xbox360/data_repos. A copy, so that folder is only read.
DATA=${X360IOS_DATA:-$HERE/data_repos}
if [ ! -d "$WORK/data_repos" ]; then cp -cRp "$DATA" "$WORK/data_repos"; fi

# slangc, which compiles some of its shaders: fetched by X360iOS's own script into the staged copy.
if [ -z "${SLANGC_PATH:-}" ]; then
  SLANGC_PATH=$(ls "$WORK"/source/.slang/*/bin/slangc 2>/dev/null | head -1 || true)
  if [ -z "$SLANGC_PATH" ]; then
    (cd "$WORK/source" && python3 xenia-build.py slang) > "$WORK/slang.log" 2>&1 || { tail -20 "$WORK/slang.log"; exit 1; }
    SLANGC_PATH=$(ls "$WORK"/source/.slang/*/bin/slangc | head -1)
  fi
fi
export SLANGC_PATH
# The host shader compiler: a Mac program from the same source, built once.
if [ -z "${XENIA_SHADER_CC:-}" ]; then
  HOST=$WORK/host
  if [ ! -x "$HOST/host_tools/xenia-shader-cc" ]; then
    [ -f "$HOST/build.ninja" ] || cmake -S "$WORK/source" -B "$HOST" -G Ninja -DCMAKE_BUILD_TYPE=Release \
      -DXENIA_BUILD_TESTS=OFF -DXENIA_BUILD_MISC=OFF -DXENIA_ENABLE_LTO=OFF > "$WORK/host-configure.log" 2>&1 ||
      { tail -30 "$WORK/host-configure.log"; exit 1; }
    ninja -C "$HOST" xenia-shader-cc > "$WORK/host-build.log" 2>&1 || { grep -E "error|FAILED" "$WORK/host-build.log" | head -30; exit 1; }
  fi
  XENIA_SHADER_CC=$(find "$HOST" -name xenia-shader-cc -type f -perm -u+x | head -1)
fi

# prefix.h is in every Objective-C file, also in CMake's compiler checks, and calls Foundation: so programs link it.
if [ ! -f "$BUILD/build.ninja" ]; then
  cmake -S "$WORK/source" -B "$BUILD" -G Ninja \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DCMAKE_BUILD_TYPE=Release \
    -DXENIA_BUILD_TESTS=OFF -DXENIA_BUILD_MISC=OFF -DXENIA_IOS_CRASH_REPORTER=OFF \
    -DX360IOS_BUNDLE_ID=org.xenith.ios -DX360IOS_SWIFT_COMPILER_FLAGS=-disable-sandbox \
    -DXENIA_IOS_HOST_SHADER_COMPILER="$XENIA_SHADER_CC" \
    -DXENIA_DATA_REPOS_DIR="$WORK/data_repos" \
    -DXENIA_IOS_COMPATIBILITY_DATA_DIR="$WORK/data_repos/game-compatibility" \
    -DCMAKE_OBJC_FLAGS="-include $HERE/prefix.h" -DCMAKE_OBJCXX_FLAGS="-include $HERE/prefix.h" \
    -DCMAKE_EXE_LINKER_FLAGS="-framework Foundation" \
    > "$WORK/configure.log" 2>&1 || { tail -30 "$WORK/configure.log"; exit 1; }
fi
# The whole of X360iOS, as its own build makes it; the part is linked from the same objects below.
ninja -C "$BUILD" xenia-app > "$WORK/build.log" 2>&1 || { grep -E "error|FAILED" "$WORK/build.log" | head -30; exit 1; }
APP=$BUILD/bin/iOS/X360iOS.app
[ -x "$APP/X360iOS" ] || { echo "no X360iOS.app in $BUILD"; exit 1; }

# The part: X360iOS's program without its main(), plus the glue, exporting only the class Xenith asks for.
GLUE=$WORK/glue; mkdir -p "$GLUE"
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
# With the include paths and definitions of X360iOS's own library code, read from its build.
flags=$(awk '/^build src\/xenia\/ui\/ios\/CMakeFiles\/xenia-ui-ios.dir\/launcher\/ios_game_library_store.mm.o:/{f=1}
             f&&/^  (INCLUDES|DEFINES) = /{sub(/^  [A-Z]+ = /,""); print} f&&/^$/{exit}' "$BUILD/build.ninja" | tr '\n' ' ')
[ -n "$flags" ] || { echo "X360iOS's build no longer has ios_game_library_store.mm"; exit 1; }
eval "xcrun clang++ -c -std=gnu++20 -fblocks -O2 -arch arm64 -isysroot \"\$SDK\" -miphoneos-version-min=26.0 \
  $flags -I \"\$ROOT/emulators\" -I \"\$WORK/source/third_party/SDL3/include\" \"\$HERE/XenithXbox360.mm\" -o \"\$GLUE/XenithXbox360.o\""
LINK=$(ninja -C "$BUILD" -t commands bin/iOS/X360iOS.app/X360iOS | tail -1)
python3 "$HERE/relink.py" "$LINK" "$GLUE/XenithXbox360.o" "$GLUE/XenithXbox360" > "$GLUE/link.sh"
(cd "$BUILD" && bash "$GLUE/link.sh") > "$GLUE/link.log" 2>&1 || { tail -20 "$GLUE/link.log"; exit 1; }

FW=$OUT/XenithXbox360.framework
rm -rf "$FW"; mkdir -p "$FW"
cp "$GLUE/XenithXbox360" "$FW/XenithXbox360"
# X360iOS's texts, data and notices; not its program, signature, app icons (Assets.car holds only those and a few
# pictures it looks up in the app's own bundle) or app extensions.
for item in "$APP"/*; do
  case $(basename "$item") in
    X360iOS|Info.plist|_CodeSignature|embedded.mobileprovision|Frameworks|PlugIns|Extensions|Metadata.appintents|AppIcon*|Assets.car) ;;
    *) cp -cRp "$item" "$FW/";;
  esac
done
# What the part needs in the app itself: JIT's helper and the on-device VPN as app extensions, and StikJIT.
BUNDLE=$OUT/bundle; rm -rf "$BUNDLE"; mkdir -p "$BUNDLE"
for item in Extensions PlugIns Frameworks; do
  [ -d "$APP/$item" ] && cp -cRp "$APP/$item" "$BUNDLE/"
done
find "$BUNDLE" -name _CodeSignature -prune -exec rm -rf {} +
version=$(plutil -extract CFBundleShortVersionString raw "$APP/Info.plist")
cat > "$FW/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>XenithXbox360</string>
  <key>CFBundleIdentifier</key><string>org.xenith.ios.xbox360</string>
  <key>CFBundleName</key><string>Xbox 360</string>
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
echo "Xbox 360 part: $(du -sh "$FW" | cut -f1)"
