#!/usr/bin/env python3
"""Copies MeloNX's source into a work folder and makes the changes it needs to run inside Xenith.

MeloNX itself is not changed. Every change names the text it replaces and stops when the source no longer has it
exactly once (or, for the changes made all over, as often as it says), so a newer MeloNX is either staged completely
or not at all. Files are copied as clones (no extra space) and a changed file is written only when its text differs,
so a second run does not make the build start over.
  usage: stage.py <MeloNX folder> <work folder>

MeloNX is under the GPL-3.0 (its README; its LICENSE file is Ryujinx's MIT licence), which asks that a changed file
says so, and when: every file changed here gets CHANGED_NOTE after its first comment block.

What changes:
- JIT: MeloNX's own ways of getting it (StikDebug's scripts in BreakpointJIT, the "debugged" flag) are never used.
  Its code goes in its share of Xenith's room below 8 GB, which Xenith's debugger prepared, seen at two addresses:
  executable where it runs and writable where the JIT writes (Xenith/XenithMeloNXJIT.c). The translated-code cache
  takes the size of that share, less what the smaller code blocks need.
- Its app: its main() and app and scene delegates stay, hidden in the part and never used;
  Xenith/XenithMeloNX.swift does what they did and shows MeloNX's game screen in a window of the part's over Xenith's.
- Its folders and settings: everything that was in the app's Documents is in Documents/Emulators/Switch (the C# core
  is told by XENITH_MELONX_HOME), its defaults are a suite of their own, its bundle is the part's framework.
- Its RAM donor (helper processes lending memory, an app extension Xenith does not carry) is off by default, and its
  standard output stays Xenith's (MeloNX sends the whole process's output to a file of its own).
- Its touch controls: held upright they can have one of Xenith's skins (Xenith/XenithMeloNXPad.swift); without one, and
  lying, they are MeloNX's as before.
- Xenith's side, written into the app's sources (src/MeloNX/MeloNX/Xenith, compiled with them as the folder is one
  Xcode reads whole): the part's class, its pages and the code region.
"""

import re
import shutil
import subprocess
import sys
from pathlib import Path

# Not copied: git's data and builds made inside the source folder.
SKIP = {".git", ".DS_Store", "build", "bin", "obj"}
CHANGED_NOTE = ("// Changed for Xenith (https://github.com/ibuhs/Xenith) in December 2026: see Xenith's "
                "emulators/switch/stage.py.\n")
HERE = Path(__file__).resolve().parent
APP = "src/MeloNX/MeloNX"


