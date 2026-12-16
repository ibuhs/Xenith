#!/usr/bin/env python3
"""Copies DolphiniOS's source into a work folder and makes the changes it needs to run inside Xenith.

DolphiniOS itself is not changed. Every change names the text it replaces and stops when the source no longer has it
exactly once (or, for the changes made all over, at all), so a newer DolphiniOS is either staged completely or not at
all. Files are copied as clones (no extra space) and a changed file is written only when its text differs, so a
second run does not make the build start over.
  usage: stage.py <DolphiniOS folder> <work folder>

DolphiniOS is under the GPL-2.0-or-later, which asks that a changed file says that it was changed, and when: every
file changed here gets CHANGED_NOTE after its first comment block.
"""

import re
import subprocess
import sys
from pathlib import Path

# Not copied: git's data and DolphiniOS's own builds (its core is built inside the source folder).
SKIP = {".git", ".DS_Store", "build-iphoneos-Release", "build-iphoneos-RelWithDebInfo", "Source/iOS/App/venv"}
APP = "Source/iOS/App"
PROJECT = f"{APP}/DolphiniOS.xcodeproj/project.pbxproj"
CHANGED_NOTE = ("// Changed for Xenith (https://github.com/ibuhs/Xenith) in December 2026: see Xenith's "
                "emulators/wii/stage.py.\n")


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


def noted(name: str, text: str) -> str:
    """The text with CHANGED_NOTE after its header (the comment lines it starts with), once."""
    if name.endswith(".pbxproj"):  # an old-style property list: its first line stays first, and // is not a comment
        note = "/* " + CHANGED_NOTE[3:].rstrip("\n") + " */\n"
        if note in text:
            return text
        first, _, rest = text.partition("\n")
        return first + "\n" + note + rest
    if name.endswith((".storyboard", ".xib", ".plist")):  # XML: after its declaration
        note = "<!-- " + CHANGED_NOTE[3:].rstrip("\n") + " -->\n"
        if note in text:
            return text
        first, _, rest = text.partition("\n")
        return first + "\n" + note + rest
    hash = name.endswith(("CMakeLists.txt", ".cmake", ".sh"))  # their comments start with #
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
TEXTS: dict[str, str] = {}  # the changed text of each file, before the note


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
    """As change, for a text that is there a known number of times."""
    text = current(source, name)
    if text.count(before) != times:
        sys.exit(f"stage.py: {name} has this {text.count(before)} times, not {times}:\n{before}")
    CHANGED.add(name)
    TEXTS[name] = text.replace(before, after)


# --- the core: JIT -------------------------------------------------------------------------------------------------

