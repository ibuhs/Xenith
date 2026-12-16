#!/usr/bin/env python3
"""Turns the command that links MeloNX's program into one that links Xenith's Switch part.

  relink.py --find <xcodebuild log> <saved command>     keeps the link command the log shows, if it shows one
  relink.py <saved command> <output>                    prints the new command

The part is the same objects and libraries (Xenith's side is compiled with them, see stage.py), as a dynamic library
that exports only the part's class and the two functions MeloNX's C# core asks for by name. Everything else stays
hidden, so MeloNX's code (its main(), its Swift packages) cannot meet Xenith's, the games' or the other emulators'.
BreakpointJIT is left out: Xenith's JIT is used."""
import shlex
import sys
from pathlib import Path

if len(sys.argv) == 4 and sys.argv[1] == "--find":
    lines = Path(sys.argv[2]).read_text(errors="replace").splitlines()
    found = None
    for i, line in enumerate(lines):
        if line.startswith("Ld ") and "/MeloNX.app/MeloNX " in line:
            for command in lines[i + 1:i + 6]:
                words = command.strip()
                if words.startswith("/") and "clang" in words.split(" ")[0]:
                    cwd = next((l.strip()[3:] for l in lines[i + 1:i + 6] if l.strip().startswith("cd ")), "")
                    found = f"cd {shlex.quote(cwd)} && {words}" if cwd else words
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
output = sys.argv[2]
out = []
skip = 0
for i, word in enumerate(words):
    if skip:
        skip -= 1
        continue
    if word == "-o":
        skip = 1
        continue
    if word == "-framework" and i + 1 < len(words) and words[i + 1] == "BreakpointJIT":
        skip = 1
        continue
    if word in ("-Xlinker", "-Wl") and i + 2 < len(words) and words[i + 1] in ("-no_adhoc_codesign",):
        out.append(word)
        continue
    out.append(word)
exports = ["_OBJC_CLASS_$_XenithMeloNX", "_OBJC_METACLASS_$_XenithMeloNX", "_XenithMeloNXJITTake",
           "_XenithMeloNXJITCacheSize"]
out += ["-dynamiclib", "-o", output, "-install_name", "@rpath/XenithMeloNX.framework/XenithMeloNX",
        "-Xlinker", "-dead_strip_dylibs"]
for symbol in exports:
    out += ["-Xlinker", "-exported_symbol", "-Xlinker", symbol]
print((cd + " && " if cd else "") + shlex.join(out))
