#!/bin/bash
# Builds an app with only the emulators and the streaming tiles, and packs it as an IPA for sideloading (AltStore,
# SideStore, Sideloadly and the like, which sign it with the player's own Apple ID).
#
#     tools/build-edition.sh xenith|wiiu [out folder]
#
# No native port, no Switch game built from game files, no art from a disc goes in: the IPA holds no game code and
# can be given to others under the licences of what it contains. The emulators' licences do not all go together
# (emulators/README.md, Licences), so there are two editions:
#
#   xenith   XeniOS (Xbox 360), ARMSX2 (PlayStation 2), DolphiniOS (GameCube and Wii), PPSSPP (PSP), MeloNX (Switch),
#            Xbox Cloud Gaming and PlayStation Remote Play. GPL-3.0 as a whole.
#   wiiu     XeniOS (Xbox 360), EspressU (Wii U) and Xbox Cloud Gaming. Non-commercial, under EspressU's licence.
#
# The emulator parts and the streaming apps must be built first (emulators/*/build.sh, tools/build-apps.sh), into
# local/emulators/ios and local/build-apps/ios. The app is signed ad hoc, so that sideloading tools see which
# entitlements it asks for; they sign it again.
set -euo pipefail
T=$(cd "$(dirname "$0")/.." && pwd)
EDITION=${1:?usage: build-edition.sh xenith|wiiu [out folder]}
OUT=${2:-$T/local/editions}
PARTS=${XENITH_EMULATORS:-$T/local/emulators/ios}
APPS=${XENITH_APPS:-$T/local/build-apps/ios}
case $EDITION in
  xenith) ID=org.xenith.app;  NAME=Xenith;        FILE=Xenith
          FRAMEWORKS="XenithXbox360 XenithPS2 XenithWii MoltenVK XenithPSP XenithMeloNX"; STREAMING="xbox geforce luna playstation";;
  wiiu)   ID=org.xenith.wiiu; NAME="Xenith Wii U"; FILE=Xenith-WiiU
          FRAMEWORKS="XenithXbox360 XenithWiiU Cemu"; STREAMING="xbox geforce luna";;
  *) echo "unknown edition $EDITION: xenith or wiiu" >&2; exit 1;;
esac
W=$OUT/$EDITION; rm -rf "$W/parts" "$W/apps" "$W/switch" "$W/stage" "$W/Payload"; mkdir -p "$W/parts/bundle" "$W/apps" "$W/switch"

# The parts of this edition, and what each needs in the app beside it.
for fw in $FRAMEWORKS; do cp -cRp "$PARTS/$fw.framework" "$W/parts/"; done
bundled() { mkdir -p "$W/parts/bundle/$(dirname "$1")"; cp -cRp "$PARTS/bundle/$1" "$W/parts/bundle/$1"; }
bundled Extensions; bundled PlugIns; bundled Frameworks/StikJIT.framework   # the Xbox 360 part's JIT setup
if [ "$EDITION" = xenith ]; then                                            # MeloNX's core and libraries
  for lib in Ryujinx.Library.dylib libMoltenVK.dylib SDL3.framework libavcodec.framework libavfilter.framework \
             libavformat.framework libavutil.framework libswresample.framework libswscale.framework; do
    bundled "Frameworks/$lib"
  done
fi
for app in $STREAMING; do cp -p "$APPS/libapp_$app.dylib" "$W/apps/"; done

# The catalog: the streaming tiles only. Their icons come from TILE_ICONS (xbox.png, geforce.png, luna.png and playstation.png, a white mark
# on a coloured ground, drawn without the consoles' logos), or else are a system symbol. Never the services' own logos.
XENITH_APP_ICONS_DIR=${TILE_ICONS:-$T/local/edition-tiles} XENITH_STAGE_DIR=$W/stage XENITH_EMULATORS_DIR=$W/parts XENITH_SWITCH_DIR=$W/switch XENITH_APPS_DIR=$W/apps \
  XENITH_NO_PORTS=1 python3 "$T/tools/prepare.py"

