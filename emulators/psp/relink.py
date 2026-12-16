#!/usr/bin/env python3
"""Turns the command that links PPSSPP's iOS app into one that links Xenith's PSP part.

  relink.py <ninja's link command> <output>      prints the new command

The part is the same objects and libraries (the glue, ios/XenithPSP.mm, is one of them: stage.py adds it to PPSSPP's
build) as one dynamic library that exports only the glue's class. Everything else stays hidden, so PPSSPP's code (its
zlib, its ffmpeg, its unused main) cannot meet Xenith's, the games' or the other emulators'."""
import shlex
import sys
from pathlib import Path

if len(sys.argv) != 3:
    sys.exit(__doc__)
command = Path(sys.argv[1]).read_text().strip()
# ninja's command: ": && <link> && cd <build> && <copy the assets> && ...": only the link.
link = command.removeprefix(": && ").split(" && ")[0]
words = shlex.split(link)
output = sys.argv[2]
out = []
skip = False
for word in words:
    if skip:
        skip = False
        continue
    if word == "-o":
        skip = True
        continue
    out.append(word)
if not any(word.endswith("XenithPSP.mm.o") for word in out):
    sys.exit("relink.py: the link command has no XenithPSP.mm.o (was the source staged?)")
out += ["-dynamiclib", "-o", output,
        "-install_name", "@rpath/XenithPSP.framework/XenithPSP",
        "-Xlinker", "-exported_symbol", "-Xlinker", "_OBJC_CLASS_$_XenithPSP",
        "-Xlinker", "-exported_symbol", "-Xlinker", "_OBJC_METACLASS_$_XenithPSP",
        "-Xlinker", "-dead_strip_dylibs"]
print(shlex.join(out))
