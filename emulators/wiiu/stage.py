#!/usr/bin/env python3
"""Copies EspressU's source into a work folder and makes the changes it needs to run inside Xenith.

EspressU itself is not changed. Every change names the text it replaces and stops when the source no longer has it
exactly once (or, for the changes made all over, at all), so a newer EspressU is either staged completely or not at
all. Files are copied as clones (no extra space) and a changed file is written only when its text differs, so a
second run does not make the build start over.
  usage: stage.py <EspressU folder> <work folder>

EspressU's own files carry the EspressU Licence, which asks that a changed copy says so below its header: every
file changed here gets the line CHANGED_NOTE after its first comment block.
"""

import re
import subprocess
import sys
from pathlib import Path

# Not copied: git's data, EspressU's own builds, its JIT helper's build (Xenith has its own) and vcpkg, which
# build.sh fetches at EspressU's commit and links in.
SKIP = {".git", ".DS_Store", "build-ios", "src/ios/EspressU.xcodeproj", "dependencies/vcpkg",
        "dependencies/StikJIT.xcframework", "dependencies/idevice", "dependencies/.stikjit-commit"}
IOS = "src/ios"
APP = "src/ios/App"
CHANGED_NOTE = "// Changed for Xenith (https://github.com/ibuhs/Xenith): see Xenith's emulators/wiiu/stage.py.\n"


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


def noted(text: str) -> str:
    """The text with CHANGED_NOTE after its header (the comment lines it starts with), once."""
    if CHANGED_NOTE in text:
        return text
    lines = text.splitlines(keepends=True)
    at = 0
    while at < len(lines) and (lines[at].lstrip().startswith(("//", "#!")) or
                               (at > 0 and not lines[at].strip() and lines[at - 1].lstrip().startswith("//") and
                                at + 1 < len(lines) and lines[at + 1].lstrip().startswith("//"))):
        at += 1
    return "".join(lines[:at]) + CHANGED_NOTE + "".join(lines[at:])


def write(target: Path, text: str) -> None:
    if not target.exists() or target.read_text(encoding="utf-8") != text:
        if target.exists():
            target.unlink()  # a clone shares its blocks with the original until written
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")


def change(source: Path, out: Path, name: str, *changes: tuple[str, str]) -> None:
    text = (out / name if name in CHANGED else source / name).read_text(encoding="utf-8")
    for before, after in changes:
        if text.count(before) != 1:
            sys.exit(f"stage.py: {name} has this {text.count(before)} times, not once:\n{before}")
        text = text.replace(before, after)
    CHANGED.add(name)
    write(out / name, noted(text))


CHANGED: set[str] = set()

# --- EspressU's app code (Swift): its own settings, files and bundle in place of the app's -----------------------

SWIFT_EVERYWHERE = [
    (r"\bUserDefaults\.standard\b", "UserDefaults.xenithWiiU"),
    (r"UserDefaults = \.standard\b", "UserDefaults = .xenithWiiU"),
    (r"\bBundle\.main\b", "Bundle.xenithWiiU"),
    (r"@AppStorage\(([^()]*?)\)", r"@AppStorage(\1, store: .xenithWiiU)"),
    (r"\b(FileManager\.default|fileManager|fm)\.urls\(for: \.documentDirectory, in: \.userDomainMask\)",
     "[URL.xenithWiiUDocuments]"),
    (r"\bFileManager\.default\.urls\(for: \.applicationSupportDirectory, in: \.userDomainMask\)",
     "[URL.xenithWiiUApplicationSupport]"),
    (r"\(try\? FileManager\.default\.url\(for: \.applicationSupportDirectory, in: \.userDomainMask, "
     r"appropriateFor: nil, create: true\)\)", "Optional(URL.xenithWiiUApplicationSupport)"),
]
# What may not be left after them: the app's own of each.
SWIFT_LEFT = [r"\bUserDefaults\.standard\b", r"UserDefaults = \.standard\b", r"\bBundle\.main\b",
              r"@AppStorage\((?![^()]*store:)[^()]*\)", r"for: \.(documentDirectory|applicationSupportDirectory|"
              r"cachesDirectory|libraryDirectory)\b", r"\bNSHomeDirectory\(\)", r"\bURL\.documentsDirectory\b"]

