#!/bin/bash
# Builds the streaming apps in apps/ as libraries Xenith opens as pages. PlayStation Remote Play needs its
# engine first: bash apps/playstation/Vendor/Chiaki/rebuild.sh
#   usage: build-apps.sh iphoneos|iphonesimulator <output folder>
set -e
X=$(cd "$(dirname "$0")/.." && pwd); SDK=$(xcrun --sdk "$1" --show-sdk-path); OUT=$2; mkdir -p "$OUT"
[ "$1" = iphonesimulator ] && SUFFIX=-simulator
WORK=$X/local/build-apps/$1; mkdir -p "$WORK"
OPTIONS=(-sdk "$SDK" -swift-version 5 -parse-as-library -O -wmo -emit-library)

P=$X/apps/xbox
xcrun swiftc "${OPTIONS[@]}" -target "arm64-apple-ios26.0$SUFFIX" -module-name XenithXbox -default-isolation MainActor \
  -enable-upcoming-feature NonisolatedNonsendingByDefault -enable-upcoming-feature InferIsolatedConformances \
  "$P"/*.swift "$X"/apps/cloud/*.swift \
  -Xlinker -install_name -Xlinker @rpath/libapp_xbox.dylib -o "$OUT/libapp_xbox.dylib"

P=$X/apps/geforce
xcrun swiftc "${OPTIONS[@]}" -target "arm64-apple-ios26.0$SUFFIX" -module-name XenithGeforce -default-isolation MainActor \
  -enable-upcoming-feature NonisolatedNonsendingByDefault -enable-upcoming-feature InferIsolatedConformances \
  "$P"/*.swift "$X"/apps/cloud/*.swift \
  -Xlinker -install_name -Xlinker @rpath/libapp_geforce.dylib -o "$OUT/libapp_geforce.dylib"

P=$X/apps/luna
xcrun swiftc "${OPTIONS[@]}" -target "arm64-apple-ios26.0$SUFFIX" -module-name XenithLuna -default-isolation MainActor \
  -enable-upcoming-feature NonisolatedNonsendingByDefault -enable-upcoming-feature InferIsolatedConformances \
  "$P"/*.swift "$X"/apps/cloud/*.swift \
  -Xlinker -install_name -Xlinker @rpath/libapp_luna.dylib -o "$OUT/libapp_luna.dylib"

P=$X/apps/playstation
if [ ! -f "$P/Vendor/Chiaki/$1/libchiaki_complete.a" ]; then
  echo "PlayStation Remote Play: left out, its engine is not built (apps/playstation/Vendor/Chiaki/rebuild.sh)"
  exit 0
fi
OBJECTS=()
for source in "$P"/Streaming/Bridge/*.m; do
  object=$WORK/$(basename "$source" .m).o; OBJECTS+=("$object")
  xcrun clang -c -O2 -fobjc-arc -fmodules -isysroot "$SDK" -target "arm64-apple-ios26.0$SUFFIX" \
    -I"$P/Vendor/Chiaki/Include" "$source" -o "$object"
done
SOURCES=()
while IFS= read -r file; do SOURCES+=("$file"); done < <(find "$P/RemotePlay" "$P/Streaming" -name '*.swift')
xcrun swiftc "${OPTIONS[@]}" -target "arm64-apple-ios26.0$SUFFIX" -module-name XenithPlaystation \
  -import-objc-header "$P/Streaming/Bridge/ChiakiBridge.h" -Xcc -I"$P/Vendor/Chiaki/Include" \
  "${SOURCES[@]}" "$P"/*.swift "${OBJECTS[@]}" \
  -L"$P/Vendor/Chiaki/$1" -lchiaki_complete -lz -framework CoreServices \
  -Xlinker -install_name -Xlinker @rpath/libapp_playstation.dylib -o "$OUT/libapp_playstation.dylib"
rm -f "$OUT"/*.swiftmodule "$OUT"/*.swiftdoc "$OUT"/*.abi.json "$OUT"/*.swiftsourceinfo