# The region for compiled code, as Xenith's other emulators keep theirs: in room below 8 GB reserved as the part loads
# (StikDebug on iOS 27 loses the high bits of a larger address), prepared by the debugger Xenith attaches with StikJIT's
# universal script (brk #0xf00d, x16 = 1) in 64 MB pieces, after which the part lets the debugger go. DolphiniOS's own
# request (brk #0x69) is StikDebug's script for DolphiniOS, which Xenith's helper does not run.
LUCK_TXM_REGION = """// Xenith: the room below 8 GB for the code region is Xenith's, lent while a game runs and given back when it ends
// (XenithJITRoomBorrow, in Xenith's program), which shares it out among the emulators that need one.
namespace
{
constexpr size_t kXenithPiece = size_t(64) << 20;

struct XenithRoom
{
  u8* start = nullptr;
  size_t size = 0;
};

// Dolphin's share of Xenith's room: up to what its four code spaces of 64 MB and the rest need. It is Dolphin's for
// the session (code the debugger prepared can be neither freed nor mapped over), so later games use it as it is.
XenithRoom XenithBorrowRoom()
{
  constexpr size_t kMost = size_t(288) << 20, kLeast = size_t(96) << 20;
  using Borrow = void* (*)(size_t*, const char*);
  static const auto borrow = reinterpret_cast<Borrow>(dlsym(RTLD_DEFAULT, "XenithJITRoomBorrow"));
  size_t size = kMost;
  void* start = borrow ? borrow(&size, "GameCube and Wii") : nullptr;
  if (!start || size < kLeast)
    return XenithRoom{};
  return XenithRoom{static_cast<u8*>(start), std::min(size, kMost)};
}

// Borrowed when a game needs it (XenithWiiJITRoom, AllocateExecutableMemoryRegion_LuckTXM).
XenithRoom s_xenith_room;
XenithRoom& XenithLowRoom()
{
  if (!s_xenith_room.start)
    s_xenith_room = XenithBorrowRoom();
  return s_xenith_room;
}

// The region's own allocator (an instance of Dolphin's lwmem, set up once), and how many of its blocks are in use.
lwmem_t s_xenith_lw;
std::atomic<int> s_xenith_live{0};

// Asks the debugger to prepare a piece: StikJIT's universal script answers with x0 = the piece's address.
__attribute__((noinline, optnone, naked)) void* XenithPrepare(void* address, size_t size)
{
  asm("mov x16, #1\\n"
      "brk #0xf00d\\n"
      "ret");
}

// With no debugger the brk raises SIGTRAP: the handler steps over it and says so, rather than ending the app.
volatile sig_atomic_t s_xenith_unanswered = 0;
void XenithTrap(int, siginfo_t*, void* context)
{
  auto* uc = static_cast<ucontext_t*>(context);
  const uint64_t pc = __darwin_arm_thread_state64_get_pc(uc->uc_mcontext->__ss);
  s_xenith_unanswered = 1;
  uc->uc_mcontext->__ss.__x[0] = 0;
  __darwin_arm_thread_state64_set_pc_fptr(uc->uc_mcontext->__ss, reinterpret_cast<void*>(pc + 4));
}
}  // namespace

extern "C" void XenithWiiTrace(const char* format, ...);

namespace Common
{
size_t XenithJitCodeSize()
{
  // DolphiniOS's 64 MB for each of the ARM JIT's four code spaces when the room has it, smaller (in 16 MB steps)
  // when it is tighter: a full code space is cleared and compiled again, which costs time but works.
  const size_t room = s_xenith_room.size;  // not borrowed here: the region is there before the code spaces
  if (room == 0)
    return size_t(64) << 20;
  const size_t each = ((room - (size_t(32) << 20)) / 4) & ~((size_t(16) << 20) - 1);
  return std::clamp(each, size_t(16) << 20, size_t(64) << 20);
}

void AllocateExecutableMemoryRegion_LuckTXM()
{
  if (g_rx_region)
  {
    return;
  }

  XenithRoom& room = XenithLowRoom();
  if (!room.start)
  {
    XenithWiiTrace("JIT: no room below 8 GB for the code region");
    PanicAlertFmt("There is no room for the JIT's code below 8 GB. Close Xenith fully, open it again and start this "
                  "game.");
    return;
  }
  const size_t size = room.size;
  u8* rx_ptr = static_cast<u8*>(mmap(room.start, size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0));

  if (rx_ptr == MAP_FAILED)
  {
    PanicAlertFmt("AllocateExecutableMemoryRegion failed! mmap returned {}", LastStrerrorString());
    return;
  }

  struct sigaction trap = {}, before = {};
  trap.sa_sigaction = XenithTrap;
  trap.sa_flags = SA_SIGINFO;
  sigaction(SIGTRAP, &trap, &before);
  s_xenith_unanswered = 0;
  bool prepared = true;
  for (size_t done = 0; done < size && prepared; done += kXenithPiece)
  {
    u8* piece = rx_ptr + done;
    const size_t length = std::min(kXenithPiece, size - done);
    XenithWiiTrace("JIT: asking the debugger to prepare %zu MB at %p", length >> 20, static_cast<void*>(piece));
    const auto asked = std::chrono::steady_clock::now();
    void* answer = XenithPrepare(piece, length);
    const auto took = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - asked).count();
    XenithWiiTrace("JIT: the debugger answered %p after %lld ms%s", answer, static_cast<long long>(took),
                   s_xenith_unanswered ? " (no debugger)" : "");
    prepared = !s_xenith_unanswered && answer == piece;
  }
  sigaction(SIGTRAP, &before, nullptr);
  if (!prepared)
  {
    mmap(rx_ptr, size, PROT_NONE, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);  // reserved again for a later try
    PanicAlertFmt("The debugger did not prepare the JIT's code region. Quit the game and start it again.");
    return;
  }
"""

LUCK_TXM_FREE = """
// Xenith: the room for the code region in MB (borrowed from Xenith if it was not), 0 when there is none.
extern "C" size_t XenithWiiJITRoom()
{
  return XenithLowRoom().size >> 20;
}

// Xenith: whether the code region is there, prepared by the debugger for this game.
extern "C" bool XenithWiiJITRegionReady()
{
  return g_rx_region != nullptr;
}

// Xenith: kept for the session. Code the debugger prepared can be neither freed nor mapped over (Permission denied,
// seen on the Duo), so the region stays Dolphin's and its next game uses it without the debugger.
extern "C" void XenithWiiJITRelease()
{
}
"""


