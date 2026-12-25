#!/usr/bin/env python3
"""Copies PPSSPP's source into a work folder and makes the changes it needs to run inside Xenith.

PPSSPP itself is not changed. Every change names the text it replaces and stops when the source no longer has it
exactly once (or, for the changes made all over, as often as it says), so a newer PPSSPP is either staged completely
or not at all. Files are copied as clones (no extra space) and a changed file is written only when its text differs,
so a second run does not make the build start over.
  usage: stage.py <PPSSPP folder> <work folder>

PPSSPP is under the GPL-2.0-or-later, which asks that a changed file says that it was changed, and when: every file
changed here gets CHANGED_NOTE after its first comment block.

What changes:
- JIT: PPSSPP's own ways of getting it on iOS (a ptrace child, CS_DEBUGGED) are never run. Its code goes in a region
  of Xenith's room below 8 GB that Xenith's debugger prepared, seen at two addresses: executable where it runs and
  writable where the JIT writes (XenithPSP.mm). With no region (no debugger this time) a game starts on the IR
  interpreter instead.
- Its app: main() and its app and scene delegates stay, hidden in the part and never used. XenithPSP.mm starts PPSSPP once (NativeInit) and shows its view
  controller in a window of its own over Xenith's; a restart or an exit PPSSPP asks for goes to it.
- Its folders and settings: the memory stick is the part's folder in Documents, its defaults a suite of their own,
  its fonts and assets in the part's framework, no external display scene (a Duo's second screen counts as one).
- Its touch controls: when a game is held upright and Xenith has a skin for the PSP, they are drawn with it, on a case
  below the picture (XenithPSPPad.cpp). Their places and touches stay PPSSPP's.
- Its Objective-C classes get Xenith's prefix (xenith/prefix.h), so they meet no other part's.
"""

import subprocess
import sys
from pathlib import Path

# Not copied: git's data and builds made inside the source folder.
SKIP = {".git", ".DS_Store", "build", "build-ios"}
CHANGED_NOTE = ("// Changed for Xenith (https://github.com/ibuhs/Xenith) in December 2026: see Xenith's "
                "emulators/psp/stage.py.\n")
HERE = Path(__file__).resolve().parent

# PPSSPP's Objective-C classes, which live in one namespace with those of Xenith and the other parts.
CLASSES = ["AppDelegate", "AppleBatteryClient", "CameraHelper", "DocumentPickerDelegate",
           "ExternalDisplaySceneDelegate", "ExternalDisplayView", "ExternalDisplayViewController", "KeyboardInputView",
           "LocationHelper", "MetalPipelineState", "MetalShaderFunction", "PPSSPPMetalView", "PPSSPPViewController",
           "SceneDelegate"]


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
                copy_tree(entry, target, f"{name}/")
            elif not target.exists():
                subprocess.run(["cp", "-cRp", str(entry), str(target)], check=True)
        elif not target.exists() and not target.is_symlink():
            subprocess.run(["cp", "-cp", str(entry), str(target)], check=True)


def noted(name: str, text: str) -> str:
    """The text with CHANGED_NOTE after its header (the comment lines it starts with), once."""
    hash = name.endswith(("CMakeLists.txt", ".cmake", ".sh"))
    note = "#" + CHANGED_NOTE[2:] if hash else CHANGED_NOTE
    if note in text:
        return text
    lines = text.splitlines(keepends=True)
    at = 0
    while at < len(lines) and lines[at].lstrip().startswith(("#",) if hash else ("//", "#!")):
        at += 1
    return "".join(lines[:at]) + note + "".join(lines[at:])


def write(target: Path, text: str) -> None:
    if not target.exists() or target.read_text(encoding="utf-8") != text:
        if target.exists():
            target.unlink()  # a clone shares its blocks with the original until written
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")


CHANGED: set[str] = set()
TEXTS: dict[str, str] = {}


def current(source: Path, name: str) -> str:
    return TEXTS[name] if name in TEXTS else (source / name).read_text(encoding="utf-8")


def change(source: Path, name: str, *changes: tuple[str, str]) -> None:
    text = current(source, name)
    for before, after in changes:
        if text.count(before) != 1:
            sys.exit(f"stage.py: {name} has this {text.count(before)} times, not once:\n{before}")
        text = text.replace(before, after)
    CHANGED.add(name)
    TEXTS[name] = text


