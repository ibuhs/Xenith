#!/usr/bin/env python3
"""The achievements of every native game, from the executables in the ports' local folders, into local/achievements/<id>.
They are the games' own texts and pictures: for a build with the games in it only, never for the repository."""
import concurrent.futures, glob, json, os, pathlib, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT, WORK = ROOT / "local/achievements", ROOT / "local/achievements-tool"
SOURCES = ROOT / "local/rexglue-source/thirdparty/libmspack/libmspack/mspack"


def main() -> int:
    WORK.mkdir(parents=True, exist_ok=True)
    tool = WORK / "extract"
    subprocess.run(["clang", "-O2", "-w", "-I", str(SOURCES), "-c", str(SOURCES / "lzxd.c"), "-o", str(WORK / "lzxd.o")], check=True)
    subprocess.run(["clang++", "-std=c++20", "-O2", "-I", str(SOURCES), str(ROOT / "tools/achievements/extract.cpp"),
                    str(WORK / "lzxd.o"), "-o", str(tool)], check=True)
    ports = [ROOT.parent, *map(pathlib.Path, filter(None, os.environ.get("XENITH_PORTS_DIRS", "").split(":")))]
    games = [g for g in json.loads((ROOT / "games.json").read_text()) if "app" not in g]

    def one(game):
        files = []
        for folder in ports:
            for place in ("local/input", "local/gamedir", "local/disc", "local"):
                files += [f for f in glob.glob(f"{folder}/{game.get('port', game['id'])}/{place}/*.[xX][eE][xX]") if "/._" not in f]
        done = subprocess.run([str(tool), str(OUT / game["id"]), *dict.fromkeys(files)], capture_output=True, text=True)
        return game["id"], done.stdout.strip() if done.returncode == 0 else "NONE"

    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        found = dict(pool.map(one, games))
    print(" ".join(f"{name}={count}" for name, count in found.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
