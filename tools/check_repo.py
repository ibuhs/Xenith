#!/usr/bin/env python3
"""Checks the files git knows for things that must not be published: game files, builds, signing details
and personal paths. Also checks games.json, the README's list of games and the Python scripts. Run it before every push.

With names after it, it looks at those files instead.
"""

import json
import re
import subprocess
import sys
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

KINDS = {
    "a game file": {".iso", ".xiso", ".xex", ".xexp", ".pak", ".xsh", ".xpso", ".7z", ".rar", ".zip",
                    ".nsp", ".nsz", ".xci", ".xcz", ".nup", ".nca", ".nso"},
    "a build": {".ipa", ".dylib", ".a", ".o", ".pyc"},
    "a signing file": {".mobileprovision", ".p12", ".pfx", ".key", ".pem", ".cer"},
    "a console's key file": {".keys"},
}
STARTS = {
    b"XEX2": "an Xbox 360 program", b"CON ": "an Xbox 360 package", b"LIVE": "an Xbox 360 package",
    b"PIRS": "an Xbox 360 package", b"NSO0": "a Switch program", b"PFS0": "a Switch package", b"\xcf\xfa\xed\xfe": "a compiled program",
    b"\xca\xfe\xba\xbe": "a compiled program", b"!<arch>\n": "a compiled library",
    b"PK\x03\x04": "an archive", b"7z\xbc\xaf": "an archive",
}
TEXTS = {
    "a personal path": rb"/(?:Users|home)/(?!\.\.\.)[A-Za-z0-9._-]+/",
    "a console's keys": rb"(?m)^(?:header_key|(?:master_key|titlekek|key_area_key_\w+)_[0-9a-f]{2})\s*=\s*[0-9a-fA-F]{32}",
    "a private key": rb"-----BEGIN [A-Z ]*PRIVATE KEY-----",
    "a GitHub token": rb"\b(?:gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{50,})",
    "a device identifier": rb"\b[0-9A-F]{8}-[0-9A-F]{16}\b",
    "a development team": rb"(?:DEVELOPMENT_TEAM|team-identifier)\W+(?:string\W+)?[A-Z0-9]{10}\b",
}
LARGEST = 2 << 20
# Larger for a reason: the engine patch holds NX 18's shader translator, a finished program in its repository, built again
LARGE = {"switch/nx18/patches/0001-games-inside-xenith.patch"}

# The emulators' source, copied as its authors publish it (tools/vendor_emulators.py): prebuilt libraries, test keys,
# large data and Python 2 scripts are theirs. Checked only for what would be ours: this machine's home folder, tokens
# and signing files.
COPIED = ("emulators/xbox360/X360iOS/", "emulators/xbox360/data_repos/", "emulators/ps2/ARMSX2/",
          "emulators/wiiu/EspressU/", "emulators/wii/DolphiniOS/", "emulators/psp/PPSSPP/",
          "emulators/vita/Hinoki/",
          "emulators/switch/MeloNX/")
# On GitHub's runners the home folder is /home/runner, which the copied projects' own CI files and test data name:
# not a personal path, so the check has nothing to look for there.
HOME = None if os.environ.get("GITHUB_ACTIONS") == "true" else str(Path.home()).encode() + b"/"


def copied_problems(path: Path) -> list[str]:
    found = ["is a signing file"] if path.suffix.lower() in {".mobileprovision", ".p12", ".pfx"} else []
    if path.is_symlink():
        return found
    data = path.read_bytes()
    if HOME and HOME in data:
        found.append("contains this machine's home folder")
    if re.search(TEXTS["a GitHub token"], data):
        found.append("contains a GitHub token")
    return found


def problems(path: Path, name: str) -> list[str]:
    if name.startswith(COPIED):
        return copied_problems(path)
    found = [f"is {what}" for what, endings in KINDS.items() if path.suffix.lower() in endings]
    if name.startswith(("local/", "switch/ports/local")):
        found.append("is in local/, which stays private")
    if path.is_symlink():
        return found + ["is a link"]
    data = path.read_bytes()
    if len(data) > LARGEST and path.as_posix() not in LARGE and not any(path.as_posix().endswith("/" + n) for n in LARGE):
        found.append(f"is larger than {LARGEST >> 20} MB")
    found += [f"starts like {what}" for start, what in STARTS.items() if data.startswith(start)]
    for what, pattern in TEXTS.items():
        if match := re.search(pattern, data):
            line = data.count(b"\n", 0, match.start()) + 1
            found.append(f"contains {what} in line {line}")
    if path.suffix == ".py":
        try:
            compile(data, name, "exec")
        except SyntaxError as error:
            found.append(f"is not valid Python: {error}")
    return found


def catalog() -> list[str]:
    try:
        games = json.loads((ROOT / "games.json").read_text(encoding="utf-8"))
    except ValueError as error:
        return [f"is not valid JSON: {error}"]
    found, seen = [], set()
    for game in games:
        name = game.get("id", "an entry without an id")
        needed = {"id", "title", "genre", "artFocus"} | (set() if "app" in game else {"program", "year", "image", "playDisc"})
        if missing := needed - game.keys():
            found.append(f"{name} lacks {', '.join(sorted(missing))}")
        if name in seen:
            found.append(f"{name} is there twice")
        if not re.fullmatch(r"[a-z0-9-]+", name):
            found.append(f"{name} may only have small letters, digits and hyphens")
        seen.add(name)
    return found


def listed_in_readme() -> list[str]:
    """The README names every game and says how many there are."""
    titles = [game["title"] for game in json.loads((ROOT / "games.json").read_text(encoding="utf-8")) if "app" not in game]
    text = (ROOT / "README.md").read_text(encoding="utf-8")
    table = text.partition("\n## Games\n")[2].partition("\n## ")[0]
    names = {re.sub(r"\[([^]]*)\]\([^)]*\)", r"\1", cell).strip()
             for row in re.findall(r"^\| \*\*.*\*\* \| (.*) \|$", table, re.M) for cell in row.split(" · ")}
    found = [f"does not list {title} under Games" for title in titles if title not in names]
    found += [f"lists {name}, which is not in games.json" for name in sorted(names - set(titles))]
    for before, after in (("**Native Xbox 360 ports.** ", " games, nearly all from my [native iOS ports]"), ("badge/native%20Xbox%20360%20ports-", "-"), ("app with all ", " ports"),
                          ("need all ", " ports")):
        if f"{before}{len(titles)}{after}" not in text:
            found.append(f"should say '{before}{len(titles)}{after}'")
    return found


def main() -> int:
    names = sys.argv[1:] or subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, check=True, capture_output=True,
                                           text=True).stdout.split("\0")[:-1]
    found = [(name, problem) for name in names if (ROOT / name).exists() or (ROOT / name).is_symlink()
             for problem in problems(ROOT / name, name)]
    broken = catalog()
    found += [("games.json", problem) for problem in broken]
    if not broken:
        found += [("README.md", problem) for problem in listed_in_readme()]
    for name, problem in found:
        print(f"{name}: {problem}")
    print(f"{len(names)} files checked, {len(found)} problems")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