def change_all(source: Path, name: str, before: str, after: str, times: int) -> None:
    text = current(source, name)
    if text.count(before) != times:
        sys.exit(f"stage.py: {name} has this {text.count(before)} times, not {times}:\n{before}")
    CHANGED.add(name)
    TEXTS[name] = text.replace(before, after)


def build_files(source: Path) -> None:
    # The glue is built with PPSSPP's iOS code (its headers, flags and ARC), then the app is linked as Xenith's part.
    change(source, "CMakeLists.txt",
           ("\t\tios/main.mm\n\t\tios/AppDelegate.mm\n", "\t\tios/main.mm\n\t\tios/XenithPSP.mm\n\t\tios/XenithPSPScreens.cpp\n\t\tios/XenithPSPPad.cpp\n\t\tios/AppDelegate.mm\n"),
           ("\t\tios/main.mm\n\t\tios/CameraHelper.mm\n",
            "\t\tios/main.mm\n\t\tios/XenithPSP.mm\n\t\tios/CameraHelper.mm\n"))


def jit(source: Path) -> None:
    change(source, "Common/MemoryUtil.h",
           ("void* AllocateExecutableMemory(size_t size);\n",
            "void* AllocateExecutableMemory(size_t size);\n"
            "// Xenith (ios/XenithPSP.mm): whether the JIT's code region is there, which Xenith's debugger prepared. Its\n"
            "// code is written at another address than it runs at: what CodeBlock writes through.\n"
            "extern \"C\" bool XenithPSPJITReady(void);\n"
            "extern \"C\" void *XenithPSPWritableFor(const void *code);\n"))
    change(source, "Common/MemoryUtil.cpp",
           ('#include "Common/Data/Text/Parsers.h"\n',
            '#include "Common/Data/Text/Parsers.h"\n\n'
            "#if PPSSPP_PLATFORM(IOS)\n"
            "// Xenith: executable memory is only ever the region Xenith's debugger prepared (ios/XenithPSP.mm), shared out\n"
            "// to the code blocks. Without it there is none: iOS would let no other memory run.\n"
            "extern \"C\" void *XenithPSPCodeAlloc(size_t size);\n"
            "extern \"C\" bool XenithPSPCodeFree(void *ptr, size_t size);\n"
            "extern \"C\" bool XenithPSPInCodeRegion(const void *ptr);\n"
            "#endif\n"),
           ("void *AllocateExecutableMemory(size_t size) {\n#ifdef USE_MAP_JIT\n",
            "void *AllocateExecutableMemory(size_t size) {\n"
            "#if PPSSPP_PLATFORM(IOS)\n"
            "\treturn XenithPSPCodeAlloc(size);\n"
            "#endif\n"
            "#ifdef USE_MAP_JIT\n"),
           ("void FreeExecutableMemory(void *ptr, size_t size) {\n#ifdef USE_MAP_JIT\n",
            "void FreeExecutableMemory(void *ptr, size_t size) {\n"
            "#if PPSSPP_PLATFORM(IOS)\n"
            "\tif (!ptr || XenithPSPCodeFree(ptr, size))\n"
            "\t\treturn;\n"
            "#endif\n"
            "#ifdef USE_MAP_JIT\n"),
           ("#if PPSSPP_PLATFORM(IOS) || PPSSPP_PLATFORM(UWP) || defined(__OpenBSD__)\n\treturn true;\n",
            "#if PPSSPP_PLATFORM(IOS)\n"
            "\t// Xenith: the region is writable and executable at once, at two addresses, and its protection never changes.\n"
            "\treturn false;\n"
            "#elif PPSSPP_PLATFORM(UWP) || defined(__OpenBSD__)\n\treturn true;\n"),
           ("bool ProtectMemoryPages(const void* ptr, size_t size, uint32_t memProtFlags) {\n",
            "bool ProtectMemoryPages(const void* ptr, size_t size, uint32_t memProtFlags) {\n"
            "#if PPSSPP_PLATFORM(IOS)\n"
            "\t// Xenith: code the debugger prepared cannot change its protection, nor does it need to.\n"
            "\tif (!ptr || XenithPSPInCodeRegion(ptr))\n"
            "\t\treturn true;\n"
            "#endif\n"))
    change(source, "Common/CodeBlock.h",
           ("\t\tregion = (u8 *)AllocateExecutableMemory(region_size);\n\t\twritableRegion = region;\n",
            "\t\tregion = (u8 *)AllocateExecutableMemory(region_size);\n"
            "#if PPSSPP_PLATFORM(IOS)\n"
            "\t\twritableRegion = (u8 *)XenithPSPWritableFor(region);  // Xenith: where the region is writable\n"
            "#else\n"
            "\t\twritableRegion = region;\n"
            "#endif\n"))
    # TV mode: Xenith's own panel stands where PPSSPP says that the game is on a television.
    change(source, "UI/EmuScreen.cpp",
           ("\tplayHereView_->SetVisibility(gameOnOutput_ ? V_VISIBLE : V_GONE);\n",
            "\tplayHereView_->SetVisibility(V_GONE);  // Xenith: its panel is there\n"),
           ("void EmuScreen::drawGameOnOutputMessage() {\n",
            "void EmuScreen::drawGameOnOutputMessage() {\n\treturn;  // Xenith: its panel is there\n"))
    change(source, "UI/EmuScreen.cpp",
           ('#include "Common/System/System.h"\n', '#include "Common/System/System.h"\n#include "Common/MemoryUtil.h"\n'),
           ("\tcoreParam.cpuCore = (CPUCore)g_Config.iCpuCore;\n"
            "\tcoreParam.bUseVertexDecoderJit = System_GetPropertyBool(SYSPROP_CAN_JIT);\n",
            "\tcoreParam.cpuCore = (CPUCore)g_Config.iCpuCore;\n"
            "\tcoreParam.bUseVertexDecoderJit = System_GetPropertyBool(SYSPROP_CAN_JIT);\n"
            "#if PPSSPP_PLATFORM(IOS)\n"
            "\t// Xenith: the JIT needs the code region Xenith's debugger prepares. Without it (no debugger this time), the\n"
            "\t// IR interpreter, and the setting stays as it is for the next game.\n"
            "\tif (!XenithPSPJITReady()) {\n"
            "\t\tif (coreParam.cpuCore == CPUCore::JIT || coreParam.cpuCore == CPUCore::JIT_IR)\n"
            "\t\t\tcoreParam.cpuCore = CPUCore::IR_INTERPRETER;\n"
            "\t\tcoreParam.bUseVertexDecoderJit = false;\n"
            "\t}\n"
            "#endif\n"))