def core(source: Path) -> None:
    name = "Source/Core/Common/MemoryUtil_iOS_LuckTXM.cpp"
    change(source, name,
           ("#include <lwmem/lwmem.h>\n#include <mach/mach.h>\n",
            "#include <algorithm>\n#include <atomic>\n#include <chrono>\n#include <csignal>\n#include <cstdarg>\n"
            "#include <cstring>\n#include <dlfcn.h>\n"
            "#include <lwmem/lwmem.h>\n#include <mach/mach.h>\n#include <sys/ucontext.h>\n"),
           ("// 512 MiB... hopefully this is enough, because we can't allocate more if we need it\n"
            "constexpr size_t EXECUTABLE_REGION_SIZE = 536870912;\n\n", ""),
           ("namespace Common\n{\nvoid AllocateExecutableMemoryRegion_LuckTXM()\n{\n  if (g_rx_region)\n  {\n    return;\n  }\n\n"
            "  const size_t size = EXECUTABLE_REGION_SIZE;\n"
            "  u8* rx_ptr = static_cast<u8*>(mmap(nullptr, size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE, -1, 0));\n\n"
            "  if (!rx_ptr)\n  {\n"
            "    PanicAlertFmt(\"AllocateExecutableMemoryRegion failed! mmap returned {}\", LastStrerrorString());\n"
            "    return;\n  }\n\n"
            "  asm (\"mov x0, %0\\n\"\n       \"mov x1, %1\\n\"\n       \"brk #0x69\" :: \"r\" (rx_ptr), \"r\" (size) : \"x0\", \"x1\");\n",
            LUCK_TXM_REGION),
           ("  size_t lwret = lwmem_assignmem(regions);\n",
            "  memset(&s_xenith_lw, 0, sizeof(s_xenith_lw));  // Xenith: the allocator of the part's own region\n"
            "  size_t lwret = lwmem_assignmem_ex(&s_xenith_lw, regions);\n"),
           ("  void* raw = lwmem_malloc(size + pagesize - 1 + sizeof(void*));\n",
            "  void* raw = lwmem_malloc_ex(&s_xenith_lw, nullptr, size + pagesize - 1 + sizeof(void*));  // Xenith\n"
            "  if (raw)\n    s_xenith_live++;\n"),
           ("void FreeExecutableMemory_LuckTXM(void* ptr)\n{\n  lwmem_free(((void**)ptr)[-1]);\n}\n}  // namespace Common",
            "void FreeExecutableMemory_LuckTXM(void* ptr)\n{\n  lwmem_free_ex(&s_xenith_lw, ((void**)ptr)[-1]);  // Xenith\n"
            "  s_xenith_live--;\n}\n}  // namespace Common\n"
            + LUCK_TXM_FREE))

    # Once the region is there (or, without TXM, once the debugger has marked the app), the part lets the debugger go.
    change(source, "Source/Core/Common/MemoryUtil_iOS.cpp",
           ("void AllocateExecutableMemoryRegion()\n{\n  if (g_jit_type == JitType::LuckTXM)\n  {\n"
            "    AllocateExecutableMemoryRegion_LuckTXM();\n  }\n}\n",
            "extern \"C\" void XenithWiiJITDone(void);  // Xenith: lets the debugger go, when it was attached for this game\n\n"
            "void AllocateExecutableMemoryRegion()\n{\n  if (g_jit_type == JitType::LuckTXM)\n  {\n"
            "    AllocateExecutableMemoryRegion_LuckTXM();\n  }\n  XenithWiiJITDone();\n}\n"))

    change(source, "Source/Core/Common/MemoryUtil.h",
           ("// LuckTXM\nvoid* AllocateExecutableMemory_LuckTXM(size_t size);\n",
            "// LuckTXM\n// Xenith: each of the ARM JIT's four code spaces, sized to the room the part found below 8 GB.\n"
            "size_t XenithJitCodeSize();\nvoid* AllocateExecutableMemory_LuckTXM(size_t size);\n"))

    change(source, "Source/Core/Core/PowerPC/JitArm64/Jit.cpp",
           ("constexpr size_t NEAR_CODE_SIZE = 1024 * 1024 * 64;\n",
            "#include \"Common/MemoryUtil.h\"\n\n"
            "// Xenith: the code spaces fit the room for compiled code the part found below 8 GB.\n"
            "#define NEAR_CODE_SIZE (Common::XenithJitCodeSize())\n"),
           ("constexpr size_t FAR_CODE_SIZE = 1024 * 1024 * 64;\nconstexpr size_t TOTAL_CODE_SIZE = NEAR_CODE_SIZE * 2 + FAR_CODE_SIZE * 2;\n",
            "#define FAR_CODE_SIZE (Common::XenithJitCodeSize())\n#define TOTAL_CODE_SIZE (NEAR_CODE_SIZE * 2 + FAR_CODE_SIZE * 2)\n"))

    # fmt 10.2.1's chrono.h does not compile with Xcode 27's clang (a format string checked at compile time inside a
    # template that is not a constant expression there); fmt checks this one at run time instead.
    change(source, "Externals/fmt/fmt/include/fmt/chrono.h",
           ("  fmt::format_to(std::back_inserter(buf), FMT_STRING(\"{:.{}f}\"),\n",
            "  fmt::format_to(std::back_inserter(buf), fmt::runtime(\"{:.{}f}\"),  // Xenith\n"))

    # The core's own library (which DolphiniOS's app loads) leaves the three functions of Xenith's side to be found when
    # it loads; the part itself is linked from the same pieces with Xenith's side in (build.sh, relink.py).
    change(source, "Source/iOS/Library/CMakeLists.txt",
           ('  LINK_FLAGS "-Wl,-all_load"\n',
            '  LINK_FLAGS "-Wl,-all_load -Wl,-U,_XenithWiiTrace -Wl,-U,_XenithWiiJITDone -Wl,-U,_XenithWiiPictureMode"  # Xenith\n'))

    # MoltenVK, for its Vulkan renderer (Metal is its own), is next to the part in Xenith's Frameworks folder.
    change(source, "Source/Core/VideoBackends/Vulkan/VulkanLoader.cpp",
           ('  std::string filename = File::GetBundleDirectory() + "/Frameworks/MoltenVK.framework/MoltenVK";\n',
            '  std::string filename = File::GetBundleDirectory() + "/../MoltenVK.framework/MoltenVK";  // Xenith\n'))

    # Sound with the silent switch on, as in the rest of Xenith (DolphiniOS obeys it unless told otherwise in its
    # Sound settings, where the choice stays).
    change(source, "Source/Core/Core/Config/iOSSettings.cpp",
           ('const Info<int> MAIN_MUTE_SWITCH_MODE{{System::Main, "iOS", "MuteSwitchMode"}, 0};',
            'const Info<int> MAIN_MUTE_SWITCH_MODE{{System::Main, "iOS", "MuteSwitchMode"}, 1};  // Xenith: ignore'))

    # The speed, FPS and frame-time counters in the top-left corner, right of DolphiniOS's pull-down button (8 points from
    # the edge, 44 wide), and the next one to the right of the one before, in place of the top-right corner.
    metrics = "Source/Core/VideoCommon/PerformanceMetrics.cpp"
    change(source, metrics,
           ("  float window_x = display_size.x - window_padding;\n",
            "  float window_x = window_padding + 56.f * backbuffer_scale;  // Xenith: top left, past the pull-down button\n"))
    change_all(source, metrics, "ImVec2(1.0f, 0.0f)", "ImVec2(0.0f, 0.0f)", 4)
    change_all(source, metrics, "      window_x -= window_width + window_padding;\n",
               "      window_x += window_width + window_padding;\n", 3)

    # Its data (the Sys folder) is in the part's framework, not in the app.
    change(source, "Source/Core/Common/FileUtil.cpp",
           ("#if defined(__APPLE__)\nstd::string GetBundleDirectory()\n{\n  CFURLRef bundle_ref = CFBundleCopyBundleURL(CFBundleGetMainBundle());\n",
            "#if defined(__APPLE__)\nstd::string GetBundleDirectory()\n{\n"
            "#ifdef IPHONEOS\n  // Xenith: the folder of the framework this code is in.\n  Dl_info xenith_image;\n"
            "  if (dladdr(reinterpret_cast<void*>(&GetBundleDirectory), &xenith_image) && xenith_image.dli_fname)\n  {\n"
            "    const std::string path = xenith_image.dli_fname;\n    return path.substr(0, path.rfind('/'));\n  }\n#endif\n"
            "  CFURLRef bundle_ref = CFBundleCopyBundleURL(CFBundleGetMainBundle());\n"),
           ("#include \"Common/FileUtil.h\"\n", "#include \"Common/FileUtil.h\"\n\n#ifdef IPHONEOS\n#include <dlfcn.h>\n#endif\n"))


