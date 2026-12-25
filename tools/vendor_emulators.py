#!/usr/bin/env python3
"""Copies the emulators' source into this repository, so that Xenith builds without fetching them.

    usage: vendor_emulators.py [xbox360|ps2|wiiu|wii|psp|switch ...] [--xbox360 <X360iOS checkout>] [--ps2 <ARMSX2 checkout>]
                               [--wiiu <EspressU checkout>] [--wii <DolphiniOS checkout>] [--psp <PPSSPP checkout>]
                               [--switch <MeloNX checkout>]

Takes each checkout's files as git sees them (tracked files as they are on disk, and new files git does not
ignore), leaves out the folders its iOS build does not read (other platforms, desktop apps, tests), and writes
them to emulators/<console>/<name>, replacing what was there. Libraries a checkout keeps as git submodules are
fetched at the commits it names (into local/vendor-cache) and copied in with it, unless its build fetches them
itself. UPSTREAM.txt in each copy says where it came from:
the repository, the commit, and the files that differ from that commit. emulators/<console>/stage.py then makes
Xenith's changes in a copy under local/, so the copies here stay as the emulators' authors wrote them.
"""

from __future__ import annotations

import argparse
import datetime
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

EMULATORS = {
    "xbox360": {
        "name": "X360iOS",
        "default": ROOT.parent.parent / "x360ios",
        "url": "https://github.com/ibuhs/XeniOS",
        # Neither the iOS build nor the Mac build of its host shader compiler reads these. (That Mac build configures
        # the whole desktop emulator, wxWidgets and MoltenVK included, so the rest stays.)
        "leave_out": [
            "android",
            "third_party/FidelityFX-CAS",     # Direct3D and Vulkan samples, named by no build file
            "third_party/cpplint",
            # JavaScript no build reads; the old packages these name made up all of GitHub's security warnings
            "third_party/SPIRV-Tools/tools/sva",
            "third_party/wxWidgets/3rdparty/pcre/deps/sljit/docs/website",
        ],
        # Its libraries were folded in from submodules, whose own .gitignore files hid some of their files from the
        # commit (wxWidgets' pcre2_chartables.c, SDL's CMake configs); its build needs them, so they are taken from
        # the checkout.
        "ignored_too": ["third_party/"],
        # What its build fetched once (compatibility lists, game patches, controller mappings), next to the copy.
        "data": ("build/data_repos", "data_repos"),
    },
    "ps2": {
        "name": "ARMSX2",
        "default": ROOT.parent.parent.parent / "ARMSX2",
        "url": "https://github.com/ARMSX2/ARMSX2",
        "leave_out": [
            "pcsx2-qt",                       # the desktop app
            "tests",
            "platforms/android",              # but for the libraries the iOS build shares with it (keep below)
            "platforms/ios/3rdparty/devconnection",  # ARMSX2's own JIT helper binaries; Xenith's is used
            "3rdparty/zydis",                 # x86
            "3rdparty/xbyak",
            "3rdparty/winwil",                # Windows
            "3rdparty/winpixeventruntime",
            "3rdparty/d3d12memalloc",
            "3rdparty/glad",
            "3rdparty/googletest",
        ],
        "keep": [
            "platforms/android/app/src/main/cpp/3rdparty",
            "platforms/android/app/src/main/res/raw",
        ],
    },
    "wiiu": {
        "name": "EspressU",
        "default": ROOT.parent.parent.parent / "EspressU-Emu",
        "url": "https://github.com/Amar-D3V/EspressU-Emu",
        "leave_out": [
            "dependencies/astc-encoder/Test",  # test images; the core compiles only its Source folder
            "dependencies/xbyak_aarch64/test2",
        ],
        # Its libraries are submodules: copied in at their commits, but for vcpkg, which build.sh fetches (a whole
        # clone, as EspressU's CMake reads its history), and which fetches the other libraries' sources.
        "submodules": {"fetched_by_build": ["dependencies/vcpkg"]},
    },
    "wii": {
        "name": "DolphiniOS",
        "default": ROOT.parent.parent.parent / "dolphin-ios-revamped",
        "url": "https://github.com/bward-dev1/dolphin-ios-revamped",
        "leave_out": [
            "Source/Android",                 # the Android app
            "Source/DSPSpy",                  # a homebrew tool for the consoles
            "Source/UnitTests",
            "Source/VSProps",                 # Windows
            "Source/dolphin-emu.sln",
            "Flatpak",
            "Installer",
            "Externals/WIL",                  # Windows
            "Externals/MoltenVK",             # the desktop MoltenVK build; the iOS build uses MoltenVK-iOS
            "Externals/minizip-ng/minizip-ng/test",  # its tests, with a test certificate; Dolphin builds the library
                                                     # from its own CMakeLists.txt
        ],
        # Its libraries are submodules, copied in at their commits; these four the iOS build never reads: Qt for the
        # desktop app, FFmpeg for Windows, Google Test, and Android's Adreno driver loader.
        "submodules": {"fetched_by_build": [], "not_used": ["Externals/Qt", "Externals/FFmpeg-bin", "Externals/gtest",
                                                            "Externals/libadrenotools"]},
    },
    "psp": {
        "name": "PPSSPP",
        "default": ROOT.parent.parent.parent / "ppsspp",
        "url": "https://github.com/hrydgard/ppsspp",
        # Its shared code includes headers of the Android, Windows and UWP apps on every platform, so those stay.
        "leave_out": [
            "Qt",                             # the Qt desktop app
            "UWP/PPSSPP_UWP_TemporaryKey.pfx",  # the Windows Store app's test signing key
        ],
        # Its libraries are submodules, copied in at their commits; these its iOS build never reads: the PSP and
        # frame tests, the libretro core's library, Android's Adreno driver loader and audio, Discord's desktop library
        # and the macOS SDL. (OpenXR stays: its headers are read on every platform.)
        "submodules": {"fetched_by_build": [], "not_used": ["pspautotests", "frametests", "libretro/libretro-common",
                                                            "ext/libadrenotools", "ext/oboe",
                                                            "ext/discord-rpc", "SDL/macOS"]},
    },
    "switch": {
        "name": "MeloNX",
        "default": ROOT.parent.parent.parent / "MeloNX",
        "url": "https://starforgejo.dev/projects/MeloNX",
        # The iOS app (src/MeloNX) links one library made from the C# projects (src/Ryujinx.Library). Left out: Ryujinx's
        # desktop app, the tests, the desktop packaging and the forge's workflows.
        "leave_out": [
            "src/Ryujinx",                    # the Avalonia desktop app
            "src/Ryujinx.Tests",
            "src/Ryujinx.Tests.Memory",
            "src/Ryujinx.Tests.Unicorn",
            "distribution/linux",
            "distribution/windows",
            "distribution/macos",
            ".forgejo",
            "build",                          # a local build's output
        ],
        "keep": ["src/Ryujinx/Ryujinx.ico"],    # every C# project's icon
        "submodules": {"fetched_by_build": [], "not_used": []},
    },
}


