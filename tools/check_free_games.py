#!/usr/bin/env python3
"""Checks ios-app/free_games.json, the list behind Free Games in the Store: every entry complete, its license one that lets
anyone pass the game on, its file still the one that was looked at (size and SHA-256), its pictures there.

  python3 tools/check_free_games.py          check everything
  python3 tools/check_free_games.py --fill   also write size and SHA-256 where an entry has none yet

Before adding a game, read its license at its maker's. A label on a download site is not enough."""
import concurrent.futures, hashlib, json, pathlib, sys, urllib.parse, urllib.request

LIST = pathlib.Path(__file__).resolve().parent.parent / "ios-app" / "free_games.json"
LICENSES = {"MIT", "Zlib", "BSD-3-Clause", "Apache-2.0", "MPL-2.0", "GPL-2.0", "GPL-3.0", "FSFAP", "CC0-1.0", "CC-BY-4.0", "CC-BY-SA-4.0",
            "CC-BY-NC-4.0", "CC-BY-NC-ND-4.0"}
ENDINGS = {"nes": "nes", "gb": "gb", "gbc": "gbc", "gba": "gba", "snes": "sfc", "md": "md", "n64": "z64", "nds": "nds", "ws": "wsc"}
MOST = 64 << 20


def get(url):
    parts = urllib.parse.urlsplit(url)
    if parts.scheme != "https":
        raise ValueError("not https")
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "free-games-check"}), timeout=60) as answer:
        return answer.read(MOST + 1)


def check(game):
    wrong = [f"no {key}" for key in ("id", "title", "console", "maker", "license", "genre", "about", "home", "file", "pictures") if not game.get(key)]
    if wrong:
        return wrong
    if game["license"] not in LICENSES:
        wrong.append(f"license {game['license']} is not on the list of those that allow passing a game on")
    if game["console"] not in ENDINGS:
        wrong.append(f"console {game['console']} is not known here")
    try:
        data = get(game["file"])
        if len(data) > MOST:
            wrong.append("larger than 64 MB")
        digest = hashlib.sha256(data).hexdigest()
        if "--fill" in sys.argv and not game.get("sha256"):
            game["size"], game["sha256"] = len(data), digest
        if (game.get("size"), game.get("sha256")) != (len(data), digest):
            wrong.append(f"the file is another one now: {len(data)} bytes, {digest}")
    except Exception as error:
        wrong.append(f"file: {error}")
    for picture in game["pictures"]:
        try:
            if get(picture)[:4] not in (b"\x89PNG", b"GIF8") and get(picture)[:2] not in (b"\xff\xd8", b"BM"):
                wrong.append(f"not a picture: {picture}")
        except Exception as error:
            wrong.append(f"picture: {error}")
    return wrong


def main():
    listed = json.loads(LIST.read_text())
    games = listed["games"]
    bad = 0
    if len({game["id"] for game in games}) != len(games):
        print("two entries have the same id")
        bad += 1
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        for game, wrong in zip(games, pool.map(check, games)):
            for text in wrong:
                print(f"{game.get('id')}: {text}")
            bad += bool(wrong)
    if "--fill" in sys.argv:
        LIST.write_text(json.dumps(listed, indent=1, ensure_ascii=False) + "\n")
    print(f"{len(games)} games, {bad} with something wrong")
    sys.exit(bool(bad))


if __name__ == "__main__":
    main()
