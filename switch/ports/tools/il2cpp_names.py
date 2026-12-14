#!/usr/bin/env python3
"""Function and field names of a Unity (IL2CPP, metadata version 24.2 to 24.5) Switch game, with their addresses in main.

  il2cpp_names.py <ExeFS/main> <global-metadata.dat> <output folder>

Writes methods.tsv (address, class.method, parameter names), fields.tsv (class.field, offset) and classes.tsv (class, address of
the pointer to its class data). Used to find the place a cheat has to change in exactly this version of a game. Run it with
local/venv/bin/python. The output describes the game's own code: keep it in local/."""
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "local/nx2apple/engine/dm/tools"))
import nso  # noqa: E402

if len(sys.argv) != 4:
    sys.exit(__doc__)
module = nso.read(sys.argv[1])
image = bytearray(module.image)
meta = Path(sys.argv[2]).read_bytes()
out = Path(sys.argv[3])
out.mkdir(parents=True, exist_ok=True)
u32 = lambda b, o: struct.unpack_from("<I", b, o)[0]
u64 = lambda b, o: struct.unpack_from("<Q", b, o)[0]

# main's pointers are filled in by the loader: apply its relative relocations
mod0 = u32(image, 4)
dynamic = mod0 + u32(image, mod0 + 4)
tags = {}
while u64(image, dynamic):
    tags[u64(image, dynamic)] = u64(image, dynamic + 8)
    dynamic += 16
for at in range(tags[7], tags[7] + tags[8], 24):
    where, info, addend = struct.unpack_from("<QQq", image, at)
    if info & 0xFFFFFFFF == 1027 and where + 8 <= len(image):
        struct.pack_into("<Q", image, where, addend)

magic, version = struct.unpack_from("<II", meta, 0)
if magic != 0xFAB11BAF or version != 24:
    sys.exit(f"not a version 24 metadata file (magic {magic:#x}, version {version})")
names = ("stringLiteral stringLiteralData string events properties methods parameterDefaults fieldDefaults defaultData marshaledSizes "
         "parameters fields genericParameters genericConstraints genericContainers nestedTypes interfaces vtable interfaceOffsets types "
         "images assemblies usageLists usagePairs").split()
part = {n: struct.unpack_from("<II", meta, 8 + 8 * i) for i, n in enumerate(names)}


def text(index):
    start = part["string"][0] + index
    return meta[start:meta.index(b"\0", start)].decode("utf-8", "replace")


TYPE, METHOD, FIELD, PARAMETER, IMAGE = 92, 32, 12, 12, 40
for n, size in (("types", TYPE), ("methods", METHOD), ("fields", FIELD), ("parameters", PARAMETER), ("images", IMAGE)):
    if part[n][1] % size:
        sys.exit(f"unexpected layout: {n} is {part[n][1]} bytes, not a multiple of {size}")
types = [struct.unpack_from("<8iI8i8HII", meta, part["types"][0] + i * TYPE) for i in range(part["types"][1] // TYPE)]
# 0 name, 1 namespace, 2 byval, 4 declaring, 9 fieldStart, 10 methodStart, 17 method_count, 19 field_count


def class_name(i):
    space, name = text(types[i][1]), text(types[i][0])
    return f"{space}.{name}" if space else name


count = len(types)
# Il2CppMetadataRegistration: ... typesCount, types, methodSpecsCount, methodSpecs, fieldOffsetsCount, fieldOffsets, sizesCount, sizes, usagesCount, usages
registration = None
for at in range(module.segments[1][0] & ~7, len(image) - 64, 8):
    if u32(image, at) == count and u64(image, at) == count and u64(image, at + 16) == count and 0 < u64(image, at + 8) < len(image) and 0 < u64(image, at + 24) < len(image):
        registration = at
        break
if registration is None:
    sys.exit("the metadata registration was not found")
field_offsets = u64(image, registration + 8)
usage_count, usages = u64(image, registration + 32), u64(image, registration + 40)
type_table = u64(image, registration - 24)

declared = {}
for i in range(u64(image, registration - 32)):
    pointer = u64(image, type_table + 8 * i)
    if 0 < pointer < len(image) - 16 and image[pointer + 10] in (0x11, 0x12):  # value type or class
        declared[i] = u64(image, pointer)

nested = {}
start, size = part["nestedTypes"]
for i, t in enumerate(types):
    if t[4] >= 0 and t[4] in declared:
        nested[i] = declared[t[4]]


def full(i, depth=0):
    return (full(nested[i], depth + 1) + "." + text(types[i][0])) if i in nested and depth < 6 else class_name(i)


title = [full(i) for i in range(count)]
modules = {}
for i in range(part["images"][1] // IMAGE):
    name_index, _, type_start, type_count = struct.unpack_from("<4i", meta, part["images"][0] + i * IMAGE)
    modules[text(name_index)] = (type_start, type_count)
rows = []
for name, (type_start, type_count) in modules.items():
    string = image.find(b"\0" + name.encode() + b"\0") + 1
    if not string:
        continue
    table = None
    needle = struct.pack("<Q", string)
    at = image.find(needle, module.segments[2][0] if len(module.segments) > 2 else 0)
    while at >= 0:
        if at % 8 == 0 and 0 < u64(image, at + 8) < 1 << 20 and 0 < u64(image, at + 16) < len(image):
            table = (u64(image, at + 8), u64(image, at + 16))
            break
        at = image.find(needle, at + 1)
    if not table:
        continue
    for t in range(type_start, type_start + type_count):
        for m in range(types[t][10], types[t][10] + types[t][17]):
            n, _, _, pstart, _, token, _, _, _, pcount = struct.unpack_from("<5iI4H", meta, part["methods"][0] + m * METHOD)
            index = (token & 0xFFFFFF) - 1
            address = u64(image, table[1] + 8 * index) if 0 <= index < table[0] else 0
            parameters = ",".join(text(u32(meta, part["parameters"][0] + (pstart + k) * PARAMETER)) for k in range(pcount))
            rows.append((address, f"{title[t]}.{text(n)}", parameters))
(out / "methods.tsv").write_text("".join(f"{a:#x}\t{n}\t{p}\n" for a, n, p in sorted(rows)))
with open(out / "fields.tsv", "w") as f:
    for t in range(count):
        table = u64(image, field_offsets + 8 * t)
        for k in range(types[t][19]):
            name_index = u32(meta, part["fields"][0] + (types[t][9] + k) * FIELD)
            offset = u32(image, table + 4 * k) if 0 < table < len(image) else 0xFFFFFFFF
            f.write(f"{title[t]}.{text(name_index)}\t{offset:#x}\n")
with open(out / "classes.tsv", "w") as f:
    for at in range(part["usagePairs"][0], sum(part["usagePairs"]), 8):
        destination, encoded = struct.unpack_from("<II", meta, at)
        if encoded >> 29 == 1 and destination < usage_count:  # class data
            i = encoded & 0x1FFFFFFF
            if i in declared and declared[i] < count:
                f.write(f"{title[declared[i]]}\t{u64(image, usages + 8 * destination):#x}\n")
print(f"{count} classes, {len(rows)} functions, {sum(1 for r in rows if r[0])} with an address")