def code_space(source: Path) -> None:
    # Xenith: the native JIT's code space fits the region Xenith's room gave (32 to 64 MB), not always 24 MB.
    change(source, "Core/MIPS/IR/IRNativeCommon.h",
           ("constexpr int NATIVE_CODE_SPACE_SIZE = 24 * 1024 * 1024;\n",
            "extern \"C\" int XenithPSPCodeSpaceSize(void);  // ios/XenithPSP.mm: up to 24 MB, as the region allows\n"
            "#define NATIVE_CODE_SPACE_SIZE XenithPSPCodeSpaceSize()\n"))


def picture(source: Path) -> None:
    # Xenith's Picture setting for PSP games (Fit, Fill, Zoom), in landscape: Fill stretches the picture over the
    # screen, Zoom keeps its shape and cuts off what does not fit. Fit is PPSSPP's own placement.
    name = "GPU/Common/PresentationCommon.cpp"
    change(source, name,
           ("void CalculateDisplayOutputRect(const DisplayLayoutConfig &config, FRect *rc, float origW, float origH, "
            "const FRect &screenFrame, int rotation, DeviceOrientation outputOrientation) {\n",
            "extern \"C\" int XenithPSPPictureMode(void);  // ios/XenithPSP.mm: 0 Fit, 1 Fill, 2 Zoom\n\n"
            "void CalculateDisplayOutputRect(const DisplayLayoutConfig &config, FRect *rc, float origW, float origH, "
            "const FRect &screenFrame, int rotation, DeviceOrientation outputOrientation) {\n"),
           ("\t// Ye olde 1080p hack: If everything is setup to exactly cover the screen (defaults), and the screen display aspect ratio is 16:9,\n",
            "\t// Xenith: Fill or Zoom, as Xenith's settings have it, when the screen is on its side.\n"
            "\tif (const int xenith = XenithPSPPictureMode(); xenith && !inOverlayHole && !config.bDisplayIntegerScale && frame.w > frame.h) {\n"
            "\t\tif (xenith == 1) {\n"
            "\t\t\toutW = scaledWidth;\n"
            "\t\t\toutH = scaledHeight;\n"
            "\t\t} else if (origRatio > frameRatio) {\n"
            "\t\t\toutH = scaledHeight;\n"
            "\t\t\toutW = scaledHeight * origRatio;\n"
            "\t\t} else {\n"
            "\t\t\toutW = scaledWidth;\n"
            "\t\t\toutH = scaledWidth / origRatio;\n"
            "\t\t}\n"
            "\t}\n\n"
            "\t// Ye olde 1080p hack: If everything is setup to exactly cover the screen (defaults), and the screen display aspect ratio is 16:9,\n"))


