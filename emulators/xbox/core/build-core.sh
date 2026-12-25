#!/bin/bash
# Builds the emulator's core (XenithXboxCore) for one system.
#   usage: build-core.sh <ios|sim|mac> <work folder>          prints the library's path as its last line
# mac is for tests. <work folder> has the staged source (stage.py) and what fetch.sh brought (src).
# Needs Xcode, meson, ninja, CMake, pkg-config and Python 3 (Homebrew: meson ninja cmake pkgconf python).
set -euo pipefail
SYSTEM=$1; WORK=$(cd "$2" && pwd); SRC=$WORK/source; FETCHED=$WORK/src
JOBS=${XBOX_JOBS:-$(sysctl -n hw.ncpu)}
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
case $SYSTEM in
  ios) SDK=iphoneos; TARGET=arm64-apple-ios26.0; TRIPLET=arm64-ios;;
  sim) SDK=iphonesimulator; TARGET=arm64-apple-ios26.0-simulator; TRIPLET=arm64-ios-simulator;;
  mac) SDK=macosx; TARGET=arm64-apple-macos15.0; TRIPLET=arm64-osx;;
  *) echo "usage: build-core.sh <ios|sim|mac> <work folder>"; exit 1;;
esac
case "$WORK" in *[\ :]*) echo "QEMU's build does not take a path with spaces or colons: $WORK"; exit 1;; esac
SYSROOT=$(xcrun --sdk $SDK --show-sdk-path)
CC=$(xcrun --sdk $SDK -f clang); CXX=$(xcrun --sdk $SDK -f clang++)
FLAGS="-target $TARGET -isysroot $SYSROOT"