# --- the app's code: its own settings, bundle and folders ------------------------------------------------------------

# Declared in each Objective-C file that uses them; defined in XenithWiiPages.mm.
OBJC_DECLARATIONS = """
// Xenith: DolphiniOS's bundle and settings inside Xenith (XenithWiiPages.mm).
#ifdef __cplusplus
extern "C" {
#endif
NSBundle* XenithWiiBundle(void);
NSUserDefaults* XenithWiiDefaults(void);
#ifdef __cplusplus
}
#endif
"""

OBJC_EVERYWHERE = [
    (r"\[NSUserDefaults standardUserDefaults\]", "XenithWiiDefaults()"),
    (r"NSUserDefaults\.standardUserDefaults\b", "XenithWiiDefaults()"),
    (r"\[NSBundle mainBundle\]", "XenithWiiBundle()"),
    (r"\bbundle:nil\]", "bundle:XenithWiiBundle()]"),
    (r"\[UIImage imageNamed:(@\"[^\"]+\")\]", r"[UIImage imageNamed:\1 inBundle:XenithWiiBundle() compatibleWithTraitCollection:nil]"),
]
SWIFT_EVERYWHERE = [
    (r"\bUserDefaults\.standard\b", "UserDefaults.xenithWii"),
    (r"\bBundle\.main\b", "Bundle.xenithWii"),
    (r"\bbundle: nil\)", "bundle: Bundle.xenithWii)"),
    (r"\bUIImage\(named: ([^,()]+)\)", r"UIImage(named: \1, in: Bundle.xenithWii, compatibleWith: nil)"),
]
# What may not be left after them.
LEFT = [r"standardUserDefaults", r"\bUserDefaults\.standard\b", r"\bmainBundle\b", r"\bBundle\.main\b",
        r"bundle: ?nil\b", r"\[UIImage imageNamed:@\"[^\"]+\"\]", r"\bUIImage\(named: [^,()]+\)"]
