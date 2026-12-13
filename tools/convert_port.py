#!/usr/bin/env python3
"""Builds a port made with a newer ReXGlue again for the version Xenith uses (0.13.1).

convert_port.py <port folder or its name> [--no-mac] [--jobs N]

All games in Xenith share one runtime, and code translated for another version cannot run on it. This
translates the same executables again, in a copy: local/ports/<port>, with the layout of a port. The
port itself is only read; it needs a finished local/build-ios, and local/build-mac for the Mac test.
tools/prepare.py and mac-app/build.sh take the copy instead of the port when there is one.

Run it again after every change to the port. Only what changed is compiled.
"""

import argparse
import os
import re
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PORTS = ROOT.parent
COPIES = ROOT / "local" / "ports"
SDK = "0.13.1"

# What staging wrote into the port's local folder, and the icon. The rest there is builds, logs and signing files.
STAGED_FOLDERS = ("input", "src", "templates", "AppIcon.xcassets")
STAGED_FILES = ("*.toml", "CMakeLists.txt", "*.cmake")
# Taken from the port as they are.
SHARED = ("disc", "shader-store")

# By default both versions compute 2^x without a limit: below -127 the result wraps around to a huge
# number, and a sound muffled to nothing plays at full volume (found on GTA V). "exact" has no such fault.
EXACT_POWER = 'vexptefp = "exact"\n'


def sdk_version(port: Path) -> str:
    """The ReXGlue version in the port's manifest."""
    for manifest in sorted(port.glob("*manifest.toml")):
        found = re.search(r'^sdk_version\s*=\s*"([^"]+)"', manifest.read_text(encoding="utf-8"), re.M)
        if found:
            return found[1]
    return SDK  # the first port has its manifest elsewhere


def port_sources(port: Path) -> list[Path]:
    """Every file the copy is made from, relative to the port."""
    files = [f for f in port.rglob("*") if f.is_file() and f.relative_to(port).parts[0] not in ("local", ".git")]
    for folder in STAGED_FOLDERS:
        files += [f for f in (port / "local" / folder).rglob("*") if f.is_file()]
    for pattern in STAGED_FILES:
        files += (port / "local").glob(pattern)
    return sorted(f.relative_to(port) for f in files if "__pycache__" not in f.parts and f.name != ".DS_Store")


def usable(game_port: Path) -> Path:
    """The folder Xenith takes a game from: the port, or its copy when it was made for another version."""
    version = sdk_version(game_port)
    if version == SDK:
        return game_port
    copy, command = COPIES / game_port.name, f"run tools/convert_port.py {game_port.name}"
    done = copy / "local" / "converted"
    if not done.exists():
        raise SystemExit(f"{game_port.name}: made with ReXGlue {version}, Xenith uses {SDK}: {command}")
    changed = [f for f in port_sources(game_port) if (game_port / f).stat().st_mtime > done.stat().st_mtime]
    if changed:
        raise SystemExit(f"{game_port.name}: {changed[0]} is newer than its copy for Xenith: {command}")
    return copy


def update(port: Path, copy: Path, version: str) -> None:
    wanted = set(port_sources(port))
    for relative in wanted:
        source, target = port / relative, copy / relative
        data = source.read_bytes()
        if b"\0" not in data[:4096] and relative.parts[:2] != ("local", "input"):
            data = data.replace(version.encode(), SDK.encode())
        if not target.exists() or target.read_bytes() != data:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            shutil.copymode(source, target)
    for old in port_sources(copy) if copy.exists() else []:
        if old not in wanted:
            (copy / old).unlink()
    links = {"rexglue-sdk": ROOT / "local/rexglue-sdk", "rexglue-source": ROOT / "local/rexglue-source",
             "xenios-gpu": ROOT / "local/xenios-gpu", **{name: port / "local" / name for name in SHARED}}
    for name, target in links.items():
        link = copy / "local" / name
        if target.exists() and not link.exists():  # or a link to something that has moved
            link.unlink(missing_ok=True)
            link.symlink_to(os.path.relpath(target.resolve(), link.parent.resolve()))


