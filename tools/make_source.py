#!/usr/bin/env python3
"""Writes altstore.json, the source for AltStore and SideStore, which Xenith also reads to tell of new versions.

    python3 tools/make_source.py <tag> <folder with the released IPAs> [--news "What is new, in a few lines"]

Run it after the release is public, then push altstore.json: from then on people are offered this version. Everything about
an app is read from its IPA, as AltStore refuses one whose permissions are not all listed. Older versions stay in the list.
"""
import argparse, datetime, hashlib, io, json, pathlib, plistlib, re, subprocess, tempfile, zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
RAW = "https://raw.githubusercontent.com/ibuhs/Xenith/main"
RELEASES = "https://github.com/ibuhs/Xenith/releases"
IPAS = {
    "Xenith-Emulators-Only.ipa": ("Xenith", "31 systems and cloud gaming",
        "Emulators for 31 systems in one library, from the Atari 2600 to the Switch, and cloud gaming. Bring your own games: none are included."),
    "Xenith-WiiU-Emulators-Only.ipa": ("Xenith Wii U", "Wii U and Xbox 360",
        "Xenith with the Wii U and Xbox 360 emulators, four classic cores and cloud gaming. For non-commercial use. Bring your own games: none are included."),
    "Xenith-Xbox-Emulators-Only.ipa": ("Xenith Xbox", "The original Xbox and Xbox 360",
        "Xenith with the emulators for the original Xbox and the Xbox 360, and cloud gaming. Bring your own games: none are included."),
}
UNLISTED = {"application-identifier", "com.apple.developer.team-identifier"}


def read(ipa):
    """Version, build, identifier, minimum iOS, entitlements and usage descriptions, the app's extensions included."""
    info, entitlements, privacy = None, set(), {}
    with zipfile.ZipFile(ipa) as archive, tempfile.TemporaryDirectory() as folder:
        for name in archive.namelist():
            inside = re.fullmatch(r"Payload/[^/]+\.app/((?:PlugIns|Extensions)/[^/]+\.appex/)?Info\.plist", name)
            if not inside:
                continue
            plist = plistlib.load(io.BytesIO(archive.read(name)))
            if not inside[1]:
                info = plist
            privacy.update({k: v for k, v in plist.items() if k.endswith("UsageDescription")})
            binary = pathlib.Path(folder) / "binary"
            binary.write_bytes(archive.read(name[:-len("Info.plist")] + plist["CFBundleExecutable"]))
            signed = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", str(binary)], capture_output=True, check=True).stdout
            entitlements |= set(plistlib.loads(signed)) if signed else set()
    return info, sorted(entitlements - UNLISTED), dict(sorted(privacy.items()))


def main():
    arguments = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    arguments.add_argument("tag")
    arguments.add_argument("folder", type=pathlib.Path)
    arguments.add_argument("--news", default="")
    given = arguments.parse_args()
    path = ROOT / "altstore.json"
    before = {app["bundleIdentifier"]: app["versions"] for app in json.loads(path.read_text())["apps"]} if path.exists() else {}
    apps = []
    for file, (name, subtitle, description) in IPAS.items():
        ipa = given.folder / file
        info, entitlements, privacy = read(ipa)
        with open(ipa, "rb") as data:
            digest = hashlib.file_digest(data, "sha256").hexdigest()
        version = {
            "version": info["CFBundleShortVersionString"],
            "buildVersion": info["CFBundleVersion"],
            "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "localizedDescription": given.news,
            "downloadURL": f"{RELEASES}/download/{given.tag}/{file}",
            "size": ipa.stat().st_size,
            "sha256": digest,
            "minOSVersion": info["MinimumOSVersion"],
        }
        identifier = info["CFBundleIdentifier"]
        older = [v for v in before.get(identifier, []) if v["buildVersion"] != version["buildVersion"]]
        if older and int(older[0]["buildVersion"]) > int(version["buildVersion"]):
            raise SystemExit(f"{file} is build {version['buildVersion']}, older than {older[0]['buildVersion']} in altstore.json")
        apps.append({
            "name": name, "bundleIdentifier": identifier, "developerName": "ibuhs", "subtitle": subtitle,
            "localizedDescription": description, "iconURL": f"{RAW}/docs/icon.png", "tintColor": "#8BE836", "category": "games",
            "versions": [version, *older][:5],
            "appPermissions": {"entitlements": entitlements, "privacy": privacy},
        })
    source = {"name": "Xenith", "subtitle": "Every console you grew up with, in one library", "iconURL": f"{RAW}/docs/icon.png",
              "website": "https://github.com/ibuhs/Xenith", "tintColor": "#8BE836", "featuredApps": [apps[0]["bundleIdentifier"]],
              "apps": apps, "news": []}
    path.write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n")
    for app in apps:
        first = app["versions"][0]
        print(f"{app['bundleIdentifier']}: {first['version']} ({first['buildVersion']}), {first['size']} bytes")


if __name__ == "__main__":
    main()
