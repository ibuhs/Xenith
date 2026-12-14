#!/bin/bash
# The engine source our Switch ports are built from: local/nx2apple/engine (nxnative at NX2Apple's pinned commit plus NX2Apple's
# patches, tagged xenith-base) with our own commits on top. Our commits are kept as patches/*.patch.
#   engine.sh setup    clone NX2Apple at the commit in ../upstream.txt, the one Xenith itself uses, build the engine tree, apply patches/
#   engine.sh save     write our commits (xenith-base..HEAD) to patches/
#   engine.sh status   our commits, and changes not committed yet
set -euo pipefail
pin=$(cd -P "$(dirname "$0")/../.." && pwd)/upstream.txt
cd "$(dirname "$0")/.."
eng=local/nx2apple/engine
case "${1:-status}" in
setup)
  mkdir -p local
  read -r url commit < "$pin"
  [ -d local/nx2apple ] || git clone -q "$url" local/nx2apple
  if [ -d "$eng" ]; then echo "$eng is already there; remove it yourself to start again" >&2; exit 1; fi
  git -C local/nx2apple checkout -q "$commit"
  python3 local/nx2apple/tools/engine.py sync
  git -C "$eng" tag xenith-base
  git -C "$eng" config user.name Xenith; git -C "$eng" config user.email xenith@users.noreply.github.com   # no personal details in patches/
  ls patches/*.patch >/dev/null 2>&1 && git -C "$eng" am -3 "$PWD"/patches/*.patch
  [ -d local/venv ] || { "${PYTHON:-python3.14}" -m venv local/venv; local/venv/bin/pip install -q lz4 'capstone>=5,<6' fonttools nsz zbic; }
  ;;
save)
  rm -f patches/*.patch
  git -C "$eng" format-patch -q --zero-commit --no-signature -o "$PWD/patches" xenith-base..HEAD
  ls patches
  ;;
status)
  git -C "$eng" log --oneline xenith-base..HEAD
  git -C "$eng" status --short
  ;;
*) sed -n 2,7p "$0"; exit 1;;
esac