def pad(source: Path) -> None:
    # Xenith's skin for the touch controls of a game held upright: drawn in place of PPSSPP's looks by
    # ios/XenithPSPPad.cpp, which reads where the sticks are.
    change(source, "UI/GamepadEmu.h",
           ('#include "UI/EmuScreen.h"\n',
            '#include "UI/EmuScreen.h"\n\n'
            "#include <memory>\n"
            "#include <vector>\n"
            "namespace Draw { class Texture; }\n"
            "struct XenithPSPSkin;  // ios/XenithPSPPad.h\nstruct XenithPSPPlace;\n"),
           ("\tvoid Update() override;\n};\n\nclass GamepadComponent : public UI::View {\n",
            "\tvoid Update() override;\n\n"
            "\t// Xenith: the upright skin (ios/XenithPSPPad.cpp).\n"
            "\t~GamepadEmuView();\n"
            "\tvoid Draw(UIContext &dc) override;\n"
            "\tvoid DeviceLost() override;\n\n"
            "private:\n"
            "\tbool XenithDraw(UIContext &dc);\n"
            "\tvoid XenithRelease();\n"
            "\tvoid XenithPlace(int width, int height, int top);\n"
            "\tstd::string xenithPlaced_;  // what the places are for; empty: PPSSPP's own\n"
            "\tstd::shared_ptr<const std::vector<XenithPSPPlace>> xenithPlaces_;\n"
            "\tstd::shared_ptr<const XenithPSPSkin> xenithSkin_;\n"
            "\tstd::vector<Draw::Texture *> xenithTextures_;  // the case, then each control's look or null\n"
            "};\n\nclass GamepadComponent : public UI::View {\n"),
           ("class PSPStick : public GamepadComponent {\n",
            "class PSPStick : public GamepadComponent {\n\tfriend class GamepadEmuView;  // Xenith\n"),
           ("class PSPCustomStick : public PSPStick {\n",
            "class PSPCustomStick : public PSPStick {\n\tfriend class GamepadEmuView;  // Xenith\n"))