SWIFT_STORAGE = """// Xenith: EspressU's settings, files and bundle inside Xenith (see Xenith's emulators/wiiu/stage.py, which puts
// these names in place of UserDefaults.standard, Bundle.main and the app's folders all over EspressU's Swift code).

import Foundation

extension UserDefaults {
    /// EspressU's settings, apart from Xenith's and the other emulators'.
    static let xenithWiiU = UserDefaults(suiteName: "org.xenith.emulator.wiiu") ?? .standard
}

extension Bundle {
    /// The part's framework, which holds EspressU's resources.
    static var xenithWiiU: Bundle { Bundle(for: XenithWiiUPages.self) }
}

extension URL {
    private static func xenithWiiUFolder(_ path: String) -> URL {
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    /// Documents/Emulators/Wii U: what the player sees in Files (games, keys, saves).
    static var xenithWiiUDocuments: URL { xenithWiiUFolder(String(cString: XenithWiiUFolder(0))) }
    /// Library/Emulators/Wii U/Application Support.
    static var xenithWiiUApplicationSupport: URL { xenithWiiUFolder(String(cString: XenithWiiUFolder(1))) }
}
"""

# Declared in the bridging header; defined by Xenith's side of the part (XenithWiiU.mm), with weak stand-ins in
# XenithWiiUHooks.m so that EspressU's own app still links from the staged sources.
BRIDGE_DECLARATIONS = """
// Xenith (see Xenith's emulators/wiiu): what Xenith's side of the part gives EspressU's Swift code.
#ifdef __cplusplus
extern "C" {
#endif
/// 0: the part's Documents, 1: its Application Support.
const char* _Nonnull XenithWiiUFolder(int which);
BOOL XenithWiiUHostProvidesJIT(void);
/// A game's Play on EspressU's game page, which Xenith starts as one of its own.
void XenithWiiUPlay(NSString* _Nonnull path);
/// Whether the recompiler's code region is set up (in the core, PPCRecompiler.cpp).
bool XenithWiiUJITReady(void);
/// A file of a game's meta folder, such as bootTvTex.tga (in the core, IOSCoverArt.cpp); free() it.
void* _Nullable XenithWiiUMetaFile(const char* _Nonnull game, const char* _Nonnull name, size_t* _Nonnull size);
#ifdef __cplusplus
}
#endif
"""

OBJC_HOOKS = """// Xenith: weak stand-ins for what Xenith's side of the part (emulators/wiiu/XenithWiiU.mm) defines.
#import <Foundation/Foundation.h>

__attribute__((weak)) const char* XenithWiiUFolder(int which) {
    NSSearchPathDirectory directory = which == 0 ? NSDocumentDirectory : NSApplicationSupportDirectory;
    return NSSearchPathForDirectoriesInDomains(directory, NSUserDomainMask, YES).firstObject.fileSystemRepresentation;
}

__attribute__((weak)) BOOL XenithWiiUHostProvidesJIT(void) {
    return NO;
}

__attribute__((weak)) void XenithWiiUPlay(NSString* path) {
}
"""

# EspressU's own JIT helper and pairing are not built: Xenith's are used. The classes stay, saying so.
JIT_LAUNCHER = """// SPDX-License-Identifier: MPL-2.0
// Changed for Xenith (https://github.com/ibuhs/Xenith): see Xenith's emulators/wiiu/stage.py. Xenith turns JIT on
// with its own pairing and helper, so EspressU's helper is not built and this class only says it is not there.

#import "StikJITHelperLauncher.h"

@implementation StikJITHelperLauncher

+ (NSString *)helperIdentifier {
    return nil;
}

+ (BOOL)hostHasGetTaskAllow {
    return YES;
}

+ (BOOL)isBusy {
    return NO;
}

+ (BOOL)sendRequest:(NSDictionary<NSString *, id> *)request reply:(StikJITHelperReply)reply failure:(NSString **)failure {
    if (failure) *failure = @"Xenith turns JIT on for EspressU.";
    return NO;
}

+ (void)cancelWithReason:(NSString *)reason {
}

+ (id)observeStagesWithPrefix:(NSString *)prefix stages:(NSArray<NSString *> *)stages handler:(void (^)(NSString *))handler {
    return [NSObject new];
}

+ (void)stopObserving:(id)token {
}

@end
"""

