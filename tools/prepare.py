#!/usr/bin/env python3
"""Collects what Xenith needs from the ports into local/stage. Run it before configuring ios-app.

The ports are sibling folders, each with its own finished iOS build (local/build-ios). Nothing in
them is changed. A port whose folder is not there is left out of the app, and so is a
streaming app that tools/build-apps.sh has not built. A port made with a newer ReXGlue is taken from
the copy tools/convert_port.py makes. For every other game in games.json this writes:

  local/stage/games/<id>/src/       copies of the port's own iOS sources, with the few files Xenith
                                    replaces (game-host/) and the Quit to Library row added
  local/stage/bundle/games.json     the catalog: games.json plus the disc details of each port
  local/stage/bundle/covers/        cover art, from the port's app icon
  local/stage/bundle/backdrops/     wide art, from the dashboard artwork on the disc
  local/stage/bundle/games/<id>/    the port's recorded shaders
  local/stage/games.cmake           the lists ios-app/CMakeLists.txt builds from
"""

import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

import convert_port
import disc_art

ROOT = Path(__file__).resolve().parents[1]
PORTS = ROOT.parent
# More folders holding ports, searched after the one next to Xenith: XENITH_PORTS_DIRS=/path/one:/path/two. They are
# only read: Xenith's build writes nothing there.
PORT_FOLDERS = [PORTS] + [Path(folder) for folder in os.environ.get("XENITH_PORTS_DIRS", "").split(os.pathsep) if folder]


# local/port-folders.json: {"<game id>": "/path"}, for a game built from a working copy elsewhere.
_moved = ROOT / "local" / "port-folders.json"
MOVED = json.loads(_moved.read_text(encoding="utf-8")) if _moved.is_file() else {}


def port_folder(name):
    if name in MOVED:
        return Path(MOVED[name])
    return next((folder / name for folder in PORT_FOLDERS if (folder / name / "local").is_dir()), PORTS / name)


# A port on a drive formatted ExFAT has a "._" file (macOS's extended attributes) next to each of its files: never one of
# its sources, objects or modules.
_glob, _rglob = Path.glob, Path.rglob
Path.glob = lambda self, pattern, *args, **kwargs: (path for path in _glob(self, pattern, *args, **kwargs)
                                                    if not path.name.startswith("._"))
Path.rglob = lambda self, pattern, *args, **kwargs: (path for path in _rglob(self, pattern, *args, **kwargs)
                                                     if not path.name.startswith("._"))
# tools/build-edition.sh points these elsewhere to build an app with only the emulators and streaming tiles.
STAGE = Path(os.environ.get("XENITH_STAGE_DIR", ROOT / "local" / "stage"))
EMULATORS = Path(os.environ.get("XENITH_EMULATORS_DIR", ROOT / "local" / "emulators" / "ios"))
SWITCH = Path(os.environ.get("XENITH_SWITCH_DIR", ROOT / "local" / "switch" / "ios"))
APPS = Path(os.environ.get("XENITH_APPS_DIR", ROOT / "local" / "build-apps" / "ios"))
NO_PORTS = os.environ.get("XENITH_NO_PORTS") == "1"
ICONS = Path(os.environ.get("XENITH_APP_ICONS_DIR", ROOT / "local" / "app-icons"))  # the streaming tiles' icons


def write(path: Path, text: str) -> None:
    """Writes only on a change, so unchanged sources are not compiled again."""
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists() or path.read_text(encoding="utf-8") != text:
        path.write_text(text, encoding="utf-8")


def copy(source: Path, target: Path) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    if not target.exists() or target.read_bytes() != source.read_bytes():
        shutil.copyfile(source, target)


def replace_once(text: str, old: str, new: str, where: str) -> str:
    if text.count(old) != 1:
        raise SystemExit(f"{where}: expected exactly one {old!r}")
    return text.replace(old, new)


