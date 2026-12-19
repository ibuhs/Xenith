#!/bin/bash
# Builds the macOS test host from the ports' finished Mac builds: each game's objects are linked
# again as a library instead of a program. Result in local/mac, or in $OUT.
#
# Only the entry point is exported. Games share thousands of symbol names (sub_82123456), and the
# system merges weak ones of the same name across libraries: one game would call another's code.
#   usage: build.sh <port folder>:<program>:<id> ...
set -e
X=$(cd "$(dirname "$0")/.." && pwd); R=$(dirname "$X"); OUT=${OUT:-$X/local/mac}; mkdir -p "$OUT"
SDK=${REXGLUE_SDK:-$X/local/rexglue-sdk}  # local/rexglue-sdk links to the shared ReXGlue SDK
for game in "$@"; do
  IFS=: read -r port program id <<< "$game"
  build=$X/local/ports/$port/local/build-mac  # made with a newer ReXGlue (tools/convert_port.py)
  [ -d "$build" ] || build=$R/$port/local/build-mac
  link=$(cd "$build" && ninja -t commands "$program" | tail -1)
  link=${link%%" && cd "*}
  link=${link#": && "}
  link=${link/" -o $program "/" -dynamiclib -Wl,-exported_symbol,_main -install_name @rpath/libgame_$id.dylib -o $OUT/libgame_$id.dylib "}
  (cd "$build" && eval "$link")
  find "$build" -maxdepth 2 -not -path "*/CMakeFiles/*" -name "lib${program}*.dylib" -exec cp -c {} "$OUT/" \;
done
cp -c "$R"/amazing-spider-man/local/build-mac/lib*.dylib "$OUT/"
cp -cR "$R"/amazing-spider-man/local/build-mac/vulkan "$OUT/" 2>/dev/null || true
cp -c "$X"/local/xenios-gpu/librexgpu-xenos-metal.dylib "$OUT/"
c++ -std=c++23 -O2 -arch arm64 -fexperimental-library -fno-char8_t -I"$SDK/include" "$X/mac-app/main.cpp" \
  "$SDK/lib/cmake/rexglue/rexglue_host_alloc_stub.cpp" \
  -I"$X/local/rexglue-source/thirdparty/sdl3/include" -o "$OUT/xenith-mac" -L"$OUT" -lrexapp -lrexbase "$OUT/libSDL3.0.dylib" -lobjc -Wl,-rpath,@executable_path
