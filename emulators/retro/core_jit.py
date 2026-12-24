#!/usr/bin/env python3
"""Gives a libretro core with a JIT of its own its code region from Xenith (ios-app/jit_room.cpp).

  core_jit.py <core's program>

The core maps its region with vm_map and asks a debugger for it with `brk #0xf00d` (StikJIT's universal script). iOS has
room for the regions of all Xenith's emulators only in turn, so Xenith keeps one for all and has it prepared:
  - the core's vm_map is bound to xr_map, its vm_deallocate to xr_deallocate and its uname, by which it decides whether
    the phone needs such a region, to xname, which always says so; all three are in Xenith's program (jit_room.cpp);
  - each `brk #0xf00d` becomes a nop, as the region is ready when xr_map returns it.
Only the names in the core's import table, and those instructions, are changed. It stops when it does not find what it
expects. The core has to be signed again.
"""
import pathlib
import struct
import sys

NAMES = {b"_vm_map": b"_xr_map", b"_vm_deallocate": b"_xr_deallocate", b"_uname": b"_xname"}
BRK, NOP = struct.pack("<I", 0xD4200000 | 0xF00D << 5), struct.pack("<I", 0xD503201F)
# The names are as long as the ones they replace. A name is looked up in every library that is loaded, Xenith's program
# among them, when its library is given as -2.
FLAT = 0xFE


def chained(data, path, fixups):
    """The newer import table: a list of names, each with its library."""
    _, _, imports, symbols, amount, form, packed = struct.unpack_from("<7I", data, fixups)
    if form != 1 or packed:
        sys.exit(f"{path}: imports in format {form}, compressed {packed}: not known")
    for i in range(amount):
        place = fixups + imports + i * 4
        entry = struct.unpack_from("<I", data, place)[0]
        name = fixups + symbols + (entry >> 9)
        end = data.index(0, name)
        old = bytes(data[name:end])
        if old in NAMES:
            data[name:end] = NAMES[old]
            struct.pack_into("<I", data, place, entry & ~0xFF | FLAT)
            yield old


def lazy(data, path, start, size):
    """The older one: for each function a few instructions to dyld, `library`, `name`, `bind`."""
    for old, new in NAMES.items():
        place = data.find(b"\x40" + old + b"\0\x90", start, start + size)
        if place < 0 or data[place - 1] & 0xF0 != 0x10:
            continue
        data[place - 1] = 0x30 | FLAT & 0x0F
        data[place + 1:place + 1 + len(new)] = new
        yield old


def main(path):
    data = bytearray(pathlib.Path(path).read_bytes())
    magic, _, _, _, count, _, _, _ = struct.unpack_from("<8I", data)
    if magic != 0xFEEDFACF:
        sys.exit(f"{path}: not a 64-bit Mach-O file")
    at, fixups, binds, text = 32, None, None, None
    for _ in range(count):
        kind, size = struct.unpack_from("<2I", data, at)
        if kind == 0x80000034:  # LC_DYLD_CHAINED_FIXUPS
            fixups = struct.unpack_from("<I", data, at + 8)[0]
        if kind in (0x22, 0x80000022):  # LC_DYLD_INFO
            binds = struct.unpack_from("<2I", data, at + 32)
        if kind == 0x19 and data[at + 8:at + 24].rstrip(b"\0") == b"__TEXT":
            sections = struct.unpack_from("<I", data, at + 64)[0]
            for i in range(sections):
                s = at + 72 + i * 80
                if data[s:s + 16].rstrip(b"\0") == b"__text":
                    length, offset = struct.unpack_from("<QI", data, s + 40)
                    text = (offset, length)
        at += size
    if not (fixups or binds) or not text:
        sys.exit(f"{path}: no import table or no code")
    done = set(chained(data, path, fixups) if fixups else lazy(data, path, *binds))
    if done != set(NAMES):
        sys.exit(f"{path}: imports not found: {sorted(set(NAMES) - done)}")
    start, length = text
    asked = 0
    for place in range(start, start + length, 4):
        if data[place:place + 4] == BRK:
            data[place:place + 4] = NOP
            asked += 1
    if not asked:
        sys.exit(f"{path}: does not ask a debugger for anything")
    pathlib.Path(path).write_bytes(data)
    print(f"{pathlib.Path(path).name}: code region from Xenith, {asked} breakpoints taken out")


main(sys.argv[1])
