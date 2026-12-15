#!/usr/bin/env python3
"""Turns the command that links DolphiniOS's app into one that links Xenith's GameCube and Wii part.

  relink.py --find <xcodebuild log> <saved command>     keeps the link command the log shows, if it shows one
  relink.py <saved command> <glue object> <output> <core's link command> <core's build folder>
                                                        prints the new command

The part is the same objects and libraries, Dolphin's core (which DolphiniOS's app loads as a library of its own) and
the glue, as one dynamic library that exports only the glue's
class. Everything else stays hidden, so DolphiniOS's code (its fmt, its SDL, its main()) cannot meet Xenith's, the
games' or the other emulators'."""
import shlex
import sys
from pathlib import Path

if len(sys.argv) == 4 and sys.argv[1] == "--find":
    lines = Path(sys.argv[2]).read_text(errors="replace").splitlines()
    found = None
    for i, line in enumerate(lines):
        if line.startswith("Ld ") and "/DolphiniOS.app/DolphiniOS " in line:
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

if len(sys.argv) != 6:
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
    if word.endswith("/libdolphin.dylib"):
        continue  # the core: linked in from its pieces below
    out.append(word)

# The core's pieces, from the command that links its own library (ninja's, run in its build folder): its objects, and
# its static libraries loaded whole, as that library loads them (-all_load), with the frameworks and libraries they use.
core_dir = Path(sys.argv[5])
core = shlex.split(Path(sys.argv[4]).read_text().strip().removeprefix(": && ").removesuffix(" && :"))
taken = set()
at = 0
while at < len(core):
    word = core[at]
    if word in ("-framework",):
        out += [word, core[at + 1]]
        at += 2
        continue
    if word.startswith("-l"):
        out.append(word)
    elif word.endswith(".o") and not word.startswith("-"):
        out.append(str(core_dir / word))
    elif word.endswith(".a") and not word.startswith("-") and word not in taken:
        taken.add(word)
        out += ["-Xlinker", "-force_load", "-Xlinker", str(core_dir / word)]
    at += 1

out += [glue, "-dynamiclib", "-o", output,
        "-install_name", "@rpath/XenithWii.framework/XenithWii",
        "-Xlinker", "-exported_symbol", "-Xlinker", "_OBJC_CLASS_$_XenithWii",
        "-Xlinker", "-exported_symbol", "-Xlinker", "_OBJC_METACLASS_$_XenithWii",
        "-Xlinker", "-dead_strip_dylibs"]
print((cd + " && " if cd else "") + shlex.join(out))