# GLib, libsamplerate and what they need, from vcpkg at a fixed commit.
V=$WORK/vcpkg; COMMIT=77df67cfff9c12ccfdb52284e07c87c75092f723
[ -d "$V/.git" ] || { mkdir -p "$V"; git -C "$V" init -q; git -C "$V" remote add origin https://github.com/microsoft/vcpkg; }
[ "$(git -C "$V" rev-parse -q --verify HEAD || true)" = "$COMMIT" ] ||
  { git -C "$V" fetch -q --depth 1 origin "$COMMIT"; git -C "$V" checkout -q --force FETCH_HEAD; rm -f "$V/vcpkg"; }
[ -x "$V/vcpkg" ] || "$V/bootstrap-vcpkg.sh" -disableMetrics > "$WORK/vcpkg-bootstrap.log" 2>&1
mkdir -p "$WORK/triplets" "$WORK/vcpkg-cache" "$WORK/logs"
triplet() {  # triplet <name> <lines>
  printf '%s\n' "set(VCPKG_TARGET_ARCHITECTURE arm64)" "set(VCPKG_CRT_LINKAGE dynamic)" "set(VCPKG_LIBRARY_LINKAGE static)" \
    "set(VCPKG_OSX_ARCHITECTURES arm64)" "set(VCPKG_BUILD_TYPE release)" "$2" > "$WORK/triplets/$1.new"
  cmp -s "$WORK/triplets/$1.new" "$WORK/triplets/$1.cmake" || cp "$WORK/triplets/$1.new" "$WORK/triplets/$1.cmake"
  rm "$WORK/triplets/$1.new"
}
# --host and --build differ in name only: gettext's check would otherwise start a program made for a phone. GLib's own
# tools are linked too, and need CoreFoundation. pipe2 is new in iOS 27: iOS 26 does not have it.
CROSS='set(VCPKG_CMAKE_CONFIGURE_OPTIONS "-DHAVE_PIPE2=0")
set(VCPKG_MAKE_BUILD_TRIPLET "--host=aarch64-apple-darwin22;--build=aarch64-apple-darwin")
set(VCPKG_LINKER_FLAGS "-framework CoreFoundation -framework Foundation")
set(VCPKG_CMAKE_SYSTEM_NAME iOS)
set(VCPKG_OSX_DEPLOYMENT_TARGET 26.0)'
triplet arm64-osx 'set(VCPKG_CMAKE_SYSTEM_NAME Darwin)
set(VCPKG_OSX_DEPLOYMENT_TARGET 15.0)'
triplet arm64-ios "$CROSS"
triplet arm64-ios-simulator "$CROSS
set(VCPKG_OSX_SYSROOT iphonesimulator)"
if [ ! -f "$WORK/libs/$TRIPLET/lib/libglib-2.0.a" ] || [ ! -f "$WORK/libs/$TRIPLET/lib/libsamplerate.a" ]; then
  VCPKG_ROOT=$V VCPKG_BINARY_SOURCES="clear;files,$WORK/vcpkg-cache,readwrite" VCPKG_DISABLE_METRICS=1 VCPKG_MAX_CONCURRENCY=$JOBS \
    "$V/vcpkg" install glib libsamplerate zlib --triplet "$TRIPLET" --host-triplet arm64-osx --overlay-triplets="$WORK/triplets" \
    --x-install-root="$WORK/libs" --vcpkg-root="$V" > "$WORK/logs/vcpkg-$SYSTEM.log" 2>&1 || { tail -30 "$WORK/logs/vcpkg-$SYSTEM.log"; exit 1; }
fi

# pixman, from its release.
P=$WORK/pixman-$SYSTEM
if [ ! -f "$P/lib/libpixman-1.a" ]; then
  rm -rf "$P"; mkdir -p "$P/source"
  tar xf "$FETCHED/files/pixman-0.46.4.tar.gz" -C "$P/source" --strip-components 1
  ARGS=$(for flag in $FLAGS; do printf "'%s'," "$flag"; done)
  cat > "$P/cross.txt" <<CROSSFILE
[binaries]
c = '$CC'
ar = '$(xcrun -f ar)'
strip = '$(xcrun -f strip)'
[built-in options]
c_args = [$ARGS]
c_link_args = [$ARGS]
[host_machine]
system = 'darwin'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
CROSSFILE
  { meson setup "$P/build" "$P/source" --cross-file "$P/cross.txt" --prefix "$P" --libdir lib --buildtype release -Ddefault_library=static \
      -Dtests=disabled -Ddemos=disabled -Dopenmp=disabled -Dgtk=disabled -Dlibpng=disabled &&
    ninja -C "$P/build" -j "$JOBS" install; } > "$WORK/logs/pixman-$SYSTEM.log" 2>&1 || { tail -30 "$WORK/logs/pixman-$SYSTEM.log"; exit 1; }
  rm -rf "$P/build" 
fi

# Vulkan is loaded when a game starts (volk): only its headers are needed.
PC=$WORK/pkgconfig-$SYSTEM; mkdir -p "$PC"
printf '%s\n' "prefix=$FETCHED/Vulkan-Headers" "Name: vulkan" "Description: headers" "Version: 1.4.321" "Cflags: -I$FETCHED/Vulkan-Headers/include" > "$PC/vulkan.pc"
export PKG_CONFIG_LIBDIR="$PC:$P/lib/pkgconfig:$WORK/libs/$TRIPLET/lib/pkgconfig:$WORK/libs/$TRIPLET/share/pkgconfig" PKG_CONFIG_PATH=
B=$WORK/build-$SYSTEM
if [ ! -f "$B/build.ninja" ]; then
  rm -rf "$B"; mkdir -p "$B"; cd "$B"
  "$SRC/configure" --cross-prefix= --cc="$CC" --cxx="$CXX" --objcc="$CC" --host-cc=/usr/bin/cc \
    --python="$(command -v python3)" --target-list=i386-softmmu --without-default-features --enable-system --enable-tcg \
    --enable-pixman --enable-fdt=internal --disable-tcg-interpreter --disable-rust --disable-docs --disable-tools \
    --disable-guest-agent --disable-plugins --disable-werror --audio-drv-list= --with-coroutine=auto \
    --disable-slirp --disable-sdl --disable-opengl --disable-vnc --disable-cocoa --disable-coreaudio --disable-download --extra-cflags="$FLAGS -ffile-prefix-map=$SRC/= -ffile-prefix-map=$B/= -O2 -fvisibility=hidden -DXENITH_SIMULATOR=$([ "$SYSTEM" = sim ] && echo 1 || echo 0) -DVK_ENABLE_BETA_EXTENSIONS=1 -DVK_USE_PLATFORM_METAL_EXT=1 -DXBOX" \
    --extra-cxxflags="$FLAGS -ffile-prefix-map=$SRC/= -ffile-prefix-map=$B/= -O2 -fvisibility=hidden" --extra-ldflags="$FLAGS -framework CoreFoundation -framework Foundation" \
    > "$WORK/logs/configure-$SYSTEM.log" 2>&1 || { tail -40 "$WORK/logs/configure-$SYSTEM.log"; rm -f "$B/build.ninja"; exit 1; }
fi
LIBRARY=$(ninja -C "$B" -t targets all | sed -n 's/^\(libXenithXboxCore\.dylib\):.*/\1/p' | head -1)
ninja -C "$B" -j "$JOBS" "$LIBRARY" > "$WORK/logs/build-$SYSTEM.log" 2>&1 ||
  { grep -E -A6 "error:|Undefined symbols|FAILED" "$WORK/logs/build-$SYSTEM.log" | cut -c1-300 | head -80; exit 1; }
echo "$B/$LIBRARY"
