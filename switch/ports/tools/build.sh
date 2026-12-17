#!/bin/bash
# Build one Switch game from its own files with our engine.
#   build.sh ios <title id> <game folder | .nup> [more build_ipa_from_nsp.py options]   the part Xenith loads, local/frameworks/DmGame<ID>.framework
#   build.sh mac <title id> <game folder | .nup> [...]                                  the Mac build for testing; its last line is the command that runs it
# Game files are only read; everything is written below local/. The key file's path is in local/keys-path (not needed for a .nup).
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD; kind=$1; id=$2; src=$3; shift 3
mkdir -p local/builds local/frameworks local/logs
args=("$src" --title-id "$id" --build-root "$root/local/builds" --progress lines)
[ -f local/keys-path ] && args+=(-k "$(cat local/keys-path)")
case $kind in
ios) args+=(--shell-framework "$root/local/frameworks");;
mac) args+=(--platform mac);;
*) sed -n 2,6p "$0"; exit 1;;
esac
# Cheats go into the code when it is built: local/cheats/<ID>/<build ID>.txt, or --fetch-cheats on the command line to look for some.
[ -d "local/cheats/$id" ] && args+=(--cheat-dir "$root/local/cheats/$id")
free=$(df -g /System/Volumes/Data | awk 'END{print $4}')
echo "free on the internal disk: ${free} GB"
# The Metal compiler's path is cached by xcrun and can go stale after a restart.
export NX_BUILD_SEED=0   # our engine change: keep everything in the work folder, write nothing to ~/Library
xcrun --kill-cache -sdk iphoneos metal --version >/dev/null
local/venv/bin/python local/nx2apple/engine/scripts/build_ipa_from_nsp.py "${args[@]}" "$@" 2>&1 | tee "local/logs/$id-$kind.log"
# The picture Xenith shows behind a game: local/art/<ID>.jpg
if [ "$kind" = ios ] && [ -f "local/art/$id.jpg" ]; then cp "local/art/$id.jpg" "local/frameworks/DmGame$id.framework/banner.jpg"; fi
# A square cover for the tile, for a game whose own icon was not extracted.
if [ "$kind" = ios ] && [ -f "local/art/$id-icon.png" ]; then cp "local/art/$id-icon.png" "local/frameworks/DmGame$id.framework/icon.png"; fi
