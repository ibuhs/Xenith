#!/usr/bin/env python3
"""Turns the command that links EspressU's app into one that links Xenith's Wii U part.

  relink.py --find <xcodebuild log> <saved command>     keeps the link command the log shows, if it shows one
  relink.py <saved command> <glue object> <output>      prints the new command

The part is the same objects and libraries plus the glue, as a dynamic library that exports only the glue's
class. Everything else stays hidden, so EspressU's code (its SwiftUI app and main()) cannot meet Xenith's, the
games' or the other emulators'."""
import shlex
import sys
from pathlib import Path

if len(sys.argv) == 4 and sys.argv[1] == "--find":
    lines = Path(sys.argv[2]).read_text(errors="replace").splitlines()
    found = None
    for i, line in enumerate(lines):
        if line.startswith("Ld ") and "/EspressU.app/EspressU " in line:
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

if len(sys.argv) != 4:
    sys.exit(__doc__)
command = Path(sys.argv[1]).read_text().strip()
cd, _, link = command.rpartition(" && ")
words = shlex.split(link)
glue, output = sys.argv[2], sys.argv[3]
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
# EspressU's app has no C++ of its own (its core is Cemu.framework); the glue has.
out += [glue, "-lc++", "-dynamiclib", "-o", output,
        "-install_name", "@rpath/XenithWiiU.framework/XenithWiiU",
        "-Xlinker", "-exported_symbol", "-Xlinker", "_OBJC_CLASS_$_XenithWiiU",
        "-Xlinker", "-exported_symbol", "-Xlinker", "_OBJC_METACLASS_$_XenithWiiU",
        "-Xlinker", "-dead_strip_dylibs"]
print((cd + " && " if cd else "") + shlex.join(out))
