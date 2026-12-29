#!/bin/bash
# Builds an app with only the emulators and the streaming tiles, and packs it as an IPA for sideloading (AltStore,
# SideStore, Sideloadly and the like, which sign it with the player's own Apple ID).
#
#     tools/build-edition.sh xenith|wiiu|xbox [out folder]
#
# No native port, no Switch game built from game files, no art from a disc goes in: the IPA holds no game code and
# can be given to others under the licences of what it contains. The emulators' licences do not all go together
# (emulators/README.md, Licences), so there are three editions, which together have every emulator of Xenith:
#
#   xenith   XeniOS (Xbox 360), ARMSX2 (PlayStation 2), DolphiniOS (GameCube and Wii), PPSSPP (PSP), MeloNX (Switch),
#            Hinoki (PlayStation Vita, without psvpfstools, which has no licence: emulators/vita/build.sh --free),
#            the classic consoles with their libretro cores, cloud gaming and PlayStation Remote Play. GPL-3.0 as a whole.
#            Left out: the cores whose licences forbid commercial use, which the GPL does not allow beside it
#            (NONCOMMERCIAL below; each of their consoles has another core here).
#   wiiu     Everything that is non-commercial: EspressU (Wii U), and Snes9x, Bismuth, FinalBurn Neo and PicoDrive (SNES,
#            NES, arcade, Mega Drive, Master System, Game Gear). XeniOS (Xbox 360) and cloud gaming. None of the GPL's
#            cores, and without Manic EMU's icons, shaders and palettes (AGPL-3.0).
#   xbox     xemu (the original Xbox), under version 2 of the GPL only, which cannot be joined with version 3. XeniOS
#            (Xbox 360) and cloud gaming.
#
# The emulator parts and the streaming apps must be built first (emulators/*/build.sh, tools/build-apps.sh), into
# local/emulators/ios and local/build-apps/ios. MeloNX's core and libraries are taken from MELONX_FRAMEWORKS (the Frameworks
# folder of a built Xenith.app) when that is set.
#
# Nothing of the native ports' runtime is in these apps (-DXENITH_EMULATORS_ONLY=ON, ios-app/edition.h), so they also run
# inside LiveContainer.
# The app is signed ad hoc, so that sideloading tools see which
# entitlements it asks for; they sign it again.
set -euo pipefail
T=$(cd "$(dirname "$0")/.." && pwd)
EDITION=${1:?usage: build-edition.sh xenith|wiiu|xbox [out folder]}
OUT=${2:-$T/local/editions}
PARTS=${XENITH_EMULATORS:-$T/local/emulators/ios}
APPS=${XENITH_APPS:-$T/local/build-apps/ios}
case $EDITION in
  xenith) ID=org.xenith.app;  NAME=Xenith;        FILE=Xenith
          FRAMEWORKS="XenithXbox360 XenithPS2 XenithWii MoltenVK XenithPSP XenithMeloNX XenithRetro XenithVita"; STREAMING="xbox geforce luna playstation";;
  wiiu)   ID=org.xenith.wiiu; NAME="Xenith Wii U"; FILE=Xenith-WiiU
          FRAMEWORKS="XenithXbox360 XenithWiiU Cemu XenithRetro"; STREAMING="xbox geforce luna";;
  xbox)   ID=org.xenith.xbox; NAME="Xenith Xbox"; FILE=Xenith-Xbox
          FRAMEWORKS="XenithXbox360 XenithXbox XenithXboxCore MoltenVK"; STREAMING="xbox geforce luna";;
  *) echo "unknown edition $EDITION: xenith, wiiu or xbox" >&2; exit 1;;
esac
W=$OUT/$EDITION; rm -rf "$W/parts" "$W/apps" "$W/switch" "$W/stage" "$W/Payload"; mkdir -p "$W/parts/bundle" "$W/apps" "$W/switch"

