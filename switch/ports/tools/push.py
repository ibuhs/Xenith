#!/usr/bin/env python3
"""Copy one built Switch game into the installed Xenith, without reinstalling Xenith.

  push.py <title id> [--data] [--no-shaders] [--device=<id>]

The game's framework is signed with Xenith's identity and put into Documents/Switch/Frameworks through a staging folder that Xenith
swaps in by itself; the newer build of a game wins over the one inside the app. Its compiled shaders go to the game's msl folder:
the data images made by the NX2Apple Mac app carry the shaders of their own build on their end, which another build cannot use, and
without fitting shaders Xenith says that the game needs its data. --data also copies the game's data image; --no-shaders leaves out
the shaders, for a change to the framework alone (its art) when the phone has this build's shaders already.
Nothing is opened on the phone. Signing details are read from local/signing.json in Xenith's folder (see README.md)."""
import json, shutil, subprocess, sys, tempfile, uuid
from pathlib import Path

root = Path(__file__).resolve().parents[1]
flags = [a for a in sys.argv[1:] if a.startswith("--")]
names = [a for a in sys.argv[1:] if not a.startswith("--")]
if len(names) != 1:
    sys.exit(__doc__)
title = names[0].upper()
name = f"DmGame{title}.framework"
built = root / "local/frameworks" / name
sign = json.loads((root.parents[1] / "local/signing.json").read_text())
device = next((f.split("=", 1)[1] for f in flags if f.startswith("--device=")), sign.get("phone", sign["device"]))


def to_phone(source, destination, timeout):
    command = ["xcrun", "devicectl", "device", "copy", "to", "--device", device, "--domain-type", "appDataContainer",
               "--domain-identifier", "org.xenith.ios", "--source", str(source), "--destination", destination, "--timeout", str(timeout)]
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode:
        sys.exit(f"copying {destination} failed: {result.stderr[-400:]}")


manifest = json.loads((built / "game.manifest.json").read_text())
compiled = root / "local/builds" / f"{title}_build/shader/ios"
if not compiled.exists():   # after tools/finish.sh
    compiled = root / "local/shaders" / title
shaders = {"nvn": compiled / f"{manifest['chain']}.img", "vulkan": compiled / "vk", "gl": compiled / "gl"}[manifest["gfx_api"]]
if "--no-shaders" in flags:
    print("shaders: left as they are on the phone")
elif not shaders.exists():
    sys.exit(f"no shaders for this build at {shaders}")
else:
    to_phone(shaders, f"Documents/Switch/games/{title}/msl/{shaders.name}", 3600)
    print(f"shaders: {shaders.name}")

with tempfile.TemporaryDirectory(dir=root / "local") as work:
    framework = Path(work) / name
    subprocess.run(["cp", "-cR", str(built), str(framework)], check=True)
    for junk in [*framework.rglob(".DS_Store"), *framework.rglob("._*")]:
        junk.unlink()
    subprocess.run(["codesign", "--force", "--sign", sign["identity"], "--timestamp=none", str(framework)], check=True, capture_output=True)
    subprocess.run(["codesign", "--verify", "--strict", str(framework)], check=True, capture_output=True)
    files = [f for f in framework.rglob("*") if f.is_file()]
    if any(f.is_symlink() for f in framework.rglob("*")):
        sys.exit("the framework holds a link; Xenith would refuse it")
    ready = Path(work) / "ready"
    ready.write_text(json.dumps({"schema": 1, "titleID": title, "files": len(files), "bytes": sum(f.stat().st_size for f in files)}))
    staging = f"Documents/Switch/Frameworks/.staging-{uuid.uuid4()}"
    to_phone(framework, f"{staging}/{name}", 1800)
    to_phone(ready, f"{staging}/.ready", 60)  # last: says that everything before it has arrived
    print(f"{name}: {len(files)} files on the phone, used from the next time Xenith looks at its games")

if "--data" in flags:
    images = sorted((root / "local/builds" / f"{title}_build/extract").glob("v*/RomFS.img"))
    if not images:
        sys.exit("no RomFS.img in the build folder")
    print(f"data image: {images[-1]} ({images[-1].stat().st_size / 1e9:.1f} GB)")
    to_phone(images[-1], f"Documents/Switch/games/{title}/romfs.img", 7200)
    for extra in sorted((root / "local/builds" / f"{title}_build/aoc").glob("*.img")):  # add-on content (DLC), one image each
        print(f"add-on content: {extra.name} ({extra.stat().st_size / 1e9:.1f} GB)")
        to_phone(extra, f"Documents/Switch/games/{title}/aoc/{extra.name}", 7200)
    print("data copied")
