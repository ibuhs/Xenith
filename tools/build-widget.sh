#!/bin/bash
# Builds Xenith's widgets and Live Activities into an app: PlugIns/XenithWidgets.appex and Frameworks/libxenith_widgets.dylib.
# An app without them works as before. Signing is left to whoever packs the app.
#   usage: build-widget.sh iphoneos|iphonesimulator <Xenith.app>
set -euo pipefail
X=$(cd "$(dirname "$0")/.." && pwd); SDK=$(xcrun --sdk "$1" --show-sdk-path); APP=$2; W=$X/widget
SUFFIX=; [ "$1" = iphonesimulator ] && SUFFIX=-simulator
export SDKROOT=$SDK
OPTIONS=(-sdk "$SDK" -target "arm64-apple-ios18.0$SUFFIX" -swift-version 5 -O -wmo -parse-as-library)
OUT=$APP/PlugIns/XenithWidgets.appex; mkdir -p "$OUT" "$APP/Frameworks"
xcrun swiftc "${OPTIONS[@]}" -module-name XenithWidgetsApp -emit-library "$W/Shared.swift" "$W/App.swift" \
  -Xlinker -install_name -Xlinker @rpath/libxenith_widgets.dylib -o "$APP/Frameworks/libxenith_widgets.dylib" &
APPSIDE=$!
EXTRA=(); [ -n "$SUFFIX" ] && [ -n "${ENTITLEMENTS:-}" ] && EXTRA=(-Xlinker -sectcreate -Xlinker __TEXT -Xlinker __entitlements -Xlinker "$ENTITLEMENTS" -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __ents_der -Xlinker "$ENTITLEMENTS.der")
xcrun swiftc "${OPTIONS[@]}" -module-name XenithWidgets -application-extension "$W/Shared.swift" "$W/Widgets.swift" ${EXTRA[@]+"${EXTRA[@]}"} \
  -Xlinker -e -Xlinker _NSExtensionMain -o "$OUT/XenithWidgets"
wait $APPSIDE
cp "$W/Info.plist" "$OUT/Info.plist"
value() { plutil -extract "$1" raw "$APP/Info.plist"; }
plutil -replace CFBundleIdentifier -string "$(value CFBundleIdentifier).Widgets" "$OUT/Info.plist"
for key in CFBundleShortVersionString CFBundleVersion; do plutil -replace $key -string "$(value $key)" "$OUT/Info.plist"; done
