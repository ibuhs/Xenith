#!/usr/bin/env python3
"""Turns the command that links X360iOS's program into one that links Xenith's Xbox 360 part.

  relink.py "<link command>" <glue object> <output>      prints the new command

The part is the same objects and libraries without main(), plus the glue, as a dynamic library that exports
only the glue's class. Everything else stays hidden, so X360iOS's code cannot meet a game's or Xenith's own,
which share many names with it (both come from Xenia)."""
import shlex
import sys

if len(sys.argv) != 4:
    sys.exit(__doc__)
# The recorded command is the linker's call followed by X360iOS's copy steps, joined by "&&".
calls = [shlex.split(part) for part in sys.argv[1].split(" && ")]
calls = [c for c in calls if c and c[0].endswith("c++") and "-o" in c]
if len(calls) != 1:
    sys.exit("relink.py: no single linker call in the command")
words = calls[0]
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
    if word.endswith("windowed_app_main_ios.mm.o"):  # X360iOS's main(); Xenith has its own
        continue
    out.append(word)
if not any(w.endswith("windowed_app_main_ios.mm.o") for w in words):
    sys.exit("relink.py: the link command has no windowed_app_main_ios.mm.o; X360iOS's main() moved")
out += [glue, "-dynamiclib", "-o", output,
        "-install_name", "@rpath/XenithXbox360.framework/XenithXbox360",
        "-Wl,-exported_symbol,_OBJC_CLASS_$_XenithXbox360",
        "-Wl,-exported_symbol,_OBJC_METACLASS_$_XenithXbox360",
        "-Wl,-dead_strip_dylibs"]
print(shlex.join(out))
