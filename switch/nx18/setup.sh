#!/bin/bash
# Gets NX 18 at the version Xenith's patches were made for, applies them and makes its Python environment. Safe to run again.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); engine=$here/../ports/local/engine-nx18
commit=9088c837125904f9c5cbbab1eb3333494873342a   # the x3-preview branch on 2026-12-25
[ -d "$engine/.git" ] || { mkdir -p "$(dirname "$engine")"; git clone https://github.com/kencalx/NX18.git "$engine"; }
cd "$engine"
if [ ! -f .xenith-patched ]; then
  git checkout -q "$commit"
  for p in "$here"/patches/*.patch; do echo "applying $(basename "$p")"; git apply --index --whitespace=nowarn "$p"; done
  git reset -q; touch .xenith-patched; echo .xenith-patched >> .git/info/exclude
fi
PY=${PYTHON:-python3}
"$PY" -c 'import sys; sys.exit(sys.version_info < (3, 12))' || { echo "Python 3.12 or later is needed (PYTHON=/path/to/python3 $0)"; exit 1; }
[ -d .venv ] || "$PY" -m venv .venv
.venv/bin/python -m pip install -q lz4 "capstone>=5,<6" fonttools nsz zbic "backports.zstd; python_version < '3.14'"
for t in xcodegen zstd ffmpeg; do command -v $t > /dev/null || echo "missing: $t (brew install $t)"; done
echo "ready: switch/nx18/build.sh <title ID> <version> mac|ios <game folder>"
