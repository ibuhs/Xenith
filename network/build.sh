#!/bin/bash
# build.sh iphoneos|iphonesimulator|macosx <folder>: builds libsmb2 (network/upstream.txt), which reads network drives,
# as libsmb2.dylib with its headers next to it. A library of its own: it is under the LGPL-2.1 and can be exchanged.
set -e
X=$(cd "$(dirname "$0")/.." && pwd); sdk=${1:-iphoneos}; out=${2:-$X/local/network/$sdk}
read -r url commit < "$X/network/upstream.txt"
source=$X/local/network/libsmb2
if [ "$(git -C "$source" rev-parse HEAD 2>/dev/null)" != "$commit" ]; then
  mkdir -p "$source"; git -C "$source" init -q; git -C "$source" fetch -q --depth 1 "$url" "$commit"; git -C "$source" checkout -q -f FETCH_HEAD
fi
root=$(xcrun --sdk "$sdk" --show-sdk-path)
case $sdk in iphoneos) target=arm64-apple-ios18.0;; iphonesimulator) target=arm64-apple-ios18.0-simulator;; *) target=arm64-apple-macos14.0;; esac
objects=$(mktemp -d); mkdir -p "$out/include"
# Without Kerberos, which home drives do not use: NTLM with user name and password, or as a guest.
sed -e '/HAVE_GSSAPI/d; /HAVE_LIBKRB5/d' "$source/include/apple/config.h" > "$objects/config.h"
compile() {
  xcrun clang -target $target -isysroot "$root" -Os -w -DHAVE_CONFIG_H "-D_U_=" -I"$objects" -I"$source/include" -I"$source/include/smb2" \
    -c "$1" -o "$objects/$(basename "$1" .c).o"
}
running=()
for file in "$source"/lib/*.c; do
  compile "$file" & running+=($!)
  if [ ${#running[@]} -ge 4 ]; then wait "${running[0]}"; running=("${running[@]:1}"); fi
done
for one in "${running[@]}"; do wait "$one"; done
xcrun clang -target $target -isysroot "$root" -dynamiclib -install_name @rpath/libsmb2.dylib "$objects"/*.o -o "$out/libsmb2.dylib"
rm -rf "$out/include/smb2" "$objects"; cp -R "$source/include/smb2" "$out/include/smb2"; cp "$source/LICENCE-LGPL-2.1.txt" "$out/"
echo "$out/libsmb2.dylib"