def add_upright(text: str, file: Path) -> str:
    """Lets a game be played on an upright screen (game-host/upright_layout.h)."""
    if file.name in ("main.mm", "launch.mm"):
        return replace_once(text, '"LandscapeLeft LandscapeRight"',
                            '[XenithApp() uprightGames] ? "Portrait LandscapeLeft LandscapeRight"\n'
                            '                                         : "LandscapeLeft LandscapeRight"', str(file))
    # What the upright layout needs besides the port's own controls. Games without recorded shaders
    # have no screen for building them, and NFS Rivals has one steering control instead of sticks.
    fields = "  UIView* _xenithPad;\n  BOOL _xenithBare;\n  CGRect _xenithPicture;\n"
    if "_prebuildScreen;" not in text:
        fields += ("  UIView* _prebuildScreen;\n  UILabel* _prebuildTitle;\n  UILabel* _prebuildDetail;\n"
                   "  UIProgressView* _prebuildBar;\n")
    layout = re.search(r'NSString\* const kTouchLayoutPreference = @"(\w+)";\n', text)
    racing = "RivalsSteeringControl* _steering;\n" in text
    last = re.search(r"  RivalsSteeringControl\* _steering;\n" if racing else r"  \w+Stick\* _aim;\n", text)
    if not layout or not last:
        raise SystemExit(f"{file}: its controls are not the ones Xenith knows")
    for old, new in (
            (layout[0], 'bool xenith_upright = false;\n'
             f'#define kTouchLayoutPreference (xenith_upright ? @"{layout[1]}Upright" : @"{layout[1]}")\n'),
            (last[0], last[0] + fields),
            ("- (instancetype)initWithGraphics:",
             ("#define XENITH_RACING 1\n" if racing else "")
             + '#include "upright_layout.h"\n\n- (instancetype)initWithGraphics:'),
            ("  _controls.frame = self.bounds;\n",
             "  if ([self xenithLayoutUpright]) {\n    return;\n  }\n  _controls.frame = self.bounds;\n"),
            ("- (CGRect)controlLayoutArea {\n",
             "- (CGRect)controlLayoutArea {\n  if (xenith_upright) {\n    return [self xenithControlArea];\n  }\n"),
            ("- (void)refresh {\n", "- (void)refresh {\n  [self xenithPlacePicture];\n"),
            ("  _lastSample = now;\n", "  [self xenithShowStats];\n  _lastSample = now;\n")):
        text = replace_once(text, old, new, str(file))
    return text


def use_shared_overlay(text: str, file: Path) -> str:
    """Forza Horizon 2 drew its own touch controls, which have no settings and no upright form, and
    Marvel vs. Capcom 3 has an early version that only knows the Vulkan renderer. In Xenith both have
    the overlay and the Metal renderer the other ports share."""
    if '"--gpu.driver=vulkan",\n        //' in text:
        return re.sub(r'"--gpu\.driver=vulkan",\n.*?(?=\n        "--gpu\.anisotropic)', '"--gpu.driver=metal",',
                      text, count=1, flags=re.S)
    for old, new in (
            ('#include "fh2_touch_bridge.h"\n', '#include "game_overlay.h"\n#include <rex/ui/ui_system.h>\n'),
            ("      fh2_touch_install();\n",
             "      GameOverlay* overlay = nil;\n"
             "      if (const auto window = game.GetUI().GetNativeWindow();\n"
             "          window && window->type == rex::NativeWindow::Type::kUIKit) {\n"
             "        UIWindow* uiWindow = (__bridge UIWindow*)window->window;\n"
             "        overlay = [[GameOverlay alloc] initWithGraphics:game.GetGraphics()];\n"
             "        overlay.frame = uiWindow.bounds;\n"
             "        [uiWindow addSubview:overlay];\n"
             "      }\n"),
            ("          rex_fps_guest.store(float(game.GetGraphics().GetFrameStats().fps), "
             "std::memory_order_relaxed);\n",
             "          @autoreleasepool {\n            [overlay refresh];\n          }\n"),
            ("        }\n      }\n    }\n    return game.Shutdown();",
             "        }\n      }\n      [overlay disconnect];\n    }\n    return game.Shutdown();")):
        text = replace_once(text, old, new, str(file))
    return text


def roomier_panel(text: str, file: Path) -> str:
    """The settings panel may use more of a large screen (an open iPhone Duo, an iPad) than in the port's own app.
    It still keeps its distance from the edges, so a phone lying down shows it as before."""
    if "  [scroll addSubview:content];\n" in text:  # NFS Rivals has fixed sizes
        text = replace_once(text, "[card.widthAnchor constraintEqualToConstant:450]", "[card.widthAnchor constraintEqualToConstant:680]", str(file))
        return replace_once(text, "[card.heightAnchor constraintEqualToConstant:425]", "[card.heightAnchor constraintEqualToConstant:620]", str(file))
    text = replace_once(text, "[card.widthAnchor constraintLessThanOrEqualToConstant:520]", "[card.widthAnchor constraintLessThanOrEqualToConstant:680]", str(file))
    text = replace_once(text, "[card.heightAnchor constraintLessThanOrEqualToConstant:472]", "[card.heightAnchor constraintLessThanOrEqualToConstant:620]", str(file))
    return replace_once(text, "  rows.spacing = 5;\n", "  rows.spacing = 9;\n", str(file))


