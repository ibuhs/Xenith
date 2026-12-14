#!/bin/bash
# Builds the Nintendo Switch part: NX2Apple's host at the version named in upstream.txt, without its own app.
#   usage: build.sh iphoneos|iphonesimulator <output folder>
# Needs xcodegen, and fontTools for Python the first time (the games' system fonts are made from a Mac font).
set -e
HERE=$(cd "$(dirname "$0")" && pwd); WORK=$HERE/../local/switch; mkdir -p "$WORK" "$2"; WORK=$(cd "$WORK" && pwd); OUT=$(cd "$2" && pwd)
fetch() {  # <folder> <address> <commit>
  [ "$(git -C "$WORK/$1" rev-parse HEAD 2>/dev/null)" = "$3" ] && return
  [ -d "$WORK/$1" ] || git init -q "$WORK/$1"
  git -C "$WORK/$1" fetch -q --depth 1 "$2" "$3"
  git -C "$WORK/$1" checkout -q --detach "$3"
}
read -r address commit < "$HERE/upstream.txt"
fetch nx2apple "$address" "$commit"
python3 "$HERE/stage.py" "$WORK/nx2apple" "$WORK/stage"
if [ ! -f "$WORK/font/standard.ttf" ]; then
  [ -d "$WORK/nxnative" ] || fetch nxnative https://github.com/seedds/nxnative.git "$(tr -d '[:space:]' < "$WORK/nx2apple/.upstream-ref")"
  "${FONT_PY:-python3}" "$WORK/nxnative/dm/tools/make_shared_fonts.py" "$WORK/font" > /dev/null
fi
rm -rf "$WORK/stage/dm"; mkdir -p "$WORK/stage/dm"; cp -R "$WORK/font" "$WORK/stage/dm/font"
cp "$HERE/project.yml" "$WORK/stage/project.yml"
cd "$WORK/stage"; xcodegen generate -q
xcodebuild -project XenithSwitch.xcodeproj -scheme XenithSwitch -configuration Release -sdk "$1" -destination "generic/platform=$([ "$1" = iphoneos ] && echo iOS || echo 'iOS Simulator')" \
  -derivedDataPath "$WORK/derived" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build > "$WORK/build-$1.log" 2>&1 \
  || { grep -E "error:" "$WORK/build-$1.log" | sort -u | head -30; exit 1; }
rm -rf "$OUT/XenithSwitch.framework"
cp -R "$WORK/derived/Build/Products/Release-$1/XenithSwitch.framework" "$OUT/"
cp -R "$WORK/derived/Build/Products/Release-$1/"ShellUI_*.bundle "$OUT/XenithSwitch.framework/"  # the package's texts and pictures
rm -rf "$OUT/XenithSwitch.framework/"{Headers,Modules,PrivateHeaders}
echo "Switch part: $(du -sh "$OUT/XenithSwitch.framework" | cut -f1)"
