#!/bin/bash
# Fetches Hinoki's source, and the libraries it keeps as git submodules, at the commits this part was written for.
#   usage: fetch.sh [<folder>]          default: local/emulators/vita/Hinoki
# Only for a checkout: with Hinoki copied into emulators/vita/Hinoki (tools/vendor_emulators.py vita) nothing is
# fetched here. Shallow: one commit of each, no history. It can be run again and goes on where it stopped.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
TO=${1:-${XENITH_EMULATOR_WORK:-$ROOT/local/emulators}/vita/Hinoki}
URL=https://github.com/oledz-i/Hinoki.git
COMMIT=13f420fb9a854ffec82ad7237b3028f69db603b7
# What the iOS build never compiles or includes: Android's Adreno driver loader, the desktop's file dialogs, Windows'
# dirent.h, Google Test (Hinoki's own, and those of its libraries). stage.py puts a note in their place, as Hinoki's
# CMake stops at an empty submodule.
SKIP="external/libadrenotools external/nativefiledialog-extended external/dirent external/googletest"

at() {  # at <folder> <url> <commit>
  if [ "$(git -C "$1" rev-parse -q --verify HEAD 2>/dev/null || true)" = "$3" ] && [ -e "$1/.git" ]; then return; fi
  mkdir -p "$1"
  [ -e "$1/.git" ] || { git -C "$1" init -q; git -C "$1" remote add origin "$2"; }
  git -C "$1" -c advice.detachedHead=false fetch -q --depth 1 origin "$3"
  git -C "$1" -c advice.detachedHead=false checkout -q --force FETCH_HEAD
}

inside() {  # inside <checkout> <path of it in Hinoki>: its submodules, and theirs
  [ -f "$1/.gitmodules" ] || return 0
  local key path name url commit
  git -C "$1" config -f .gitmodules --get-regexp '^submodule\..*\.path$' | while read -r key path; do
    name=${key#submodule.}; name=${name%.path}
    case " $SKIP " in *" ${2:+$2/}$path "*) continue;; esac
    case "$path" in *googletest*|*gtest*) continue;; esac
    url=$(git -C "$1" config -f .gitmodules "submodule.$name.url")
    commit=$(git -C "$1" ls-tree HEAD "$path" | awk '$1 == "160000" {print $3}')
    [ -n "$commit" ] || continue
    case "$url" in https://*) ;; *) echo "$path has the address $url, which is not taken" >&2; exit 1;; esac
    echo "  ${2:+$2/}$path $commit"
    at "$1/$path" "$url" "$commit"
    inside "$1/$path" "${2:+$2/}$path"
  done
}

echo "Hinoki $COMMIT"
at "$TO" "$URL" "$COMMIT"
inside "$TO" ""
echo "Hinoki's source: $TO ($(du -sh "$TO" | cut -f1))"
