#!/usr/bin/env python3
"""Turns the command that links Hinoki's program into one that links Xenith's PS Vita part.

  relink.py --find <xcodebuild log> <saved command>     keeps the link command the log shows, if it shows one
  relink.py <saved command> <output>                    prints the new command

The part is the same objects and libraries (Xenith's side is compiled with them, see stage.py), as a dynamic library
that exports only the part's class. Everything else stays hidden, so Hinoki's code (its SDL, dynarmic, MoltenVK and
FFmpeg) cannot meet Xenith's, the games' or the other emulators'."""
import shlex
import sys
from pathlib import Path

PROGRAM = "/Vita3K.app/Vita3K "

if len(sys.argv) == 4 and sys.argv[1] == "--find":
    lines = Path(sys.argv[2]).read_text(errors="replace").splitlines()
    found = None
    for i, line in enumerate(lines):
        if line.startswith("Ld ") and PROGRAM in line + " ":
            for command in lines[i + 1:i + 6]:
                words = command.strip()
                if words.startswith("/") and "clang" in words.split(" ")[0]:
                    cwd = next((l.strip()[3:] for l in lines[i + 1:i + 6] if l.strip().startswith("cd ")), "")
                    # xcodebuild has escaped the folder for a shell already
                    found = f"cd {cwd} && {words}" if cwd else words
                    break
    saved = Path(sys.argv[3])
    if found:
        saved.write_text(found + "\n")
    elif not saved.exists():
        sys.exit("relink.py: the build log has no link command, and none was kept; delete the build folder")
    sys.exit(0)

if len(sys.argv) != 3:
    sys.exit(__doc__)
command = Path(sys.argv[1]).read_text().strip()
cd, _, link = command.rpartition(" && ")
words = shlex.split(link)
out = []
skip = False
for word in words:
    if skip:
        skip = False
    elif word == "-o":
        skip = True
    else:
        out.append(word)
out += ["-dynamiclib", "-o", sys.argv[2], "-install_name", "@rpath/XenithVita.framework/XenithVita",
        "-Xlinker", "-dead_strip_dylibs"]
for symbol in ("_OBJC_CLASS_$_XenithVita", "_OBJC_METACLASS_$_XenithVita"):
    out += ["-Xlinker", "-exported_symbol", "-Xlinker", symbol]
print((cd + " && " if cd else "") + shlex.join(out))