# The app's own pieces that are not built into the part, or not used there (main.m never runs).
NOT_CHECKED = {f"{APP}/Common/main.m", f"{APP}/Common/Jit/JitManager+PTrace.m", f"{APP}/Common/Jit/JitManager+AltServer.m"}

SWIFT_STORAGE = """

// Xenith: DolphiniOS's settings and bundle inside Xenith (see Xenith's emulators/wii/stage.py, which puts these names
// in place of UserDefaults.standard and Bundle.main all over DolphiniOS's Swift code).
extension UserDefaults {
  /// DolphiniOS's settings, apart from Xenith's and the other emulators'.
  static var xenithWii: UserDefaults { XenithWiiDefaults() }
}

extension Bundle {
  /// The part's framework, which holds DolphiniOS's resources.
  static var xenithWii: Bundle { XenithWiiBundle() }
}
"""

BRIDGE_DECLARATIONS = """
// Xenith (see Xenith's emulators/wii): the part's folders, bundle and settings, and its JIT.
#ifdef __cplusplus
extern "C" {
#endif
const char* XenithWiiUserFolder(void);
NSBundle* XenithWiiBundle(void);
NSUserDefaults* XenithWiiDefaults(void);
bool XenithWiiJITAvailable(void);
bool XenithWiiAsksCalibration(void);
#ifdef __cplusplus
}
#endif
"""


def picture(source: Path) -> None:
    # Xenith's Picture setting for GameCube and Wii games (Fit, Fill, Zoom), in landscape: Fill stretches the picture
    # over the screen, Zoom keeps its shape and cuts off what does not fit. Fit is Dolphin's own placement.
    change(source, "Source/Core/VideoCommon/Present.cpp",
           ("void Presenter::UpdateDrawRectangle()\n{\n",
            "}  // namespace VideoCommon\n\n"
            "extern \"C\" int XenithWiiPictureMode(void);  // Xenith (XenithWii.mm): 0 Fit, 1 Fill, 2 Zoom\n\n"
            "namespace VideoCommon\n{\n"
            "void Presenter::UpdateDrawRectangle()\n{\n"),
           ("  m_target_rectangle.left = static_cast<int>(std::round(win_width / 2.0 - int_draw_width / 2.0));\n",
            "  // Xenith: Fill or Zoom, as Xenith's settings have it, when the screen is on its side.\n"
            "  if (const int xenith = XenithWiiPictureMode();\n"
            "      xenith && win_width > win_height && int_draw_width > 0 && int_draw_height > 0)\n"
            "  {\n"
            "    if (xenith == 1)\n"
            "    {\n"
            "      int_draw_width = static_cast<int>(win_width);\n"
            "      int_draw_height = static_cast<int>(win_height);\n"
            "    }\n"
            "    else\n"
            "    {\n"
            "      const float zoom = std::max(win_width / int_draw_width, win_height / int_draw_height);\n"
            "      int_draw_width = static_cast<int>(std::round(int_draw_width * zoom));\n"
            "      int_draw_height = static_cast<int>(std::round(int_draw_height * zoom));\n"
            "    }\n"
            "  }\n\n"
            "  m_target_rectangle.left = static_cast<int>(std::round(win_width / 2.0 - int_draw_width / 2.0));\n"))