def git(checkout: Path, *args: str) -> str:
    return subprocess.run(["git", "-C", str(checkout), *args], check=True, capture_output=True, text=True).stdout


# CMake's output from a build once made inside a source folder (and committed by mistake): it holds the paths of
# the machine that made it.
def build_leftover(path: str) -> bool:
    parts = path.split("/")
    return "CMakeFiles" in parts or parts[-1] in ("CMakeCache.txt", "cmake_install.cmake", "CPackConfig.cmake",
                                                  "CPackSourceConfig.cmake") or \
        path in ("third_party/snappy/Makefile", "third_party/zlib-ng/Makefile")


def junk(path: str) -> bool:
    parts = path.split("/")
    # Xcode's per-user window state names the user who saved it.
    return "__pycache__" in parts or "xcuserdata" in parts or parts[-1] == ".DS_Store" or path.endswith(".pyc")


def under(path: str, folders: list[str]) -> bool:
    return any(path == folder or path.startswith(folder + "/") for folder in folders)


# The checkout's submodules as (path, url, commit), from its index and .gitmodules.
def submodules(checkout: Path) -> list[tuple[str, str, str]]:
    found = []
    # .gitmodules names each submodule, and the name need not be its path.
    names = {}
    if (checkout / ".gitmodules").is_file():
        for line in git(checkout, "config", "-f", ".gitmodules", "--get-regexp", r"^submodule\..*\.path$").splitlines():
            key, path = line.split(" ", 1)
            names[path] = key[len("submodule."):-len(".path")]
    for line in git(checkout, "ls-files", "-s").splitlines():
        mode, commit, _, path = line.split(None, 3)
        if mode == "160000":
            url = git(checkout, "config", "-f", ".gitmodules", f"submodule.{names.get(path, path)}.url").strip()
            found.append((path, url, commit))
    return found


# A submodule at its commit, in local/vendor-cache (fetched once): the folder and its tracked files.
def fetch_submodule(console: str, path: str, url: str, commit: str) -> tuple[Path, list[str]]:
    clone = ROOT / "local" / "vendor-cache" / console / path.replace("/", "_")
    if not (clone / ".git").exists():
        clone.mkdir(parents=True, exist_ok=True)
        git(clone, "init", "-q")
        git(clone, "remote", "add", "origin", url)
    head = subprocess.run(["git", "-C", str(clone), "rev-parse", "-q", "--verify", "HEAD"],
                          capture_output=True, text=True).stdout.strip()
    if head != commit:
        git(clone, "fetch", "-q", "--depth", "1", "origin", commit)
        git(clone, "checkout", "-q", "FETCH_HEAD")
    return clone, [f for f in git(clone, "ls-files", "-z").split("\0") if f]


