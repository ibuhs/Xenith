#!/usr/bin/env python3
"""Starts every game on the Mac the way the app does, twice in one process with another game in between.

autotest.py [--redo] [--keep] [<id> ...]        default: every game not yet tested

For each game: finds its discs (the port's own copy, a raw image, or an archive that is unpacked to
local/discs and deleted afterwards), imports them with the app's import code, links the port's Mac build
as a library, and runs

    <game> 100 s, <the last good game> 35 s, <game> again 45 s

in one process of mac-app's host, muted and behind other windows. A failed sequence is run again with the
game alone, to see whether the switch is at fault. Results are in local/auto/results.json, pictures and
logs in local/auto/<id>. DISCS names the folder with the owner's discs.
"""

import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path

import disc_art

ROOT = Path(__file__).resolve().parents[1]
PORTS = ROOT.parent
AUTO = ROOT / "local" / "auto"
DATA = AUTO / "Games"
UNPACKED = ROOT / "local" / "discs"
MAC = ROOT / "local" / "mac"
DISCS = Path(os.environ.get("DISCS", Path.home() / "Downloads"))
GAMES = {game["id"]: game for game in json.loads((ROOT / "games.json").read_text())
         if "app" not in game}
FIRST, BETWEEN, AGAIN = 100, 35, 45

# How the files in DISCS are called, per disc, where it is not the title.
NAMES = {
    "assassins-creed-2": ["Assassins Creed 2 GOTY"], "assassins-creed-brotherhood": ["Assassin's Creed Brotherhood"],
    "batman-arkham-city": ["Batman - Arkham City*(Disc 1)"],
    "battlefield-bad-company": ["Battlefield - Bad Company (USA) (En,Fr) (Gold"],
    "battlefield-bad-company-2": ["Battlefield - Bad Company 2"],
    "battlefield-hardline": ["Battlefield Hardline*(Disc 1)", "Battlefield Hardline*(Disc 2)"],
    "fallout-3": ["Fallout 3"], "fifa-19": ["FIFA 19"], "fifa-street": ["FIFA Street (USA"],
    "fifa-street-3": ["FIFA Street 3"], "fight-night-round-3": ["Fight Night Round 3"], "green-lantern": ["Green Lantern"], "gta-iv": ["Grand Theft Auto IV"],
    "harry-potter-half-blood-prince": ["Harry Potter and the Half-Blood"],
    "harry-potter-order-of-the-phoenix": ["Harry Potter and the Order"], "hp-dh1": ["Harry Potter*Part 1"],
    "hp-dh2": ["Harry Potter*Part 2"], "iron-man": ["Iron Man"], "iron-man-2": ["Iron Man 2"],
    "king-kong": ["Peter Jackson's King Kong"], "marvel-ultimate-alliance": ["Marvel - Ultimate Alliance"],
    "marvel-vs-capcom-3": ["Marvel vs. Capcom 3"], "mass-effect-2": ["Mass Effect 2*(Disc 1)"],
    "mass-effect-3": ["Mass Effect 3*(Disc 1)"], "max-payne-3": ["Max Payne 3*(Disc 1)"],
    "mortal-kombat": ["Mortal Kombat - Komplete"], "nfs-most-wanted": ["Need for Speed - Most Wanted"],
    "nfs-rivals": ["Need for Speed - Rivals"], "nfs-the-run": ["Need for Speed - The Run"],
    "prince-of-persia-forgotten-sands": ["Prince of Persia"], "spec-ops-the-line": ["Spec Ops"],
    "spider-man-3": ["Spider-Man 3"], "spider-man-shattered-dimensions": ["Spider-Man - Shattered"],
    "x-men-origins-wolverine": ["X-Men Origins"],
}


def say(text):
    print(time.strftime("%H:%M:%S"), text, flush=True)


def find(pattern):
    """A raw image if there is one, otherwise an archive."""
    downloads = Path.home() / "Downloads"
    found = [p for p in [*DISCS.rglob("*"), *downloads.glob("*")] if p.suffix.lower() in (".iso", ".7z") and not p.name.startswith("._")
             and re.match(re.escape(pattern).replace(r"\*", ".*"), p.name)]
    exact = [p for p in found if p.stem == pattern]
    return min(exact or found, key=lambda p: (p.suffix.lower() != ".iso", len(p.name)), default=None)


def sources(game):
    own = sorted((PORTS / game["id"] / "local" / "disc").glob("*.iso"))
    if own:
        return own + sorted((UNPACKED / "ghosts2").glob("*.iso")) * (game["id"] == "call-of-duty-ghosts")
    files = [find(pattern) for pattern in NAMES.get(game["id"], [game["title"].replace(":", " -")])]
    return [f for f in files if f]