def run(command: list, log: Path, folder: Path, what: str) -> str:
    with open(log, "w", encoding="utf-8") as out:
        done = subprocess.run(list(map(str, command)), cwd=folder, stdout=out, stderr=subprocess.STDOUT)
    text = log.read_text(encoding="utf-8", errors="replace")
    if done.returncode:
        lines = [line for line in text.splitlines() if re.search(r"error: |FAILED|Unresolved", line)] or text.splitlines()
        raise SystemExit(f"{what} failed, see {log}\n" + "\n".join(lines[-12:]))
    return text


def translate(copy: Path) -> None:
    local = copy / "local"
    manifests = [m for m in sorted(local.glob("*manifest.toml")) if "[entrypoint]" in m.read_text(encoding="utf-8")]
    for manifest in manifests:
        settings = manifest.read_text(encoding="utf-8")
        if "vexptefp" not in settings:
            table = "[vector_math]\n"
            manifest.write_text(settings.replace(table, table + EXACT_POWER) if table in settings
                                else f"{settings.rstrip()}\n\n{table}{EXACT_POWER}", encoding="utf-8")
        text = run(["./rexglue-sdk/bin/rexglue", "codegen", manifest.name],
                   local / f"codegen-{manifest.stem}.log", local, f"translating {manifest.name}")
        for line in text.splitlines():
            if "unknown key" in line or "Unresolved" in line:
                print("  " + line.strip())
    if (copy / "fix_generated.py").exists():
        run(["python3", "fix_generated.py"], local / "fix_generated.log", copy, "fix_generated.py")
    print(f"  translated {len(manifests)} manifest(s)")


def build(port: Path, copy: Path, name: str, version: str, jobs: int) -> None:
    """Configures the copy with the port's own settings and builds it."""
    cache = port / "local" / name / "CMakeCache.txt"
    if not cache.exists():
        raise SystemExit(f"{port.name}: build it first (local/{name})")
    here = lambda text: text.replace(str(port), str(copy)).replace(version, SDK)
    settings, source = [], None
    for key, kind, value in re.findall(r"^([\w.-]+):(\w+)=(.*)$", cache.read_text(encoding="utf-8"), re.M):
        if key == "CMAKE_HOME_DIRECTORY":
            source = here(value)
        elif kind not in ("INTERNAL", "STATIC") and key != "SDL3_DIR" and (
                str(port) in value or re.match(r"CMAKE_(BUILD_TYPE|SYSTEM_NAME|OSX_\w+)$|REXGLUE_", key)):
            settings.append(f"-D{key}={here(value)}")
    local = copy / "local"
    run(["cmake", "-S", source, "-B", local / name, "-G", "Ninja", *settings], local / f"{name}-configure.log", copy,
        f"configuring {name}")
    run(["nice", "cmake", "--build", local / name, "--parallel", jobs], local / f"{name}.log", copy, f"building {name}")
    print(f"  built {local.relative_to(ROOT)}/{name}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("port")
    parser.add_argument("--no-mac", action="store_true", help="only what the iOS app needs")
    parser.add_argument("--jobs", type=int, default=6)
    args = parser.parse_args()
    port = next((p for p in (PORTS / args.port, Path(args.port)) if p.is_dir()), None)
    if not port:
        parser.exit(1, f"There is no port {args.port}\n")
    port = port.resolve()
    version = sdk_version(port)
    if version == SDK:
        print(f"{port.name}: made with ReXGlue {SDK} already, nothing to do")
        return
    copy = COPIES / port.name
    done = copy / "local" / "converted"
    print(f"{port.name}: ReXGlue {version} to {SDK}, in {copy.relative_to(ROOT)}")
    (copy / "local").mkdir(parents=True, exist_ok=True)
    done.unlink(missing_ok=True)
    update(port, copy, version)
    translate(copy)
    build(port, copy, "build-ios", version, args.jobs)
    if not args.no_mac:
        build(port, copy, "build-mac", version, args.jobs)
    done.write_text(f"{version} to {SDK}\n", encoding="utf-8")


if __name__ == "__main__":
    main()
