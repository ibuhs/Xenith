#!/usr/bin/env python3
"""Copies what Xenith needs of NX2Apple into a folder and makes the changes Xenith needs there.

NX2Apple itself stays as it was fetched. Every change names the text it replaces and stops when NX2Apple no
longer has it, so a newer version is either staged completely or not at all.
  usage: stage.py <NX2Apple> <output folder>
"""

import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent


def change(path: Path, *changes: tuple[str, str]) -> None:
    text = path.read_text(encoding="utf-8")
    for before, after in changes:
        if text.count(before) != 1:
            sys.exit(f"stage.py: {path.name} has this {text.count(before)} times, not once:\n{before}")
        text = text.replace(before, after)
    path.write_text(text, encoding="utf-8")


def cut(path: Path, start: str, end: str | None) -> str:
    text = path.read_text(encoding="utf-8")
    if text.count(start) != 1 or (end and text.count(end) != 1):
        sys.exit(f"stage.py: {path.name} no longer has the part from '{start}'")
    text = text[text.index(start):]
    return text[:text.index(end)] if end else text


def main() -> None:
    source, out = Path(sys.argv[1]) / "frontend-ios", Path(sys.argv[2])
    app, package, code = source / "Shell/App", out / "Package", out / "Code"
    for folder in (package, code):
        shutil.rmtree(folder, ignore_errors=True)
    code.mkdir(parents=True)
    for name in ("ShellUI", "ShellControllers", "ShellHost"):
        shutil.copytree(source / "Sources" / name, package / "Sources" / name)
    shutil.copy(source.parent / "LICENSE", out / "NX2Apple-LICENSE.txt")

    # The package without its demo and tests.
    (package / "Package.swift").write_text("""// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ShellUI", platforms: [.iOS(.v26)],
    products: [.library(name: "ShellUI", targets: ["ShellUI"]), .library(name: "ShellControllers", targets: ["ShellControllers"]),
               .library(name: "ShellHost", targets: ["ShellHost"])],
    targets: [
        .target(name: "ShellUI", resources: [.process("Resources")]),
        .target(name: "ShellControllers", dependencies: ["ShellUI"]),
        .target(name: "ShellHost", dependencies: ["ShellUI", "ShellControllers"], resources: [.process("Resources")])
    ])
""", encoding="utf-8")

    # Xenith's green where NX2Apple has its cream.
    change(package / "Sources/ShellUI/ShellStyle.swift",
           ("static let cream = Color(red: 1, green: 0.94, blue: 0.84)", "static let cream = Color(red: 0.55, green: 0.98, blue: 0.10)"))

    # Only NX2Apple's menus are shown, over Xenith's library: its own library stays hidden, and the page
    # closes with the last menu.
    change(package / "Sources/ShellUI/LibraryView.swift",
           ("    @State var cheatsGameID: String?\n", "    @State var cheatsGameID: String?\n    var menusOnly = false\n"),
           ("                activityLog: ActivityLogSnapshot = .empty, initialActivityLogOpen: Bool = false) {",
            "                activityLog: ActivityLogSnapshot = .empty, initialActivityLogOpen: Bool = false,\n"
            "                initialCheatsGameID: String? = nil, menusOnly: Bool = false) {\n"
            "        self.menusOnly = menusOnly\n        _cheatsGameID = State(initialValue: initialCheatsGameID)"),
           ("            .toolbar { libraryToolbarItems }", "            .toolbar { if !menusOnly { libraryToolbarItems } }"),
           ("                if layout.isCoverFlow, let selected { CoverFlowBackdrop(game: selected.game) } else { ShellPalette.background.ignoresSafeArea() }\n"
            "                if games.isEmpty {",
            "                if menusOnly { Color.black.ignoresSafeArea() } else if layout.isCoverFlow, let selected { CoverFlowBackdrop(game: selected.game) } else { ShellPalette.background.ignoresSafeArea() }\n"
            "                if menusOnly {\n                    EmptyView()\n                } else if games.isEmpty {"))
    view = package / "Sources/ShellHost/ShellHostView.swift"
    change(view,
           ("    private let initialActivityLogOpen: Bool\n",
            "    private let initialActivityLogOpen: Bool\n    private let initialCheatsGameID: String?\n"
            "    private let initialShellSettingsOpen: Bool\n    private let initialControllersOpen: Bool\n"
            "    private let onMenusClosed: (() -> Void)?\n"),
           ("initialDetailOpen: Bool = false, initialActivityLogOpen: Bool = false) {",
            "initialDetailOpen: Bool = false, initialActivityLogOpen: Bool = false,\n"
            "                initialCheatsGameID: String? = nil, initialShellSettingsOpen: Bool = false, initialControllersOpen: Bool = false,\n"
            "                onMenusClosed: (() -> Void)? = nil) {\n"
            "        self.initialCheatsGameID = initialCheatsGameID\n        self.initialShellSettingsOpen = initialShellSettingsOpen\n"
            "        self.initialControllersOpen = initialControllersOpen\n        self.onMenusClosed = onMenusClosed"),
           ("_libraryModalPresented = State(initialValue: initialDetailOpen)",
            "_libraryModalPresented = State(initialValue: initialDetailOpen || initialCheatsGameID != nil || initialShellSettingsOpen || initialControllersOpen)"),
           ("initialSelection: initialSelection, initialDetailOpen: initialDetailOpen, globalPadMap:",
            "initialSelection: initialSelection, initialDetailOpen: initialDetailOpen,\n"
            "                            initialControllersOpen: initialControllersOpen, initialShellSettingsOpen: initialShellSettingsOpen, globalPadMap:"),
           ("                            initialActivityLogOpen: initialActivityLogOpen)\n",
            "                            initialActivityLogOpen: initialActivityLogOpen,\n"
            "                            initialCheatsGameID: initialCheatsGameID, menusOnly: onMenusClosed != nil)\n"),
           ("            .onAppear { model.startControllers() }\n",
            "            .task(id: nothingOpen) {\n"
            "                // One menu may follow another, and a game may be starting.\n"
            "                try? await Task.sleep(for: .milliseconds(450))\n"
            "                if !Task.isCancelled, nothingOpen { onMenusClosed?() }\n            }\n"
            "            .onAppear { model.startControllers() }\n"),
           ("    private var activeNoticeHost: ShellNoticeHost {",
            "    private var nothingOpen: Bool {\n"
            "        !libraryModalPresented && activeHostSheet == nil && model.notice == nil && !model.launchingGame && model.config.activeRunningGameID() == nil\n"
            "    }\n\n    private var activeNoticeHost: ShellNoticeHost {"))
    text = view.read_text(encoding="utf-8").replace('hostText("NX2Apple")', '"Xenith"')
    view.write_text(text, encoding="utf-8")

    # The way to a game from the home screen needs a link that Xenith does not answer yet.
    model = package / "Sources/ShellHost/ShellHostModel.swift"
    start = model.read_text(encoding="utf-8")
    first, last = "            onCopyShortcutURL: { [weak self] id in", "            onSaveCustomCover: { [weak self] id, jpegData in"
    if start.count(first) != 1 or start.count(last) != 1:
        sys.exit("stage.py: ShellHostModel.swift no longer has the home screen actions")
    model.write_text(start[:start.index(first)] + start[start.index(last):], encoding="utf-8")

    # The launch code, without NX2Apple's app around it.
    for name in ("SegSnap.h", "ShellEngine.h", "ShellGlue.h", "ShellOrientation.h", "ShellSnap.h"):
        shutil.copy(app / name, code)
    main_file = code / "ShellMain.m"
    text = (app / "ShellMain.m").read_text(encoding="utf-8")
    end = "@interface App : UIResponder <UIApplicationDelegate>"
    if text.count(end) != 1:
        sys.exit("stage.py: ShellMain.m no longer has its app delegate")
    main_file.write_text(text[:text.index(end)] + (HERE / "Window.m").read_text(encoding="utf-8"), encoding="utf-8")
    change(main_file,
           ('#import "DmShell-Swift.h"', '#import <XenithSwitch/XenithSwitch-Swift.h>\n#include <sys/sysctl.h>\n\nstatic UIWindow *g_game_window;\nstatic NSString *g_root_folder;'),
           ("static UIWindow *shell_key_window(void) {\n", "static UIWindow *shell_key_window(void) {\n    if (g_game_window) return g_game_window;\n"),
           ("static NSString *documents(void) { return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0]; }",
            "static NSString *documents(void) { return g_root_folder; }"),
           # A game built with NX 18 is compiled for the A20: older chips stop at its first new instruction, so it is not even loaded there.
           ("    // dlopen + dlsym + dladdr verify the framework's image",
            "    if (XenithSwitchNeedsNewerChip(@(executable).stringByDeletingLastPathComponent)) {\n"
            "        fprintf(stderr, \"[RED] boot: %s is built for the A20\\n\", executable);\n"
            "        return \"This game needs an iPhone Duo, or an iPhone 18 or later.\";\n    }\n"
            "    // dlopen + dlsym + dladdr verify the framework's image"),
           ("static UIWindow *shell_key_window(void) {\n    if (g_game_window)",
            "BOOL XenithSwitchNeedsNewerChip(NSString *framework) {\n"
            "    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[framework stringByAppendingPathComponent:@\"Info.plist\"]];\n"
            "    int has = 0; size_t size = sizeof has;\n"
            "    if (sysctlbyname(\"hw.optional.arm.FEAT_CSSC\", &has, &size, NULL, 0)) has = 0;\n"
            "    return [info[@\"DMDevice\"] isEqual:@\"iphone\"] && !has;\n}\n"
            "static UIWindow *shell_key_window(void) {\n    if (g_game_window)"))

    launcher = cut(app / "ShellApp.swift", "/// The real launcher: one game per process.", "/// The library's root controller, for ShellMain.m's scene delegate.")
    (code / "Launcher.swift").write_text("import Foundation\nimport ShellHost\nimport UIKit\n\n" + launcher, encoding="utf-8")
    change(code / "Launcher.swift",
           ("let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]", "let documents = SwitchFolder.root"),
           ("appResources: Bundle.main.resourceURL ?? bundleURL", "appResources: SwitchFolder.resources"))
    for name in ("XenithSwitch.swift", "XenithSwitch.h", "XenithSwitchPart.h"):
        shutil.copy(HERE / name, code)


if __name__ == "__main__":
    main()
