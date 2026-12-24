#!/usr/bin/env python3
"""simulator_archive.py <iOS archive .a> <out .a>: the same objects marked as the simulator's, for tests on a Mac."""
import struct, sys
b = bytearray(open(sys.argv[1], 'rb').read())
at = 8
marked = 0
while at + 60 <= len(b):
    head = b[at:at + 60]
    size = int(head[48:58])
    name = head[:16].decode().strip()
    start = at + 60 + (int(name[3:]) if name.startswith('#1/') else 0)
    if b[start:start + 4] == b'\xcf\xfa\xed\xfe':
        command = start + 32
        for _ in range(struct.unpack_from('<I', b, start + 16)[0]):
            kind, length = struct.unpack_from('<II', b, command)
            if kind == 0x32 and struct.unpack_from('<I', b, command + 8)[0] == 2:  # LC_BUILD_VERSION, iOS
                struct.pack_into('<I', b, command + 8, 7)
                marked += 1
            elif kind == 0x25:  # LC_VERSION_MIN_IPHONEOS says "device": a source version of the same length instead
                struct.pack_into('<IIQ', b, command, 0x2A, length, 0)
                marked += 1
            command += length
    at += 60 + size + (size & 1)
open(sys.argv[2], 'wb').write(b)
print(marked, 'objects marked')