PAIRING_HOST = """// SPDX-License-Identifier: MPL-2.0
// Changed for Xenith (https://github.com/ibuhs/Xenith): see Xenith's emulators/wiiu/stage.py. Xenith pairs the
// device itself, so EspressU's pairing (and the library it needs) is not built.

#import "DevicePairingHost.h"

@implementation DevicePairingHost

+ (NSString *)serviceType {
    return @"_remotepairing-manual-pairing._tcp";
}

- (instancetype)initWithName:(NSString *)name failure:(NSString **)failure {
    if (failure) *failure = @"Xenith pairs this device itself.";
    return nil;
}

- (NSString *)serviceName {
    return @"";
}

- (uint16_t)port {
    return 0;
}

- (NSDictionary<NSString *, NSData *> *)txtRecord {
    return @{};
}

- (void)runWithPIN:(void (^)(NSString *))pin
        completion:(void (^)(NSData *, NSString *, NSString *, BOOL))completion {
    completion(nil, nil, @"Xenith pairs this device itself.", NO);
}

- (void)cancel {
}

@end
"""


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    source, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    copy_tree(source, out)
    (out / "src/ios/App/Xenith").mkdir(parents=True, exist_ok=True)

    # --- the core (Cemu.framework) ---

    # Xenith's Picture setting for Wii U games (Fit, Fill, Zoom), set by the part (XenithWiiU.mm), in landscape: Fill
    # stretches the TV picture over the screen, Zoom keeps its shape and cuts off what does not fit (EspressU's Metal
    # renderer cuts its scissor to the drawable). Fit is Cemu's own placement.
    change(source, out, "src/Cafe/HW/Latte/Core/LatteRenderTarget.cpp",
           ("void LatteRenderTarget_getScreenImageArea(sint32* x, sint32* y, sint32* width, sint32* height, sint32* fullWidth, sint32* fullHeight, bool padView)\n{\n",
            "// Xenith: 0 Fit, 1 Fill, 2 Zoom, as Xenith's settings have it.\n"
            "extern \"C\" __attribute__((visibility(\"default\"))) std::atomic<int> XenithWiiUPicture{0};\n\n"
            "void LatteRenderTarget_getScreenImageArea(sint32* x, sint32* y, sint32* width, sint32* height, sint32* fullWidth, sint32* fullHeight, bool padView)\n{\n"),
           ("\t*x = (w - scaledOutputX) / 2;\n\t*y = (h - scaledOutputY) / 2;\n",
            "\t// Xenith: Fill or Zoom when the screen is on its side, for the TV picture (not the GamePad's own window).\n"
            "\tif (const int xenith = XenithWiiUPicture.load(std::memory_order_relaxed); xenith && w > h && !(padView && WindowSystem::IsPadWindowOpen()))\n"
            "\t{\n"
            "\t\tconst sint64 iw = std::max(_currentOutputImageWidth, 1), ih = std::max(_currentOutputImageHeight, 1);\n"
            "\t\tif (xenith == 1)\n"
            "\t\t{\n"
            "\t\t\tscaledOutputX = w;\n"
            "\t\t\tscaledOutputY = h;\n"
            "\t\t}\n"
            "\t\telse if (iw * h > ih * w)\n"
            "\t\t{\n"
            "\t\t\tscaledOutputX = (sint32)(iw * h / ih);\n"
            "\t\t\tscaledOutputY = h;\n"
            "\t\t}\n"
            "\t\telse\n"
            "\t\t{\n"
            "\t\t\tscaledOutputX = w;\n"
            "\t\t\tscaledOutputY = (sint32)(ih * w / iw);\n"
            "\t\t}\n"
            "\t}\n\n"
            "\t*x = (w - scaledOutputX) / 2;\n\t*y = (h - scaledOutputY) / 2;\n"))

    # JIT: the debugger Xenith attaches prepares a region the core keeps below 8 GB (StikDebug on iOS 27 loses the
    # high bits of a larger address), as StikJIT's universal script does for any region it is handed.
    change(source, out, "src/Cafe/HW/Espresso/Recompiler/PPCRecompiler.cpp",
           ("static void* PPCRecompiler_requestJitMapping(size_t size)\n{\n",
            "// Xenith: the code region goes below 8 GB, into EspressU's share of the room Xenith shares out among its\n"
            "// emulators (XenithJITRoomBorrow, in Xenith's program). It stays for the session, as EspressU's arena does:\n"
            "// code the debugger prepared can be neither freed nor mapped over.\n"
            "namespace\n{\n"
            "constexpr uintptr_t kXenithLowLimit = uintptr_t(1) << 33;\n"
            "// The small regions (glue code made once per session) have a room of their own, taken as the part loads.\n"
            "constexpr size_t kXenithSide = size_t(16) << 20;\n"
            "void* XenithReserveSide()\n{\n"
            "\tfor (uintptr_t hint = uintptr_t(1) << 32; hint + kXenithSide <= kXenithLowLimit; hint += uintptr_t(1) << 24)\n\t{\n"
            "\t\tvoid* p = mmap(reinterpret_cast<void*>(hint), kXenithSide, PROT_NONE, MAP_ANON | MAP_PRIVATE, -1, 0);\n"
            "\t\tif (p == MAP_FAILED)\n\t\t\tcontinue;\n"
            "\t\tif (reinterpret_cast<uintptr_t>(p) + kXenithSide <= kXenithLowLimit)\n\t\t\treturn p;\n"
            "\t\tmunmap(p, kXenithSide);\n\t}\n\treturn nullptr;\n}\n"
            "void* const s_xenithSide = XenithReserveSide();\n"
            "void* s_xenithLow = nullptr;  // Xenith's room, while borrowed\n"
            "size_t s_xenithLowSize = 0;\n"
            "std::atomic<bool> s_xenithLowUsed{false};\n"
            "bool XenithBorrowLow()\n{\n"
            "\tif (s_xenithLow)\n\t\treturn true;\n"
            "\tusing Borrow = void* (*)(size_t*, const char*);\n"
            "\tstatic const auto borrow = reinterpret_cast<Borrow>(dlsym(RTLD_DEFAULT, \"XenithJITRoomBorrow\"));\n"
            "\tsize_t size = size_t(256) << 20;  // the most it asks for, leaving room for the GameCube and Wii\n"
            "\ts_xenithLow = borrow ? borrow(&size, \"Wii U\") : nullptr;\n"
            "\ts_xenithLowSize = s_xenithLow ? size : 0;\n"
            "\treturn s_xenithLow != nullptr;\n}\n"
            "// The low room as code (read and execute) for a region of `size`, or null.\n"
            "void* XenithLowCode(size_t size)\n{\n"
            "\tif (!XenithBorrowLow() || size > s_xenithLowSize || s_xenithLowUsed.load())\n\t\treturn nullptr;\n"
            "\tvoid* p = mmap(s_xenithLow, size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);\n"
            "\treturn p == MAP_FAILED ? nullptr : p;\n}\n"
            "// Reserved again (not code) when the debugger did not take it.\n"
            "void XenithLowBack()\n{\n"
            "\tmmap(s_xenithLow, s_xenithLowSize, PROT_NONE, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);\n}\n"
            "// A line in EspressU's report, written at once (Cemu's own log goes through a thread).\n"
            "extern \"C\" void cemu_bridge_log_checkpoint(const char* message);\n"
            "__attribute__((format(printf, 1, 2))) void XenithTrace(const char* format, ...)\n{\n"
            "\tchar line[256];\n\tva_list args;\n\tva_start(args, format);\n"
            "\tvsnprintf(line, sizeof(line), format, args);\n\tva_end(args);\n"
            "\tcemu_bridge_log_checkpoint(line);\n}\n"
            "// While a request waits for the debugger, a line every 5 s says so (and that the app still runs).\n"
            "std::atomic<void*> s_xenithWaitingFor{nullptr};\n"
            "void XenithWatch(void* piece)\n{\n"
            "\ts_xenithWaitingFor = piece;\n"
            "\tif (!piece)\n\t\treturn;\n"
            "\tstd::thread([piece] {\n"
            "\t\tfor (int seconds = 5; s_xenithWaitingFor.load() == piece; seconds += 5)\n\t\t{\n"
            "\t\t\tstd::this_thread::sleep_for(std::chrono::seconds(5));\n"
            "\t\t\tif (s_xenithWaitingFor.load() == piece)\n"
            "\t\t\t\tXenithTrace(\"JIT: still waiting for the debugger to prepare %p after %d s\", piece, seconds);\n"
            "\t\t}\n\t}).detach();\n}\n"
            "}\n\n"
            "static void* PPCRecompiler_requestJitMapping(size_t size)\n{\n"),
           ("    if (s_jitBreakGaveUp.load())\n        return nullptr;\n\n    constexpr int kAttempts = 10;\n",
            "    if (s_jitBreakGaveUp.load())\n        return nullptr;\n\n"
            "    // Xenith: small regions (glue code outside the arena) come from a room of their own below 8 GB, prepared\n"
            "    // by the debugger once, as one it placed itself would be too high for StikDebug on iOS 27.\n"
            "    if (size < kXenithSide)\n    {\n"
            "        static std::mutex lock;\n        static bool prepared;\n        static size_t used;\n"
            "        std::lock_guard guard(lock);\n"
            "        uint8* side = (uint8*)s_xenithSide;\n"
            "        if (!side)\n            return nullptr;\n"
            "        if (!prepared)\n        {\n"
            "            if (mmap(side, kXenithSide, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0) == MAP_FAILED)\n"
            "                return nullptr;\n"
            "            struct sigaction act = {};\n            act.sa_sigaction = PPCRecompiler_jitBreakHandler;\n"
            "            act.sa_flags = SA_SIGINFO;\n            sigemptyset(&act.sa_mask);\n"
            "            s_jitBreakUnanswered = 0;\n            sigaction(SIGTRAP, &act, &s_jitBreakPrevAction);\n"
            "            void* answer = BreakGetJITMapping(side, kXenithSide);\n"
            "            sigaction(SIGTRAP, &s_jitBreakPrevAction, nullptr);\n"
            "            XenithTrace(\"JIT: room for small regions at %p, %s\", (void*)side,\n"
            "                s_jitBreakUnanswered || answer != side ? \"not prepared\" : \"prepared\");\n"
            "            if (s_jitBreakUnanswered || answer != side)\n                return nullptr;\n"
            "            prepared = true;\n        }\n"
            "        const size_t rounded = (size + 0x3FFF) & ~size_t(0x3FFF);\n"
            "        if (used + rounded > kXenithSide)\n            return nullptr;\n"
            "        used += rounded;\n        return side + used - rounded;\n    }\n\n"
            "    constexpr int kAttempts = 10;\n"),
           ("        void* mapping = BreakGetJITMapping(nullptr, size);\n"
            "        sigaction(SIGTRAP, &s_jitBreakPrevAction, nullptr);\n\n"
            "        if (!s_jitBreakUnanswered)\n        {\n"
            "            s_jitBreakServed = true;\n",
            "        void* low = XenithLowCode(size);  // Xenith\n"
            "        void* mapping = low;\n"
            "        if (low)\n        {\n"
            "            // Xenith: the region is prepared in pieces, each logged with where it is and how long the\n"
            "            // debugger took. One request for the whole 512 MB was never answered on iOS 27.\n"
            "            constexpr size_t kPiece = size_t(64) << 20;\n"
            "            for (size_t done = 0; done < size && mapping; done += kPiece)\n            {\n"
            "                uint8* piece = (uint8*)low + done;\n"
            "                const size_t length = std::min(kPiece, size - done);\n"
            "                XenithTrace(\"JIT: asking the debugger to prepare %zu MB at %p\", length >> 20, (void*)piece);\n"
            "                const auto asked = std::chrono::steady_clock::now();\n"
            "                XenithWatch(piece);\n"
            "                void* answer = BreakGetJITMapping(piece, length);\n"
            "                XenithWatch(nullptr);\n"
            "                const auto took = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - asked).count();\n"
            "                XenithTrace(\"JIT: the debugger answered %p after %lld ms%s\", answer, (long long)took,\n"
            "                    s_jitBreakUnanswered ? \" (no debugger)\" : \"\");\n"
            "                if (s_jitBreakUnanswered || answer != piece)\n                    mapping = nullptr;\n"
            "            }\n        }\n"
            "        else\n        {\n"
            "            // Xenith: the debugger would place the region itself, too high for StikDebug on iOS 27, and the\n"
            "            // request would never come back. The arena tries its next smaller size.\n"
            "            sigaction(SIGTRAP, &s_jitBreakPrevAction, nullptr);\n"
            "            XenithTrace(\"JIT: no room below 8 GB for %zu MB (room: %zu MB at %p)\", size >> 20, s_xenithLowSize >> 20, s_xenithLow);\n"
            "            return nullptr;\n        }\n"
            "        sigaction(SIGTRAP, &s_jitBreakPrevAction, nullptr);\n"
            "        if (low && (s_jitBreakUnanswered || mapping != low))\n"
            "        {\n            XenithLowBack();\n            mapping = nullptr;\n        }\n"
            "        else if (low)\n            s_xenithLowUsed = true;\n\n"
            "        if (!s_jitBreakUnanswered)\n        {\n"
            "            s_jitBreakServed = true;\n"),
           ("size_t PPCRecompiler_getJitArenaSize()\n{\n",
            "// Xenith: whether the code region is there, prepared by a debugger once and kept while the app runs.\n"
            "extern \"C\" __attribute__((visibility(\"default\"))) bool XenithWiiUJITReady()\n{\n"
            "    return s_jitArena.region.rxAlias != nullptr;\n}\n\n"
            "size_t PPCRecompiler_getJitArenaSize()\n{\n"))

    # With TXM a region the debugger did not prepare cannot run code: no plain mapping in its place, so that the arena
    # tries a smaller size.
    change(source, out, "src/Cafe/HW/Espresso/Recompiler/PPCRecompiler.cpp",
           ("        rxPtr = PPCRecompiler_requestJitMapping(size);\n        if (s_jitBreakGaveUp.load())\n            return r;\n",
            "        rxPtr = PPCRecompiler_requestJitMapping(size);\n        if (s_jitBreakGaveUp.load() || !rxPtr)  // Xenith\n            return r;\n"))

    # The core's data (shared fonts, game profiles) is in Cemu.framework, not in the app; its settings are EspressU's
    # suite, not Xenith's.
    bundle = ("\n// Xenith: Cemu.framework's own bundle, which holds CemuData, in place of the app's.\n"
              "#import <Foundation/Foundation.h>\n#include <dlfcn.h>\n"
              "static NSBundle* XenithCemuBundle()\n{\n"
              "    Dl_info info = {};\n"
              "    if (!dladdr((const void*)&XenithCemuBundle, &info) || !info.dli_fname)\n"
              "        return [NSBundle mainBundle];\n"
              "    return [NSBundle bundleWithPath:[@(info.dli_fname) stringByDeletingLastPathComponent]] ?: [NSBundle mainBundle];\n"
              "}\n"
              "static NSUserDefaults* XenithWiiUDefaults()\n{\n"
              "    static NSUserDefaults* defaults = [[NSUserDefaults alloc] initWithSuiteName:@\"org.xenith.emulator.wiiu\"];\n"
              "    return defaults;\n}\n")
    change(source, out, f"{IOS}/Bridge/CemuBridge.mm",
           ('#import "CemuBridge.h"\n', '#import "CemuBridge.h"\n' + bundle),
           ("        NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];\n",
            "        NSUserDefaults* defaults = XenithWiiUDefaults();\n"),
           ("    NSString* bundleResourcePath = [[NSBundle mainBundle] resourcePath];\n",
            "    NSString* bundleResourcePath = [XenithCemuBundle() resourcePath];\n"),
           ("    NSString* executablePath = [[NSBundle mainBundle] executablePath] ?: @\"\";\n",
            "    NSString* executablePath = [XenithCemuBundle() executablePath] ?: @\"\";\n"))
    change(source, out, "src/audio/iOSAudioAPI.mm",
           ("    else if ([[NSUserDefaults standardUserDefaults] boolForKey:@\"espressu.audio.respectSilentMode\"]) {\n",
            "    else if ([[[NSUserDefaults alloc] initWithSuiteName:@\"org.xenith.emulator.wiiu\"] boolForKey:@\"espressu.audio.respectSilentMode\"]) {\n"))
    # The report goes with the part's other files.
    change(source, out, f"{IOS}/Bridge/IOSReport.cpp",
           ('\tconst std::string dir = std::string(home) + "/Documents/Logs/";\n',
            '\tconst std::string dir = std::string(home) + "/Documents/Emulators/Wii U/Logs/";  // Xenith\n'
            '\tmkdir((std::string(home) + "/Documents/Emulators").c_str(), 0755);\n'
            '\tmkdir((std::string(home) + "/Documents/Emulators/Wii U").c_str(), 0755);\n'))

    # --- EspressU's app ---

    # Its project, without the JIT helper, pairing library and StikJIT: Xenith's are used.
    change(source, out, f"{IOS}/project.yml",
           ("  PRODUCT_BUNDLE_IDENTIFIER: dev.espressu.EspressU\n",
            "  PRODUCT_BUNDLE_IDENTIFIER: org.xenith.ios.wiiu\n"),
           ("      - target: StikJITHelper\n"
            "      - framework: ../../dependencies/StikJIT.xcframework\n"
            "        embed: true\n"
            "        link: false\n", ""),
           ("          - '$(SRCROOT)/../../dependencies/idevice'\n"
            "        LIBRARY_SEARCH_PATHS: '$(inherited) $(SRCROOT)/../../dependencies/idevice'\n"
            "        OTHER_LDFLAGS: '$(inherited) -Wl,-hidden-lidevice_ffi -framework Security -framework SystemConfiguration -framework CFNetwork -lresolv'\n",
            "        OTHER_LDFLAGS: '$(inherited) -framework Security -framework SystemConfiguration -framework CFNetwork -lresolv'\n"))
    yml = (out / f"{IOS}/project.yml").read_text(encoding="utf-8")
    helper = yml.find("\n  StikJITHelper:\n")
    if helper < 0:
        sys.exit("stage.py: project.yml has no StikJITHelper target")
    write(out / f"{IOS}/project.yml", yml[:helper + 1])

    write(out / f"{APP}/StikJITHelperLauncher.m", JIT_LAUNCHER)
    write(out / f"{APP}/DevicePairingHost.m", PAIRING_HOST)

    change(source, out, f"{IOS}/Bridge/Cemu-Bridging-Header.h",
           ('#import "../App/DevicePairingHost.h"\n', '#import "../App/DevicePairingHost.h"\n' + BRIDGE_DECLARATIONS))

    # JIT settings: Xenith's helper, nothing to pair here.
    change(source, out, f"{APP}/Settings/EspressUSettingsJIT.swift",
           ("        let pairingName = StikJITSetup.pairingFileName\n",
            "        if XenithWiiUHostProvidesJIT() {  // Xenith: its own pairing and helper\n"
            "            groups.append(SettingsGroup(id: \"jit.xenith\", title: \"\", items: [\n"
            "                SettingsItem(id: \"jit.xenith.info\", title: loc(\"Xenith\"),\n"
            "                             detail: loc(\"Xenith turns JIT on as a game starts, with the pairing it set up for the Xbox 360 emulator.\"),\n"
            "                             control: .info(XenithWiiUJITReady() ? loc(\"On\") : loc(\"When a game starts\"), nil)),\n"
            "            ]))\n"
            "            return groups\n"
            "        }\n"
            "        let pairingName = StikJITSetup.pairingFileName\n"))

    # The whole game on the screen in use, as every game in Xenith: iOS reports the second screen of a two-screen
    # iPhone as an external display, and EspressU put the Wii U TV picture there while its touch controls and Menu
    # stayed on the other screen. EspressU's settings can still turn its external display support on.
    change(source, out, f"{APP}/DisplayRouter.swift",
           ("    static let enabledKey = \"espressu.display.externalDisplaySystemEnabled\"\n    static let defaultEnabled = true\n",
            "    static let enabledKey = \"espressu.display.externalDisplaySystemEnabled\"\n    static let defaultEnabled = false  // Xenith\n"))

    # The in-game buttons (Menu, with Quit game) stay on screen by default, as they are the way back to Xenith's
    # library; EspressU's settings can still fade them out.
    change(source, out, f"{APP}/TopBarAutoHide.swift",
           ("    static var defaultEnabled: Bool { UIDevice.current.userInterfaceIdiom == .phone }\n",
            "    static var defaultEnabled: Bool { false }  // Xenith\n"))

    # Xenith has its own Discord button; EspressU's community links are left out of its settings.
    change(source, out, f"{APP}/Settings/AboutSettingsSection.swift",
           ('            Link(destination: URL(string: "https://discord.gg/espressu")!) {\n                Label("Join the Discord", systemImage: "bubble.left.and.bubble.right")\n                    .font(.subheadline.weight(.semibold))\n            }\n', ""))
    change(source, out, f"{APP}/Settings/EspressUSettingsSubpages.swift",
           ('                SettingsItem(id: "about.discord", title: loc("Join the Discord"), detail: nil,\n                             control: .action(loc("Open"), destructive: false, confirm: false, run: {\n                                 if let url = URL(string: "https://discord.gg/espressu") { UIApplication.shared.open(url) }\n                             })),\n', ""))
    change(source, out, f"{APP}/Settings/EspressUSettingsContent.swift",
           ('            SettingsGroup(id: "community", title: loc("Community"), items: [\n                SettingsItem(id: "sys.discord", title: loc("Join the Discord"),\n                             detail: loc("Opens the EspressU community server in your browser."),\n                             control: .action(loc("Open"), destructive: false, confirm: false, run: {\n                                 if let url = URL(string: "https://discord.gg/espressu") { UIApplication.shared.open(url) }\n                             })),\n            ]),\n', ""))
    change(source, out, f"{APP}/Settings/EspressUSettingsView.swift",
           ('            Button { openDiscord() } label: {\n                HStack(spacing: 12) {\n                    Image(systemName: "bubble.left.and.bubble.right.fill")\n                        .font(.system(size: 17, weight: .regular))\n                        .foregroundColor(EspressUTheme.accentText)\n                        .frame(width: 28, height: 28)\n                    Text("Join the Discord")\n                        .font(.body)\n                        .foregroundColor(EspressUTheme.brownDarkest)\n                        .lineLimit(1)\n                        .minimumScaleFactor(0.8)\n                    Spacer(minLength: 0)\n                }\n                .padding(.horizontal, 18)\n                .frame(minHeight: 54)\n                .contentShape(Rectangle())\n            }\n            .buttonStyle(.plain)\n', ""),
           ('                Button { openDiscord() } label: {\n                    HStack(spacing: 14) {\n                        Image(systemName: "bubble.left.and.bubble.right.fill")\n                            .font(.system(size: 17, weight: .regular))\n                            .foregroundColor(EspressUTheme.accentText)\n                            .frame(width: 28, height: 28)\n                        VStack(alignment: .leading, spacing: 2) {\n                            Text("Join the Discord")\n                                .font(.body.weight(.semibold))\n                                .foregroundColor(EspressUTheme.brownDarkest)\n                            Text("Opens the community server in your browser")\n                                .font(.footnote)\n                                .foregroundColor(EspressUTheme.brownMid)\n                        }\n                        Spacer(minLength: 8)\n                        Image(systemName: "arrow.up.right")\n                            .font(.system(size: 13, weight: .bold))\n                            .foregroundColor(EspressUTheme.brownMid.opacity(0.7))\n                    }\n                    .padding(.horizontal, 16)\n                    .padding(.vertical, 12)\n                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)\n                    .contentShape(Rectangle())\n                }\n                .buttonStyle(.plain)\n                .espressUCard(RoundedRectangle(cornerRadius: 20, style: .continuous))\n', ""))

    # Xenith shows a Wii U game's own TV picture (meta/bootTvTex.tga, 1280 x 720) behind its title.
    change(source, out, f"{IOS}/Bridge/Core/IOSCoverArt.cpp",
           ("std::string IOSCoverArt_GetTitleName(const char* romPath)\n{\n\ttry\n\t{\n"
            "\t\treturn IOSCoverArt_GetTitleName_Impl(romPath);\n\t}\n\tcatch (...)\n\t{\n\t\treturn {};\n\t}\n}\n",
            "std::string IOSCoverArt_GetTitleName(const char* romPath)\n{\n\ttry\n\t{\n"
            "\t\treturn IOSCoverArt_GetTitleName_Impl(romPath);\n\t}\n\tcatch (...)\n\t{\n\t\treturn {};\n\t}\n}\n\n"
            "// Xenith: one file of a game's meta folder, in memory from malloc, or null.\n"
            "extern \"C\" __attribute__((visibility(\"default\"))) void* XenithWiiUMetaFile(const char* romPath, const char* name, size_t* size)\n"
            "{\n\t*size = 0;\n\ttry\n\t{\n"
            "\t\tTitleInfo titleInfo{fs::path(romPath)};\n"
            "\t\tif (!titleInfo.IsValid())\n\t\t\treturn nullptr;\n"
            "\t\tconst std::string mountPath = TitleInfo::GetUniqueTempMountingPath();\n"
            "\t\tif (!titleInfo.Mount(mountPath, \"\", FSC_PRIORITY_BASE))\n\t\t\treturn nullptr;\n"
            "\t\tauto data = fsc_extractFile(fmt::format(\"{}meta/{}\", mountPath, name).c_str());\n"
            "\t\ttitleInfo.Unmount(mountPath);\n"
            "\t\tif (!data || data->empty())\n\t\t\treturn nullptr;\n"
            "\t\tvoid* copy = malloc(data->size());\n"
            "\t\tif (!copy)\n\t\t\treturn nullptr;\n"
            "\t\tmemcpy(copy, data->data(), data->size());\n"
            "\t\t*size = data->size();\n\t\treturn copy;\n"
            "\t}\n\tcatch (...)\n\t{\n\t\treturn nullptr;\n\t}\n}\n"))

    # Its shaders (default.metallib) are in the part's bundle.
    change(source, out, f"{IOS}/Rendering/MetalRenderer.swift",
           ("        library = device.makeDefaultLibrary()\n",
            "        library = try? device.makeDefaultLibrary(bundle: .xenithWiiU)  // Xenith\n"))

    # Its texts' translations are in the part's bundle.
    change(source, out, f"{APP}/Localization.swift",
           ("    NSLocalizedString(key, comment: \"\")\n",
            "    NSLocalizedString(key, bundle: .xenithWiiU, comment: \"\")  // Xenith\n"))

    # Turning the screen: only into a game (Xenith turns its own screens back).
    change(source, out, f"{APP}/OrientationPolicy.swift",
           ("    static func apply() {\n        guard isPhone else { return }\n",
            "    static func apply() {\n        guard isPhone, inGame else { return }  // Xenith\n"))

    write(out / f"{APP}/Xenith/XenithWiiUStorage.swift", SWIFT_STORAGE)
    write(out / f"{APP}/Xenith/XenithWiiUHooks.m", OBJC_HOOKS)
    write(out / f"{APP}/Xenith/XenithWiiUPages.swift",
          (Path(__file__).parent / "XenithWiiUPages.swift").read_text(encoding="utf-8"))

    # Everywhere in its Swift code: the part's settings, bundle and folders.
    for path in sorted((out / IOS).rglob("*.swift")):
        name = str(path.relative_to(out))
        if "/Xenith/" in name or name.startswith(f"{IOS}/StikJITHelper/"):
            continue
        text = (path.read_text(encoding="utf-8") if name in CHANGED else (source / name).read_text(encoding="utf-8"))
        new = text
        for pattern, replacement in SWIFT_EVERYWHERE:
            new = re.sub(pattern, replacement, new)
        for pattern in SWIFT_LEFT:
            if re.search(pattern, new):
                sys.exit(f"stage.py: {name} still has {pattern}")
        if new != text:
            CHANGED.add(name)
            write(path, noted(new))
        elif name not in CHANGED:
            write(path, text)
    print(f"stage.py: {len(CHANGED)} files changed")


if __name__ == "__main__":
    main()
