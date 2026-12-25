#!/bin/bash
# Tries the Mac build of the ScummVM core (build.sh macosx) with freeware games from scummvm.org's own download page,
# without a window or sound. Games, saves and pictures stay in local/emulators/retro/scummvm/work.
# Builds nothing but the harness. Look at the pictures too.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); T=$(cd "$HERE/../../../.." && pwd); W=$T/local/emulators/retro/scummvm/work
G=$W/games; mkdir -p "$G"; cd "$G"
get() { [ -d "$2" ] || { curl -sfL -o "$2.zip" "https://downloads.scummvm.org/frs/extras/$1"; mkdir "$2"; unzip -q "$2.zip" -d "$2"; rm "$2.zip"; }; }
get "Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" bass
get "Flight%20of%20the%20Amazon%20Queen/FOTAQ_Talkie-1.1.zip" queen
get "Lure%20of%20the%20Temptress/lure-1.1.zip" lure
SKY=$G/bass/bass-cd-1.2; QUEEN=$G/queen; LURE=$G/lure/lure
rm -f "$W/harness"  # macOS ends a changed program that keeps its file
clang++ -std=c++23 -O1 -g -I"$W/mac/backends/platform/libretro/deps/libretro-common/include" "$HERE/harness.cpp" -lz -o "$W/harness"
ONLY=${1:-.}  # run.sh "many|files": only the tests with these names, into what is there
SAVES=$W/saves; [ "$ONLY" != . ] || rm -rf "${W:?}/saves" "${W:?}/pictures" "${W:?}/test"; mkdir -p "$SAVES" "$W/pictures" "$W/test"
SYSTEM=${SCUMMVM_SYSTEM:-$T/local/emulators/retro/scummvm/system}
go() { local name=$1; shift; [[ $name =~ ^($ONLY)$ || $ONLY = . ]] || return 0; echo "== $name"; "$W/harness" "$W/mac/scummvm.libretro" "$SYSTEM" "$SAVES" "$W/pictures" "$@" > "$W/test/$name.txt" 2>&1 && tail -1 "$W/test/$name.txt" || { tail -25 "$W/test/$name.txt"; echo "== $name FAILED ($?)"; FAILED=1; }; }
FAILED=0
source "$HERE/cases.sh"
[ $FAILED = 0 ] && echo "all good"
exit $FAILED
