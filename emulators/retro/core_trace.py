#!/usr/bin/env python3
"""Takes PCSX-ReARMed's request to be traced out of it.

  core_trace.py <core's program>

Its retro_init calls syscall(26, 0, ...), which is ptrace(PT_TRACE_ME): an old way to be allowed to run code made while
running. The app is then traced by the system's launcher, which never answers: any signal stops it for good instead of
ending it, and no debugger can be attached for the other emulators' JIT. Xenith runs this core without JIT. The one call
becomes `mov w0, #0`; it stops when it does not find exactly that call. The core has to be signed again.
"""
import pathlib
import struct
import sys

path = pathlib.Path(sys.argv[1])
data = bytearray(path.read_bytes())
# movi v0.16b, #0; stp q0, q0, [sp]; mov w0, #26; bl <syscall>
BEFORE = struct.pack("<3I", 0x4F00E400, 0xAD0003E0, 0x52800340)
found = [at for at in range(0, len(data) - 16, 4) if data[at:at + 12] == BEFORE and data[at + 15] & 0xFC == 0x94]
if len(found) != 1 or b"_syscall\0" not in data:
    sys.exit(f"{path}: the call is not there exactly once ({len(found)})")
data[found[0] + 12:found[0] + 16] = struct.pack("<I", 0x52800000)
path.write_bytes(data)
print(f"{path.name}: does not ask to be traced any more")
