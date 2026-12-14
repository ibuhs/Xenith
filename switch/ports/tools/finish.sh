#!/bin/bash
# Finish work on a game:  tools/finish.sh <ID>
# Keeps what the phone needs (the framework in local/frameworks and its shaders in local/shaders/<ID>) and deletes the game's work folder and Mac runs.
# The next build starts from your game files again.
set -e
cd "$(dirname "$0")/.."; id=$1
[[ $id =~ ^[0-9A-F]{16}$ ]] || { sed -n 2,5p "$0"; exit 1; }
b=local/builds/${id}_build
if pgrep -f "$b|build_ipa_from_nsp.py.*$id" >/dev/null; then echo "a build or run of $id is still going"; exit 1; fi
if [ -d "$b/shader/ios" ]; then rm -rf "local/shaders/$id"; mkdir -p local/shaders; cp -R "$b/shader/ios" "local/shaders/$id"; fi
rm -rf "$b" "local/runs/$id" "local/nx2apple/engine/dm/host/gen/$id"
du -sh "local/frameworks/DmGame$id.framework" "local/shaders/$id" 2>/dev/null || true