def app(source: Path) -> None:
    # Its folder: the part's, in Xenith's Documents (Documents/Emulators/GameCube and Wii).
    change(source, f"{APP}/Common/UserFolderUtil.swift",
           ("#if NONJAILBROKEN || TROLLSTORE\n    return NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true)[0]\n",
            "#if NONJAILBROKEN || TROLLSTORE\n    return String(cString: XenithWiiUserFolder())  // Xenith\n"))
    TEXTS[f"{APP}/Common/UserFolderUtil.swift"] += SWIFT_STORAGE

    change(source, f"{APP}/Common/Swift/BridgingHeader.h",
           ("#import \"FirebaseService.h\"\n", "#import \"FirebaseService.h\"\n" + BRIDGE_DECLARATIONS))

    # JIT is Xenith's: there is JIT once Xenith has attached its debugger for a game, or the code region is there.
    change(source, f"{APP}/Common/Jit/JitManager.m",
           ("#import \"JitManager+Debugger.h\"\n",
            "#import \"JitManager+Debugger.h\"\n\nbool XenithWiiJITAvailable(void);  // Xenith (XenithWii.mm)\n"),
           ("    self.acquiredJit = [self checkIfProcessIsDebugged];\n    \n"
            "    if (self.deviceHasTxm && self.acquiredJit) {\n"
            "      self.acquisitionError = @\"A debugger is attached. However, if the debugger is not StikDebug, DolphiniOS will crash when emulation starts.\";\n    }\n",
            "    // Xenith: its own helper; the app's \"debugged\" mark stays set after another emulator had JIT.\n"
            "    self.acquiredJit = XenithWiiJITAvailable();\n"))

    # No Firebase: neither its analytics nor its crash reports, which DolphiniOS turns on only in its official builds.
    change(source, f"{APP}/Common/Services/FirebaseService.mm",
           ("#import <FirebaseAnalytics/FirebaseAnalytics.h>\n#import <FirebaseCore/FirebaseCore.h>\n"
            "#import <FirebaseCrashlytics/FirebaseCrashlytics.h>\n", ""),
           ("  if ([VersionManager shared].appVersion.source != DOLBuildSourceOfficial) {\n    return true;\n  }\n  \n"
            "  [FIRApp configure];\n",
            "  return true;  // Xenith: Firebase is not built in\n#if 0\n  [FIRApp configure];\n"),
           ("  [FIRAnalytics setAnalyticsCollectionEnabled:analyticsEnabled];\n"
            "  [[FIRCrashlytics crashlytics] setCrashlyticsCollectionEnabled:analyticsEnabled];\n", ""),
           ("    _shouldSendInitialEvent = false;\n  }\n  \n  return true;\n}\n",
            "    _shouldSendInitialEvent = false;\n  }\n#endif\n}\n"),
           ("    [FIRAnalytics logEventWithName:@\"version_start\" parameters:@{\n"
            "      @\"type\" : appType,\n      @\"version\" : [VersionManager shared].appVersion.userFacing\n    }];\n",
            "    (void)appType;  // Xenith: Firebase is not built in\n"))
    change(source, f"{APP}/Common/UI/BootNotice/Analytics/AnalyticsNoticeViewController.mm",
           ("#import <FirebaseAnalytics/FirebaseAnalytics.h>\n#import <FirebaseCrashlytics/FirebaseCrashlytics.h>\n", ""),
           ("  [FIRAnalytics setAnalyticsCollectionEnabled:response];\n"
            "  [[FIRCrashlytics crashlytics] setCrashlyticsCollectionEnabled:response];\n", ""))
    change(source, f"{APP}/Common/UI/Emulation/EmulationViewController.mm",
           ("#import <FirebaseAnalytics/FirebaseAnalytics.h>\n\n", ""),
           ("- (void)receiveTitleChangedNotification {\n  if (Config::Get(Config::MAIN_ANALYTICS_ENABLED)) {\n",
            "- (void)receiveTitleChangedNotification {\n  if ((false)) {  // Xenith: Firebase is not built in\n"),
           ("    [FIRAnalytics logEventWithName:@\"game_start\" parameters:@{\n"
            "      @\"game_uid\" : title,\n      @\"is_returning\" : @\"false\", // TODO\n"
            "      @\"connected_controllers\" : [controllerList count] != 0 ? [controllerList componentsJoinedByString:@\", \"] : @\"none\"\n"
            "    }];\n",
            "    (void)title;\n"),
           # The pointer questions come before Wii games only: a GameCube game has no Wii Remote.
           ("- (void)showPreGameCalibration {\n",
            "- (void)showPreGameCalibration {\n  if (!XenithWiiAsksCalibration()) {  // Xenith: a GameCube game\n"
            "    [self startEmulation];\n    return;\n  }\n\n"),
           ("@interface EmulationViewController ()\n",
            "extern \"C\" bool XenithWiiAsksCalibration(void);  // Xenith (XenithWiiPages.mm)\n\n@interface EmulationViewController ()\n"))

    # Xenith's own icon stays: DolphiniOS's App Icon row is not shown.
    change(source, f"{APP}/Common/UI/Settings/SettingsRootViewController.swift",
           ("  @IBAction func unwindToSettings( _ seg: UIStoryboardSegue) {}\n",
            "  // Xenith: no App Icon row; the app's icon is Xenith's.\n"
            "  override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {\n"
            "    let cell = super.tableView(tableView, cellForRowAt: indexPath)\n"
            "    if cell.tag == RowTag.appIcon.rawValue {\n      cell.isHidden = true\n      return 0\n    }\n"
            "    return super.tableView(tableView, heightForRowAt: indexPath)\n  }\n\n"
            "  @IBAction func unwindToSettings( _ seg: UIStoryboardSegue) {}\n"))

    screen(source)
    project(source)

    # Everywhere in its own code: the part's settings and bundle.
    for path in sorted((source / APP).rglob("*")):
        name = str(path.relative_to(source))
        if path.suffix not in (".m", ".mm", ".swift") or "/DolphiniOSTests/" in name or name in NOT_CHECKED:
            continue
        text = current(source, name)
        new = text
        if path.suffix == ".swift":
            for pattern, replacement in SWIFT_EVERYWHERE:
                new = re.sub(pattern, replacement, new)
        else:
            for pattern, replacement in OBJC_EVERYWHERE:
                new = re.sub(pattern, replacement, new)
            if new != text and "XenithWiiBundle(void);" not in new:
                imports = list(re.finditer(r"^#import .*\n", new, re.M))
                at = imports[-1].end() if imports else 0
                new = new[:at] + OBJC_DECLARATIONS + new[at:]
        for pattern in LEFT:
            if re.search(pattern, new) and not name.endswith("UserFolderUtil.swift"):
                sys.exit(f"stage.py: {name} still has {pattern}")
        if new != text:
            CHANGED.add(name)
            TEXTS[name] = new


