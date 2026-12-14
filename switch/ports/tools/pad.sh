#!/bin/bash
# Press buttons in a running run-mac.sh game and take a picture afterwards.
#   pad.sh <title id> <picture name> "<line>" ["<line>" ...]     lines as DM_CTL takes them: A~0.4, LRight~2, "sleep 2" waits here
set -euo pipefail
run="$(dirname "$0")/../local/runs/$1"; run=$(cd "$run" && pwd); name=$2; shift 2
for line in "$@"; do
  case $line in "sleep "*) sleep "${line#sleep }";; *) echo "$line" >> "$run/ctl"; sleep 1;; esac
done
rm -f "$run/$name.png"; echo "shot $run/$name.png" >> "$run/ctl"
for _ in $(seq 40); do [ -s "$run/$name.png" ] && break; sleep 0.25; done
until sips -g pixelWidth "$run/$name.png" 2>/dev/null | grep -q "pixelWidth: [0-9]"; do sleep 0.3; done   # still being written
sips -Z 640 "$run/$name.png" --out "$run/small-$name.png" > /dev/null; echo "$run/small-$name.png"
