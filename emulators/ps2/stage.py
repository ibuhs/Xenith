#!/usr/bin/env python3
"""Copies ARMSX2's source into a work folder and makes the changes it needs to run inside Xenith.

ARMSX2 itself is not changed. Every change names the text it replaces and stops when the source no longer has it
exactly once (or, for the changes made all over, at all), so a newer ARMSX2 is either staged completely or not at
all. Files are copied as clones (no extra space) and a changed file is written only when its text differs, so a
second run does not make the build start over.
  usage: stage.py <ARMSX2 folder> <work folder>
"""

import re
import subprocess
import sys
from pathlib import Path

# Not copied: git's data, ARMSX2's own builds and the files the Mac makes.
SKIP = {".git", ".DS_Store", "platforms/ios/build"}
IOS = "platforms/ios"


def copy_tree(source: Path, out: Path, rel: str = "") -> None:
    out.mkdir(parents=True, exist_ok=True)
    for entry in sorted(source.iterdir()):
        name = f"{rel}{entry.name}"
        if entry.name in SKIP or name in SKIP:
            continue
        target = out / entry.name
        if entry.is_dir() and not entry.is_symlink():
            holds_skipped = any(s.startswith(f"{name}/") for s in SKIP)
            if holds_skipped or (target.is_dir() and not target.is_symlink()):
                copy_tree(entry, target, f"{name}/")  # look inside: for what is left out, or new since
            elif not target.exists():
                subprocess.run(["cp", "-cRp", str(entry), str(target)], check=True)
        elif not target.exists() and not target.is_symlink():
            subprocess.run(["cp", "-cp", str(entry), str(target)], check=True)


def write(target: Path, text: str) -> None:
    if not target.exists() or target.read_text(encoding="utf-8") != text:
        if target.exists():
            target.unlink()  # a clone shares its blocks with the original until written
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")


def change(source: Path, out: Path, name: str, *changes: tuple[str, str]) -> None:
    text = (source / name).read_text(encoding="utf-8")
    for before, after in changes:
        if text.count(before) != 1:
            sys.exit(f"stage.py: {name} has this {text.count(before)} times, not once:\n{before}")
        text = text.replace(before, after)
    write(out / name, text)


# Declared at the top of every Objective-C file of ARMSX2's app code that the changes below touch. The app ARMSX2
# builds on its own from the same sources still links: the C functions have weak stand-ins in XenithPS2Hooks.mm,
# and the class methods are only messages. XenithPS2.mm, Xenith's side of the part, defines them all.
OBJC_DECLARATIONS = """// Xenith: the part's own settings, files and bundle, in place of the app's (see Xenith's emulators/ps2).
#import <Foundation/Foundation.h>
@interface NSUserDefaults (XenithPS2)
@property(class, readonly) NSUserDefaults* xenithPS2Defaults;
@end
@interface NSBundle (XenithPS2)
@property(class, readonly) NSBundle* xenithPS2Bundle;
@end
#ifdef __cplusplus
extern "C"
#endif
NSArray<NSString*>* XenithPS2SearchPaths(NSSearchPathDirectory directory, NSSearchPathDomainMask domain, BOOL expand);
"""

# ARMSX2's app code (Swift) uses the app's defaults, bundle and folders; inside Xenith it gets its own of each,
# defined in Swift/Xenith/XenithPS2Storage.swift below.
SWIFT_EVERYWHERE = [
    (r"\bUserDefaults\.standard\b", "UserDefaults.xenithPS2"),
    (r"UserDefaults = \.standard\b", "UserDefaults = .xenithPS2"),
    (r"\bBundle\.main\b", "Bundle.xenithPS2"),
    (r'@AppStorage\(("[^"]*")\)', r"@AppStorage(\1, store: .xenithPS2)"),
    (r"\bURL\.applicationSupportDirectory\b", "URL.xenithPS2ApplicationSupport"),
    (r"\bURL\.cachesDirectory\b", "URL.xenithPS2Caches"),
    (r"\bURL\.documentsDirectory\b", "URL.xenithPS2Documents"),
    (r"\b[A-Za-z]+(\.default)?\.urls\(for: \.cachesDirectory, in: \.userDomainMask\)", "[URL.xenithPS2Caches]"),
    (r"URL = \.documentsDirectory\b", "URL = .xenithPS2Documents"),
    (r"\bNSHomeDirectory\(\)", "URL.xenithPS2Library.path"),
]
# What may not be left after them: the app's own of each.
SWIFT_LEFT = [r"\bUserDefaults\.standard\b", r"UserDefaults = \.standard\b", r"\bBundle\.main\b",
              r'@AppStorage\("[^"]*"\)', r"\.applicationSupportDirectory\b", r"\.cachesDirectory\b",
              r"\.documentsDirectory\b", r"\.documentDirectory\b", r"\bNSHomeDirectory\(\)"]

OBJC_EVERYWHERE = [
    ("[NSUserDefaults standardUserDefaults]", "NSUserDefaults.xenithPS2Defaults"),
    ("[NSBundle mainBundle]", "NSBundle.xenithPS2Bundle"),
    ("NSSearchPathForDirectoriesInDomains(", "XenithPS2SearchPaths("),
]

SWIFT_STORAGE = """// Xenith: ARMSX2's settings, files and bundle inside Xenith (see Xenith's emulators/ps2/stage.py, which puts these
// names in place of UserDefaults.standard, Bundle.main and the app's folders all over ARMSX2's Swift code).

import Foundation

// UserDefaults.xenithPS2 and Bundle.xenithPS2 are the bridging header's xenithPS2Defaults and xenithPS2Bundle,
// which Swift imports under these names.

extension URL {
    private static func xenithPS2Folder(_ directory: FileManager.SearchPathDirectory) -> URL {
        URL(fileURLWithPath: XenithPS2SearchPaths(directory, .userDomainMask, true).first ?? NSTemporaryDirectory(),
            isDirectory: true)
    }
    static var xenithPS2Documents: URL { xenithPS2Folder(.documentDirectory) }
    static var xenithPS2ApplicationSupport: URL { xenithPS2Folder(.applicationSupportDirectory) }
    static var xenithPS2Caches: URL { xenithPS2Folder(.cachesDirectory) }
    static var xenithPS2Library: URL { xenithPS2Folder(.libraryDirectory) }
}
"""

