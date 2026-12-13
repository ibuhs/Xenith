#!/usr/bin/env bash
set -euo pipefail

vendor_directory=$(cd -- "$(dirname -- "$0")" && pwd)
build_directory=$(mktemp -d "${TMPDIR:-/tmp}/playstation-chiaki.XXXXXXXX")
trap 'rm -rf -- "$build_directory"' EXIT

source_revision=ca87a49a12bab071948f565ca53ffdad790775d3
toolchain_revision=b36d5bce6f9a2d11d9f144bd5882ba31cfdca420
source_directory="$build_directory/Pylux"

git init --quiet "$source_directory"
git -C "$source_directory" fetch --depth 1 https://github.com/ForWard-Technologies-LLC/Pylux.git "$source_revision"
git -C "$source_directory" checkout --quiet --detach FETCH_HEAD
git -C "$source_directory" submodule update --init --depth 1 \
    third-party/curl third-party/gf-complete third-party/jerasure third-party/nanopb

curl --fail --silent --show-error --location \
    "https://raw.githubusercontent.com/leetal/ios-cmake/$toolchain_revision/ios.toolchain.cmake" \
    --output "$build_directory/ios.toolchain.cmake"

build_library() {
    local sdk=$1 platform=$2
    local output="$build_directory/$sdk"
    cmake -S "$source_directory/ios" -B "$output" -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE="$build_directory/ios.toolchain.cmake" \
        -DPLATFORM="$platform" -DDEPLOYMENT_TARGET=16.0 -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
        -DCMAKE_C_FLAGS=-Wno-error=overriding-option \
        -DUSE_LIBIDN2=OFF -DCURL_USE_LIBPSL=OFF -DUSE_NGHTTP2=OFF
    cmake --build "$output" --target chiaki-lib
    find "$output" -name '*.a' -print0 | xargs -0 xcrun libtool -static -no_warning_for_no_symbols \
        -o "$build_directory/libchiaki-$sdk.a"
}

build_library iphoneos OS64
build_library iphonesimulator SIMULATORARM64

device_config="$build_directory/iphoneos/parent/lib/include/chiaki/config.h"
simulator_config="$build_directory/iphonesimulator/parent/lib/include/chiaki/config.h"
cmp "$device_config" "$simulator_config"

mkdir -p "$vendor_directory/Include" "$vendor_directory/iphoneos" "$vendor_directory/iphonesimulator"
cp -R "$source_directory/lib/include/chiaki" "$vendor_directory/Include/"
cp "$device_config" "$vendor_directory/Include/chiaki/"
cp "$build_directory/libchiaki-iphoneos.a" "$vendor_directory/iphoneos/libchiaki_complete.a"
cp "$build_directory/libchiaki-iphonesimulator.a" "$vendor_directory/iphonesimulator/libchiaki_complete.a"