# The project: Firebase and its package out, the strings scripts (which rewrite the source, with tools Xenith's build
# does not need) out, and Xenith's bridge (XenithWiiPages.mm) in.
def screen(source: Path) -> None:
    # The picture's view spans the screen from edge to edge rather than the safe area: the Duo's safe area in
    # landscape is inset on one side only, about 200 pixels, so the picture sat to the left with black on its right.
    # Dolphin fits the picture into the view, centred. The pull-down button stays inside the safe area.
    change(source, "Source/iOS/App/DolphiniOS/UI/Emulation/Emulation.storyboard",
           ('<constraint firstItem="jUv-WO-T8S" firstAttribute="trailing" secondItem="vDu-zF-Fre" '
            'secondAttribute="trailing" id="21u-m5-3Pf"/>',
            '<constraint firstItem="jUv-WO-T8S" firstAttribute="trailing" secondItem="5EZ-qb-Rvc" '
            'secondAttribute="trailing" id="21u-m5-3Pf"/>'),
           ('<constraint firstItem="jUv-WO-T8S" firstAttribute="leading" secondItem="vDu-zF-Fre" '
            'secondAttribute="leading" id="RmJ-bG-Qc7"/>',
            '<constraint firstItem="jUv-WO-T8S" firstAttribute="leading" secondItem="5EZ-qb-Rvc" '
            'secondAttribute="leading" id="RmJ-bG-Qc7"/>'),
           ('<constraint firstItem="agl-Jo-GPL" firstAttribute="leading" secondItem="jUv-WO-T8S" '
            'secondAttribute="leading" constant="8" id="YEt-i2-3vu"/>',
            '<constraint firstItem="agl-Jo-GPL" firstAttribute="leading" secondItem="vDu-zF-Fre" '
            'secondAttribute="leading" constant="8" id="YEt-i2-3vu"/>'))