# What Xenith's side of the part (XenithPS2.mm) calls in ARMSX2's Swift code: one class with a plain Objective-C
# name, so the part's glue can name it.
SWIFT_PAGES = """// Xenith: what Xenith's side of the part (emulators/ps2/XenithPS2.mm) asks of ARMSX2's Swift code.

import SwiftUI
import UIKit

extension Notification.Name {
    /// Sent with the number of a tab of ARMSX2's menu (0 Games, 1 BIOS, 2 Settings) to show it.
    static let xenithPS2ShowMenuTab = Notification.Name("XenithPS2ShowMenuTab")
    /// Opens the running game's own menu.
    static let xenithPS2OpenGameMenu = Notification.Name("XenithPS2OpenGameMenu")
}

@objc(XenithPS2Pages)
@MainActor
final class XenithPS2Pages: NSObject {
    /// Starts a game of the library by its file name (or path, for one in a linked folder). False when ARMSX2
    /// did not take it now; it may still start it after turning JIT on.
    @objc static func play(_ bootName: String) -> Bool {
        GameSession.shared.bootGame(isoName: bootName)
    }

    @objc static func stop() {
        GameSession.shared.cancelPendingJITGameBoot()
        if GameSession.shared.runningGameName != nil {
            GameSession.shared.returnToMenu()
            GameSession.shared.stopGame()
        }
    }

    @objc static var runningGame: String? { GameSession.shared.runningGameName }
    @objc static var waitsForJIT: Bool { GameSession.shared.pendingJITGameBoot != nil || DeveloperConnection.shared.isEnabling }
    @objc static var jitStatus: String { DeveloperConnection.shared.status }

    @objc static func suppressAutomaticGameStartup() {
        SwiftUIHost.suppressAutomaticGameStartup()
    }

    /// TV mode: ARMSX2's own page for a second screen, in a view of Xenith's there; nil brings the game back.
    private static var television: UIViewController?

    @objc static func showPicture(in place: UIView?) {
        if let television, television.view.superview !== place {
            SwiftUIHost.setExternalDisplayConnected(false)
            television.view.removeFromSuperview()
            self.television = nil
        }
        guard let place else { return }
        if television == nil {
            let page = SwiftUIHost.createExternalDisplayController()
            page.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            place.addSubview(page.view)
            television = page
            SwiftUIHost.setExternalDisplayConnected(true)
        }
        television?.view.frame = place.bounds
    }

    @objc static func openGameMenu() {
        NotificationCenter.default.post(name: .xenithPS2OpenGameMenu, object: nil)
    }

    @objc static func showMenuTab(_ tab: Int) {
        NotificationCenter.default.post(name: .xenithPS2ShowMenuTab, object: tab)
    }

    /// The games ARMSX2 lists: file name, path, whether in a linked folder, and what it knows of the disc.
    @objc static func games() -> [[String: Any]] {
        var seen = Set<String>()
        return ARMSX2Bridge.availableISOEntries().compactMap { entry -> [String: Any]? in
            guard let name = entry[.name] as? String, let path = entry[.path] as? String,
                  !name.lowercased().hasSuffix(".elf"), seen.insert(name).inserted else { return nil }
            let external = (entry[.external] as? NSNumber)?.boolValue == true
            let bootName = external ? path : name
            let metadata = ARMSX2Bridge.gameMetadata(forISO: bootName)
            var game: [String: Any] = ["name": name, "path": path, "boot": bootName, "external": external]
            if let title = metadata[.title], !title.isEmpty { game["title"] = title }
            if let serial = metadata[.serial], !serial.isEmpty { game["serial"] = serial }
            if let cover = CoverStore.shared.coverURL(forGameName: name, gamePath: URL(fileURLWithPath: path),
                                                      metadata: metadata) {
                game["cover"] = cover.path
            }
            return game
        }
    }

    /// The panel of a game's own settings (ARMSX2's, as its library opens it), or nil when it is not in the
    /// library.
    @objc static func gameSettings(_ path: String, done: @escaping () -> Void) -> UIViewController? {
        guard let game = games().first(where: { ($0["path"] as? String) == path }),
              let name = game["name"] as? String else { return nil }
        let external = game["external"] as? Bool ?? false
        let metadata = ARMSX2Bridge.gameMetadata(forISO: game["boot"] as? String ?? name)
        let entry = ISOEntry(
            name: name,
            fileURL: URL(fileURLWithPath: path),
            bootPath: external ? path : nil,
            coverURL: nil,
            coverSignature: nil,
            metadata: metadata,
            size: 0,
            isFavorite: false,
            isExternal: external,
            sourceName: nil,
            hasOwnSettings: ARMSX2Bridge.hasOwnSettings(forSerial: metadata[.serial] ?? "", crc: metadata[.crc] ?? ""),
            displayNameOverride: nil
        )
        let controller = UIHostingController(rootView: LibraryPerGameSettingsOverlay(
            game: entry, preloadedSettings: nil, initiallySelectsShaders: false, controllerInput: nil, onDone: done))
        controller.view.backgroundColor = .clear
        controller.modalPresentationStyle = .overFullScreen
        return controller
    }

    @objc static func refreshLibrary() {
        GameLibrarySnapshot.shared.markLibraryRefreshNeeded()
    }

    /// A game's cover: ARMSX2's own, fetched from its cover source (by the disc's serial) when it has none. `done`
    /// gets the picture's file, or nil.
    private static var coverQueue: Task<Void, Never>?

    @objc static func cover(_ path: String, done: @escaping @Sendable (String?) -> Void) {
        guard let game = games().first(where: { ($0["path"] as? String) == path }),
              let name = game["name"] as? String else { done(nil); return }
        if let cover = game["cover"] as? String { done(cover); return }
        let file = URL(fileURLWithPath: path)
        let metadata = ARMSX2Bridge.gameMetadata(forISO: game["boot"] as? String ?? name)
        guard !(metadata[.serial] ?? "").isEmpty else { done(nil); return }
        // One download at a time: CoverStore skips a request while another runs (its own at start, or Xenith's
        // for another game).
        let previous = coverQueue
        coverQueue = Task { @MainActor in
            await previous?.value
            while CoverStore.shared.isDownloadingCovers {
                try? await Task.sleep(for: .milliseconds(200))
            }
            if CoverStore.shared.coverURL(forGameName: name, gamePath: file, metadata: metadata) == nil {
                _ = await CoverStore.shared.downloadMissingCovers(
                    for: [CoverGameInfo(name: name, fileURL: file, metadata: metadata, hasCover: false)], showResult: false)
            }
            done(CoverStore.shared.coverURL(forGameName: name, gamePath: file, metadata: metadata)?.path)
        }
    }

    /// A controller's button presses for ARMSX2's menus (ARMSX2's own app routes them from its UIApplication).
    @objc(handlePresses:) static func handlePresses(_ event: UIPressesEvent) -> Bool {
        SwiftUIHost.handleControllerPressesEvent(event)
    }
}
"""