# The parts of this edition, and what each needs in the app beside it.
NONCOMMERCIAL="snes9x bismuth fbneo picodrive"
if [ "$EDITION" = xenith ]; then
  for core in "$PARTS"/*.libretro.framework; do
    name=$(basename "$core" .libretro.framework)
    case " $NONCOMMERCIAL " in *" $name "*) ;; *) FRAMEWORKS="$FRAMEWORKS $name.libretro";; esac
  done
fi
if [ "$EDITION" = wiiu ]; then for name in $NONCOMMERCIAL; do FRAMEWORKS="$FRAMEWORKS $name.libretro"; done; fi
FREE_VITA=${XENITH_FREE_VITA:-$T/local/emulators/vita-free}  # emulators/vita/build.sh --free <there>
for fw in $FRAMEWORKS; do
  FROM=$PARTS; [ $fw != XenithVita ] || FROM=$FREE_VITA
  cp -cRp "$FROM/$fw.framework" "$W/parts/"
done
if [ -d "$W/parts/XenithVita.framework" ] && LC_ALL=C grep -qa "F00DNativeKeyEncryptor" "$W/parts/XenithVita.framework/XenithVita"; then
  echo "this XenithVita has psvpfstools in it: build it with emulators/vita/build.sh --free $FREE_VITA" >&2; exit 1
fi
bundled() { mkdir -p "$W/parts/bundle/$(dirname "$1")"; cp -cRp "$PARTS/bundle/$1" "$W/parts/bundle/$1"; }
bundled Extensions; bundled PlugIns; bundled Frameworks/StikJIT.framework   # the Xbox 360 part's JIT setup
if [ "$EDITION" = xenith ]; then                                            # MeloNX's core and libraries
  for lib in Ryujinx.Library.dylib libMoltenVK.dylib SDL3.framework libavcodec.framework libavfilter.framework \
             libavformat.framework libavutil.framework libswresample.framework libswscale.framework; do
    if [ -n "${MELONX_FRAMEWORKS:-}" ]; then
      mkdir -p "$W/parts/bundle/Frameworks"; cp -cRp "$MELONX_FRAMEWORKS/$lib" "$W/parts/bundle/Frameworks/$lib"
    else
      bundled "Frameworks/$lib"
    fi
  done
  # What belongs to the cores left out.
  rm -f "$W"/parts/XenithRetro.framework/Licenses/{Snes9x,Bismuth,FinalBurn,PicoDrive}*
  rm -rf "$W"/parts/XenithRetro.framework/System/fbneo
fi
if [ "$EDITION" = wiiu ]; then  # the classic part with these four cores alone, and nothing under the GPL or AGPL
  R=$W/parts/XenithRetro.framework
  rm -rf "$R/Shaders" "$R/Palettes" "$R/Assets.car" "$R/System"
  find "$R/Licenses" -type f ! -name 'Snes9x*' ! -name 'Bismuth*' ! -name 'FinalBurn*' ! -name 'PicoDrive*' ! -name 'librashader*' \
    ! -name 'libchdr*' ! -name 'libretro*' ! -name 'rcheevos*' ! -name 'MoltenVK*' -delete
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
  -DXENITH_EMULATORS_ONLY=ON > "$W/configure.log"
cmake --build "$W/build" --parallel 6 > "$W/build.log" || { grep -E "error|Undefined" "$W/build.log" | head -20; exit 1; }

# Inside LiveContainer @executable_path is not this app: a part also looks beside itself for what it is linked with.
for binary in "$W"/build/xenith.app/Frameworks/*.framework/*; do
  if [ -f "$binary" ] && otool -L "$binary" 2>/dev/null | tail -n +2 | grep -q "@rpath"; then
    install_name_tool -add_rpath @loader_path/.. "$binary" 2>/dev/null || true
  fi
done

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
# iOS finds the JIT helper by the app's bundle ID: the extension point is <bundle ID>.X360iOSJIT, in both files.
sed -i '' "s/<key>[^<]*\.X360iOSJIT</<key>$ID.X360iOSJIT</" "$APP/Extensions/X360iOS.appexpt"
plutil -replace EXAppExtensionAttributes.EXExtensionPointIdentifier -string "$ID.X360iOSJIT" "$APP/Extensions/X360iOSJITHelper.appex/Info.plist"
for file in "$APP/Extensions/X360iOS.appexpt" "$APP/Extensions/X360iOSJITHelper.appex/Info.plist"; do
  plutil -p "$file" | grep -qF "\"$ID.X360iOSJIT\"" || { echo "the JIT helper is not registered under $ID in $file" >&2; exit 1; }
done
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
