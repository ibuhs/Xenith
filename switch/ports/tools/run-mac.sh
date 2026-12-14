#!/bin/bash
# Run a game's Mac build without a window and without sound, with scripted input and pictures.
#   run-mac.sh <title id> <seconds> [KEY=VALUE ...]     e.g. DM_KEYS="20:A,30:Plus" DM_NVN_SHOT="600,1800:%d.png"
# Writes local/runs/<title id>/log.txt and the pictures there. A copy of the save is used, so tests do not change it.
set -euo pipefail
cd "$(dirname "$0")/.."
id=$1; seconds=$2; shift 2
out=$PWD/local/runs/$id; build=$PWD/local/builds/${id}_build
rm -rf "$out"; mkdir -p "$out/save" "$out/temp"
[ -d "$build/run/save" ] && cp -cR "$build/run/save/." "$out/save/"
line=$(/usr/bin/grep "^cd .*dmhost" "local/logs/$id-mac.log" | tail -1)      # the build script's own command, which opens a window and plays sound: both taken out
case $line in "cd "*dmhost*) ;; *) echo "no run command in local/logs/$id-mac.log" >&2; exit 1;; esac
line=${line#*&& }; line=${line/ DM_WINDOW=1/}; line=${line/ DM_AUDIO=1/}
exec python3 - "$line" "$out" "$seconds" "$@" <<'PY'
import os, shlex, signal, subprocess, sys
line, out, seconds, extra = sys.argv[1], sys.argv[2], float(sys.argv[3]), sys.argv[4:]
words = shlex.split(line)
env = dict(os.environ)
while "=" in words[0].split("/")[0]:
    key, value = words.pop(0).split("=", 1)
    env[key] = value
open(out + "/ctl", "w").close()
env.update(DM_SAVE=out + "/save", DM_TEMP=out + "/temp", DM_CTL=out + "/ctl")  # tools/pad.sh writes there
env.update(pair.split("=", 1) for pair in extra)
if not any(pair.startswith("DM_WINDOW=") for pair in extra): env.pop("DM_WINDOW", None)
if not any(pair.startswith("DM_AUDIO=") for pair in extra): env.pop("DM_AUDIO", None)
with open(out + "/log.txt", "wb") as log:
    game = subprocess.Popen(words, cwd=out, env=env, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT)
    try:
        code = game.wait(seconds)
        print(f"ended by itself after less than {seconds:.0f} s, code {code}")
    except subprocess.TimeoutExpired:
        game.send_signal(signal.SIGTERM)
        try: game.wait(10)
        except subprocess.TimeoutExpired: game.kill(); game.wait()
        print(f"ran {seconds:.0f} s, stopped")
print(out + "/log.txt")
PY
