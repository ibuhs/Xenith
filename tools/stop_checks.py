"""Points a game library's nanosleep and sched_yield at Xenith's own (ios-app/host.mm), which let the runtime stop the
thread at the end of a game. New builds have this from game-host/prefix.h; this is for libraries built before it.
stop_checks.py [--check] <library>...   changes the files in place: sign them again afterwards."""
import struct, sys

NAMES = {b"_nanosleep": b"_xenithnap", b"_sched_yield": b"_xenithyield"}  # as long as the old ones
MAIN_PROGRAM = 0xFF  # the special ordinal -1

def change(path, write):
    data = bytearray(open(path, "rb").read())
    if struct.unpack_from("<I", data)[0] != 0xFEEDFACF:
        raise SystemExit(f"{path}: not a 64-bit library")
    at, fixups = 32, None
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        kind, size = struct.unpack_from("<II", data, at)
        if kind == 0x80000034:  # LC_DYLD_CHAINED_FIXUPS
            fixups = struct.unpack_from("<I", data, at + 8)[0]
        at += size
    if fixups is None:
        raise SystemExit(f"{path}: no chained fixups")
    _, _, imports, symbols, count, form, packed = struct.unpack_from("<7I", data, fixups)
    if form not in (1, 2) or packed:
        raise SystemExit(f"{path}: imports of a kind this does not know")
    done = []
    for i in range(count):
        place = fixups + imports + i * (4 if form == 1 else 8)
        word = struct.unpack_from("<I", data, place)[0]
        name_at = fixups + symbols + (word >> 9)
        name = bytes(data[name_at:data.index(0, name_at)])
        if name in NAMES:
            data[name_at:name_at + len(name)] = NAMES[name]
            struct.pack_into("<I", data, place, word & ~0xFF | MAIN_PROGRAM)
            done.append(name.decode()[1:])
        elif name in NAMES.values() and word & 0xFF == MAIN_PROGRAM:
            done.append("(" + name.decode()[1:] + ")")
    if write and any(not d.startswith("(") for d in done):
        open(path, "wb").write(data)
    return done

if __name__ == "__main__":
    for path in [a for a in sys.argv[1:] if a != "--check"]:
        print(path.rsplit("/", 1)[-1], *change(path, "--check" not in sys.argv))
