#!/usr/bin/env python3
"""Takes the dashboard artwork (nxeart: nxebg.jpg, nxeslot.jpg) out of a disc image.

disc_art.py <image.iso> <output folder>
"""

import struct
import sys
from pathlib import Path

SECTOR = 2048


def read(file, offset, size):
    file.seek(offset)
    return file.read(size)


def root_files(file):
    for base in (0, 0xFB20, 0x20600, 0x2080000, 0xFD90000):
        header = read(file, base + 32 * SECTOR, 28)
        if header[:20] == b"MICROSOFT*XBOX*MEDIA":
            break
    else:
        raise SystemExit("not a disc image")
    sector, size = struct.unpack("<II", header[20:28])
    table = read(file, base + sector * SECTOR, size)
    files, pending, seen = {}, [0], set()
    while pending:
        at = pending.pop()
        if at in seen or at + 14 > len(table):
            continue
        seen.add(at)
        left, right, start, length, _, count = struct.unpack("<HHIIBB", table[at:at + 14])
        if left == 0xFFFF:
            continue
        files[table[at + 14:at + 14 + count].decode("latin1")] = (base + start * SECTOR, length)
        pending += [child * 4 for child in (left, right) if child]
    return files


def package_files(data):
    """The files in a small Xbox content package (STFS)."""
    start = (struct.unpack(">I", data[0x340:0x344])[0] + 0xFFF) & ~0xFFF
    tables = 1 if data[0x37B] & 1 else 2  # hash tables per group of blocks

    def block(number):
        real, group = number, 170
        for _ in range(3):
            real += (number + group) // group * tables
            if number < group:
                break
            group *= 170
        return data[start + real * 4096:start + (real + 1) * 4096]

    count = struct.unpack("<H", data[0x37C:0x37E])[0]
    first = int.from_bytes(data[0x37E:0x381], "little")
    for index in range(count):
        listing = block(first + index)
        for at in range(0, 4096, 64):
            entry = listing[at:at + 64]
            length = entry[40] & 0x3F
            if not length or entry[40] & 0x80:
                continue
            at_block = int.from_bytes(entry[47:50], "little")
            size = struct.unpack(">I", entry[52:56])[0]
            blocks = (size + 4095) // 4096
            yield entry[:length].decode("ascii"), b"".join(block(at_block + i) for i in range(blocks))[:size]


def artwork(image_path):
    """{"nxebg.jpg": bytes, "nxeslot.jpg": bytes}, or nothing when the disc has none."""
    with open(image_path, "rb") as image:
        files = root_files(image)
        name = next((n for n in files if n.lower() == "nxeart"), None)
        return dict(package_files(read(image, *files[name]))) if name else {}


if __name__ == "__main__":
    folder = Path(sys.argv[2])
    folder.mkdir(parents=True, exist_ok=True)
    for name, data in artwork(sys.argv[1]).items():
        (folder / Path(name).name).write_bytes(data)
        print(name, len(data))
