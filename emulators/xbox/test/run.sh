#!/bin/bash
# Tests the core on a Mac: run.sh <work folder of build-core.sh mac> <rounds> [plain|chip|break]
# Needs LLVM's ld.lld (Homebrew: lld) for the test program, and MoltenVK for the Mac (MOLTENVK=<libMoltenVK.dylib>).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../../.." && pwd); WORK=$(cd "$1" && pwd)
T=$WORK/test; mkdir -p "$T/data"
export PATH="$PATH:/opt/homebrew/bin"
HOW=${3:-plain}
X86="-target i386-none-elf -m32 -march=pentium3 -ffreestanding -fno-stack-protector -fno-pic -fno-asynchronous-unwind-tables -O2"
clang $X86 -c "$HERE/rom/start.S" -o "$T/start.o"
clang $X86 -DHOW_$HOW -Wall -Wno-unused-function -c "$HERE/rom/rom.c" -o "$T/rom.o"
ld.lld -T "$HERE/rom/rom.ld" --oformat binary "$T/start.o" "$T/rom.o" -o "$T/rom.bin"
[ "$(stat -f %z "$T/rom.bin")" = 262144 ] || { echo "the test program has the wrong size"; exit 1; }
clang++ -std=c++23 -O1 -g -fobjc-arc -Wno-deprecated-declarations -DXENITH_JIT_ROOM_TEST -I "$ROOT/ios-app" "$ROOT/ios-app/jit_room.cpp" \
  "$HERE/../part/files.cpp" "$HERE/core_test.mm" -framework AppKit -framework Metal -framework QuartzCore -Wl,-export_dynamic -o "$T/core_test"
"$T/core_test" "${CORE:-$WORK/build-mac/libXenithXboxCore.dylib}" "${MOLTENVK:-/opt/homebrew/lib/libMoltenVK.dylib}" "$T/rom.bin" "$T/data" "$2" "$HOW"
