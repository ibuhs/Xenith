#!/bin/bash
# build.sh <title ID> <version, e.g. v131072> mac|ios <folder with your game, its update and add-ons> [more build_ipa_from_nsp.py arguments]
# ios makes switch/ports/local/frameworks/DmGame<title ID>.framework, which switch/ports/tools/push.py copies into Xenith; mac makes a test version.
set -euo pipefail
[ $# -ge 4 ] || { sed -n '2,3p' "$0"; exit 1; }
id=$1 ver=$2 plat=$3; src=$(cd "$4" && pwd); shift 4
[[ $id =~ ^[0-9A-F]{16}$ ]] || { echo "the title ID is 16 hexadecimal digits in capitals"; exit 1; }
case $plat in mac|ios) ;; *) echo "mac or ios"; exit 1;; esac
root=$(cd "$(dirname "$0")/../ports/local" && pwd); engine=${NX18_ENGINE:-$root/engine-nx18}
[ -f "$engine/.xenith-patched" ] || { echo "run switch/nx18/setup.sh first"; exit 1; }
[ -f "$root/keys-path" ] || { echo "say where your prod.keys is: echo /path/to/prod.keys > switch/ports/local/keys-path"; exit 1; }
mkdir -p "$root/builds" "$root/frameworks" "$root/art-nx18"
if [ "$plat" = ios ]; then export DM_FRAMEWORK_DIR=${DM_FRAMEWORK_DIR:-$root/frameworks} DM_FW_ART_DIR=${DM_FW_ART_DIR:-$root/art-nx18}; fi
cd "$engine"; export PATH="$PWD/.venv/bin:$PATH"
exec python scripts/build_ipa_from_nsp.py "$src" -k "$(cat "$root/keys-path")" --title-id "$id" -p "$ver" --work-dir "${WORK:-$root/builds/${id}_build}" --progress lines --platform "$plat" "$@"
