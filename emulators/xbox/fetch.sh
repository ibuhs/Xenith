#!/bin/bash
# Fetches DukeX's source (xemu for iOS) and the libraries it takes as meson subprojects, at the commits this part was
# written for.
#   usage: fetch.sh [<folder>]          default: local/emulators/xbox/src
# Shallow: one commit of each, no history. It can be run again and goes on where it stopped.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
TO=${1:-${XENITH_EMULATOR_WORK:-$ROOT/local/emulators}/xbox/src}
mkdir -p "$TO"; TO=$(cd "$TO" && pwd)

at() {  # at <folder> <url> <commit>
  if [ "$(git -C "$1" rev-parse -q --verify HEAD 2>/dev/null || true)" = "$3" ] && [ -e "$1/.git" ]; then return; fi
  mkdir -p "$1"
  [ -e "$1/.git" ] || { git -C "$1" init -q; git -C "$1" remote add origin "$2"; }
  git -C "$1" -c advice.detachedHead=false fetch -q --depth 1 origin "$3"
  git -C "$1" -c advice.detachedHead=false checkout -q --force FETCH_HEAD
}
file() {  # file <name> <SHA-256> <url>
  [ -f "$TO/files/$1" ] || { curl -fsSL -o "$TO/files/$1.part" "$3" && mv "$TO/files/$1.part" "$TO/files/$1"; }
  local sum; sum=$(shasum -a 256 "$TO/files/$1" | cut -d' ' -f1)
  [ "$sum" = "$2" ] || { echo "$TO/files/$1 is not the file this part was written for (SHA-256 $sum, not $2)"; exit 1; }
}

at "$TO/DukeX" https://github.com/MaftyManicEMU/DukeX 56898d11be3eca4d50961fba4f5e12b27eddb634
W=$TO/wraps; mkdir -p "$W" "$TO/files"
at "$W/glslang" https://github.com/KhronosGroup/glslang 275822a6261ee689aadb1da5f09a0ec2f058685c
at "$W/volk" https://github.com/zeux/volk 3ca312a4f38baa63d8006b6905abbeeb89c8087d
at "$W/SPIRV-Reflect" https://github.com/KhronosGroup/SPIRV-Reflect c90b7b781cdcff63cf1b409ffc7ca0a714e0425e
at "$W/VulkanMemoryAllocator" https://github.com/GPUOpen-LibrariesAndSDKs/VulkanMemoryAllocator 3aa921224c154a0d2c43912bc88e1c42ce1f7607
at "$W/nv2a_vsh_cpu" https://github.com/xemu-project/nv2a_vsh_cpu 561fe80da57a881f89000256b459440c0178a7ce
at "$W/dtc" https://gitlab.com/qemu-project/dtc.git b6910bec11614980a21e46fbccc35934b671bd81
at "$W/keycodemapdb" https://gitlab.com/qemu-project/keycodemapdb.git f5772a62ec52591ff6870b7e8ef32482371f22c6
at "$W/berkeley-softfloat-3" https://gitlab.com/qemu-project/berkeley-softfloat-3.git b64af41c3276f97f0e181920400ee056b9c88037
at "$TO/Vulkan-Headers" https://github.com/KhronosGroup/Vulkan-Headers 2cd90f9d20df57eac214c148f3aed885372ddcfe
file xxHash-0.8.3.tar.gz aae608dfe8213dfd05d909a57718ef82f30722c392344583d3f39050c7f29a80 \
  https://github.com/Cyan4973/xxHash/archive/v0.8.3.tar.gz
file xxhash_0.8.3-2_patch.zip c7f78fc2d08ec21ff1bae928d7bdcddb42713a07d9d973a885c59ea7f8cf6bc8 \
  https://wrapdb.mesonbuild.com/v2/xxhash_0.8.3-2/get_patch
# The project's release, as its SHA-512 file names it (cairographics.org/releases/pixman-0.46.4.tar.gz.sha512).
file pixman-0.46.4.tar.gz d09c44ebc3bd5bee7021c79f922fe8fb2fb57f7320f55e97ff9914d2346a591c https://cairographics.org/releases/pixman-0.46.4.tar.gz
echo "xemu's source: $TO ($(du -sh "$TO" | cut -f1))"