def copy_tree(source: Path, out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    for entry in sorted(source.iterdir()):
        if entry.name in SKIP:
            continue
        target = out / entry.name
        if entry.is_dir() and not entry.is_symlink():
            if target.is_dir() and not target.is_symlink():
                copy_tree(entry, target)
            elif not target.exists():
                subprocess.run(["cp", "-cRp", str(entry), str(target)], check=True)
        elif not target.exists() and not target.is_symlink():
            subprocess.run(["cp", "-cp", str(entry), str(target)], check=True)


def noted(text: str) -> str:
    """The text with CHANGED_NOTE after its header (the // lines it starts with), once."""
    if CHANGED_NOTE in text:
        return text
    lines = text.splitlines(keepends=True)
    at = 0
    while at < len(lines) and lines[at].lstrip().startswith("//"):
        at += 1
    return "".join(lines[:at]) + CHANGED_NOTE + "".join(lines[at:])


def write(target: Path, text: str) -> None:
    if not target.exists() or target.read_text() != text:
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.exists():
            target.unlink()  # a clone of the source: never written through
        target.write_text(text)


# The changed files' texts, each started from the file as MeloNX has it, so a second run makes the same text; written
# at the end.
CHANGED: dict[str, str] = {}


def text_of(source: Path, name: str) -> str:
    return CHANGED.get(name) or (source / name).read_text()


def change(source: Path, out: Path, name: str, *changes: tuple[str, str]) -> None:
    text = text_of(source, name)
    for old, new in changes:
        if text.count(old) != 1:
            sys.exit(f"stage.py: {name} has {text.count(old)} times, not once:\n{old}")
        text = text.replace(old, new)
    CHANGED[name] = text


def change_all(source: Path, out: Path, name: str, changes: list[tuple[str, str]]) -> int:
    """Regular-expression changes over a whole file; how many were made."""
    text, made = text_of(source, name), 0
    for pattern, new in changes:
        text, n = re.subn(pattern, new, text)
        made += n
    if made:
        CHANGED[name] = text
    return made


# ---- the C# core --------------------------------------------------------------------------------------------------

def core(source: Path, out: Path) -> None:
    # On iOS the core took the app's Documents whatever it was given: Xenith's own, where its keys are not.
    change(source, out, "src/Ryujinx.Common/Configuration/AppDataManager.cs",
           ("                BaseDirPath = Path.GetFullPath(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments));",
            "                // Xenith: the folder it is given (Documents/Emulators/Switch), not the app's Documents.\n"
            "                BaseDirPath = Path.GetFullPath(baseDirPath ?? Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments));"))
    # The debugger is Xenith's: it is attached and let go by Xenith (XenithMeloNXJIT.c), and StikDebug's BreakpointJIT
    # is not in the part. Calling it failed the code cache's setup (DllNotFoundException, caught as "no JIT").
    change(source, out, "src/Ryujinx.Memory/MemoryBlock.cs",
           ("            if (_dualMappedAllocator != null && DualMappedJitAllocator.hasTXM)\n"
            "            {\n"
            "                DualMappedJitAllocator.BreakJITDetach();\n"
            "            }",
            "            // Xenith: the debugger has already been let go by Xenith; BreakpointJIT is not in the part.\n"
            "            return;"))
    # Quitting: Exit() disposes the controllers while the main loop may still be reading them. The loop then ended with
    # an exception and never said so, and Exit() waited for ever (seen on a phone: iOS ended the app).
    change(source, out, "src/Ryujinx.Library/Window/WindowBase.cs",
           ("        private bool _isStopped;\n",
            "        private bool _isStopped;\n        private volatile bool _exiting;\n"),
           ("        public void Exit()\n        {\n",
            "        public void Exit()\n        {\n            _exiting = true;\n"),
           ("            _exitEvent.WaitOne();\n", "            _exitEvent.WaitOne(5000);\n"),
           ("""            while (_isActive)
            {
                UpdateFrame();

                ProcessMainThreadQueue();

                _inputUpdatedEvent.WaitOne(1);
            }

            _exitEvent.Set();
""", """            try
            {
                while (_isActive)
                {
                    UpdateFrame();

                    ProcessMainThreadQueue();

                    _inputUpdatedEvent.WaitOne(1);
                }
            }
            catch (Exception e) when (_exiting)
            {
                Console.WriteLine("The main loop ended while the game was closing: " + e.Message);
            }
            finally
            {
                _exitEvent.Set();
            }
"""))
    change(source, out, "src/Ryujinx.Library/Library.cs",
           ("AppDataManager.Initialize(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments));",
            "// Xenith: the part's folder in Documents, which Xenith/XenithMeloNX.swift names.\n"
            "            AppDataManager.Initialize(Environment.GetEnvironmentVariable(\"XENITH_MELONX_HOME\") ??\n"
            "                                      Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments));"))
    change(source, out, "src/Ryujinx.Memory/DualMappedJitAllocator.cs",
           ("        public DualMappedJitAllocator(ulong size, nint? mapping = null)",
            "        // Xenith: code memory comes from the part's share of Xenith's room, prepared by Xenith's debugger and\n"
            "        // mapped a second time writable (Xenith/XenithMeloNXJIT.c). Prepared code can be neither unmapped nor\n"
            "        // mapped over again, so a block given back stays with the part for the next game.\n"
            "        [DllImport(\"XenithMeloNX.framework/XenithMeloNX\", EntryPoint = \"XenithMeloNXJITTake\")]\n"
            "        private static extern int XenithMeloNXJITTake(nuint size, out nint rx, out nint rw);\n"
            "\n"
            "        [DllImport(\"XenithMeloNX.framework/XenithMeloNX\", EntryPoint = \"XenithMeloNXJITCacheSize\")]\n"
            "        private static extern nuint XenithMeloNXJITCacheSize();\n"
            "\n"
            "        /// <summary>The size of the translated-code cache: the part's share, less the smaller blocks'.</summary>\n"
            "        public static ulong XenithCacheSize => (ulong)XenithMeloNXJITCacheSize();\n"
            "\n"
            "        private bool _fromXenith;\n"
            "\n"
            "        public DualMappedJitAllocator(ulong size, nint? mapping = null)"),
           ("        private void AllocateDualMapping(nint? mapping = null)\n        {\n",
            "        private void AllocateDualMapping(nint? mapping = null)\n        {\n"
            "            if (XenithMeloNXJITTake((nuint)Size, out nint xenithRx, out nint xenithRw) != 0)\n"
            "                throw new Exception($\"Xenith: no room for {Size} bytes of JIT code\");\n"
            "            RxPtr = xenithRx;\n"
            "            RwPtr = xenithRw;\n"
            "            _fromXenith = true;\n"
            "            return;\n"
            "#pragma warning disable CS0162 // MeloNX's own way, never reached\n"),
           ("            RwPtr = (nint)bufRW;\n            RxPtr = (nint)_mmapPtr;\n        }\n",
            "            RwPtr = (nint)bufRW;\n            RxPtr = (nint)_mmapPtr;\n"
            "#pragma warning restore CS0162\n        }\n"),
           ("        public void Dispose()\n        {\n",
            "        public void Dispose()\n        {\n"
            "            if (_fromXenith)\n"
            "            {\n"
            "                RxPtr = IntPtr.Zero;\n"
            "                RwPtr = IntPtr.Zero;\n"
            "                return;\n"
            "            }\n\n"))
    change(source, out, "src/Ryujinx.Cpu/LightningJit/Cache/DualMappedNoWxCache.cs",
           ("private static readonly ulong SharedCacheSize = DualMappedJitAllocator.hasTXM ? (ulong)512 * 1024 * 1024 : 1024 * 1024 * 1024;",
            "private static readonly ulong SharedCacheSize = DualMappedJitAllocator.XenithCacheSize;  // Xenith: its share"))


# ---- the Swift app ------------------------------------------------------------------------------------------------

# MeloNX's app code uses the app's defaults, bundle and Documents; inside Xenith it gets its own of each, defined in
# Xenith/XenithMeloNXStorage.swift.
SWIFT_EVERYWHERE = [
    (r"\bUserDefaults\.standard\b", "UserDefaults.xenithMeloNX"),
    (r"\bBundle\.main\b", "Bundle.xenithMeloNX"),
    (r'@AppStorage\(("[^"]*")\)', r"@AppStorage(\1, store: .xenithMeloNX)"),
    (r"\bURL\.documentsDirectory\b", "URL.xenithMeloNXDocuments"),
    (r"\b[A-Za-z]+(\.default)?\.urls\(for: \.documentDirectory, in: \.userDomainMask\)", "[URL.xenithMeloNXDocuments]"),
    (r"\b[A-Za-z]+(\.default)?\.urls\(for: \.cachesDirectory, in: \.userDomainMask\)", "[URL.xenithMeloNXLibrary]"),
]
# What may not be left after them: the app's own of each.
SWIFT_LEFT = [r"\bUserDefaults\.standard\b", r"\bBundle\.main\b", r'@AppStorage\("[^"]*"\)', r"\.documentDirectory\b",
              r"\.applicationSupportDirectory\b", r"\.cachesDirectory\b", r"\bNSHomeDirectory\(\)"]


def app(source: Path, out: Path) -> None:
    made = 0
    for path in sorted((source / APP).rglob("*.swift")):
        made += change_all(source, out, str(path.relative_to(source)), SWIFT_EVERYWHERE)
    if made < 20:
        sys.exit(f"stage.py: only {made} of MeloNX's defaults, bundle and folder uses found")
    for path in sorted((source / APP).rglob("*.swift")):
        text = text_of(source, str(path.relative_to(source)))
        for pattern in SWIFT_LEFT:
            if re.search(pattern, text):
                sys.exit(f"stage.py: {path.relative_to(source)} still has {pattern}")

    # JIT is ready once the part's code region is (Xenith/XenithMeloNXJIT.c), not when the process is "debugged".
    change(source, out, f"{APP}/Common/JITChecker.swift",
           ("func jitEnabled() -> Bool {\n",
            "func jitEnabled() -> Bool {\n    return XenithMeloNXJITReady()  // Xenith\n}\n\n"
            "func meloNXJITEnabled() -> Bool {\n"))
    # No helper processes, and the process's output stays Xenith's.
    change(source, out, f"{APP}/Core/Memory/RamDonor.swift",
           ('get { NativeSettingsManager.shared.setting(forKey: "donateGuestMemory", default: true).value }',
            'get { NativeSettingsManager.shared.setting(forKey: "donateGuestMemory", default: false).value }  // Xenith'),
           ('set { NativeSettingsManager.shared.setting(forKey: "donateGuestMemory", default: true).value = newValue }',
            'set { NativeSettingsManager.shared.setting(forKey: "donateGuestMemory", default: false).value = newValue }'))
    change(source, out, f"{APP}/Core/RyujinxController.swift",
           ("    private var emulationThreadActive = false",
            "    var emulationThreadActive = false  // Xenith: read by the part, which waits for a game to close"),
           ("        if !(nativeSettingsManager.writeStdout.value as Bool) {\n            redirectStdIOToFile()\n",
            "        if false, !(nativeSettingsManager.writeStdout.value as Bool) {  // Xenith: its output is the app's\n"
            "            redirectStdIOToFile()\n"))
    # The bridging header: Xenith's protocol and the code region's functions.
    change(source, out, f"{APP}/Core/MeloNX-Bridging-Header.h",
           ('#include "Memory/MLXRamDonor.h"\n',
            '#include "Memory/MLXRamDonor.h"\n#include "../Xenith/XenithMeloNXJIT.h"  // Xenith\n'
            '#import "../Xenith/XenithEmulatorPart.h"  // Xenith\n'))

    # Held upright, the controls below the picture can have one of Xenith's skins (Xenith/XenithMeloNXPad.swift).
    change(source, out, f"{APP}/UI/Emulation/EmulationView.swift",
           ("                        ControllerView(controller: VirtualControllerManager.shared, isEditing: false, gameId: game.titleId, gameName: game.titleName)\n"
            "                            .opacity(nativeSettingsManager.setting(forKey: \"On-ScreenControllerOpacity\", default: 1.0).value)\n"
            "                            .ignoresSafeArea(.all, edges: .vertical)\n",
            "                        XenithMeloNXControls(gameId: game.titleId, statistics: statisticsHandler) {  // Xenith\n"
            "                        ControllerView(controller: VirtualControllerManager.shared, isEditing: false, gameId: game.titleId, gameName: game.titleName)\n"
            "                            .opacity(nativeSettingsManager.setting(forKey: \"On-ScreenControllerOpacity\", default: 1.0).value)\n"
            "                            .ignoresSafeArea(.all, edges: .vertical)\n"
            "                        }\n"))
    change(source, out, f"{APP}/UI/Emulation/Metal/MetalViewContainer.swift",
           ("                        .frame(width: size.width, height: size.height)\n"
            "                        .allowsHitTesting(true)\n",
            "                        .frame(width: size.width, height: size.height)\n"
            "                        .allowsHitTesting(true)\n"
            "                        .xenithReportsPicture()  // Xenith: where the drawn controls begin\n"))
    change(source, out, f"{APP}/UI/Emulation/Config/InGameConfigView.swift",
           ("struct InGameConfigView: View {\n",
            "struct InGameConfigView: View {\n    var xenithDrawn = false  // Xenith: over the menu key of a skin, always there\n"),
           ("            ButtonView(controller: VirtualControllerManager.shared, disabled: true, button: .guide, opacity: 0.4)\n",
            "            if xenithDrawn {\n"
            "                Color.white.opacity(0.02).frame(width: 44, height: 44).contentShape(Circle())\n"
            "            } else {\n"
            "                ButtonView(controller: VirtualControllerManager.shared, disabled: true, button: .guide, opacity: 0.4)\n"
            "            }\n"),
           ("        .opacity(menuViewHandler.showButton ? 1 : 0)\n",
            "        .opacity(xenithDrawn || menuViewHandler.showButton ? 1 : 0)\n"))

    # Xenith's side, compiled with the app's sources.
    xenith = out / APP / "Xenith"
    xenith.mkdir(parents=True, exist_ok=True)
    for file in ["XenithMeloNX.swift", "XenithMeloNXPad.swift", "XenithMeloNXStorage.swift", "XenithMeloNXJIT.c", "XenithMeloNXJIT.h"]:
        write(xenith / file, (HERE / file).read_text())
    write(xenith / "XenithEmulatorPart.h", (HERE.parent / "XenithEmulatorPart.h").read_text())
    write(xenith / "XenithJITRoom.h", (HERE.parent / "XenithJITRoom.h").read_text())


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    source, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    if not (source / APP).is_dir():
        sys.exit(f"stage.py: no MeloNX source in {source}")
    copy_tree(source, out)
    core(source, out)
    app(source, out)
    for name, text in CHANGED.items():
        write(out / name, noted(text))
    print(f"MeloNX staged in {out}")


if __name__ == "__main__":
    main()