def vendor(console: str, checkout: Path) -> None:
    spec = EMULATORS[console]
    checkout = checkout.resolve()
    if not (checkout / ".git").exists():
        sys.exit(f"vendor_emulators.py: {checkout} is not a git checkout")
    out = ROOT / "emulators" / console / spec["name"]
    files = git(checkout, "ls-files", "-z", "--cached", "--others", "--exclude-standard").split("\0")
    # Files of submodules: (path in the copy, where it is read from).
    from_submodules: dict[str, Path] = {}
    taken_submodules = []
    if "submodules" in spec:
        for path, url, commit in submodules(checkout):
            if path in spec["submodules"]["fetched_by_build"] or path in spec["submodules"].get("not_used", []):
                continue
            # With the submodules it has itself (cubeb's sanitizers-cmake, for one).
            pending = [(path, url, commit)]
            while pending:
                path, url, commit = pending.pop(0)
                clone, tracked = fetch_submodule(console, path, url, commit)
                for f in tracked:
                    from_submodules[f"{path}/{f}"] = clone / f
                taken_submodules.append(f"  {path}: {url} at {commit}")
                pending += [(f"{path}/{inner}", inner_url, inner_commit)
                            for inner, inner_url, inner_commit in submodules(clone)]
    if spec.get("ignored_too"):
        ignored = git(checkout, "ls-files", "-z", "--others", "--ignored", "--exclude-standard").split("\0")
        files += [f for f in ignored if f.startswith(tuple(spec["ignored_too"])) and not junk(f)]
    files += list(from_submodules)
    chosen = sorted({f for f in files if f and not build_leftover(f) and not junk(f) and
                     (not under(f, spec["leave_out"]) or under(f, spec.get("keep", [])))})

    if out.exists():
        shutil.rmtree(out)
    size = 0
    for name in chosen:
        source = from_submodules.get(name, checkout / name)
        target = out / name
        if source.is_symlink():  # as a link, as git keeps it
            target.parent.mkdir(parents=True, exist_ok=True)
            target.symlink_to(source.readlink())
            continue
        if not source.is_file():
            continue  # a file deleted but not committed
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)
        size += target.stat().st_size

    if "data" in spec:
        data_from, data_to = spec["data"]
        if (checkout / data_from).is_dir():
            data = ROOT / "emulators" / console / data_to
            if data.exists():
                shutil.rmtree(data)
            shutil.copytree(checkout / data_from, data, ignore=shutil.ignore_patterns(".git", ".DS_Store"))

    commit = git(checkout, "rev-parse", "HEAD").strip()
    changed = [line for line in git(checkout, "status", "--porcelain").splitlines()
               if not under(line[3:].rstrip("/"), spec["leave_out"]) or under(line[3:].rstrip("/"), spec.get("keep", []))]
    if spec.get("ignored_too"):
        notes = ["", "Also taken from the checkout, though its .gitignore files hide them: files under "
                 + ", ".join(spec["ignored_too"]) + " (see vendor_emulators.py)."]
    else:
        notes = []
    lines = [
        f"{spec['name']}: {spec['url']}",
        f"Commit: {commit}",
        f"Describe: {git(checkout, 'describe', '--always', '--tags').strip()}",
        f"Copied: {datetime.date.today().isoformat()}, by tools/vendor_emulators.py",
        "",
        "Left out (not read by the iOS build): " + ", ".join(spec["leave_out"]),
    ]
    if spec.get("keep"):
        lines.append("Kept from those: " + ", ".join(spec["keep"]))
    lines += notes
    if taken_submodules:
        lines += ["", "Its submodules, copied in at these commits:"] + taken_submodules
        if spec["submodules"]["fetched_by_build"]:
            lines.append("Fetched by its build instead: " + ", ".join(spec["submodules"]["fetched_by_build"]))
        if spec["submodules"].get("not_used"):
            lines.append("Not copied, as its iOS build does not read them: " + ", ".join(spec["submodules"]["not_used"]))
    if changed:
        lines += ["", "Differs from that commit (M changed, ?? new):"] + [f"  {line}" for line in changed]
    (out / "UPSTREAM.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"{spec['name']}: {len(chosen)} files, {size / 1e6:.0f} MB in {out.relative_to(ROOT)}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("consoles", nargs="*", help=", ".join(EMULATORS) + " (default: all)")
    for console, spec in EMULATORS.items():
        parser.add_argument(f"--{console}", type=Path, default=spec["default"], help=f"{spec['name']} checkout")
    args = parser.parse_args()
    for console in args.consoles or EMULATORS:
        if console not in EMULATORS:
            sys.exit(f"vendor_emulators.py: no emulator {console}")
        vendor(console, getattr(args, console))


if __name__ == "__main__":
    main()