# A fresh build folder: the app bundle is only ever added to.
rm -rf "$W/build"
cmake -S "$T/ios-app" -B "$W/build" -G Ninja -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DCMAKE_BUILD_TYPE=Release \
  -DXENITH_STAGE="$W/stage" -DXENITH_EMULATORS="$W/parts" -DXENITH_SWITCH="$W/switch" -DXENITH_APPS="$W/apps" \
  -DXENITH_BUNDLE_IDENTIFIER=$ID -DXENITH_DISPLAY_NAME="$NAME" \
  -DREXGLUE_SDK="${REXGLUE_SDK:-$T/local/rexglue-sdk}" -DREXGLUE_IOS_SOURCE="${REXGLUE_SOURCE:-$T/local/rexglue-source}" \
  -DXENITH_METAL_DRIVER="${XENITH_METAL_DRIVER:-$T/local/xenios-gpu/ios/librexgpu-xenos-metal.dylib}" > "$W/configure.log"
cmake --build "$W/build" --parallel 6 > "$W/build.log" || { grep -E "error|Undefined" "$W/build.log" | head -20; exit 1; }

# Payload/<name>.app, signed ad hoc with what it asks for.
APP=$W/Payload/$FILE.app; mkdir -p "$W/Payload"; cp -cRp "$W/build/xenith.app" "$APP"
find "$APP" -name _CodeSignature -prune -exec rm -rf {} +
find "$APP" -name embedded.mobileprovision -delete
for extension in "$APP"/PlugIns/X360iOSTunnel.appex:Tunnel "$APP"/Extensions/X360iOSJITHelper.appex:JITHelper; do
  plutil -replace CFBundleIdentifier -string "$ID.${extension##*:}" "${extension%:*}/Info.plist"
done
# Source paths compiled into the binaries (file names in their messages) begin with the builder's home folder, which
# names the user. Each is rewritten to the same length, so nothing else in a file moves; signing comes after.
python3 - "$APP" "$HOME" <<'PY'
import os, sys
app, home = sys.argv[1], sys.argv[2].rstrip("/") + "/"
pairs = [(home.encode(enc), ("/" + "_" * (len(home) - 2) + "/").encode(enc)) for enc in ("utf-8", "utf-16-le")]
changed = 0
for root, _, files in os.walk(app):
    for name in files:
        path = os.path.join(root, name)
        if os.path.islink(path):
            continue
        data = open(path, "rb").read()
        new = data
        for old, same in pairs:
            new = new.replace(old, same)
        if new != data:
            open(path, "wb").write(new)
            changed += 1
print(f"paths of this Mac taken out of {changed} files")
PY
ENT=$W/entitlements; mkdir -p "$ENT"
cat > "$ENT/app.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>application-identifier</key><string>$ID</string>
  <key>get-task-allow</key><true/>
  <key>com.apple.developer.kernel.increased-memory-limit</key><true/>
  <key>com.apple.developer.kernel.increased-debugging-memory-limit</key><true/>
  <key>com.apple.developer.kernel.extended-virtual-addressing</key><true/>
  <key>com.apple.developer.networking.networkextension</key><array><string>packet-tunnel-provider</string></array>
</dict></plist>
PLIST
cat > "$ENT/tunnel.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>application-identifier</key><string>$ID.Tunnel</string>
  <key>get-task-allow</key><true/>
  <key>com.apple.developer.networking.networkextension</key><array><string>packet-tunnel-provider</string></array>
</dict></plist>
PLIST
cat > "$ENT/helper.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>application-identifier</key><string>$ID.JITHelper</string>
  <key>get-task-allow</key><true/>
</dict></plist>
PLIST
sign() { codesign -f -s - --timestamp=none --generate-entitlement-der "$@" >/dev/null; }
for library in "$APP"/Frameworks/*.dylib "$APP"/Frameworks/*.framework "$APP"/PlugIns/*.appex/Frameworks/* \
               "$APP"/Extensions/*.appex/Frameworks/*; do
  [ -e "$library" ] && sign "$library"
done
sign --entitlements "$ENT/tunnel.plist" "$APP/PlugIns/X360iOSTunnel.appex"
sign --entitlements "$ENT/helper.plist" "$APP/Extensions/X360iOSJITHelper.appex"
sign --entitlements "$ENT/app.plist" "$APP"
# Nothing that names the machine it was built on: a path in the builder's home folder stops the packing.
if grep -rlaF "$HOME/" "$APP" | head -5 | grep .; then echo "these files hold paths of this Mac; leave them out" >&2; exit 1; fi
rm -f "$OUT/$FILE.ipa"; (cd "$W" && zip -qry "$OUT/$FILE.ipa" Payload)
echo "$FILE.ipa: $(du -h "$OUT/$FILE.ipa" | cut -f1), app $(du -sh "$APP" | cut -f1), $(plutil -extract CFBundleVersion raw "$APP/Info.plist") ($ID)"
