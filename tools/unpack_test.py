#!/usr/bin/env python3
"""Tests ios-app/unpack on a Mac with archives it makes itself.

    tools/unpack_test.py <new folder> [--7zz <7-Zip's tool>] [--rar <the rar tool>] [--samples <folder with .rar files>] [--large] [--fuzz <rounds>]

Without the extra tools only .zip archives are made. --large adds archives over 4 GB and needs about 25 GB.
"""
import argparse
import hashlib
import os
import pathlib
import random
import shutil
import struct
import subprocess
import sys
import unicodedata
import zipfile
import zlib

HERE = pathlib.Path(__file__).resolve().parent
failures = 0


def check(name, good, more=""):
    global failures
    failures += not good
    print(("ok    " if good else "WRONG ") + name + ("" if good else "  " + str(more)[:600]), flush=True)


def tree(folder):
    found = {}
    for path in pathlib.Path(folder).rglob("*"):
        if path.is_file():
            digest = hashlib.sha256()
            with open(path, "rb") as file:
                while block := file.read(1 << 22):
                    digest.update(block)
            found[unicodedata.normalize("NFC", str(path.relative_to(folder)))] = digest.hexdigest()
    return found


def raw_zip(path, entries, tail=b""):
    """entries: (name bytes, data, dict of what is said instead of the truth)"""
    body, listing = b"", b""
    for name, data, said in entries:
        method = said.get("method", 0)
        packed = said.get("packed", data)
        crc = said.get("crc", zlib.crc32(data))
        size = said.get("size", len(data))
        head = struct.pack("<HHHHHIIIHH", 20, said.get("flags", 0), method, 0, 0, crc, len(packed), size, len(name), 0)
        listing += (b"PK\1\2" + struct.pack("<H", 3 << 8 | 20) + head[:-2] + struct.pack("<HHHHII", 0, 0, 0, 0, said.get("mode", 0o100644) << 16, len(body)) + name)
        body += b"PK\3\4" + head + name + packed
    count = len(entries)
    path.write_bytes(body + listing + b"PK\5\6" + struct.pack("<HHHHIIH", 0, 0, count, count, len(listing), len(body), 0) + tail)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("folder", type=pathlib.Path)
    parser.add_argument("--7zz", dest="seven")
    parser.add_argument("--rar")
    parser.add_argument("--samples", type=pathlib.Path)
    parser.add_argument("--large", action="store_true")
    parser.add_argument("--fuzz", type=int, default=300)
    args = parser.parse_args()
    root = args.folder.resolve()
    root.mkdir(parents=True)
    program = root / "unpack_test"
    slow = root / "unpack_test_checked"
    sources = sorted(str(p) for p in (HERE.parent / "ios-app/unpack").glob("*.cpp")) + [str(HERE / "unpack_test.cpp")]
    for to, flags in ((program, ["-O2"]), (slow, ["-O1", "-g", "-fsanitize=address,undefined", "-fno-sanitize-recover=undefined"])):
        subprocess.run(["clang++", "-std=c++23", *flags, *sources, "-larchive", "-lz", "-o", to], check=True)

    def run(*what, checked=True):
        done = subprocess.run([str(slow if checked else program), *map(str, what)], capture_output=True, text=True, errors="replace")
        lines = dict(line.split(" ", 1) for line in done.stdout.splitlines() if line.startswith(("result ", "memory ")))
        crashed = done.returncode not in (0, 1) or "Sanitizer" in done.stderr or "runtime error" in done.stderr
        return "crash" if crashed else lines.get("result", "?"), int(lines.get("memory", 0)), done.stdout + done.stderr

    turn = 0

    def unpack(files, keep=0, stop=0, checked=True):
        nonlocal turn
        turn += 1
        out = root / f"out{turn}"
        result, memory, text = run("unpack", out, keep, stop, *files, checked=checked)
        return result, out, memory, text

    def same(name, files, want, checked=True):
        result, out, memory, text = unpack(files, checked=checked)
        got = tree(out)
        check(f"{name} ({memory} MB of memory)" if not checked else name, result == "none" and got == want, text or sorted(set(got.items()) ^ set(want.items())))
        shutil.rmtree(out, ignore_errors=True)

    def refused(name, files, problem, **more):
        result, out, _, text = unpack(files, **more)
        check(name, result == problem and not out.exists(), text)

    # What goes in.
    rng = random.Random(7)
    src = root / "src"
    (src / "sub dir").mkdir(parents=True)
    (src / "noise.iso").write_bytes(rng.randbytes(3_000_000))
    (src / "zero.bin").write_bytes(bytes(9_000_000))
    (src / "empty.iso").write_bytes(b"")
    (src / "text.log").write_bytes(b"".join(b"line %d of %s\n" % (i, rng.choice([b"alpha", b"beta", b"gamma delta"])) for i in range(200_000)))
    (src / "sub dir" / "ünï 日本.iso").write_bytes(rng.randbytes(200_000) * 20)
    (src / "code.dol").write_bytes(pathlib.Path("/bin/bash").read_bytes()[:700_000])
    want = tree(src)
    names = sorted(str(p.relative_to(src)) for p in src.iterdir())

    # ---- .zip ----
    made = root / "made"
    made.mkdir()
    ditto, info = made / "ditto.zip", made / "info.zip"
    subprocess.run(["ditto", "-c", "-k", "--norsrc", src, ditto], check=True)
    subprocess.run(["zip", "-q", "-r", info, "."], cwd=src, check=True)
    same("zip of the Finder", [ditto], want)
    same("zip of zip", [info], want)
    subprocess.run(["zip", "-q", "-r", "-s", "1m", made / "split.zip", "."], cwd=src, check=True)
    parts = sorted(made.glob("split.z[0-9]*")) + [made / "split.zip"]
    same(f"zip in {len(parts)} parts", parts, want)
    refused("zip without its first part", parts[1:], "parts")
    refused("zip's last part alone", parts[-1:], "parts")
    whole = info.read_bytes()
    joined = [made / f"j.zip.{i + 1:03}" for i in range(3)]
    third = len(whole) // 3 + 1
    for i, part in enumerate(joined):
        part.write_bytes(whole[i * third:(i + 1) * third])
    same("zip cut into .001 parts", joined, want)
    refused("zip cut into parts, the last one missing", joined[:2], "damaged")
    (made / "front.zip").write_bytes(b"#!/bin/sh\n" * 50 + whole)
    same("zip with something in front of it", [made / "front.zip"], want)
    with zipfile.ZipFile(made / "bz.zip", "w", zipfile.ZIP_BZIP2) as out:
        out.write(src / "text.log", "text.log")
    same("zip with bzip2, by the system", [made / "bz.zip"], {"text.log": want["text.log"]})

    # ---- What is not trusted ----
    for name in (b"../out.iso", b"a/../../out.iso", b"/tmp/out.iso", b"..\\out.iso", b"C:\\out.iso", b"\\out.iso"):
        raw_zip(made / "trick.zip", [(b"good.iso", b"x" * 99, {}), (name, b"y" * 99, {})])
        refused(f"a path like {name.decode()}", [made / "trick.zip"], "unsafe")
    outside = root / "outside"
    outside.mkdir()
    raw_zip(made / "link.zip", [(b"link", str(outside).encode(), {"mode": 0o120777}), (b"link/in.iso", b"y" * 99, {}), (b"device.iso", b"", {"mode": 0o020666})])
    result, out, _, text = unpack([made / "link.zip"])
    check("a link is not made, and what goes through it stays inside", result == "none" and not any(outside.iterdir()) and list(tree(out)) == ["link/in.iso"] and not (out / "link").is_symlink(), text)
    raw_zip(made / "bad.zip", [(b"\xff\xfe\x01.iso", b"1" * 99, {}), (b"a" * 400 + b".iso", b"2" * 99, {}), (b"same.iso", b"3" * 99, {}), (b"same.iso", b"4" * 99, {})])
    result, out, _, text = unpack([made / "bad.zip"])
    check("strange, long and double names", result == "none" and len(tree(out)) == 4 and all(p.suffix == ".iso" for p in out.iterdir()), text)
    big = zlib.compressobj(9, zlib.DEFLATED, -15)
    bomb = big.compress(bytes(200_000_000)) + big.flush()
    raw_zip(made / "more.zip", [(b"a.iso", b"", {"method": 8, "packed": bomb, "size": 1000, "crc": 0})])
    refused("more bytes than it said", [made / "more.zip"], "damaged")
    raw_zip(made / "bomb.zip", [(b"%d.iso" % i, b"", {"method": 8, "packed": b"\3\0", "size": 0xFFFFFFF0, "crc": 0}) for i in range(120)])
    refused("an archive that says it holds 500 GB", [made / "bomb.zip"], "unsafe")
    refused("no room", [info], "room", keep=1 << 60)
    refused("stopped in the middle", [info], "stopped", stop=5_000_000)
    raw_zip(made / "locked.zip", [(b"a.iso", b"x" * 99, {"flags": 1})])
    refused("zip with a password", [made / "locked.zip"], "password")
    raw_zip(made / "crc.zip", [(b"a.iso", b"x" * 99, {"crc": 5})])
    refused("a file whose checksum is wrong", [made / "crc.zip"], "damaged")
    (made / "short.zip").write_bytes(whole[:-3000])
    refused("zip cut short", [made / "short.zip"], "damaged")
    (made / "no.zip").write_bytes(rng.randbytes(5000))
    refused("no archive at all", [made / "no.zip"], "kind")

    # ---- .7z ----
    fuzzed = [info]
    if args.seven:
        def seven(name, *flags, files=("." ,)):
            subprocess.run([args.seven, "a", "-bso0", "-bsp0", *flags, made / name, *files], cwd=src, check=True)
        for name, flags in {"lzma2.7z": [], "lzma.7z": ["-m0=lzma"], "ppmd.7z": ["-m0=ppmd"], "bcj.7z": ["-m0=bcj", "-m1=lzma2"], "bcj2.7z": ["-m0=bcj2", "-m1=lzma:d23", "-m2=lzma:d19", "-m3=lzma:d19", "-mb0:1", "-mb0s1:2", "-mb0s2:3"],
                            "loose.7z": ["-ms=off"], "store.7z": ["-mx0"], "d64.zip": ["-tzip", "-mm=Deflate64"], "lzma.zip": ["-tzip", "-mm=LZMA"]}.items():
            seven(name, *flags)
            same(name, [made / name], want)
        fuzzed += [made / "lzma2.7z", made / "d64.zip"]
        seven("cut.7z", "-v1m")
        parts = sorted(made.glob("cut.7z.*"))
        same(f"7z in {len(parts)} parts", parts, want)
        refused("7z without its last part", parts[:-1], "parts")
        seven("pass.7z", "-psecret")
        refused("7z with a password", [made / "pass.7z"], "password")
        seven("hidden.7z", "-psecret", "-mhe=on")
        refused("7z with a password on its list too", [made / "hidden.7z"], "password")
        seven("aes.zip", "-tzip", "-psecret", "-mem=AES256")
        refused("zip with AES", [made / "aes.zip"], "password")
        data = bytearray((made / "lzma2.7z").read_bytes())
        data[len(data) // 2] ^= 0x55
        (made / "broken.7z").write_bytes(data)
        refused("7z with a wrong byte", [made / "broken.7z"], "damaged")
        (made / "short.7z").write_bytes(data[:-3000])
        refused("7z cut short", [made / "short.7z"], "damaged")

    # ---- .rar ----
    if args.rar:
        def rar(name, *flags):
            (made / name).mkdir()
            subprocess.run([args.rar, "a", "-inul", "-r", "-ep1", *flags, made / name / "a.rar", str(src) + "/"], check=True)
            files = sorted((made / name).iterdir(), key=lambda p: (p.suffix != ".rar", p.name))
            return files
        for kind in ("4", "5"):
            for name, flags in {"stored": ["-m0"], "normal": [], "best": ["-m5"], "solid": ["-s"], "solid best": ["-s", "-m5"], "parts": ["-v900k"],
                                "solid parts": ["-s", "-v900k"], **({"text": ["-mct+"], "solid text": ["-s", "-mct+"], "old part names": ["-vn", "-v900k"]} if kind == "4" else {"large window": ["-md512m"]})}.items():
                files = rar(f"rar{kind} {name}", "-ma" + kind, *flags)
                same(f"rar{kind}, {name}" + (f", {len(files)} files" if len(files) > 1 else ""), files, want)
                if name == "solid parts":
                    refused(f"rar{kind} without its first part", files[1:], "parts")
                    refused(f"rar{kind} without its last part", files[:-1], "parts")
                    refused(f"rar{kind} with a part missing in the middle", files[:1] + files[2:], "parts")
                    fuzzed.append(files[0])
                if name in ("solid", "solid text"):
                    fuzzed.append(files[0])
                    data = bytearray(files[0].read_bytes())
                    data[len(data) // 2] ^= 0x55
                    (made / "broken.rar").write_bytes(data)
                    refused(f"rar{kind} {name} with a wrong byte", [made / "broken.rar"], "damaged")
                    (made / "short.rar").write_bytes(data[:-3000])
                    refused(f"rar{kind} {name} cut short", [made / "short.rar"], "damaged")
            refused(f"rar{kind} with a password", rar(f"rar{kind} locked", "-ma" + kind, "-psecret"), "password")
            refused(f"rar{kind} with a password on its list too", rar(f"rar{kind} hidden", "-ma" + kind, "-hpsecret"), "password")
    for sample in sorted(args.samples.glob("*.rar")) if args.samples else []:
        result, out, _, text = unpack([sample])
        check(f"sample {sample.name}", result == "none" and tree(out), text)

    # ---- Names ----
    def parts_are(name, others, expected):
        got = subprocess.run([str(program), "parts", name, *others], capture_output=True, text=True).stdout.strip()
        check(f"the parts of {name}", got == expected, got)
    parts_are("A.part2.rar", ["a.part1.rar", "A.part3.rar", "B.part1.rar"], "a.part1.rar|A.part2.rar|A.part3.rar| face a.part1.rar title A missing")
    parts_are("G.part03.rar", ["G.part01.rar"], "G.part01.rar|G.part03.rar| face G.part01.rar title G missing G.part02.rar")
    parts_are("x.rar", ["x.r00", "x.r01", "y.r02"], "x.rar|x.r00|x.r01| face x.rar title x missing")
    parts_are("x.r01", ["x.r00"], "x.r00|x.r01| face x.r00 title x missing x.rar")
    parts_are("x.zip", ["x.z02", "x.z01"], "x.z01|x.z02|x.zip| face x.zip title x missing")
    parts_are("Mario.z64", ["Mario.zip"], "Mario.z64| face Mario.z64 title Mario missing")
    parts_are("d.7z.001", ["d.7z.002"], "d.7z.001|d.7z.002| face d.7z.001 title d missing")
    parts_are("only.zip", ["only.txt"], "only.zip| face only.zip title only missing")

    # ---- What is taken out ----
    out = root / "found"
    for name in ("CD1/disc.iso", "CD2/disc.iso", "read me.txt", "cover.jpg", "__MACOSX/._disc.iso", "ps1/Game.cue", "ps1/Game (Track 1).bin", "ps1/Game (Track 2).bin", "ps1/readme.txt", "folder/default.xex",
                 "folder/media/movie.iso", "small rom.zip", "large.zip", "more/x.part1.rar", "more/x.part2.rar", ".DS_Store"):
        path = out / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text('FILE "Game (Track 1).bin" BINARY\nFILE "Game (Track 2).bin" BINARY\n' if name.endswith(".cue") else name)
    got = subprocess.run([str(program), "find", out], capture_output=True, text=True).stdout.splitlines()
    check("what is found in a folder", sorted(got) == sorted(["game CD1/disc.iso", "game CD2/CD2 disc.iso", "game ps1/Game.cue", "game ps1/Game (Track 1).bin", "game ps1/Game (Track 2).bin", "game folder",
                                                              "game small rom.zip", "archive large.zip", "archive more/x.part1.rar"]), got)

    # ---- A Switch's firmware is one thing, not hundreds of games ----
    for folder, count in (("firmware", 240), ("a game taken apart", 40)):
        (root / "nca" / folder).mkdir(parents=True, exist_ok=True)
        for number in range(count):
            (root / "nca" / folder / f"{number:032x}{'.cnmt' if number % 2 else ''}.nca").write_text("nca")
    got = subprocess.run([str(program), "find", root / "nca"], capture_output=True, text=True).stdout.splitlines()
    check("firmware is found as a folder", got == ["game firmware"], got)

    # ---- Bytes changed at random ----
    crashes = 0
    for turn_of in range(args.fuzz):
        data = bytearray(rng.choice(fuzzed).read_bytes())
        ends = [0, max(0, len(data) - 3000)]
        for _ in range(rng.choice((1, 3, 20))):
            data[min(len(data) - 1, rng.choice((rng.randrange(len(data)), rng.choice(ends) + rng.randrange(3000))))] = rng.randrange(256)
        if rng.random() < 0.2:
            del data[rng.randrange(len(data)):]
        (made / "fuzz").write_bytes(data)
        result, folder, _, text = unpack([made / "fuzz"])
        if result == "crash" or (result != "none" and folder.exists()):
            crashes += 1
            (root / f"fuzz{turn_of}").write_bytes(data)
            print(text[:1500])
        shutil.rmtree(folder, ignore_errors=True)
    check(f"{args.fuzz} archives with random changes", crashes == 0, crashes)

    # ---- Over 4 GB ----
    if args.large:
        big = root / "big"
        big.mkdir()
        blocks = [rng.randbytes(1 << 20) for _ in range(6)]
        with open(big / "big.iso", "wb") as file:
            for i in range(4500):
                file.write(blocks[i % 6][:-8] + struct.pack("<Q", i))
        (big / "after.bin").write_bytes(b"after")
        whole_tree = tree(big)
        subprocess.run(["ditto", "-c", "-k", "--norsrc", big, made / "large.zip"], check=True)
        same("over 4 GB: zip", [made / "large.zip"], whole_tree, checked=False)
        # As older Macs wrote it: without the 64-bit fields, every number cut to 32 bits.
        with open(made / "old.zip", "wb") as file:
            listing = b""
            for name in ("big.iso", "after.bin"):
                at, size, crc, packed = file.tell(), 0, 0, zlib.compressobj(1, zlib.DEFLATED, -15)
                file.write(b"PK\3\4" + struct.pack("<HHHHHIIIHH", 20, 8, 8, 0, 0, 0, 0, 0, len(name), 0) + name.encode())
                begin = file.tell()
                with open(big / name, "rb") as source:
                    while block := source.read(1 << 22):
                        crc, size = zlib.crc32(block, crc), size + len(block)
                        file.write(packed.compress(block))
                file.write(packed.flush())
                length = file.tell() - begin
                file.write(b"PK\7\10" + struct.pack("<III", crc, length & 0xFFFFFFFF, size & 0xFFFFFFFF))
                listing += b"PK\1\2" + struct.pack("<HHHHHHIIIHHHHHII", 0x0314, 20, 8, 8, 0, 0, crc, length & 0xFFFFFFFF, size & 0xFFFFFFFF, len(name), 0, 0, 0, 0, 0o100644 << 16, at & 0xFFFFFFFF) + name.encode()
            at = file.tell()
            file.write(listing + b"PK\5\6" + struct.pack("<HHHHIIH", 0, 0, 2, 2, len(listing), at & 0xFFFFFFFF, 0))
        same("over 4 GB: zip without 64-bit fields", [made / "old.zip"], whole_tree, checked=False)
        (made / "old.zip").unlink()
        if args.seven:
            subprocess.run([args.seven, "a", "-bso0", "-bsp0", "-mx1", "-v2g", made / "large.7z", "."], cwd=big, check=True)
            same("over 4 GB: 7z in parts", sorted(made.glob("large.7z.*")), whole_tree, checked=False)
        if args.rar:
            for kind in ("4", "5"):
                subprocess.run([args.rar, "a", "-inul", "-r", "-ep1", "-s", "-m1", "-ma" + kind, "-v2000m", made / f"large{kind}.rar", str(big) + "/"], check=True)
                same(f"over 4 GB: solid rar{kind} in parts", sorted(made.glob(f"large{kind}*.rar")), whole_tree, checked=False)
    print("all good" if not failures else f"{failures} wrong")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