def app(source: Path) -> None:
    change(source, "ios/main.mm",
           ('#import "SceneDelegate.h"\n',
            '#import "SceneDelegate.h"\n\n'
            "// Xenith (XenithPSP.mm): PPSSPP's restart and exit, inside Xenith's process.\n"
            "extern \"C\" void XenithPSPRestart(const char *args);\n"
            "extern \"C\" void XenithPSPExitRequested(void);\n"),
           ("\t\tcase SYSPROP_CAN_JIT:\n\t\t\treturn g_jitAvailable;\n",
            "\t\tcase SYSPROP_CAN_JIT:\n"
            "\t\t\t// Xenith: a game starts with JIT when Xenith's debugger prepared the code region, and on the IR\n"
            "\t\t\t// interpreter otherwise (EmuScreen), so the setting is never turned off for lack of it.\n"
            "\t\t\treturn true;\n"),
           ("\t\t\t// Get the connected scenes\n"
            "\t\t\tNSSet<UIScene *> *scenes = [UIApplication sharedApplication].connectedScenes;\n\n"
            "\t\t\t// Find the app's scene. An external display has a scene of its own.\n"
            "\t\t\tfor (UIScene *scene in scenes) {\n"
            "\t\t\t\tif ([scene.delegate isKindOfClass:[SceneDelegate class]]) {\n"
            "\t\t\t\t\t[(SceneDelegate *)scene.delegate restart:args.c_str()];\n"
            "\t\t\t\t\tbreak;\n"
            "\t\t\t\t}\n"
            "\t\t\t}\n",
            "\t\t\tXenithPSPRestart(args.c_str());  // Xenith: its window, not a scene of PPSSPP's\n"),
           ("\t\t\t[sharedViewController shutdown];\n\t\t\texit(0);\n",
            "\t\t\tXenithPSPExitRequested();  // Xenith: back to Xenith's library, not out of the app\n"),
           ("int main(int argc, char *argv[]) {\n\tTimeInit();\n",
            "// Xenith: what main() does before UIKit starts, for PPSSPP inside Xenith's process (XenithPSP.mm calls it\n"
            "// once). Not its JIT tricks: Xenith's debugger prepares the JIT's code region.\n"
            "extern \"C\" void XenithPSPStartProcess(void) {\n"
            "\tTimeInit();\n"
            "\tversion = [[[UIDevice currentDevice] systemVersion] UTF8String];\n"
            "\tif (1 != sscanf(version.c_str(), \"%d\", &g_iosVersionMajor)) {\n"
            "\t\tg_iosVersionMajor = 15;\n"
            "\t}\n"
            "\tg_logManager.EnableOutput(LogOutput::Stdio);\n"
            "\tsignal(SIGPIPE, SIG_IGN);\n"
            "\tPROFILE_INIT();\n"
            "}\n\n"
            "// Xenith: hidden in the part and never called (its app still links with it).\n"
            "int main(int argc, char *argv[]) {\n\tTimeInit();\n"))
    change(source, "ios/ViewController.mm",
           ('#import "ios/ExternalDisplaySceneDelegate.h"\n',
            '#import "ios/ExternalDisplaySceneDelegate.h"\n\n'
            "// Xenith (XenithPSP.mm): when a game starts or ends, and when PPSSPP's screens are back at its main screen.\n"
            "extern \"C\" void XenithPSPUIStateChanged(void);\n"
            "extern \"C\" void XenithPSPTopLevelChanged(void);\n"),
           # A menu over the game (the skin's key) makes UIKit look for a first responder among the views, and found this one.
           ("@implementation KeyboardInputView\n\n- (BOOL)canBecomeFirstResponder {\n\treturn YES;\n",
            "static BOOL xenithKeyboardWanted;  // Xenith: only when PPSSPP asks for it\n\n"
            "@implementation KeyboardInputView\n\n- (BOOL)canBecomeFirstResponder {\n\treturn xenithKeyboardWanted;\n"),
           ("\t[keyboardInputView_ becomeFirstResponder];\n",
            "\txenithKeyboardWanted = YES;\n\t[keyboardInputView_ becomeFirstResponder];\n"),
           ("- (void)hideKeyboard {\n", "- (void)hideKeyboard {\n\txenithKeyboardWanted = NO;\n"),
           ("#if !PPSSPP_PLATFORM(TVOS) && __IPHONE_OS_VERSION_MAX_ALLOWED >= 270000\n"
            "\t// From iOS 27, an external display scene",
            "// Xenith: no external display scene. Xenith's is the app's only scene, and a Duo's second screen counts as an\n"
            "// external display.\n"
            "#if 0\n"
            "\t// From iOS 27, an external display scene"),
           ("- (void)uiStateChanged {\n\t[self setNeedsUpdateOfScreenEdgesDeferringSystemGestures];\n",
            "- (void)uiStateChanged {\n\tXenithPSPUIStateChanged();\n"
            "\t[self setNeedsUpdateOfScreenEdgesDeferringSystemGestures];\n"),
           ("- (void)topLevelChanged {\n#if PPSSPP_PLATFORM(TVOS)\n",
            "- (void)topLevelChanged {\n\tXenithPSPTopLevelChanged();\n#if PPSSPP_PLATFORM(TVOS)\n"))
    # TV mode: PPSSPP's own second output, in a view of Xenith's in place of a window in a scene of PPSSPP's.
    change(source, "ios/ExternalDisplaySceneDelegate.mm",
           ("@interface ExternalDisplaySceneDelegate ()\n",
            "// Xenith (XenithPSP.mm): the game's output in `place`, or nowhere for nil. On the main thread.\n"
            "void XenithPSPOutputIn(UIView *place, CGRect frame) {\n"
            "\tstatic ExternalDisplayViewController *shown;\n"
            "\tif (shown && shown.view.superview != place) {\n"
            "\t\t[shown.view removeFromSuperview];\n"
            "\t\tif (shown.outputId) {\n"
            "\t\t\t// As detach below: the layer stays until the render thread has let go of it.\n"
            "\t\t\tconst int outputId = shown.outputId;\n"
            "\t\t\tvoid *layer = shown.retainedLayer;\n"
            "\t\t\tdispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{\n"
            "\t\t\t\tif (Native_RemoveOutputAndWait(outputId)) {\n"
            "\t\t\t\t\tCFRelease(layer);\n"
            "\t\t\t\t}\n"
            "\t\t\t});\n"
            "\t\t}\n"
            "\t\tshown = nil;\n"
            "\t}\n"
            "\tif (!place) {\n"
            "\t\treturn;\n"
            "\t}\n"
            "\tif (!shown) {\n"
            "\t\tshown = [[ExternalDisplayViewController alloc] init];\n"
            "\t\t[place addSubview:shown.view];\n"
            "\t}\n"
            "\tshown.view.frame = frame;\n"
            "}\n\n"
            "@interface ExternalDisplaySceneDelegate ()\n"))
    name = "Core/Util/DarwinFileSystemServices.mm"
    change(source, name,
           ('#include "DarwinFileSystemServices.h"\n',
            '#include "DarwinFileSystemServices.h"\n\n'
            "// Xenith: PPSSPP's own defaults, apart from Xenith's and the other parts' (ios/XenithPSP.mm), and its memory\n"
            "// stick, the part's folder in Documents.\n"
            "extern \"C\" const char *XenithPSPMemoryStick(void);\n"
            "static NSUserDefaults *XenithPSPDefaults() {\n"
            "\tstatic NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:@\"org.xenith.emulator.psp\"];\n"
            "\treturn defaults;\n"
            "}\n"),
           ("    NSString *documentsPath = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)\n"
            "                               objectAtIndex:0];\n"
            "    return Path(documentsPath.UTF8String);\n",
            "    return Path(XenithPSPMemoryStick());\n"))
    change_all(source, name, "[NSUserDefaults standardUserDefaults]", "XenithPSPDefaults()", 5)


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    source, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    if not (source / "ios" / "ViewController.mm").is_file():
        sys.exit(f"stage.py: {source} is not PPSSPP's source")
    copy_tree(source, out)
    build_files(source)
    jit(source)
    code_space(source)
    picture(source)
    pad(source)
    app(source)
    for name in sorted(CHANGED):
        write(out / name, noted(name, TEXTS[name]))
    for name in ["XenithPSP.mm", "XenithPSPScreens.cpp", "XenithPSPPad.h", "XenithPSPPad.cpp"]:
        write(out / "ios" / name, (HERE / name).read_text(encoding="utf-8"))
    write(out / "ios/XenithEmulatorPart.h", (HERE.parent / "XenithEmulatorPart.h").read_text(encoding="utf-8"))
    write(out / "ios/XenithJITRoom.h", (HERE.parent / "XenithJITRoom.h").read_text(encoding="utf-8"))
    prefix = ["// Xenith: PPSSPP's Objective-C classes under names of their own (emulators/psp/stage.py), and its fonts",
              "// from the part's framework.", "#pragma once"]
    prefix += [f"#define {name} XenithPSP{name}" for name in CLASSES]
    prefix += ['#define PPSSPP_FONT_BUNDLE [NSBundle bundleForClass:NSClassFromString(@"XenithPSP")]']
    write(out / "xenith/prefix.h", "\n".join(prefix) + "\n")
    print(f"stage.py: {len(CHANGED)} files changed")


if __name__ == "__main__":
    main()