def with_game_hooks(hooks: str, file: Path) -> str:
    """Xenith's version of guest_hooks.mm (the pause in the background), after the game's own hooks."""
    own, _, rest = file.read_text(encoding="utf-8").partition("#import <UIKit/UIKit.h>\n")
    if "REX_FUNC(" in rest or "REX_HOOK" in rest:
        raise SystemExit(f"{file}: put the game's own hooks above '#import <UIKit/UIKit.h>' or in game_fixes.cpp")
    return own + "\n" + hooks if "REX_FUNC(" in own or "REX_HOOK" in own else hooks


def stage_sources(game: dict, port: Path) -> list[Path]:
    """The port's iOS sources in their own layout (ios-app/ below the shared headers)."""
    source_root = STAGE / "games" / game["id"] / "src"
    app = port / "ios-app"
    entry, cmake_file = app / "main.mm", app / "CMakeLists.txt"
    if not app.is_dir():  # NFS Rivals, the first port
        app, entry, cmake_file = port / "ios", port / "launch.mm", port / "CMakeLists.txt"
    files = {file: file.relative_to(port) for file in
             [*port.glob("*.h"), *port.glob("*.cpp"), *app.glob("*.h"), *app.glob("*.mm"), entry]}
    if game.get("sharedOverlay"):
        files = {file: relative for file, relative in files.items() if "touch_" not in file.name}
        for name in ("game_overlay.h", "game_overlay.mm"):
            files[port_folder(game["sharedOverlay"]) / "ios-app" / name] = app.relative_to(port) / name
    wanted = set()
    for file, relative in files.items():
        if relative.name == "remoteio.mm":
            continue  # one sound module serves all games
        target = source_root / relative
        # How the app tells the renderer to stop in the background has another name in NFS Rivals.
        override = ROOT / "game-host" / ("guest_hooks.mm" if file.name == "host_state.mm" else file.name)
        if override.name == "guest_hooks.mm":
            write(target, with_game_hooks(override.read_text(encoding="utf-8"), file))
        elif override.exists():
            copy(override, target)
        elif file.name == "game_settings.mm":
            text = file.read_text(encoding="utf-8")
            rows = "content" if "  [scroll addSubview:content];\n" in text else "rows"
            text = roomier_panel(text, file)
            write(target, replace_once(text, f"  [scroll addSubview:{rows}];\n",
                                       f"  [scroll addSubview:{rows}];\n"
                                       f"  [{rows} addArrangedSubview:XenithQuitRow()];\n"
                                       f"  [{rows} addArrangedSubview:XenithPictureRow()];\n", str(file)))
        elif file.name == "game_overlay.mm" or file == entry:
            text = file.read_text(encoding="utf-8")
            if game.get("sharedOverlay") and file == entry:
                text = use_shared_overlay(text, file)
            elif game.get("sharedOverlay"):
                text = re.sub(r'description\.name = "[^"]*"', f'description.name = "{game["title"]} Touch Gamepad"', text)
            write(target, add_upright(text, file))
        else:
            copy(file, target)
        wanted.add(target)
    if game.get("secondRenderer"):
        use_chosen_renderer(wanted)
        copy(ROOT / "game-host" / "renderer_choice.h", source_root / app.relative_to(port) / "renderer_choice.h")
        wanted.add(source_root / app.relative_to(port) / "renderer_choice.h")
    staged_app = source_root / app.relative_to(port)
    for name in ("game_support.mm", "upright_layout.h"):
        copy(ROOT / "game-host" / name, staged_app / name)
        wanted.add(staged_app / name)
    for old in source_root.rglob("*"):
        if old.is_file() and old not in wanted:
            old.unlink()
    # The port's CMake file says which of its sources belong to the iOS app.
    listed = re.search(rf"add_executable\({game['program']} MACOSX_BUNDLE ([^)]*)\)",
                       cmake_file.read_text(encoding="utf-8"))
    if not listed:
        raise SystemExit(f"{port.name}: its source list was not found")
    names = [name for name in listed[1].split() if not (game.get("sharedOverlay") and "touch_" in name)]
    if game.get("sharedOverlay") and "game_overlay.mm" not in names:
        names.append("game_overlay.mm")
    base = source_root / cmake_file.parent.relative_to(port)
    return [staged_app / "game_support.mm", *((base / name).resolve() for name in names)]


