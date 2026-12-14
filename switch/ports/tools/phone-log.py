#!/usr/bin/env python3
"""Copy the engine's log of the Switch game played last in Xenith from the phone:  phone-log.py <name>   -> local/phone-logs/<name>.txt
Xenith keeps one log for all Switch games (and the one before as log.prev.txt); local/phone-logs/xenith.log says which game it was."""
import json, subprocess, sys
from pathlib import Path
root = Path(__file__).resolve().parents[1]; out = root / "local/phone-logs"; out.mkdir(parents=True, exist_ok=True)
sign = json.loads((root.parents[1] / "local/signing.json").read_text())
for source, name in (("Documents/Switch/log.txt", sys.argv[1] + ".txt"), ("Documents/Switch/log.prev.txt", sys.argv[1] + ".prev.txt"), ("Documents/xenith.log", "xenith.log")):
    r = subprocess.run(["xcrun", "devicectl", "device", "copy", "from", "--device", sign.get("phone", sign["device"]), "--domain-type", "appDataContainer",
                        "--domain-identifier", "org.xenith.ios", "--source", source, "--destination", str(out / name), "--timeout", "120"], capture_output=True, text=True)
    print(name, "ok" if r.returncode == 0 else r.stderr.strip()[-160:])
