#!/bin/bash
# files.sh <new empty folder> <folder with the source of github.com/mborgerson/fatx>: files_test, then its hard disk is
# checked with qemu-img and read with xemu's own FATX library, and its settings memory with a second implementation.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd); T=$1; FATX=$2/libfatx
clang++ -std=c++23 -g -fsanitize=address,undefined -Wall -o "$T/files_test" "$HERE/files_test.cpp" "$HERE/../part/files.cpp"
"$T/files_test" "$T"
qemu-img check "$T/disk.qcow2"
qemu-img convert -O raw "$T/disk.qcow2" "$T/disk.raw"
cat > "$T/list.c" <<'C'
#include "fatx.h"
#include <stdio.h>
int main(int argc, char **argv) {
  int bad = 0;
  for (const char *d = "xyzce"; *d; d++) {
    uint64_t offset, size; struct fatx_fs fs = {0}; struct fatx_dir dir; struct fatx_dirent e, *r; struct fatx_attr a;
    fatx_drive_to_offset_size(*d, &offset, &size);
    if (fatx_open_device(&fs, argv[1], offset, size, 512, FATX_READ_FROM_SUPERBLOCK)) { printf("%c: cannot be read\n", *d); bad = 1; continue; }
    printf("%c:", *d);
    if (fatx_open_dir(&fs, "/", &dir)) bad = 1;
    while (!fatx_read_dir(&fs, &dir, &e, &a, &r) && r) { printf(" %s", a.filename); fatx_next_dir_entry(&fs, &dir); }
    fatx_close_dir(&fs, &dir);
    if (*d == 'e' && (fatx_mkdir(&fs, "/UDATA/test") || fatx_open_dir(&fs, "/UDATA/test", &dir))) { printf(" (no new folder)"); bad = 1; }
    printf("\n"); fatx_close_device(&fs);
  }
  return bad;
}
C
sed -n 's/^set(.*VERSION *"*\([0-9.]*\)"*)/\1/p' "$FATX/CMakeLists.txt" | head -1 >/dev/null
clang -w -DFATX_VERSION='"test"' -I"$FATX" -o "$T/list" "$T/list.c" "$FATX"/fatx*.c "$FATX/ext.c" 
"$T/list" "$T/disk.raw"
python3 -I - "$T/eeprom.bin" <<'P'
import sys, struct
e = bytearray(open(sys.argv[1], 'rb').read()); assert len(e) == 256
M = 0xffffffff
rol = lambda v, n: ((v << n) | (v >> (32 - n))) & M
def sha(h, data):
    b = data + b'\x80' + bytes(55 - len(data)) + struct.pack('>Q', 512 + 8 * len(data))
    w = list(struct.unpack('>16I', b))
    for i in range(16, 80): w.append(rol(w[i-3] ^ w[i-8] ^ w[i-14] ^ w[i-16], 1))
    a, bb, c, d, x = h
    for i in range(80):
        f, k = ((bb & c | ~bb & d, 0x5A827999), (bb ^ c ^ d, 0x6ED9EBA1), (bb & c | bb & d | c & d, 0x8F1BBCDC), (bb ^ c ^ d, 0xCA62C1D6))[i // 20]
        a, bb, c, d, x = (rol(a, 5) + (f & M) + x + k + w[i]) & M, a, rol(bb, 30), c, d
    return struct.pack('>5I', *[(p + q) & M for p, q in zip(h, (a, bb, c, d, x))])
H1 = (0x72127625, 0x336472B9, 0xBE609BEA, 0xF55E226B, 0x99958DAC); H2 = (0x76441D41, 0x4DE82659, 0x2E8EF85E, 0xB256FACA, 0xC4FE2DE8)
h = lambda d: sha(H2, sha(H1, d))
def rc4(key, data):
    s = list(range(256)); j = 0
    for i in range(256): j = (j + s[i] + key[i % len(key)]) & 255; s[i], s[j] = s[j], s[i]
    i = j = 0; out = bytearray()
    for c in data:
        i = (i + 1) & 255; j = (j + s[i]) & 255; s[i], s[j] = s[j], s[i]; out.append(c ^ s[(s[i] + s[j]) & 255])
    return bytes(out)
plain = rc4(h(bytes(e[:20])), e[0x14:0x30])
def crc(d):
    v = struct.unpack('<%dI' % (len(d) // 4), d); t = sum(v); return ~((t >> 32) + (t & M)) & M
u = lambda o: struct.unpack_from('<I', e, o)[0]
assert h(plain) == bytes(e[:20]), 'hash'
assert struct.unpack_from('<I', plain, 24)[0] == 4, 'region'
assert crc(bytes(e[0x34:0x60])) == u(0x30) and crc(bytes(e[0x64:0xC0])) == u(0x60), 'sums'
assert u(0x90) == 3 and u(0x58) == 0x00800300 and u(0x94) == 0x4B0000, (u(0x90), hex(u(0x94)))
print('settings memory: right')
P