def fetch(game):
    """Unpacks what is packed. Returns the images."""
    images = []
    for file in sources(game):
        if file.suffix.lower() == ".iso":
            images.append(file)
            continue
        target = UNPACKED / game["id"]
        target.mkdir(parents=True, exist_ok=True)
        start = time.time()
        done = subprocess.run(["tar", "-xf", str(file), "-C", str(target)], capture_output=True, text=True)
        say(f"{game['id']}: unpacked {file.name} in {time.time() - start:.0f} s"
            + (f", FAILED {done.stderr[:200]}" if done.returncode else ""))
    target = UNPACKED / game["id"]
    return images + sorted(p for p in target.rglob("*") if p.suffix.lower() == ".iso")


def prepare(game, images):
    """The game's folder as the app would have it. Returns a problem or None."""
    key = game["id"]
    place = DATA / key
    inside = [i for i in images if not str(i).startswith("/Volumes/")]
    outside = [i for i in images if str(i).startswith("/Volumes/")]
    if inside:
        done = subprocess.run([str(ROOT / "local/import_test"), str(ROOT / "local/stage/bundle/games.json"), str(AUTO),
                               *map(str, inside)], capture_output=True, text=True)
        (AUTO / key / "import.txt").write_text(done.stdout + done.stderr)
    place.mkdir(parents=True, exist_ok=True)
    for image in outside:  # as from a linked folder
        link = place / game["image"]
        link.unlink(missing_ok=True)
        link.symlink_to(image)
    if not (place / game["image"]).exists():
        return "disc not imported"
    backdrop = ROOT / "local/stage/bundle/backdrops" / f"{key}.jpg"
    if not backdrop.exists():
        try:
            picture = disc_art.artwork(place / game["image"]).get("nxebg.jpg")
            if picture:
                backdrop.write_bytes(picture)
                say(f"{key}: backdrop taken from the disc")
        except Exception as error:
            say(f"{key}: no backdrop, {error}")
    # What the iOS app installs itself, taken over from the port's own Mac runs.
    for installed in (PORTS / key / "local/mac-run/user").glob("0000000000000000/*"):
        for part in ("00000002", "Headers/00000002"):
            target = place / "user/0000000000000000" / installed.name / part
            if (installed / part).exists() and not target.exists():
                target.parent.mkdir(parents=True, exist_ok=True)
                subprocess.run(["cp", "-cR", str(installed / part), str(target)], check=False)
    for package in game.get("packages", []):
        name = Path(package.get("saveAs", "")).name
        own = next((PORTS / key / "local" / f / name for f in ("mac-run", "disc")
                    if name and (PORTS / key / "local" / f / name).is_file()), None)
        if own and not (place / name).exists():
            subprocess.run(["cp", "-c", str(own), str(place / name)], check=False)
    store = place / "cache/shaders/shareable"
    store.mkdir(parents=True, exist_ok=True)
    for file in (PORTS / key / "local/shader-store").glob("*.x*"):
        subprocess.run(["cp", "-c", str(file), str(store / file.name)], check=False)
    arguments = []
    for source in (ROOT / "local/stage/games" / key / "src").rglob("main.mm"):
        arguments += re.findall(r'"(--(?:runtime|apu|kernel)\.(?!driver|mute|headless)\w+=[^"]+)"', source.read_text())
    (place / "settings.txt").write_text("".join(f"{a}\n" for a in sorted(set(arguments))))
    return None


def build(game):
    done = subprocess.run(["bash", str(ROOT / "mac-app/build.sh"), f"{game['id']}:{game['program']}:{game['id']}"],
                          capture_output=True, text=True)
    return None if done.returncode == 0 else "Mac library: " + (done.stderr.strip() or done.stdout.strip())[-400:]