def project(source: Path) -> None:
    def script(phase: str) -> tuple[str, str]:
        before = re.search(r"\t\t" + re.escape(phase) + r" = \{.*?shellScript = (\".*?\");\n", current(source, PROJECT), re.S)
        if not before:
            sys.exit(f"stage.py: no build phase {phase}")
        start = before.group(0)
        return start, start.replace(before.group(1), '"echo \\"Xenith: skipped\\"\\n"')

    change(source, PROJECT,
           ("\t\tB97E4B492964CBA100B3EE9C /* FirebaseAnalyticsWithoutAdIdSupport in Frameworks */ = {isa = PBXBuildFile; productRef = B97E4B482964CBA100B3EE9C /* FirebaseAnalyticsWithoutAdIdSupport */; };\n"
            "\t\tB97E4B4B2964CBA100B3EE9C /* FirebaseCrashlytics in Frameworks */ = {isa = PBXBuildFile; productRef = B97E4B4A2964CBA100B3EE9C /* FirebaseCrashlytics */; };\n", ""),
           ("\t\t\t\tB97E4B492964CBA100B3EE9C /* FirebaseAnalyticsWithoutAdIdSupport in Frameworks */,\n"
            "\t\t\t\tB97E4B4B2964CBA100B3EE9C /* FirebaseCrashlytics in Frameworks */,\n", ""),
           ("\t\t\t\tB97E4B482964CBA100B3EE9C /* FirebaseAnalyticsWithoutAdIdSupport */,\n"
            "\t\t\t\tB97E4B4A2964CBA100B3EE9C /* FirebaseCrashlytics */,\n", ""),
           ("\t\t\t\tB97E4B472964CBA100B3EE9C /* XCRemoteSwiftPackageReference \"firebase-ios-sdk\" */,\n", ""),
           ("\t\tB97E4B472964CBA100B3EE9C /* XCRemoteSwiftPackageReference \"firebase-ios-sdk\" */ = {\n"
            "\t\t\tisa = XCRemoteSwiftPackageReference;\n\t\t\trepositoryURL = \"https://github.com/firebase/firebase-ios-sdk\";\n"
            "\t\t\trequirement = {\n\t\t\t\tkind = upToNextMajorVersion;\n\t\t\t\tminimumVersion = 9.0.0;\n\t\t\t};\n\t\t};\n", ""),
           ("\t\tB97E4B482964CBA100B3EE9C /* FirebaseAnalyticsWithoutAdIdSupport */ = {\n\t\t\tisa = XCSwiftPackageProductDependency;\n"
            "\t\t\tpackage = B97E4B472964CBA100B3EE9C /* XCRemoteSwiftPackageReference \"firebase-ios-sdk\" */;\n"
            "\t\t\tproductName = FirebaseAnalyticsWithoutAdIdSupport;\n\t\t};\n"
            "\t\tB97E4B4A2964CBA100B3EE9C /* FirebaseCrashlytics */ = {\n\t\t\tisa = XCSwiftPackageProductDependency;\n"
            "\t\t\tpackage = B97E4B472964CBA100B3EE9C /* XCRemoteSwiftPackageReference \"firebase-ios-sdk\" */;\n"
            "\t\t\tproductName = FirebaseCrashlytics;\n\t\t};\n", ""),
           ("\t\t\t\tB97E4B5A29657BCB00B3EE9C /* GoogleService-Info.plist in Resources */,\n", ""),
           # Xenith's bridge, next to EmulationCoordinator.mm in the project.
           ("\t\tB9B2C652288E252900CB6569 /* EmulationCoordinator.mm in Sources */ = {isa = PBXBuildFile; fileRef = B9B2C651288E252900CB6569 /* EmulationCoordinator.mm */; };\n",
            "\t\tB9B2C652288E252900CB6569 /* EmulationCoordinator.mm in Sources */ = {isa = PBXBuildFile; fileRef = B9B2C651288E252900CB6569 /* EmulationCoordinator.mm */; };\n"
            "\t\tE0E0E0E0E0E0E0E0E0E0E002 /* XenithWiiPages.mm in Sources */ = {isa = PBXBuildFile; fileRef = E0E0E0E0E0E0E0E0E0E0E001 /* XenithWiiPages.mm */; };\n"),
           ("\t\tB9B2C651288E252900CB6569 /* EmulationCoordinator.mm */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.cpp.objcpp; path = EmulationCoordinator.mm; sourceTree = \"<group>\"; };\n",
            "\t\tB9B2C651288E252900CB6569 /* EmulationCoordinator.mm */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.cpp.objcpp; path = EmulationCoordinator.mm; sourceTree = \"<group>\"; };\n"
            "\t\tE0E0E0E0E0E0E0E0E0E0E001 /* XenithWiiPages.mm */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.cpp.objcpp; name = XenithWiiPages.mm; path = Common/Xenith/XenithWiiPages.mm; sourceTree = SOURCE_ROOT; };\n"),
           ("\t\t\t\tB9B2C651288E252900CB6569 /* EmulationCoordinator.mm */,\n",
            "\t\t\t\tB9B2C651288E252900CB6569 /* EmulationCoordinator.mm */,\n\t\t\t\tE0E0E0E0E0E0E0E0E0E0E001 /* XenithWiiPages.mm */,\n"),
           ("\t\t\t\tB9B2C652288E252900CB6569 /* EmulationCoordinator.mm in Sources */,\n",
            "\t\t\t\tB9B2C652288E252900CB6569 /* EmulationCoordinator.mm in Sources */,\n\t\t\t\tE0E0E0E0E0E0E0E0E0E0E002 /* XenithWiiPages.mm in Sources */,\n"),
           script("B9A0EBC42DC3E1B500F929BA /* ShellScript */"),
           script("B99137A428825CFA00588446 /* Update Core Strings */"),
           script("B99137B428829F1400588446 /* Transfer Core Strings to Storyboard Strings */"))
    text = current(source, PROJECT)
    phase = re.search(r"\t\t(\w+) /\* Update Storyboard Strings \*/ = \{", text)
    if not phase:
        sys.exit("stage.py: no build phase Update Storyboard Strings")
    change(source, PROJECT, script(f"{phase.group(1)} /* Update Storyboard Strings */"))
    if "Firebase" in current(source, PROJECT).replace("FirebaseService", ""):
        sys.exit("stage.py: the project still names Firebase")


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    source, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    if not (source / APP / "DolphiniOS.xcodeproj").is_dir():
        sys.exit(f"stage.py: {source} is not DolphiniOS's source")
    copy_tree(source, out)
    core(source)
    picture(source)
    app(source)
    for name in sorted(CHANGED):
        write(out / name, noted(name, TEXTS[name]))
    write(out / f"{APP}/Common/Xenith/XenithWiiPages.mm",
          (Path(__file__).parent / "XenithWiiPages.mm").read_text(encoding="utf-8"))
    print(f"stage.py: {len(CHANGED)} files changed")


if __name__ == "__main__":
    main()