def use_chosen_renderer(files) -> None:
    """A game with two renderers asks Xenith which one it runs on, where a port names the only one."""
    found = {}
    for old, new in (('@"librexgpu-xenos-metal.dylib"', "[XenithRenderer() rendererLibrary]"),
                     ('"--gpu.driver=metal"', "[XenithRenderer() rendererSetting].UTF8String"),
                     ('/ "rexgpu-xenos-metal"', "/ [XenithRenderer() rendererCache].UTF8String"),
                     # The library stays loaded between two starts, which may use different renderers.
                     ("  static void* const driver = [] {", "  void* const driver = [] {"),
                     ("addArrangedSubview:XenithPictureRow()];", "addArrangedSubview:XenithPictureRow()];\n  "
                      "[%s addArrangedSubview:XenithRendererRow()];")):
        for file in files:
            text = file.read_text(encoding="utf-8")
            if old in text and new not in text:
                if "%s" in new:
                    new = new % re.search(r"\[(\w+) addArrangedSubview:XenithPictureRow", text)[1]
                text = text.replace(old, new)
                if '#import "renderer_choice.h"' not in text:
                    first = re.search(r"^#(?:include|import) ", text, re.M).start()
                    text = text[:first] + '#import "renderer_choice.h"\n' + text[first:]
                write(file, text)
                found[old] = True
    if len(found) != 5:
        raise SystemExit(f"second renderer: only found {list(found)}")


def translated(port: Path) -> tuple[Path, list[Path]]:
    """The port's build folder and the translated game's object files in it."""
    for build, objects in ((port / "local/build-ios", "ios-cpu"), (port / "local/ios-app", "ios-cpu"),
                           (port / "local/build-ios", "CMakeFiles/nfs_rivals.dir")):
        found = sorted((build / objects).rglob("*.cpp.o")) + sorted((build / objects).rglob("*.cc.o"))
        if found:
            return build, found
    raise SystemExit(f"{port.name}: build its iOS app first (local/build-ios)")


def catalog_entry(game: dict, port: Path) -> dict:
    manifest = json.loads((port / "disc-manifest.json").read_text(encoding="utf-8"))
    entry = dict(game, titleId=manifest["title_id"], version=manifest["version"], discs=[])
    packages = {(p["disc"], p.get("path")): p for p in game.get("packages", [])}
    for number, disc in sorted([*manifest["discs"].items(), *game.get("moreDiscs", {}).items()]):
        hashes = {name.lower(): value for name, value in disc["executables"].items()}
        entry["discs"].append({"number": int(number), "mediaId": disc["media_id"],
                               "sha256": hashes["default.xex"]})
        if "version" in disc:
            entry["discs"][-1]["version"] = disc["version"]
        if "title_id" in disc:
            entry["discs"][-1]["titleId"] = disc["title_id"]
        for path, size in disc.get("required_files", {}).items():
            if (int(number), path) in packages:
                packages[int(number), path]["size"] = size
    missing = [p["saveAs"] for p in packages.values() if "size" not in p and not p.get("whole")]
    if missing:
        raise SystemExit(f"{port.name}: no size known for {missing}")
    return entry


def app_icons(icon: Path, shown: Path) -> None:
    """The icons Settings offers: an asset catalog for the build (AppIcons.xcassets in the stage) and small pictures."""
    tool, catalog = ROOT / "tools" / "app_icons.swift", STAGE / "AppIcons.xcassets"
    done = shown / "icons.json"  # written last
    if done.exists() and done.stat().st_mtime > max(tool.stat().st_mtime, icon.stat().st_mtime) and catalog.is_dir():
        return
    for folder in (catalog, shown):
        shutil.rmtree(folder, ignore_errors=True)
    with tempfile.TemporaryDirectory() as folder:
        program = Path(folder) / "app_icons"
        subprocess.run(["swiftc", "-O", str(tool), "-o", str(program)], check=True)
        subprocess.run([str(program), str(icon), str(catalog), str(shown)], check=True)