# Weak stand-ins, so that ARMSX2's own app still links from the staged sources; XenithPS2.mm's replace them.
OBJC_HOOKS = """// Xenith: weak stand-ins for what Xenith's side of the part (emulators/ps2/XenithPS2.mm) defines.
#import <Foundation/Foundation.h>

extern "C" {
__attribute__((weak)) NSArray<NSString*>* XenithPS2SearchPaths(NSSearchPathDirectory directory,
                                                               NSSearchPathDomainMask domain, BOOL expand) {
  return NSSearchPathForDirectoriesInDomains(directory, domain, expand);
}
__attribute__((weak)) BOOL XenithPS2HostProvidesJIT(void) {
  return NO;
}
__attribute__((weak)) BOOL XenithPS2MenuShown(void) {
  return YES;
}
__attribute__((weak)) void XenithPS2AttachJIT(void (^done)(BOOL attached, NSString* problem)) {
  done(NO, @"No JIT helper.");
}
}
"""


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    source, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    if not (source / IOS / "Runtime/SceneDelegate.mm").exists():
        sys.exit(f"stage.py: {source} is not ARMSX2")
    copy_tree(source, out)

    # --- The core ---

    change(source, out, "pcsx2/GS/Renderers/Metal/GSMTLDeviceInfo.mm",
           # The renderer's shaders are in the part's framework, not in Xenith's bundle.
           ('\tNSString* path = [[NSBundle mainBundle] pathForResource:name ofType:@"metallib"];\n',
            '\tClass part = NSClassFromString(@"XenithPS2Pages");  // Xenith: the part holds the shaders\n'
            '\tNSBundle* bundle = part ? [NSBundle bundleForClass:part] : [NSBundle mainBundle];\n'
            '\tNSString* path = [bundle pathForResource:name ofType:@"metallib"];\n'))

    change(source, out, "common/Darwin/DarwinMisc.cpp",
           # JIT is ready only while Xenith's helper is attached for this emulator, or once the code region is
           # prepared. CS_DEBUGGED alone says nothing in Xenith: it stays set after the Xbox 360 emulator was
           # given JIT, and preparing a region then, with no debugger, ends in SIGTRAP.
           ("bool DarwinMisc::IsJITAvailable()\n{\n#if TARGET_OS_SIMULATOR\n\treturn true;\n#elif TARGET_OS_IPHONE\n",
            "extern \"C\" __attribute__((weak)) bool XenithPS2MayPrepareJIT(void) { return true; }\n"
            "#include <atomic>\n"
            "// Xenith: the helper has registered the code region (set before the region's addresses are kept, which\n"
            "// a game's start may ask for first).\n"
            "static std::atomic<bool> s_xenith_registered{false};\n\n"
            "bool DarwinMisc::IsJITAvailable()\n{\n#if TARGET_OS_SIMULATOR\n\treturn true;\n#elif TARGET_OS_IPHONE\n"
            "\tif (g_code_rw_base == 0 && !s_xenith_registered.load() && !XenithPS2MayPrepareJIT())\n\t{\n"
            "\t\tstd::fprintf(stderr, \"@@JIT_DETECT@@ result=UNAVAILABLE reason=xenith_no_helper\\n\");\n"
            "\t\treturn false;\n\t}\n"),
           # StikDebug drops the high bits of the region's address on iOS 27 (XeniOS's jit_memory_ios.cc), so the
           # code region goes below 8 GB, into room taken while the part loads: by the time a game starts Xenith,
           # its games and the other emulators may have left none there.
           ("void* DarwinMisc::MmapCodeDualMap(size_t size)\n{\n",
            "#if TARGET_OS_IPHONE && !TARGET_OS_SIMULATOR\n"
            + (Path(__file__).resolve().parent.parent / "XenithJITRoom.h").read_text(encoding="utf-8").replace("#pragma once\n", "") +
            "extern \"C\" __attribute__((weak)) void XenithPS2Trace(const char*, ...) {}\n"
            "namespace {\n"
            "constexpr uintptr_t kXenithLowLimit = uintptr_t(1) << 33;\n"
            "constexpr size_t kXenithLowSize = size_t(320) << 20;\n"
            "void* XenithMapLow(size_t size, int prot)\n{\n"
            "\tfor (uintptr_t hint = uintptr_t(1) << 32; hint + size <= kXenithLowLimit; hint += uintptr_t(1) << 24)\n\t{\n"
            "\t\tvoid* p = mmap(reinterpret_cast<void*>(hint), size, prot, MAP_ANON | MAP_PRIVATE, -1, 0);\n"
            "\t\tif (p == MAP_FAILED)\n\t\t\tcontinue;\n"
            "\t\tif (reinterpret_cast<uintptr_t>(p) + size <= kXenithLowLimit)\n\t\t\treturn p;\n"
            "\t\tmunmap(p, size);\n\t}\n\treturn nullptr;\n}\n"
            "void* s_xenith_low = XenithMapLow(kXenithLowSize, PROT_NONE);\n"
            "void* const s_xenith_low_start = s_xenith_low;  // given back to s_xenith_low when the region is freed\n"
            # The region comes from Xenith's JIT room, as the other emulators' do (XenithJITRoomBorrow): the room is
            # taken before main(), and the 320 MB this part tried to reserve for itself as it loaded was gone by then
            # on the Duo, so the region landed above 8 GB, where the debugger cannot prepare it (2026-12-19). Once
            # prepared it stays this part's for the session, and later games use it as it is.
            "void* s_xenith_room = nullptr;\n"
            "size_t s_xenith_room_size = 0;\n"
            "bool s_xenith_room_prepared = false;  // the debugger prepared it for an earlier game\n"
            "bool s_xenith_reuse = false;  // this game's region is that one\n"
            "void* XenithMapCode(size_t size)\n{\n"
            "\ts_xenith_reuse = false;\n"
            "\tif (s_xenith_room && s_xenith_room_prepared && size <= s_xenith_room_size)\n\t{\n"
            "\t\ts_xenith_reuse = true;\n"
            "\t\tstd::fprintf(stderr, \"@@JIT_ALLOC@@ xenith_room_again rx=%p\\n\", s_xenith_room);\n"
            "\t\treturn s_xenith_room;\n\t}\n"
            "\tif (s_xenith_room && size <= s_xenith_room_size)  // not prepared last time\n\t\treturn s_xenith_room;\n"
            "\tif (!s_xenith_room)\n\t{\n"
            "\t\tsize_t granted = size;\n"
            "\t\tvoid* start = XenithRoomBorrow(&granted, \"PlayStation 2\");\n"
            "\t\tif (start && granted >= size)\n\t\t{\n"
            "\t\t\ts_xenith_room = start;\n\t\t\ts_xenith_room_size = size;\n"
            "\t\t\tstd::fprintf(stderr, \"@@JIT_ALLOC@@ xenith_room rx=%p\\n\", start);\n"
            "\t\t\treturn start;\n\t\t}\n"
            "\t\tXenithPS2Trace(\"ps2: JIT: no share of Xenith's room (%zu MB granted)\", start ? granted >> 20 : size_t(0));\n"
            "\t}\n"
            "\tif (s_xenith_low && size <= kXenithLowSize)\n\t{\n"
            "\t\tvoid* p = mmap(s_xenith_low, size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);\n"
            "\t\tif (p != MAP_FAILED)\n\t\t{\n\t\t\ts_xenith_low = nullptr;\n"
            "\t\t\tstd::fprintf(stderr, \"@@JIT_ALLOC@@ xenith_low rx=%p\\n\", p);\n\t\t\treturn p;\n\t\t}\n\t}\n"
            "\treturn mmap(nullptr, size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE, -1, 0);\n}\n"
            # The debugger prepares the region in 64 MB pieces, each answered with its own address, as Xenith's
            # GameCube and Wii part does. Asked for all 304 MB at once, it answered, but the self-test then found
            # the region's last page would not execute, and every game fell back to the interpreter (2026-12-18).
            "constexpr size_t kXenithPiece = size_t(64) << 20;\n"
            "__attribute__((noinline, optnone, naked)) void* XenithPrepare(void* address, size_t size)\n{\n"
            "\tasm(\"mov x16, #1\\n\"\n\t    \"brk #0xf00d\\n\"\n\t    \"ret\");\n}\n"
            "bool XenithPrepareInPieces(void* region, size_t size)\n{\n"
            "\tif (region == s_xenith_room)  // Xenith has the debugger prepare what no emulator before had prepared\n\t\treturn XenithRoomPrepare(region, size);\n"
            "\tfor (size_t done = 0; done < size; done += kXenithPiece)\n\t{\n"
            "\t\tu8* piece = static_cast<u8*>(region) + done;\n"
            "\t\tconst size_t length = std::min(kXenithPiece, size - done);\n"
            "\t\tconst auto asked = std::chrono::steady_clock::now();\n"
            "\t\tvoid* answer = XenithPrepare(piece, length);\n"
            "\t\tconst long long took = std::chrono::duration_cast<std::chrono::milliseconds>(\n"
            "\t\t\tstd::chrono::steady_clock::now() - asked).count();\n"
            "\t\tXenithPS2Trace(\"ps2: JIT: %zu MB at %p prepared, debugger answered %p after %lld ms\", length >> 20,\n"
            "\t\t\tstatic_cast<void*>(piece), answer, took);\n"
            "\t\tif (answer != piece)\n\t\t\treturn false;\n\t}\n\treturn true;\n}\n"
            "} // namespace\n#endif\n\n"
            "void* DarwinMisc::MmapCodeDualMap(size_t size)\n{\n"),
           ("\t\treturn ptr;\n\t}\n\n\tvoid* rx_ptr = mmap(nullptr, size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE, -1, 0);\n",
            "\t\treturn ptr;\n\t}\n\n\tvoid* rx_ptr = XenithMapCode(size);\n"),
           ("\t\t\t\t\tJIT26PrepareRegion(rx_ptr, size);\n"
            "\t\t\t\t\tstd::fprintf(stderr, \"@@JIT_ALLOC@@ txm_register_universal_ok\\n\");\n",
            "\t\t\t\t\tconst bool xenith_prepared = XenithPrepareInPieces(rx_ptr, size);  // Xenith\n"
            "\t\t\t\t\ts_xenith_registered = xenith_prepared;\n"
            "\t\t\t\t\tstd::fprintf(stderr, \"@@JIT_ALLOC@@ txm_register_universal_ok\\n\");\n"),
           # The region prepared for an earlier game is used as it is; a debugger attached meanwhile is let go.
           ("\t\tbool brk_ok = false;\n\t\tif (useLegacy)\n",
            "\t\tbool brk_ok = false;\n"
            "\t\tif (s_xenith_reuse)  // Xenith\n\t\t{\n"
            "\t\t\tbrk_ok = true;\n"
            "\t\t\tXenithPS2Trace(\"ps2: JIT: the region prepared for an earlier game is used again\");\n"
            "\t\t\tif (XenithPS2MayPrepareJIT() && sigsetjmp(s_alloc_brk_jmp, 1) == 0)\n\t\t\t\tJIT26Detach();\n"
            "\t\t}\n"
            "\t\telse if (useLegacy)\n"),
           # A region the debugger did not prepare is not used: the game falls back to the interpreter at once.
           ("\t\t\t\t\t\tJIT26Detach();\n\t\t\t\t\t\tuniversal_ok.store(true);\n",
            "\t\t\t\t\t\tJIT26Detach();\n\t\t\t\t\t\tuniversal_ok.store(xenith_prepared);\n"),
           # The self-test's answer also in Xenith's log.
           ("\tconst bool ok = value == 42;\n",
            "\tconst bool ok = value == 42;\n"
            "\tXenithPS2Trace(\"ps2: JIT: self-test %s (value %d, signal %d)\", ok ? \"passed\" : \"failed\", value,\n"
            "\t\tstatic_cast<int>(s_selftest_signal));\n"),
           # A freed region's low room is reserved again for the next one, which the helper must register anew.
           ("\tif (rx_ptr)\n\t\tmunmap(rx_ptr, size);\n#if TARGET_OS_IPHONE\n\ts_legacy_code_base = nullptr;",
            "#if TARGET_OS_IPHONE && !TARGET_OS_SIMULATOR\n"
            "\tif (rx_ptr && rx_ptr == s_xenith_room)\n\t{\n"
            "\t\t// Prepared code can be neither unmapped nor mapped over: kept, prepared, for the next game.\n"
            "\t\ts_xenith_room_prepared = s_xenith_registered.load();\n"
            "\t\trx_ptr = nullptr;\n\t}\n"
            "\telse\n\t\ts_xenith_registered = false;\n"
            "\tif (rx_ptr && rx_ptr == s_xenith_low_start &&\n"
            "\t\tmmap(rx_ptr, kXenithLowSize, PROT_NONE, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0) != MAP_FAILED)\n"
            "\t{\n\t\ts_xenith_low = rx_ptr;\n\t\trx_ptr = nullptr;\n\t}\n#endif\n"
            "\tif (rx_ptr)\n\t\tmunmap(rx_ptr, size);\n#if TARGET_OS_IPHONE\n\ts_legacy_code_base = nullptr;"))

    # --- ARMSX2's app code ---

    change(source, out, f"{IOS}/Runtime/AppDelegate.mm",
           # Background tasks can only be registered while the app launches; Xenith starts ARMSX2 later, and its
           # own JIT pairing does not run here.
           ("    [ARMSX2DeveloperConnectionLaunch registerBackgroundTasks];\n",
            "    // Xenith: no background tasks (registered only while an app launches)\n"))

    change(source, out, f"{IOS}/Runtime/SceneDelegate.mm",
           # Xenith's app has no external display scene to register.
           ("#if defined(__IPHONE_27_0) && !TARGET_OS_MACCATALYST\n"
            "        // Starting in iOS 27, UIKit only connects this scene for a registered accessory.\n",
            "#if 0  // Xenith: no external display scene\n"
            "        // Starting in iOS 27, UIKit only connects this scene for a registered accessory.\n"))

    change(source, out, f"{IOS}/Runtime/RuntimeSettings.mm",
           # Xenith's JIT helper runs StikJIT's universal script, so ARMSX2 always speaks its protocol.
           ("std::string ARMSX2ResolveJITScriptProtocol()\n{\n    std::string jitProtocol = ARMSX2DefaultJITScriptProtocol();\n",
            "std::string ARMSX2ResolveJITScriptProtocol()\n{\n"
            "    if ((true)) return \"universal\";  // Xenith: its helper runs the universal script\n"
            "    std::string jitProtocol = ARMSX2DefaultJITScriptProtocol();\n"))

    change(source, out, f"{IOS}/Bridge/ARMSX2-Bridging-Header.h",
           ('#import "ARMSX2Bridge.h"\n',
            '#import "ARMSX2Bridge.h"\n\n'
            "// Xenith (see Xenith's emulators/ps2): JIT through Xenith's helper, and the part's own settings, files and\n"
            "// bundle.\n"
            "BOOL XenithPS2HostProvidesJIT(void);\n"
            "BOOL XenithPS2MenuShown(void);  // ARMSX2's window is on screen, not hidden behind Xenith's library\n"
            "void XenithPS2AttachJIT(void (^_Nonnull done)(BOOL attached, NSString* _Nullable problem));\n"
            "@interface NSUserDefaults (XenithPS2)\n"
            "@property(class, readonly, nonnull) NSUserDefaults* xenithPS2Defaults;\n@end\n"
            "@interface NSBundle (XenithPS2)\n"
            "@property(class, readonly, nonnull) NSBundle* xenithPS2Bundle;\n@end\n"
            "NSArray<NSString*>* _Nonnull XenithPS2SearchPaths(NSSearchPathDirectory directory,\n"
            "                                                  NSSearchPathDomainMask domain, BOOL expand);\n"
            "// The upright skins, drawn by Xenith (ios-app/pad_skins.h); without it there are none.\n"
            "@interface NSObject (XenithPads)\n"
            "+ (BOOL)dresses:(NSString* _Nonnull)console;\n"
            "+ (UIImage* _Nullable)deck:(CGSize)size console:(NSString* _Nonnull)console\n"
            "                 controls:(NSArray<NSDictionary*>* _Nonnull)controls;\n"
            "+ (UIImage* _Nullable)button:(NSString* _Nonnull)kind label:(NSString* _Nonnull)label color:(NSInteger)color\n"
            "                        size:(CGSize)size console:(NSString* _Nonnull)console;\n"
            "+ (NSDictionary<NSString*, NSValue*>* _Nullable)places:(CGSize)size bottom:(CGFloat)bottom\n"
            "                                               console:(NSString* _Nonnull)console keys:(NSArray<NSString*>* _Nonnull)keys;\n"
            "+ (UIControl* _Nullable)skinKey:(NSString* _Nonnull)console;\n"
            "+ (CGRect)skinPlace:(CGSize)size controls:(NSArray<NSDictionary*>* _Nonnull)controls;\n@end\n"
            "static inline NSDictionary<NSString*, NSValue*>* _Nullable XenithPS2SkinPlaces(CGSize size, CGFloat bottom,\n"
            "                                                                               NSArray<NSString*>* _Nonnull keys) {\n"
            "  return [NSClassFromString(@\"XenithPads\") places:size bottom:bottom console:@\"ps2\" keys:keys];\n}\n"
            "static inline UIView* _Nullable XenithPS2SkinKey(void) { return [NSClassFromString(@\"XenithPads\") skinKey:@\"ps2\"]; }\n"
            "static inline CGRect XenithPS2SkinPlace(CGSize size, NSArray<NSDictionary<NSString*, id>*>* _Nonnull controls) {\n"
            "  Class pads = NSClassFromString(@\"XenithPads\");\n"
            "  return pads ? [pads skinPlace:size controls:controls] : CGRectNull;\n}\n"
            "static inline BOOL XenithPS2SkinDrawn(void) { return [NSClassFromString(@\"XenithPads\") dresses:@\"ps2\"]; }\n"
            "static inline UIImage* _Nullable XenithPS2SkinDeck(CGSize size, NSArray<NSDictionary<NSString*, id>*>* _Nonnull controls) {\n"
            "  return [NSClassFromString(@\"XenithPads\") deck:size console:@\"ps2\" controls:controls];\n}\n"
            "static inline UIImage* _Nullable XenithPS2SkinButton(NSString* _Nonnull kind, NSString* _Nonnull label,\n"
            "                                                     NSInteger color, CGSize size) {\n"
            "  return [NSClassFromString(@\"XenithPads\") button:kind label:label color:color size:size console:@\"ps2\"];\n}\n"))

    # The app's settings, bundle and folders in its Objective-C code.
    for folder in ("Runtime", "Bridge"):
        for path in sorted((source / IOS / folder).glob("*.mm")):
            name = f"{IOS}/{folder}/{path.name}"
            text = path.read_text(encoding="utf-8")
            if not any(before in text for before, _ in OBJC_EVERYWHERE):
                continue
            for before, after in OBJC_EVERYWHERE:
                text = text.replace(before, after)
            write(out / name, OBJC_DECLARATIONS + "\n" + text)
    write(out / IOS / "Runtime/XenithPS2Hooks.mm", OBJC_HOOKS)

    change(source, out, f"{IOS}/Swift/DeveloperConnection/DeveloperConnection.swift",
           # JIT comes from Xenith, which asks the emulator that has the pairing and the helper (today the Xbox 360
           # part); ARMSX2's own pairing, tunnel and helper are not built.
           ("        if #available(iOS 26.0, *) { return true }\n        #endif\n        return false\n",
            "        if #available(iOS 26.0, *) { return true }\n        #endif\n"
            "        return XenithPS2HostProvidesJIT()  // Xenith: its own helper\n"),
           ("        hasPairing = FileManager.default.fileExists(atPath: recordURL.path)\n",
            "        hasPairing = FileManager.default.fileExists(atPath: recordURL.path) || XenithPS2HostProvidesJIT()\n"),
           ("        #else\n        return false\n        #endif\n    }\n",
            "        #else\n"
            "        // Xenith: its helper attaches the debugger; ARMSX2 then prepares its code region as usual.\n"
            "        status = \"Turning on JIT…\"\n"
            "        let (attached, problem) = await withCheckedContinuation { (wait: CheckedContinuation<(Bool, String?), Never>) in\n"
            "            XenithPS2AttachJIT { attached, problem in wait.resume(returning: (attached, problem)) }\n"
            "        }\n"
            "        guard attached, ARMSX2Bridge.isJITAvailable() else {\n"
            "            status = problem ?? \"JIT could not be turned on.\"\n"
            "            Self.log(\"Xenith JIT failed: \\(status)\")\n"
            "            return false\n"
            "        }\n"
            "        NotificationCenter.default.post(name: .ARMSX2iOSPrepareJITRegion, object: nil)\n"
            "        jitReady = true\n"
            "        status = \"JIT is enabled for this session.\"\n"
            "        Self.log(\"JIT available through Xenith\")\n"
            "        return true\n"
            "        #endif\n    }\n"))

    change(source, out, f"{IOS}/Swift/Gameplay/GameplayOverlayHost.swift",
           # The Menu button of Xenith's TV mode.
           ("            .overlay {\n                runtimeQuickMenuOverlay\n            }\n",
            "            .overlay {\n                runtimeQuickMenuOverlay\n            }\n"
            "            .onReceive(NotificationCenter.default.publisher(for: .xenithPS2OpenGameMenu)) { _ in  // Xenith\n"
            "                if overlay.overlayRoute == .hidden { overlay.overlayRoute = .paused }\n"
            "            }\n"))

    change(source, out, f"{IOS}/Swift/App/RootView.swift",
           # Xenith opens ARMSX2's menu on its Settings tab for the emulator's settings.
           ("        .onChange(of: activeControllerAlertKind, initial: true) { previous, kind in\n",
            "        .onReceive(NotificationCenter.default.publisher(for: .xenithPS2ShowMenuTab)) { note in\n"
            "            if let tab = note.object as? Int { selectedMenuTab = tab }  // Xenith\n"
            "        }\n"
            "        .onChange(of: activeControllerAlertKind, initial: true) { previous, kind in\n"))

    # No "Use Controller Navigation?" question: Xenith's own screens take the controller without asking, so ARMSX2's
    # switch without asking too.
    change(source, out, f"{IOS}/Swift/Navigation/MenuControllerInputRouter+Lifecycle.swift",
           ("    private func publishNavigationModeSwitchRequest(\n        _ mode: MenuNavigationInputMode\n    ) {\n",
            "    private func publishNavigationModeSwitchRequest(\n        _ mode: MenuNavigationInputMode\n    ) {\n"
            "        // Xenith: no question, the mode follows the input.\n"
            "        if XenithPS2HostProvidesJIT() || !XenithPS2HostProvidesJIT() {\n"
            "            switch mode {\n"
            "            case .touch: activateTouchNavigation()\n"
            "            case .controller: activateControllerNavigation()\n"
            "            }\n"
            "            return\n"
            "        }\n"))

    # Xenith opens one page of ARMSX2's menu at a time (its settings), so the Games, BIOS and Settings bar is not shown.
    change(source, out, f"{IOS}/Swift/App/MenuTabView.swift",
           ("                    .centredInLeadingPaneOnFold()\n"
            "                    .opacity(gameRenamePresented ? 0 : 1)\n"
            "                    .allowsHitTesting(!gameRenamePresented)\n"
            "                    .accessibilityHidden(gameRenamePresented)\n",
            "                    .centredInLeadingPaneOnFold()\n"
            "                    .opacity(0)  // Xenith: no tab bar\n"
            "                    .allowsHitTesting(false)\n"
            "                    .accessibilityHidden(true)\n"))

    # A controller in Xenith's library is Xenith's: ARMSX2's menus take it only while its window is on screen.
    change(source, out, f"{IOS}/Swift/Navigation/MenuControllerInputRouter+GamepadInput.swift",
           ("    private func handleExtendedInput(\n        _ gamepad: GCExtendedGamepad,\n        element: GCControllerElement\n    ) {\n",
            "    private func handleExtendedInput(\n        _ gamepad: GCExtendedGamepad,\n        element: GCControllerElement\n    ) {\n"
            "        guard XenithPS2MenuShown() else { return }  // Xenith\n"))

    # No menu music or startup sound: Xenith's library is quiet, and ARMSX2's menu stays loaded behind it.
    change(source, out, f"{IOS}/Swift/Appearance/MenuAudioPackManager.swift",
           ("    func reconcilePlayback(shouldStartIntroAudio: Bool = false) {\n",
            "    func reconcilePlayback(shouldStartIntroAudio: Bool = false) {\n"
            "        if XenithPS2HostProvidesJIT() || !XenithPS2HostProvidesJIT() {  // Xenith: no menu music\n"
            "            stopStartup()\n"
            "            backgroundPlayer?.stop()\n"
            "            pauseMusicPlayer?.stop()\n"
            "            startupPlaybackPending = false\n"
            "            return\n"
            "        }\n"),
           ("    func startBackgroundIfNeeded() {\n",
            "    func startBackgroundIfNeeded() {\n"
            "        if XenithPS2HostProvidesJIT() || !XenithPS2HostProvidesJIT() { return }  // Xenith: no menu music\n"),
           ("    private func startPauseMusicIfNeeded() {\n",
            "    private func startPauseMusicIfNeeded() {\n"
            "        if XenithPS2HostProvidesJIT() || !XenithPS2HostProvidesJIT() { return }  // Xenith: no menu music\n"))

    # A game held upright: the player's skin from Xenith behind and on ARMSX2's own controls (XenithPS2Skin.swift).
    # They count as covered by a full skin, so ARMSX2 draws nothing itself; the sticks get the skin's cap as their knob.
    face = "            if !padUsesFullSkin || {0} {{\n"
    drawn = "            XenithPadFace(button: {1}, pressed: {0})  // Xenith\n\n" + face
    change(source, out, f"{IOS}/Swift/Controls/ControllerButtons.swift",
           (face.format("on"), drawn.format("on", "btn")),
           (face.format("isPressed"), drawn.format("isPressed", "button")))
    change(source, out, f"{IOS}/Swift/Controls/CompositeControls.swift",
           (face.format("isPressed"), drawn.format("isPressed", "button")))
    change(source, out, f"{IOS}/Swift/Controls/PressSurface.swift",
           ("    let opacity: Double\n\n    private var maskImage: UIImage? {\n",
            "    let opacity: Double\n    @Environment(\\.xenithPadSkin) private var xenithPadSkin  // Xenith\n\n"
            "    private var maskImage: UIImage? {\n"),
           ("        if isPressed, let image = maskImage {\n",
            "        if xenithPadSkin == nil, isPressed, let image = maskImage {\n"))
    change(source, out, f"{IOS}/Swift/Controls/ControllerGlyphs.swift",
           ("    var descriptor: VPadSkinDescriptor? = nil\n\n    var body: some View {\n        if fileName.isEmpty {\n",
            "    var descriptor: VPadSkinDescriptor? = nil\n"
            "    @Environment(\\.xenithPadSkin) private var xenithPadSkin  // Xenith\n\n"
            "    var body: some View {\n        if xenithPadSkin != nil {\n            EmptyView()\n"
            "        } else if fileName.isEmpty {\n"))
    change(source, out, f"{IOS}/Swift/Controls/VirtualControllerView.swift",
           ("    private var v2CacheKey: String {\n",
            "    // Xenith: the sticks that stay in one place have a well in the case; the others appear under the thumb.\n"
            "    private func xenithStickStays(_ isLeft: Bool) -> Bool {\n"
            "        let p = pos(isLeft ? \"lstick\" : \"rstick\", landscape: false)\n"
            "        return (p.floating.map { !$0 } ?? dynamicSettings.legacyThumbsticks) && !(!isLeft && dynamicSettings.swipeCamera)\n"
            "    }\n\n"
            "    private func xenithControls(w: CGFloat, h: CGFloat) -> [PadEditorControlGeometry] {\n"
            "        layoutSnapshot.controlGeometries(size: CGSize(width: w, height: h), landscape: false, analogStickScale: analogStickScale)\n"
            "            .filter { ($0.id != \"lstick\" || xenithStickStays(true)) && ($0.id != \"rstick\" || xenithStickStays(false)) }\n"
            "    }\n\n"
            "    private func xenithKnob(_ id: String) -> (image: UIImage?, size: CGSize?) {\n"
            "        guard !isLandscape, XenithPadSkins.shared.drawn, effectiveSkinDescriptor.source != .imported,\n"
            "              let stick = xenithControls(w: 100, h: 100).first(where: { $0.id == id }) else { return (nil, nil) }\n"
            "        let size = CGSize(width: stick.visibleFrame.width * 0.66, height: stick.visibleFrame.width * 0.66)\n"
            "        return (XenithPS2SkinButton(\"stick\", \"\", 0, size), size)\n"
            "    }\n\n"
            "    private var v2CacheKey: String {\n"),
           ("                        } else {\n"
            "                            portraitLayout(w: geo.size.width, h: geo.size.height)\n"
            "                        }\n",
            "                        } else if XenithPadSkins.shared.drawn && descriptor.source != .imported {  // Xenith\n"
            "                            let controls = xenithControls(w: geo.size.width, h: geo.size.height)\n"
            "                            let cross = XenithPadDeck.cross(controls)\n"
            "                            portraitLayout(w: geo.size.width, h: geo.size.height)\n"
            "                                .environment(\\.padUsesFullSkin, true)\n"
            "                                .environment(\\.padOpacity, 1)\n"
            "                                .environment(\\.xenithPadSkin, XenithPadSkin(cross: cross != nil, style: XenithPadSkins.shared.style))\n"
            "                                .background { XenithPadDeck(size: geo.size, controls: controls, cross: cross, layout: layoutSnapshot) }\n"
            "                                .overlay { XenithPadDeck(size: geo.size, controls: controls, cross: cross, layout: layoutSnapshot).key }\n"
            "                        } else {\n"
            "                            portraitLayout(w: geo.size.width, h: geo.size.height)\n"
            "                        }\n"),
           ("                badgeScale: fitScale ?? 1\n",
            "                badgeScale: fitScale ?? 1,\n"
            "                knobImage: xenithKnob(id).image,  // Xenith\n"
            "                knobSize: xenithKnob(id).size\n"),
           ("            if let fullSkin = ControllerAsset.gameplayFullSkinImage(descriptor: effectiveSkinDescriptor, isLandscape: false) {\n",
            "            if !(XenithPadSkins.shared.drawn && effectiveSkinDescriptor.source != .imported),  // Xenith\n"
            "               let fullSkin = ControllerAsset.gameplayFullSkinImage(descriptor: effectiveSkinDescriptor, isLandscape: false) {\n"))

    change(source, out, f"{IOS}/Swift/Gameplay/EmulationOnlyGameView.swift",
           ("    guard let layout else { return (gameHeight, nil, nil) }\n",
            "    guard let layout else { return (gameHeight, nil, nil) }\n"
            "    if isBuiltIn, XenithPadSkins.shared.drawn, skin?.source != .imported,  // Xenith: its own places on its case\n"
            "       let placed = layout.xenithPlaced(size: deck, bottom: bottomInset, analogStickScale: stickScale) {\n"
            "        return (gameHeight, PadPlacement(layout: placed, scale: 1), nil)\n    }\n"))

    # The app's settings, bundle and folders in its Swift code.
    for path in sorted((out / IOS / "Swift").rglob("*.swift")):
        rel = path.relative_to(out)
        if rel.parts[3:4] == ("Xenith",):
            continue
        text = path.read_text(encoding="utf-8")
        new = text
        for pattern, replacement in SWIFT_EVERYWHERE:
            new = re.sub(pattern, replacement, new)
        for pattern in SWIFT_LEFT:
            if re.search(pattern, new):
                sys.exit(f"stage.py: {rel} still has {pattern} after the changes")
        if new != text:
            write(path, new)
    write(out / IOS / "Swift/Xenith/XenithPS2Storage.swift", SWIFT_STORAGE)
    write(out / IOS / "Swift/Xenith/XenithPS2Pages.swift", SWIFT_PAGES)
    write(out / IOS / "Swift/Xenith/XenithPS2Skin.swift",
          (Path(__file__).resolve().parent / "XenithPS2Skin.swift").read_text(encoding="utf-8"))

    print(f"staged ARMSX2 in {out}")


if __name__ == "__main__":
    main()