def run(key, jobs, name):
    """Runs the host. Returns what became of each job."""
    for old in AUTO.glob("Games/*-*.png"):
        old.unlink()
    log = AUTO / key / f"{name}.log"
    limit = sum(seconds for _, seconds in jobs) + 90 * len(jobs)
    with open(log, "w") as out:
        host = subprocess.Popen(["./xenith-mac", str(DATA), *(f"{i}:{s}" for i, s in jobs)], cwd=MAC,
                                stdout=out, stderr=subprocess.STDOUT)
        try:
            code = host.wait(limit)
        except subprocess.TimeoutExpired:
            subprocess.run(["sample", str(host.pid), "2", "-file", str(AUTO / key / f"{name}-hang.txt")], capture_output=True)
            host.kill()
            host.wait()
            code = "hang"
    for picture in AUTO.glob("Games/*-*.png"):
        picture.rename(AUTO / key / f"{name}-{picture.name}")
    parts, text = [], log.read_text(errors="replace")
    position = 0
    for number, (job, seconds) in enumerate(jobs, 1):
        begin = text.find(f"xenith: before {job}:", position)
        end = text.find(f"xenith: after {job}:", max(begin, 0))
        part = text[begin:end if end > 0 else None] if begin >= 0 else ""
        position = end if end > 0 else len(text)
        rates = [float(r) for r in re.findall(r"Metal: ([\d.]+) guest frames per second", part)]
        returned = re.search(rf"xenith: {re.escape(job)} returned (-?\d+)", text[begin:position + 1]) if begin >= 0 else None
        light = [brightness(p) for p in sorted((AUTO / key).glob(f"{name}-{number}-{job}-*.png"), key=shot_second)]
        parts.append({"game": job, "started": begin >= 0, "returned": int(returned.group(1)) if returned else None,
                      "rates": rates, "pictures": light,
                      "memory": re.findall(r"xenith: (before|running|after) \S+: (\d+) MB", part + text[end:end + 80] if end > 0 else part)})
    crash = re.search(r"crash report, rex[^\n]*\n(?:[^\n]*\n){6}", text)
    good = code == 0 and all(p["returned"] == 0 and p["rates"] and max(p["pictures"] or [0]) > 6 for p in parts)
    return {"good": good, "exit": code, "jobs": parts, "crash": crash.group(0)[:900] if crash else None}


def shot_second(path):
    return int(path.stem.rsplit("-", 1)[1])


def brightness(path):
    """How much the picture varies, 0 for one colour."""
    small = path.with_suffix(".bmp")
    subprocess.run(["sips", "-Z", "96", "-s", "format", "bmp", str(path), "--out", str(small)], capture_output=True)
    if not small.exists():
        return 0
    data = small.read_bytes()
    small.unlink()
    pixels = data[int.from_bytes(data[10:14], "little"):]
    mean = sum(pixels) / max(1, len(pixels))
    return round((sum((p - mean) ** 2 for p in pixels) / max(1, len(pixels))) ** 0.5, 1)


def main():
    flags = [a for a in sys.argv[1:] if a.startswith("--")]
    wanted = [a for a in sys.argv[1:] if not a.startswith("--")]
    AUTO.mkdir(parents=True, exist_ok=True)
    DATA.mkdir(exist_ok=True)
    record = AUTO / "results.json"
    results = json.loads(record.read_text()) if record.exists() else {}
    queue = wanted or [k for k in GAMES if "--redo" in flags or k not in results]
    # What needs no unpacking goes first.
    if not wanted:
        queue.sort(key=lambda k: any(f.suffix.lower() != ".iso" for f in sources(GAMES[k])))
    ready, previous, next_up = {}, None, None
    for at, key in enumerate(queue):
        game = GAMES[key]
        (AUTO / key).mkdir(exist_ok=True)
        if next_up:
            next_up.join()
        images = ready.pop(key) if key in ready else fetch(game)
        next_up = None
        if at + 1 < len(queue) and shutil.disk_usage(ROOT).free > 35e9:  # the next disc while this one is played
            following = queue[at + 1]
            next_up = threading.Thread(target=lambda: ready.__setitem__(following, fetch(GAMES[following])))
            next_up.start()
        problem = "no disc found" if not images else prepare(game, images)
        # The import made clones; the unpacked image itself is not needed any more.
        shutil.rmtree(UNPACKED / key, ignore_errors=True)
        problem = problem or build(game)
        if problem:
            results[key] = {"good": False, "problem": problem}
            say(f"{key}: {problem}")
        else:
            other = [(previous, BETWEEN)] if previous and previous != key else []
            result = run(key, [(key, FIRST), *other, (key, AGAIN)], "switch")
            if not result["good"]:
                result["alone"] = run(key, [(key, FIRST), (key, AGAIN)], "alone")
            results[key] = result
            rates = [r for job in result["jobs"] if job["game"] == key for r in job["rates"]]
            say(f"{key}: {'GOOD' if result['good'] else 'NOT GOOD'}, exit {result['exit']}, "
                f"{[(j['game'], j['returned'], max(j['pictures'] or [0])) for j in result['jobs']]}, "
                f"FPS {min(rates, default=0)}-{max(rates, default=0)}"
                + (f", alone {'GOOD' if result['alone']['good'] else 'NOT GOOD'}" if "alone" in result else ""))
        results[key]["tested"] = time.strftime("%Y-%m-%d %H:%M")
        record.write_text(json.dumps(results, indent=1))
        worked = not problem and (results[key]["good"] or results[key].get("alone", {}).get("good"))
        for folder in DATA.iterdir():
            if folder.is_dir() and "--keep" not in flags and folder.name != (key if worked else previous):
                shutil.rmtree(folder)
                (MAC / f"libgame_{folder.name}.dylib").unlink(missing_ok=True)
        previous = key if worked else previous
    say("done")


if __name__ == "__main__":
    main()