def cut_out(icon: Path, target: Path, side: int = 256) -> None:
    """The icon's glowing mark without its black ground: how bright a point is becomes how solid it is."""
    with tempfile.TemporaryDirectory() as folder:
        bitmap = Path(folder) / "icon.bmp"
        subprocess.run(["sips", "-s", "format", "bmp", "-Z", str(side), str(icon), "--out", str(bitmap)],
                       check=True, capture_output=True)
        data = bitmap.read_bytes()
    start, width, height, bits = *struct.unpack("<I", data[10:14]), *struct.unpack("<ii", data[18:26]), \
        struct.unpack("<H", data[28:30])[0]
    size, stride = bits // 8, (width * bits // 8 + 3) & ~3
    rows = []
    for y in range(abs(height)):
        line = start + stride * (abs(height) - 1 - y if height > 0 else y)
        row = bytearray(b"\0")
        for x in range(width):
            blue, green, red = data[line + x * size:line + x * size + 3]
            solid = max(red, green, blue)
            row += bytes([min(255, c * 255 // solid) if solid else 0 for c in (red, green, blue)] + [solid])
        rows.append(bytes(row))

    def chunk(name: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + name + body + struct.pack(">I", zlib.crc32(name + body))

    target.write_bytes(b"\x89PNG\r\n\x1a\n"
                       + chunk(b"IHDR", struct.pack(">IIBBBBB", width, abs(height), 8, 6, 0, 0, 0))
                       + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b""))


def app_art(game: dict, bundle: Path) -> None:
    """Cover and backdrop of a streaming app, from <icons folder>/<app>.png or else from a symbol."""
    icon = ICONS / f"{game['app']}.png"
    if not icon.exists():
        icon = {"xbox": "cloud.fill:107C10", "playstation": "gamecontroller.fill:0070D1",
                "geforce": "bolt.fill:00A050", "luna": "moon.stars.fill:7B3FE4"}[game["app"]]
    cover, wide = bundle / "covers" / f"{game['id']}.jpg", bundle / "backdrops" / f"{game['id']}.jpg"
    if cover.exists() and wide.exists():
        return
    cover.parent.mkdir(parents=True, exist_ok=True)
    wide.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["swift", str(ROOT / "tools/app_art.swift"), str(icon), str(cover), str(wide),
                    str(game["artFocus"])], check=True)


def licenses() -> list:
    """What Xenith is built from, with each license's text, for the Licenses and Credits page."""
    found = []

    def add(group, name, usage, url, path):
        if path.is_file():
            found.append({"group": group, "name": name, "usage": usage, "url": url,
                          "text": path.read_text(encoding="utf-8", errors="replace").strip()})

    third = ROOT / "third-party"
    add("Xenith", "Xenith", "This app's own code, Mozilla Public License 2.0", "https://github.com/ibuhs/Xenith", ROOT / "LICENSE")
    add("Xbox 360 Games", "XeniOS and Xenia", "The Metal renderer, BSD license", "https://github.com/xenios-jp/XeniOS",
        third / "XeniOS-LICENSE")
    add("Xbox 360 Games", "Xenalloy", "The second renderer, based on XeniOS, BSD license", "https://github.com/ibuhs/Xenalloy",
        third / "Xenalloy-LICENSE")
    add("Xbox 360 Games", "ReXGlue SDK", "Runs the translated games", "https://github.com/rexglue/rexglue-sdk",
        third / "ReXGlue-LICENSE")
    add("Network Drives", "libsmb2", "Reads games from a network drive, LGPL-2.1", "https://github.com/sahlberg/libsmb2",
        ROOT / "local/network/iphoneos/LICENCE-LGPL-2.1.txt")
    add("Archives", "libretro-common and libarchive", "Unpacks .rar archives, MIT and BSD licenses", "https://github.com/libretro/libretro-common",
        third / "RAR-reader-LICENSE")
    # The emulators' own lists, as each part carries them; the first is the list in XeniOS's style.
    for part in sorted(EMULATORS.glob("*.framework")):
        group = {"XenithXbox": "Xbox Emulator (xemu, through DukeX)",
                 "XenithXbox360": "Xbox 360 Emulator (XeniOS)",
                 "XenithPS2": "PlayStation 2 Emulator (ARMSX2)",
                 "XenithWiiU": "Wii U Emulator (EspressU)",
                 "XenithWii": "GameCube and Wii Emulator (DolphiniOS)",
                 "XenithPSP": "PSP Emulator (PPSSPP)",
                 "XenithVita": "PlayStation Vita Emulator (Hinoki)",
                 "XenithMeloNX": "Switch Emulator (MeloNX)",
                 "XenithRetro": "Retro Console Emulators (libretro)"}.get(part.stem, part.stem)
        listing = part / "Acknowledgements.json"
        if listing.is_file():
            entries = json.loads(listing.read_text(encoding="utf-8"))
            for entry in next(iter(entries.values())) if isinstance(entries, dict) else entries:
                if entry.get("text"):
                    found.append({"group": group, "name": entry["name"], "usage": entry.get("usage", ""),
                                  "url": entry.get("url", ""), "text": entry["text"].strip()})
        for notice in sorted((part / "DeveloperNotices").glob("*.txt")):
            if notice.name != "README.txt":
                add(group, notice.stem.replace("-LICENSE", "").replace("-", " "), "JIT on the device", "", notice)
        for notice in sorted((part / "Licenses").glob("*.txt")):
            add(group, notice.stem, "", "", notice)
    # The Switch part's notices, when it is in the app.
    switch = SWITCH if (SWITCH / "XenithSwitch.framework").is_dir() else None
    if switch:
        add("Nintendo Switch Games", "NX2Apple", "MIT License", "https://github.com/LNPANDY/NX2Apple",
            third / "NX2Apple-LICENSE")
        add("Nintendo Switch Games", "nxnative", "MIT License", "", ROOT / "local/switch/nxnative/LICENSE")
    seen = {"NX2Apple-LICENSE.txt"}
    for notice in sorted(switch.glob("*.framework/*LICENSE*.txt") if switch else []):
        if notice.name not in seen:
            seen.add(notice.name)
            add("Nintendo Switch Games", notice.name.split("-LICENSE")[0], "", "", notice)
    chiaki = ROOT / "apps/playstation/Vendor/Chiaki"
    if not (APPS / "libapp_playstation.dylib").exists():
        return found
    add("PlayStation Remote Play", "Chiaki (through Pylux)", "AGPL-3.0 with an OpenSSL exception",
        "https://github.com/ForWard-Technologies-LLC/Pylux", chiaki / "AGPL-3.0-only-OpenSSL.txt")
    for notice in sorted((chiaki / "Licenses").glob("*.txt")):
        add("PlayStation Remote Play", notice.stem, "Used by Chiaki", "", notice)
    return found


def main() -> int:
    games = json.loads((ROOT / "games.json").read_text(encoding="utf-8"))
    bundle = STAGE / "bundle"
    catalog, cmake = [], ["set(XENITH_GAMES)"]
    for game in games:
        if "app" in game:
            if not (APPS / f"libapp_{game['app']}.dylib").exists():
                print(f"{game['id']}: left out, it is not built")
                continue
            app_art(game, bundle)
            catalog.append(game)
            continue
        if NO_PORTS:
            continue
        port = port_folder(game.get("port", game["id"]))
        if not port.is_dir():
            print(f"{game['id']}: left out, there is no folder {port.name} next to this one")
            continue
        port = convert_port.usable(port)
        build, objects = translated(port)
        sources = stage_sources(game, port)
        catalog.append(catalog_entry(game, port))

        icon = next((port / "local/AppIcon.xcassets/AppIcon.appiconset").glob("*.png"), None)
        cover = bundle / "covers" / f"{game['id']}.jpg"
        if icon and (not cover.exists() or cover.stat().st_mtime < icon.stat().st_mtime):
            cover.parent.mkdir(parents=True, exist_ok=True)
            subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "85", "-Z", "800",
                            str(icon), "--out", str(cover)], check=True, capture_output=True)
        # The dashboard art on the disc fills the screen behind the selected game. Kept from an earlier
        # run when the disc image has since been removed.
        backdrop = bundle / "backdrops" / f"{game['id']}.jpg"
        disc = port / "local" / "disc" / game["image"]
        if not backdrop.exists() and disc.exists():
            picture = disc_art.artwork(disc).get("nxebg.jpg")
            if picture:
                backdrop.parent.mkdir(parents=True, exist_ok=True)
                backdrop.write_bytes(picture)
        # The achievements, from tools/achievements/all.py.
        for one in (ROOT / "local" / "achievements" / game["id"]).glob("*"):
            copy(one, bundle / "achievements" / game["id"] / one.name)
        for store in (port / "local" / "shader-store").glob("*.x*"):
            folder = "ShaderStore" if game["id"] == "tekken-6" else "shader-store"
            copy(store, bundle / "games" / game["id"] / folder / store.name)

        # A response file: a game can have hundreds of compiled files.
        listing = STAGE / "games" / game["id"] / "objects.txt"
        write(listing, "\n".join(map(str, objects)) + "\n")
        classes = sorted({name for source in (STAGE / "games" / game["id"] / "src").rglob("*.mm")
                          for name in re.findall(r"^@implementation (\w+)\s*(?!\()[{\n]",
                                                 source.read_text(encoding="utf-8"), re.M)})
        modules = [str(m) for m in sorted([*build.glob("lib*.dylib"), *(build / "modules").glob("lib*.dylib")]) if not m.name.startswith("librex")]
        key = game["id"]
        cmake += [f'list(APPEND XENITH_GAMES "{key}")',
                  f'set(XENITH_{key}_PROGRAM "{game["program"]}")',
                  f'set(XENITH_{key}_SOURCES "{";".join(map(str, sources))}")',
                  f'set(XENITH_{key}_ROOT "{STAGE / "games" / key / "src"}")',
                  f'set(XENITH_{key}_GENERATED "{port / "local" / "generated" / "default"}")',
                  f'set(XENITH_{key}_OBJECTS "{listing}")',
                  f'set(XENITH_{key}_CLASSES "{";".join(classes)}")',
                  f'set(XENITH_{key}_MODULES "{";".join(modules)}")',
                  # Black Ops II's second program is linked, the other games' modules are loaded by name.
                  f'set(XENITH_{key}_LINKED "{";".join(modules) if game.get("linkModules") else ""}")']
        print(f"{key}: {len(sources)} sources, {len(objects)} translated files, {len(modules)} modules")
    # The owner's own apps on the phone, opened by their tiles in the PC tab. Kept in local/: the list holds
    # bundle IDs and the art is the games', so it is in no public build.
    pc_list = ROOT / "local" / "pc-apps.json"
    if not NO_PORTS and pc_list.exists():
        for game in json.loads(pc_list.read_text(encoding="utf-8")):
            game = {"app": "launch", "console": "pc", "artFocus": 0.5, **game}
            for kind, folder, side in (("cover", "covers", "800"), ("backdrop", "backdrops", "1920")):
                art = ROOT / "local" / "pc-art" / game.pop(kind, "-")
                out = bundle / folder / f"{game['id']}.jpg"
                if art.is_file() and (not out.exists() or out.stat().st_mtime < art.stat().st_mtime):
                    out.parent.mkdir(parents=True, exist_ok=True)
                    subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "85", "-Z", side,
                                    str(art), "--out", str(out)], check=True, capture_output=True)
            catalog.append(game)
            print(f"{game['id']}: opens {game['launch']}")
    if not NO_PORTS and not any("app" not in game for game in catalog):
        raise SystemExit("None of the ports was found next to this folder")
    icon = next((ROOT / "local/AppIcon.xcassets/AppIcon.appiconset").glob("*.png"), None)
    if icon:
        cut_out(icon, bundle / "mark.png")
        cut_out(icon, bundle / "launch@3x.png", 540)  # Launch.storyboard's
        app_icons(icon, bundle / "icons")
    copy(ROOT / "ios-app" / "discord.png", bundle / "discord.png")
    copy(ROOT / "ios-app" / "suggested_apps.json", bundle / "suggested_apps.json")  # the Add App page's list
    copy(ROOT / "ios-app" / "free_games.json", bundle / "free_games.json")  # the Store's
    copy(ROOT / "ios-app" / "github.png", bundle / "github.png")
    for one in sorted((ROOT / "ios-app" / "consoles").iterdir()):  # photos, and whose they are
        if one.suffix in (".heic", ".json"):
            copy(one, bundle / "consoles" / one.name)
    write(bundle / "Licenses.json", json.dumps(licenses(), indent=1))
    write(bundle / "games.json", json.dumps(catalog, indent=1))
    write(STAGE / "games.cmake", "\n".join(cmake) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
