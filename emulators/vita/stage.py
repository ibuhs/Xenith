#!/usr/bin/env python3
"""Copies Hinoki's source (Vita3K for iOS) into a work folder and makes the changes it needs to run inside Xenith.

Hinoki itself is not changed. Every change names the text it replaces and stops when the source no longer has it exactly
once, so a newer Hinoki is either staged completely or not at all. Files are copied as clones (no extra space) and a
changed file is written only when its text differs, so a second run does not make the build start over.
  usage: stage.py [--free] <Hinoki folder, with its submodules (see fetch.sh)> <work folder>
--free leaves psvpfstools out, which has no licence, for an app that is given to others: games in .vpk and .zip work,
encrypted ones (.pkg, and dumps with a licence file) do not.

Hinoki is under the GPL-2.0-or-later, as Vita3K is, which asks that a changed file says so, and when: every file
changed here gets CHANGED_NOTE after its first comment block.

What changes:
- Only the PS Vita stays. Hinoki's 3DS side (Azahar), its Switch side (Eden), cloud saves, mod catalogue, recomp store,
  updater, its library, its own JIT setup and the helper processes that lend memory are not built. Where the kept code
  asks for one of them, a small header answers "there is none" (NONE_ below).
- JIT: Hinoki never asks a debugger itself. Its code caches are cut from its region of Xenith's room below 8 GB, which
  Xenith's debugger prepared (XenithVitaJIT.c). A cache that is not there is a failed allocation, never a brk.
- Its main() is two functions: XenithVitaOpen (the emulator set up, once) and XenithVitaRun (one game, until it ends).
- Its folders and settings: everything that was in the app's Documents is in the part's folder, its defaults are a suite
  of their own, its bundle is the part's framework, and it stays out of the app's scenes, links and signals.
- Its touch controls stay as they are; held upright they can have one of Xenith's skins, and then stand where its case has
  them (XenithVitaSkin.swift).
- SDL's and Hinoki's Objective-C classes get names of their own (xenith/prefix.h), as Xenith has another SDL.
"""

import re
import shutil
import subprocess
import sys
from pathlib import Path

CHANGED_NOTE = ("Changed for Xenith (https://github.com/ibuhs/Xenith) in December 2026: see Xenith's "
                "emulators/vita/stage.py.")
HERE = Path(__file__).resolve().parent
IOS = "vita3k/ios"
UI = f"{IOS}/ui"
# Not copied: git's data, other systems' apps, Hinoki's site and servers, and what fetch.sh leaves out.
SKIP = {".git", ".github", ".DS_Store", "__pycache__"}
SKIP_PATHS = {"android", "build", "dist", "docs", "site", "worker", "_building", "_readme", ".ci/eden", ".ci/eden-test",
              ".ci/site", ".ci/tests", ".ci/ui-preview", ".ci/jit-script", "vita3k/android", "vita3k/gui-qt", f"{IOS}/n3ds",
              f"{IOS}/ramhelper", f"{IOS}/patcher", "external/libadrenotools", "external/nativefiledialog-extended",
              "external/dirent", "external/googletest"}
# The part of Hinoki's own interface that a running game has. The rest of ios/ui is not compiled.
KEPT_UI = ["AutoCheckpoint", "Compat", "Localization", "PerformanceHUD", "SaveStates", "TouchControls", "TouchExtras", "TrophyBanner",
           "VitaQuickMenu"]
XENITH = ["XenithVita.swift", "XenithVitaPages.swift", "XenithVitaSkin.swift", "XenithVitaStubs.swift", "XenithVitaGlue.h",
          "XenithVitaGlue.mm", "XenithVitaFiles.cpp", "XenithVitaJIT.h", "XenithVitaJIT.c"]


def copy_tree(source: Path, out: Path, base: str = "") -> None:
    out.mkdir(parents=True, exist_ok=True)
    for entry in sorted(source.iterdir()):
        path = f"{base}{entry.name}"
        if entry.name in SKIP or path in SKIP_PATHS:
            continue
        target = out / entry.name
        if entry.is_dir() and not entry.is_symlink():
            inside = any(skip.startswith(path + "/") for skip in SKIP_PATHS)
            if inside or (target.is_dir() and not target.is_symlink()):
                copy_tree(entry, target, path + "/")
            elif not target.exists():
                subprocess.run(["cp", "-cRp", str(entry), str(target)], check=True)
                for git in list(target.rglob(".git")):  # a submodule's link to a repository that is not here
                    shutil.rmtree(git) if git.is_dir() and not git.is_symlink() else git.unlink()
        elif not target.exists() and not target.is_symlink():
            subprocess.run(["cp", "-cp", str(entry), str(target)], check=True)


def noted(name: str, text: str) -> str:
    """The text with CHANGED_NOTE after its header (the comment lines it starts with), once."""
    if CHANGED_NOTE in text:
        return text
    mark = "#" if name.endswith((".txt", ".cmake")) else "//"
    lines = text.splitlines(keepends=True)
    at = 0
    while at < len(lines) and lines[at].lstrip().startswith(mark):
        at += 1
    return "".join(lines[:at]) + f"{mark} {CHANGED_NOTE}\n" + "".join(lines[at:])


def write(target: Path, text: str) -> None:
    if not target.exists() or target.read_text() != text:
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.exists():
            target.unlink()  # a clone of the source: never written through
        target.write_text(text)


class Stage:
    """The changed files' texts, each started from the file as Hinoki has it, so a second run makes the same text;
    written at the end."""

    def __init__(self, source: Path, out: Path) -> None:
        self.source, self.out = source, out
        self.changed: dict[str, str] = {}

    def text(self, name: str) -> str:
        return self.changed.get(name) or (self.source / name).read_text()

    def patch(self, folder: str, patches: list[str]) -> None:
        """Hinoki's own patches of a submodule, which its CMake would apply with git. Applied to the texts here."""
        work = self.out / "xenith/patching"
        for patch in patches:
            file = self.source / IOS / "patches" / patch
            names = re.findall(r"^\+\+\+ b/(\S+)", file.read_text(), re.M)
            if work.exists():
                shutil.rmtree(work)
            for name in names:
                (work / name).parent.mkdir(parents=True, exist_ok=True)
                known = f"{folder}/{name}"
                if known in self.changed or (self.source / known).exists():
                    (work / name).write_text(self.text(known))
            done = subprocess.run(["patch", "-p1", "--no-backup-if-mismatch", "-s", "-f", "-F0", "-d", str(work), "-i", str(file)],
                                  capture_output=True, text=True)
            if done.returncode:
                sys.exit(f"stage.py: {patch} does not fit {folder}:\n{done.stdout}{done.stderr}")
            for name in names:
                self.changed[f"{folder}/{name}"] = (work / name).read_text()
        shutil.rmtree(work, ignore_errors=True)

    def change(self, name: str, *changes: tuple[str, str]) -> None:
        text = self.text(name)
        for old, new in changes:
            if text.count(old) != 1:
                sys.exit(f"stage.py: {name} has {text.count(old)} times, not once:\n{old}")
            text = text.replace(old, new)
        self.changed[name] = text

    def cut(self, name: str, start: str, end: str, new: str = "") -> None:
        """Everything from `start`, which the file has once, up to the next `end` (which stays) is replaced."""
        text = self.text(name)
        if text.count(start) != 1:
            sys.exit(f"stage.py: {name} has {text.count(start)} times, not once:\n{start}")
        at = text.index(start)
        stop = text.find(end, at + len(start)) if end else len(text)
        if stop < 0:
            sys.exit(f"stage.py: {name} has no end for the part from:\n{start}\nto:\n{end}")
        self.changed[name] = text[:at] + new + text[stop:]

    def everywhere(self, name: str, old: str, new: str) -> None:
        text = self.text(name)
        if old not in text:
            sys.exit(f"stage.py: {name} no longer has:\n{old}")
        self.changed[name] = text.replace(old, new)


# ---- what stands in for what is left out ------------------------------------------------------------------------------

NONE_N3DS = """// Xenith: Hinoki's 3DS side (Azahar) is not built; Xenith has another 3DS emulator. What the PS Vita code asks of it.
#pragma once

#include <filesystem>
#include <functional>
#include <string>

inline char *v3k_n3ds_apps_json() { return nullptr; }
inline bool v3k_n3ds_running() { return false; }

namespace n3ds {
inline bool is_3ds_file(const std::filesystem::path &) { return false; }
inline bool import_nand(const std::filesystem::path &, std::string &) { return false; }
inline bool import_file(const std::filesystem::path &, const std::function<void(float)> &, std::string &) { return false; }
} // namespace n3ds
"""

NONE_7Z = """// Xenith: the 7-Zip reader (for mods) is not built.
#pragma once

inline bool v3k_is_7z(const char *) { return false; }
inline bool v3k_un7z(const char *, const char *, char **) { return false; }
"""

NONE_HELPERS = """// Xenith: Hinoki's helper processes that lend a game memory are not built; Xenith has the entitlements that raise the
// limit. What main_ios.cpp asks of them.
#pragma once

#include <cstddef>
#include <cstdint>

inline uint64_t v3k_ram_helpers_backed() { return 0; }
inline uint64_t v3k_ram_helpers_in_use() { return 0; }
inline int v3k_ram_helpers_live() { return 0; }
inline bool v3k_ram_helpers_unbacked(std::size_t, void **, uint64_t *) { return false; }
inline bool v3k_ram_helpers_ready_for(uint64_t) { return false; }
inline bool v3k_ram_helpers_lend_more(void *, uint64_t) { return false; }
inline void v3k_ram_helpers_game_ended() {}
"""

BRIDGING = """// What Swift sees: Hinoki's bridge and touch pad, and Xenith's side.
#include "../bridge/vita3k_bridge.h"
#include "../controls/virtual_pad.h"
#include "../xenith/XenithEmulatorPart.h"
#include "../xenith/XenithVitaGlue.h"
#include "../xenith/XenithVitaJIT.h"
"""

TARGET = """# Xenith's PS Vita part (emulators/vita/stage.py): Hinoki's emulator and touch controls with Xenith's side, in place of
# the whole app. It is still linked as an app; relink.py turns that link into the part.

enable_language(Swift)

add_executable(vita3k MACOSX_BUNDLE
	ios/main_ios.cpp
	ios/ios_platform.mm
	ios/ios_platform.h
	ios/ios_session.cpp
	ios/ios_session.h
	ios/crash_report.cpp
	ios/crash_report.h
	ios/cheats.cpp
	ios/cheats.h
	ios/game_extras.cpp
	ios/game_extras.h
	ios/controls/virtual_pad.cpp
	ios/controls/virtual_pad.h
	ios/jit/ios_jit.cpp
	ios/jit/ios_jit.h
	ios/bridge/vita3k_bridge.cpp
	ios/bridge/vita3k_bridge.h
@XENITH@
@UI@
	interface.cpp
	performance.cpp
)

target_include_directories(vita3k PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
target_link_libraries(vita3k PRIVATE
	net
	savestate
	SDL3::SDL3
	pugixml::pugixml
	moltenvk_static
	codec
	crypto
	"-framework Foundation"
	"-framework UIKit"
	"-framework SwiftUI"
	"-framework UniformTypeIdentifiers"
	"-framework GameController"
	"-framework AVFoundation"
	"-framework CoreMotion"
	"-framework Photos"
	"-framework Security"
	"-framework VideoToolbox"
)

# Objective-C++ sources use ARC
set_source_files_properties(ios/ios_platform.mm ios/xenith/XenithVitaGlue.mm PROPERTIES COMPILE_FLAGS "-fobjc-arc")

set_target_properties(vita3k PROPERTIES
	Swift_LANGUAGE_VERSION 5
	XCODE_ATTRIBUTE_SWIFT_VERSION "5.0"
	XCODE_ATTRIBUTE_SWIFT_OBJC_BRIDGING_HEADER "${CMAKE_CURRENT_SOURCE_DIR}/ios/ui/Vita3K-Bridging-Header.h"
	XCODE_ATTRIBUTE_IPHONEOS_DEPLOYMENT_TARGET "26.0"
)
"""

# The Objective-C classes with one name for the whole app. SDL's come from its sources (see classes()).
CLASSES = ["V3KVitaRefreshClock", "HinokiSwitchRefresh"]

# How many code caches fit Xenith's region (one per thread of a game; 4, 16 and 64 MB each). A thread that outgrows its
# cache with no larger one left clears it and goes on.
COUNTS = """        // Xenith: as many as its region holds
        const std::size_t mib = XenithVitaJITRegion(nullptr, nullptr) >> 20;
        IosCacheCounts chosen{ mib / 4, 0, 0 };
        if (mib >= 512)
            chosen = { 64, 12, 1 };
        else if (mib >= 384)
            chosen = { 64, 4, 1 };
        else if (mib >= 256)
            chosen = { 48, 4, 0 };
        else if (mib >= 192)
            chosen = { 40, 2, 0 };
        LOG_INFO("iOS JIT: region of {} MiB: {} x {} MiB, {} x {} MiB, {} x {} MiB", mib, chosen.tiny,
            IOS_TINY_CODE_CACHE_SIZE / (1024 * 1024), chosen.small, IOS_SMALL_CODE_CACHE_SIZE / (1024 * 1024), chosen.big,
            IOS_BIG_CODE_CACHE_SIZE / (1024 * 1024));
        return chosen;
"""

# Xenith's skin on the touch controls held upright; inside the class, as its buttons are private.
SKIN_HOOK = """
    /// Xenith: one of its drawn skins from `top` (where the game's picture ends) down, or none: lying, while the
    /// controls are moved, and once the player has moved them.
    private lazy var xenithSkin = XenithVitaSkin(in: self)
    private var xenithKeyFrame: CGRect?

    /// The controls where Xenith's case has them, while the player has moved none.
    private func xenithPlace(from top: CGFloat) {
        xenithKeyFrame = nil
        guard editor == nil, placements.isEmpty, macroButtons.isEmpty, !l.isHidden else { return }
        var single: [(String, UIView)] = [("l1", l), ("r1", r), ("select", select), ("start", start), ("home", home),
                                          ("lstick", leftStick), ("rstick", rightStick),
                                          ("north", triangle), ("east", circle), ("south", cross), ("west", square)]
        if pstvActive { single += [("l2", l2), ("r2", r2), ("l3", l3), ("r3", r3)] }
        let area = CGRect(x: 0, y: top, width: bounds.width, height: bounds.height - top)
        guard let places = xenithSkin.places(on: area, bottom: safeAreaInsets.bottom, keys: single.map(\\.0) + ["dpad", "skin"]),
              let pad = places["dpad"], single.allSatisfy({ places[$0.0] != nil }) else { return }
        for (name, view) in single { view.frame = places[name]! }
        let side = pad.width * 0.42, reach = pad.width * 0.29
        for (view, x, y) in [(up, 0, -1), (down, 0, 1), (left, -1, 0), (right, 1, 0)] as [(UIView, CGFloat, CGFloat)] {
            view.frame = CGRect(x: pad.midX + x * reach - side / 2, y: pad.midY + y * reach - side / 2, width: side, height: side)
        }
        xenithKeyFrame = places["skin"]
    }

    private func xenithDress(from top: CGFloat?, sticks: [CGRect] = []) {
        guard let top, sticks.count == 2, editor == nil, placements.isEmpty else {
            if xenithSkin.on {
                xenithSkin.takeOff()
                controls.forEach { $0.alpha = opacity }
                if hideWithController && controllerConnected || controlsHidden { home.alpha = min(opacity, 0.35) }
            }
            return
        }
        typealias Part = XenithVitaSkin.Part
        var parts: [Part] = []
        if !l.isHidden {
            parts = [Part(kind: "stick", frame: sticks[0], stick: leftStick), Part(kind: "stick", frame: sticks[1], stick: rightStick),
                     Part(kind: "pad", frame: up.frame.union(down.frame).union(left.frame).union(right.frame), cross: [up, down, left, right]),
                     Part(kind: "round", label: "△", color: 3, frame: triangle.frame, button: triangle),
                     Part(kind: "round", label: "○", color: 1, frame: circle.frame, button: circle),
                     Part(kind: "round", label: "✕", color: 0, frame: cross.frame, button: cross),
                     Part(kind: "round", label: "□", color: 2, frame: square.frame, button: square),
                     Part(kind: "shoulder", label: "L", frame: l.frame, button: l), Part(kind: "shoulder", label: "R", frame: r.frame, button: r),
                     Part(kind: "pill", label: "SELECT", frame: select.frame, button: select),
                     Part(kind: "pill", label: "START", frame: start.frame, button: start)]
            if pstvActive {
                parts += [Part(kind: "shoulder", label: "L2", frame: l2.frame, button: l2), Part(kind: "shoulder", label: "R2", frame: r2.frame, button: r2),
                          Part(kind: "pill", label: "L3", frame: l3.frame, button: l3), Part(kind: "pill", label: "R3", frame: r3.frame, button: r3)]
            }
        }
        // HOME is always there: the way to the game menu
        let side = xenithKeyFrame?.width ?? (home.frame.height * 1.3)
        parts.append(Part(kind: "small", label: "\\u{2302}", frame: CGRect(x: home.frame.midX - side / 2, y: home.frame.midY - side / 2,
                                                                          width: side, height: side), button: home))
        if let key = xenithKeyFrame { parts.append(Part(kind: "small", label: "skin", frame: key)) }
        if !xenithSkin.put(on: CGRect(x: 0, y: top, width: bounds.width, height: bounds.height - top), parts: parts) {
            controls.forEach { $0.alpha = opacity }
        }
        xenithSkin.putKey(xenithKeyFrame)
    }

"""

RUN = """    return true;
}

// Xenith: one game, from its start until it has closed; again at once when a save state is loaded in it. Main thread:
// SDL runs the main run loop meanwhile.
extern "C" void XenithVitaRun(const char *wanted) {
    auto *emuenv = ios::get_emuenv();
    for (std::string title_id = wanted; !title_id.empty(); title_id = ios::take_pending_relaunch()) {
"""


# The surface's bytes, read with another pixel size: through a buffer.
CAST = """    if (cast) {
        // Xenith
        if (bytes_per_texel(surface.pixel_format) != bytes_stored || bytes_per_texel(requested) != bytes_requested
            || width > 16384 || height > 16384 || start_y >= surface.height)
            return nil;
        ColorSurface::Copy *made = nullptr;
        for (auto &existing : surface.casts)
            if (existing.x == start_x && existing.y == start_y && existing.width == width && existing.height == height && existing.format == requested)
                made = &existing;
        if (!made) {
            LOG_INFO("Metal: a {}x{} surface of format {} is read as a {}x{} texture of format {}", surface.original_width, surface.original_height,
                log_hex(static_cast<uint32_t>(surface.format)), original_width, original_height, log_hex(static_cast<uint32_t>(base_format)));
            if (surface.casts.size() >= 8)
                surface.casts.erase(surface.casts.begin());
            MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:requested width:width height:height mipmapped:NO];
            descriptor.usage = MTLTextureUsageShaderRead;
            descriptor.storageMode = MTLStorageModePrivate;
            descriptor.swizzle = to_swizzle(vulkan::texture::translate_swizzle(gxm::get_format(texture)));
            ColorSurface::Copy created{ start_x, start_y, width, height, requested, 0, nil, 0 };
            created.texture = [impl->device newTextureWithDescriptor:descriptor];
            if (!created.texture)
                return nil;
            surface.casts.push_back(created);
            made = &surface.casts.back();
        }
        if (made->copied_scene != scene) {
            const uint32_t row = align(std::max<uint32_t>(static_cast<uint32_t>(stride_bytes * res), surface.width * bytes_stored), 16u);
            const uint32_t rows = std::min<uint32_t>(height, surface.height - start_y);
            const uint32_t offset = start_x * bytes_requested;
            if (offset >= row)
                return nil;
            const uint32_t columns = std::min<uint32_t>(width, (row - offset) / bytes_requested);
            if (!ctx.copy_buffer) {
                ctx.copy_buffer = [impl->queue commandBuffer];
                ctx.copy_buffer.label = @"Render targets sampled";
            }
            id<MTLBuffer> bytes = [impl->device newBufferWithLength:static_cast<NSUInteger>(row) * rows options:MTLResourceStorageModePrivate];
            id<MTLBlitCommandEncoder> blit = bytes ? [ctx.copy_buffer blitCommandEncoder] : nil;
            if (!blit)
                return nil;
            [blit copyFromTexture:surface.texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, start_y, 0)
                       sourceSize:MTLSizeMake(surface.width, rows, 1) toBuffer:bytes destinationOffset:0
                destinationBytesPerRow:row destinationBytesPerImage:static_cast<NSUInteger>(row) * rows];
            [blit copyFromBuffer:bytes sourceOffset:offset sourceBytesPerRow:row sourceBytesPerImage:static_cast<NSUInteger>(row) * rows
                       sourceSize:MTLSizeMake(columns, rows, 1) toTexture:made->texture destinationSlice:0 destinationLevel:0
                destinationOrigin:MTLOriginMake(0, 0, 0)];
            [blit endEncoding];
            made->copied_scene = scene;
        }
        return made->texture;
    }

"""

# After the Vulkan renderer's retrieve_depth_stencil_as_texture (stencil is not read).
DEPTH = """// Xenith
id<MTLTexture> SurfaceCache::retrieve_depth_as_texture(const SceGxmTexture &texture, MetalContextImpl &ctx, uint64_t scene, id<MTLTexture> current_depth) {
    const SceGxmTextureBaseFormat base_format = gxm::get_base_format(gxm::get_format(texture));
    const uint32_t sample_bytes = base_format == SCE_GXM_TEXTURE_BASE_FORMAT_U16 ? 2 : 4;
    const uint32_t memory_width = gxm::get_width(texture);
    const uint32_t memory_height = gxm::get_height(texture);
    bool linear = true;
    uint32_t stride = 0;
    switch (texture.texture_type()) {
    case SCE_GXM_TEXTURE_LINEAR:
        stride = align(memory_width, 8u);
        break;
    case SCE_GXM_TEXTURE_LINEAR_STRIDED:
        stride = gxm::get_stride_in_bytes(texture) / sample_bytes;
        break;
    case SCE_GXM_TEXTURE_TILED:
        linear = false;
        stride = align(memory_width, 32u);
        break;
    default:
        return nil; // a depth buffer is never swizzled
    }
    if (stride == 0 || stride % 32 != 0)
        return nil;
    const Address address = texture.data_addr << 2;
    auto it = depths.upper_bound(address);
    if (it == depths.begin())
        return nil;
    --it;
    DepthSurface &surface = it->second;
    const uint32_t rows = surface.linear ? surface.memory_height : align(surface.memory_height, 32u);
    if (!surface.texture || !surface.initialized || surface.stride_samples != stride || surface.linear != linear || surface.bytes_per_sample != sample_bytes
        || static_cast<uint64_t>(address) + static_cast<uint64_t>(sample_bytes) * stride * memory_height
            > static_cast<uint64_t>(it->first) + static_cast<uint64_t>(sample_bytes) * stride * rows)
        return nil;
    surface.last_used_frame = frame_now;

    const float res = impl->state.res_multiplier;
    const uint32_t delta = (address - it->first) / sample_bytes;
    const uint32_t x = static_cast<uint32_t>((delta % stride) * res) / surface.samples_x;
    const uint32_t y = static_cast<uint32_t>((delta / stride) * res) / surface.samples_y;
    const uint32_t width = std::max(1u, static_cast<uint32_t>(memory_width * res) / surface.samples_x);
    const uint32_t height = std::max(1u, static_cast<uint32_t>(memory_height * res) / surface.samples_y);
    if (width > 16384 || height > 16384 || x >= surface.texture.width || y >= surface.texture.height)
        return nil;
    if (surface.texture != current_depth && x == 0 && y == 0 && surface.texture.width == width && surface.texture.height == height) {
        LOG_INFO_ONCE("Metal: the game reads a {}x{} depth buffer as a texture", memory_width, memory_height);
        return surface.texture;
    }

    DepthSurface::Copy *made = nullptr;
    for (auto &existing : surface.copies)
        if (existing.x == x && existing.y == y && existing.width == width && existing.height == height)
            made = &existing;
    if (!made) {
        LOG_INFO("Metal: the game reads {}x{} at {},{} of a {}x{} depth buffer as a texture{}", width, height, x, y,
            static_cast<uint32_t>(surface.texture.width), static_cast<uint32_t>(surface.texture.height), surface.texture == current_depth ? " while drawing with it" : "");
        if (surface.copies.size() >= 4)
            surface.copies.erase(surface.copies.begin());
        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float_Stencil8 width:width height:height mipmapped:NO];
        descriptor.usage = MTLTextureUsageShaderRead;
        descriptor.storageMode = MTLStorageModePrivate;
        DepthSurface::Copy created{ x, y, width, height, [impl->device newTextureWithDescriptor:descriptor], 0 };
        if (!created.texture)
            return nil;
        surface.copies.push_back(created);
        made = &surface.copies.back();
    }
    if (made->copied_scene != scene) {
        if (!ctx.copy_buffer) {
            ctx.copy_buffer = [impl->queue commandBuffer];
            ctx.copy_buffer.label = @"Render targets sampled";
        }
        id<MTLBlitCommandEncoder> blit = [ctx.copy_buffer blitCommandEncoder];
        if (!blit)
            return nil;
        [blit copyFromTexture:surface.texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(x, y, 0)
                   sourceSize:MTLSizeMake(std::min<NSUInteger>(width, surface.texture.width - x), std::min<NSUInteger>(height, surface.texture.height - y), 1)
                    toTexture:made->texture destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        [blit endEncoding];
        made->copied_scene = scene;
    }
    return made->texture;
}

"""


def classes(source: Path) -> list[str]:
    """SDL's own Objective-C classes; not the system's it adds methods to."""
    found = set()
    for file in (source / "external/sdl/src").rglob("*"):
        if file.suffix in (".m", ".h") and file.is_file():
            found |= set(re.findall(r"^@(?:interface|implementation)\s+(\w+)", file.read_text(errors="replace"), re.M))
    own = sorted(name for name in found if name.startswith(("SDL", "HIDBLE")))
    if len(own) < 20:
        sys.exit("stage.py: SDL's classes are not where they were")
    return own + CLASSES


def build_files(stage: Stage, free: bool) -> None:
    if free:
        stage.change("external/CMakeLists.txt", ("add_subdirectory(psvpfstools)",
                     "add_subdirectory(psvpfstools/libb64)\nadd_subdirectory(${CMAKE_SOURCE_DIR}/xenith/nopfs ${CMAKE_BINARY_DIR}/nopfs)"))
    stage.change("CMakeLists.txt", ("\tset(CMAKE_OSX_DEPLOYMENT_TARGET 15.0)", "\tset(CMAKE_OSX_DEPLOYMENT_TARGET 26.0)"))
    name = "vita3k/CMakeLists.txt"
    stage.cut(name, "execute_process(\n\tCOMMAND git rev-list HEAD --count", "set(VITA3K_OFFICIAL_UPDATE_BUILD 0)",
              'set(GIT_COUNT 0)\nset(GIT_HASH "13f420fb9")\nset(GIT_BRANCH "main")\n'
              'set(GIT_REPO "https://github.com/oledz-i/Hinoki")\n\n')
    name = "external/CMakeLists.txt"
    stage.change(name, ("endfunction()\n\ncheck_submodules_present()", "endfunction()"),
                 ("add_library(googletest STATIC googletest/googletest/src/gtest_main.cc googletest/googletest/src/gtest-all.cc)\n"
                  "target_include_directories(googletest PUBLIC googletest/googletest/include)\n"
                  "target_include_directories(googletest PRIVATE googletest/googletest)\n"
                  "target_compile_definitions(googletest PUBLIC GTEST_HAS_PTHREAD=0)\n", "add_library(googletest INTERFACE)\n"))
    # Hinoki's patches of SDL and dynarmic are applied below, not with git.
    stage.cut(name, "if(IOS)\n\t# iOS: SDL's audio session never ducks other apps (0003)", "add_subdirectory(sdl)")
    stage.cut(name, "if(IOS)\n\t# iOS JIT (from Tsubomi by 125hz)", "add_subdirectory(dynarmic)")
    stage.cut(name, "\t# The xdelta patcher (vita3k/ios/patcher): xdelta3 3.0.11", "endif()\n\nfile(GLOB LIBATRAC9_SOURCES")
    stage.change("external/ffmpeg/CMakeLists.txt", (
        "execute_process(\n\tCOMMAND git rev-parse --short HEAD\n\tWORKING_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}\n"
        "\tOUTPUT_VARIABLE FFMPEG_GIT_SHA\n\tOUTPUT_STRIP_TRAILING_WHITESPACE)", 'set(FFMPEG_GIT_SHA "eaf918c")'))
    stage.text(f"{IOS}/ios_target.cmake")  # Hinoki's list of files is not used
    stage.changed[f"{IOS}/ios_target.cmake"] = TARGET.replace(
        "@XENITH@", "\n".join(f"\tios/xenith/{file}" for file in XENITH)).replace(
        "@UI@", "\n".join(f"\tios/ui/{file}.swift" for file in KEPT_UI))
    stage.cut(f"{IOS}/ios_bundle.cmake", "# RAM helpers: V3KRamHelper.appex", "")


def jit(stage: Stage) -> None:
    stage.patch("external/sdl", ["0003-sdl-no-duck-others.patch", "0005-sdl-no-background-audio-restart.patch"])
    stage.patch("external/dynarmic", [
        "0001-oaknut-ios-rwx-jit.patch", "0002-dynarmic-code-cache-full-count.patch", "0004-dynarmic-hints-are-nops.patch",
        "0006-dynarmic-no-interpret-terminal.patch", "0007-dynarmic-cache-clear-between-runs.patch",
        "0008-dynarmic-no-ir-verification-in-release.patch", "0009-dynarmic-ios-fastmem.patch",
        "0010-dynarmic-lighter-block-tables.patch", "0011-dynarmic-quick-floats.patch"])
    # A cache that is not in the pool is a failed allocation, also while a debugger is attached for another reason.
    stage.change("external/dynarmic/externals/oaknut/include/oaknut/code_block.hpp", (
        "                if (!detail::is_process_traced()) {\n"
        "                    detail::log_jit_region_pool_event(detail::JitRegionPoolEvent::SessionLost, size, available);\n"
        "                    throw std::bad_alloc{};\n"
        "                }\n"
        "                region = detail::prepare_new_universal_jit_region(size);\n",
        "                detail::log_jit_region_pool_event(detail::JitRegionPoolEvent::SessionLost, size, available);\n"
        "                throw std::bad_alloc{};\n"))
    name = "vita3k/cpu/src/dynarmic_cpu.cpp"
    stage.change(name, (
        "#if defined(VITA3K_PLATFORM_IOS) && defined(__aarch64__)\nnamespace {\n\nstd::atomic<std::size_t> ios_jit_regions_prepared{ 0 };",
        "#if defined(VITA3K_PLATFORM_IOS) && defined(__aarch64__)\n"
        "// Xenith's code region (vita3k/ios/xenith/XenithVitaJIT.c): its size, and where it runs and is written.\n"
        'extern "C" std::size_t XenithVitaJITRegion(void **code, void **writable);\n\n'
        "namespace {\n\nstd::atomic<std::size_t> ios_jit_regions_prepared{ 0 };"))
    stage.cut(name, "        const std::size_t available_mib = os_proc_available_memory() / (1024 * 1024);\n"
              "        IosCacheCounts chosen{ IOS_TINY_CODE_CACHE_COUNT", "    }();\n    return counts;", COUNTS)
    stage.change(name, ("    using namespace oaknut::detail;\n    if (!is_process_traced())\n        return false;\n",
                        "    using namespace oaknut::detail;\n"),
                 ("oaknut::prewarm_jit_region_pool(tier.size, tier.count)", "oaknut::detail::matching_region_count(tier.size)"),
                 ("        if (!oaknut::detail::is_process_traced())\n            return false;\n        try {\n"
                  "            region = oaknut::detail::prepare_new_universal_jit_region(size);\n        } catch (...) {\n"
                  "            return false;\n        }\n", "        return false;\n"))
    stage.cut(name, "    void *mapping = mmap(nullptr, total, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE, -1, 0);",
              "    auto &pool = jit_region_pool();\n    std::size_t offset_words = 0;",
              "    // Xenith: the region is prepared and mapped writable already\n"
              "    void *code = nullptr, *writable = nullptr;\n"
              "    const std::size_t region = XenithVitaJITRegion(&code, &writable);\n"
              "    if (!code || !writable || total > region || have_all != 0) {\n"
              '        LOG_WARN("iOS JIT: {} MiB of code caches do not fit a region of {} MiB", total >> 20, region >> 20);\n'
              "        return false;\n    }\n"
              "    auto *rx = static_cast<std::uint32_t *>(code);\n    auto *rw = static_cast<std::uint32_t *>(writable);\n")
    # Unused code memory stays: the room belongs to every emulator.
    stage.cut(name, "static std::string jit_trim_marker(const char *name) {", "std::size_t trim_ios_jit_code_cache_pool() {")
    stage.cut(name, "std::size_t trim_ios_jit_code_cache_pool() {",
              "std::size_t ios_jit_code_cache_pool_available(std::size_t cache_size) {",
              "std::size_t trim_ios_jit_code_cache_pool() {\n    return 0;\n}\n\n")
    name = f"{IOS}/jit/ios_jit.cpp"
    stage.cut(name, '    if (!debugger_attached()) {\n        LOG_WARN("JIT pool not prepared: no debugger attached");',
              "#else\n    g_jit_pool_ready = true;", "    // Xenith: its debugger has prepared the region (XenithVitaJIT.c)\n"
              "    g_jit_pool_ready = prewarm_ios_jit_code_cache_pool();\n    return jit_pool_ready();\n")
    stage.cut(name, '// StikDebug universal.js "detach" call (x16 = 0).', "namespace ios {")


def main_program(stage: Stage) -> None:
    name = f"{IOS}/main_ios.cpp"
    stage.change(
        name,
        ("#include <SDL3/SDL_main.h>\n", ""),
        ("#include <SDL3/SDL.h>\n", "#define SDL_MAIN_HANDLED // Xenith: its main() is another\n#include <SDL3/SDL.h>\n"),
        ("int main(int argc, char *argv[]) {\n    (void)argc;\n    (void)argv;\n",
         "// Xenith: once, before the first game, page or import\nextern \"C\" bool XenithVitaOpen(void) {"),
        ('        show_message("Hinoki", "The emulator failed to initialise. Check vita3k.log in the app\'s folder in the Files app.");\n'
         "        return 1;\n", "        return false;\n"),
        ("    ios::install_fatal_signal_logger();\n    ios::crash::install_terminate_handler();\n\n", ""),
        ("or send the log from Settings › About.", "or lower this game's other settings."),
        ("                    ios::crash::session_ended();\n                    if (auto logger",
         "                    XenithVitaGiveUp();\n                    ios::crash::session_ended();\n                    if (auto logger"),
        ('extern "C" void v3k_controls_detach(void);\n',
         'extern "C" void v3k_controls_detach(void);\n'
         "// Xenith's log, before the app has to end: a game's threads did not stop (XenithVitaGlue.mm)\n"
         'extern "C" void XenithVitaGiveUp(void);\n'))
    stage.cut(name, "void show_message(const std::string &title", "// Where this app's memory")
    stage.cut(name, "    // Prepare the JIT region pool now, while StikDebug is still attached", "    // Files dropped into Documents/Import")
    stage.cut(name, "    // RAM helpers (Settings > Memory): helper processes lend memory",
              "        const auto app = ios::find_app_by_title_id(title_id);", RUN)

    # An iPhone that opens has a screen wider than high which iOS calls upright: SDL took that for an old iPadOS fault and
    # turned the window's size round, so a game was drawn upright on a sideways screen.
    stage.change("external/sdl/src/video/uikit/SDL_uikitvideo.m", (
        "    if (fullscreen && (landscape != (frame.size.width > frame.size.height))) {",
        "    (void)landscape;\n    (void)fullscreen;\n    if (data == nil || data.uiwindow == nil ? landscape != (frame.size.width > frame.size.height) : NO) { // Xenith: the window knows its size"))
    # Need for Speed: Most Wanted sets its brightness from a picture it reads back.
    stage.change(f"{IOS}/main_ios.cpp", (
        "        const bool racing = most_wanted::matches(title_id);\n",
        "        const bool racing = most_wanted::matches(title_id);\n"
        "        setenv(\"V3K_METAL_SURFACE_SYNC_PIXELS\", racing ? \"262144\" : \"16384\", 1);\n"))
    stage.change("vita3k/renderer/src/metal/scene.mm", (
        "    if (impl.surface_sync_max_pixels && pixels > impl.surface_sync_max_pixels)\n        return false;\n",
        "    if (impl.surface_sync_max_pixels && pixels > impl.surface_sync_max_pixels) {\n"
        "        static std::map<uint32_t, int> said; // the render thread only\n"
        "        if (said.size() < 24 && said.emplace(pixels, 0).second)\n"
        "            LOG_INFO(\"Metal: surface sync leaves out {}x{} surfaces of format {}\", surface.original_width, surface.original_height, log_hex(static_cast<uint32_t>(surface.format)));\n"
        "        return false;\n    }\n"))
    stage.change("vita3k/renderer/src/metal/present.mm", (
        "    if (resized)\n        presenter.layer.drawableSize = CGSizeMake(drawable_w, drawable_h);\n",
        "    if (resized) {\n        LOG_INFO(\"Metal: the game's window is {}x{} now (was {}x{})\", drawable_w, drawable_h, size.width, size.height);\n"
        "        presenter.layer.drawableSize = CGSizeMake(drawable_w, drawable_h);\n    }\n"))
    # Metal: depth buffers and pictures of another pixel size read as textures, as the Vulkan renderer does (it read the
    # game's memory for them, where nothing was drawn).
    metal = "vita3k/renderer/src/metal"
    stage.change(f"{metal}/metal_impl.h", (
        "    bool initialized = false;\n    uint64_t last_used_frame = 0;\n};\n\nstruct SurfaceLookup {",
        "    bool initialized = false;\n    uint64_t last_used_frame = 0;\n"
        "    // Xenith: as the game sees it (to read it as a texture), and copies of parts of it\n"
        "    uint32_t stride_samples = 0, bytes_per_sample = 4, memory_height = 0, samples_x = 1, samples_y = 1;\n"
        "    bool linear = false;\n"
        "    struct Copy {\n        uint32_t x, y, width, height;\n        id<MTLTexture> texture;\n        uint64_t copied_scene = 0;\n    };\n"
        "    std::vector<Copy> copies;\n};\n\nstruct SurfaceLookup {"),
        ("    // the frame to show: the surface holding it and the part of it to show\n",
         "    // Xenith: a texture the game samples that sits on a depth buffer; nil if it isn't one\n"
         "    id<MTLTexture> retrieve_depth_as_texture(const SceGxmTexture &texture, MetalContextImpl &ctx, uint64_t scene, id<MTLTexture> current_depth);\n"
         "    // the frame to show: the surface holding it and the part of it to show\n"),
        ("        id<MTLTexture> view = nil;\n    };\n    std::vector<Copy> copies;\n};\n",
         "        id<MTLTexture> view = nil;\n    };\n    std::vector<Copy> copies;\n    std::vector<Copy> casts; // Xenith: read with another pixel size\n};\n"))
    stage.change(f"{metal}/scene.mm", (
        "        ctx.depth_load = ds.force_load && surface->initialized;\n",
        "        ctx.depth_load = ds.force_load && surface->initialized;\n"
        "        // Xenith: its layout, to read it as a texture\n"
        "        surface->samples_x = color.downscale && rt->multisample_mode == SCE_GXM_MULTISAMPLE_4X ? 2 : 1;\n"
        "        surface->samples_y = color.downscale && rt->multisample_mode != SCE_GXM_MULTISAMPLE_NONE ? 2 : 1;\n"
        "        surface->memory_height = static_cast<uint32_t>(rt->height / impl.state.res_multiplier) * surface->samples_y;\n"
        "        surface->linear = ds.get_type() == SCE_GXM_DEPTH_STENCIL_SURFACE_LINEAR;\n"
        "        surface->stride_samples = ds.depth_data ? ds.get_stride() : 0;\n"
        "        surface->bytes_per_sample = ds.get_format() == SCE_GXM_DEPTH_STENCIL_FORMAT_D16 ? 2 : 4;\n"))
    stage.change(f"{metal}/texture.mm", (
        "    if (view) {\n        cache.cache_and_bind_sampler(texture, false, false);\n",
        "    // Xenith: a depth buffer the game samples (without filtering, as on Vulkan)\n"
        "    const bool depth_format = base_format == SCE_GXM_TEXTURE_BASE_FORMAT_U16 || base_format == SCE_GXM_TEXTURE_BASE_FORMAT_F32\n"
        "        || base_format == SCE_GXM_TEXTURE_BASE_FORMAT_F32M || base_format == SCE_GXM_TEXTURE_BASE_FORMAT_X8U24;\n"
        "    bool is_depth = false;\n"
        "    if (!view && !is_cube && depth_format) {\n"
        "        view = impl.surfaces.retrieve_depth_as_texture(texture, ctx, impl.scene, ctx.depth_texture);\n"
        "        is_depth = view != nil;\n    }\n\n"
        "    if (view) {\n        cache.cache_and_bind_sampler(texture, is_depth, false);\n"))
    stage.change(f"{metal}/surface.mm", (
        "    if (bytes_requested == 0 || bytes_stored == 0 || bytes_requested != bytes_stored) {\n"
        "        // a different texel size (reading an RGBA8 target as R32 and the like) needs a conversion\n"
        "        // this renderer doesn't do yet: the texture is read from memory instead\n"
        "        return nil;\n    }\n",
        "    if (bytes_requested == 0 || bytes_stored == 0)\n        return nil;\n"
        "    const bool cast = bytes_requested != bytes_stored;\n"
        "    if (cast && std::max(bytes_requested, bytes_stored) % std::min(bytes_requested, bytes_stored) != 0)\n        return nil;\n"),
        ("    const bool whole = start_x == 0 && start_y == 0 && surface.width == width && surface.height == height;\n",
         CAST +
         "    const bool whole = start_x == 0 && start_y == 0 && surface.width == width && surface.height == height;\n"),
        ("id<MTLTexture> SurfaceCache::retrieve_for_presentation(", DEPTH + "id<MTLTexture> SurfaceCache::retrieve_for_presentation("))
    # A game that asks a heap it never set up for memory goes on without a picture (Need for Speed: Most Wanted): say who asked.
    stage.change("vita3k/modules/SceLibKernel/SceLibKernel.cpp", (
        "    TRACY_FUNC(sceClibMspaceMalloc, space, size);\n"
        "    const std::lock_guard<std::mutex> guard(emuenv.kernel.mutex);\n\n"
        "    void *address = mspace_malloc(space.get(emuenv.mem), size);\n",
        "    TRACY_FUNC(sceClibMspaceMalloc, space, size);\n"
        "    void *address = nullptr;\n"
        "    {\n"
        "        const std::lock_guard<std::mutex> guard(emuenv.kernel.mutex);\n"
        "        address = mspace_malloc(space.get(emuenv.mem), size);\n"
        "    }\n"
        "    static std::atomic<int> failed{ 0 };\n"
        "    if (!address && failed.fetch_add(1) < 20) {\n"
        "        const ThreadStatePtr thread = emuenv.kernel.get_thread(thread_id); // takes the mutex itself\n"
        "        LOG_ERROR(\"sceClibMspaceMalloc: heap {} gave nothing for {} bytes, asked by {} (LR {}, PC {})\", log_hex(space.address()), size,\n"
        "            thread ? thread->name : \"?\", log_hex(thread ? read_lr(*thread->cpu) : 0u), log_hex(thread ? read_pc(*thread->cpu) : 0u));\n"
        "    }\n"))

    name = f"{IOS}/bridge/vita3k_bridge.cpp"
    stage.cut(name, '#include "../../../.ci/eden/HinokiHost.h"', "")
    name = f"{IOS}/ios_platform.h"
    stage.change(name, (
        "// Library UI (SwiftUI, see ui/). Shows it and runs the main run loop until the user picks a game,\n"
        "// then hides it and returns that game's title ID.\nstd::string run_library_until_launch();",
        "// Xenith: the game that starts again at once (a save state was loaded in it), or empty.\nstd::string take_pending_relaunch();"))
    name = f"{IOS}/ios_platform.mm"
    stage.change(name, (
        '// Implemented in Swift (ui/LibraryHost.swift)\nextern "C" void v3k_ui_show(void);\nextern "C" void v3k_ui_hide(void);\n',
        "// Xenith: its folder, bundle and settings in place of the app's (xenith/XenithVitaGlue.mm)\n"
        'extern "C" const char *XenithVitaDocuments(void);\nextern "C" const char *XenithVitaResources(void);\n'
        "static NSUserDefaults *XenithVitaDefaults() {\n"
        '    static NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:@"org.xenith.emulator.vita"];\n'
        "    return defaults;\n}\n"))
    stage.change(
        name,
        ("        NSArray<NSURL *> *urls = [[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask];\n"
         "        return [urls.firstObject.path UTF8String];\n", "        return XenithVitaDocuments();\n"),
        ("        return [[NSBundle mainBundle].resourcePath UTF8String];\n", "        return XenithVitaResources();\n"),
        ("static void release_audio_session(unsigned attempt = 0) {\n    if (audio_session_released)",
         "static void release_audio_session(unsigned attempt = 0) {\n"
         "    // Xenith: only while a game of this emulator runs; the session is everyone's otherwise\n"
         "    if (audio_session_released || !session_wanted.load())"))
    stage.cut(name, "std::string run_library_until_launch() {", "\n}\n",
              "std::string take_pending_relaunch() {\n    std::lock_guard lock(pending_launch_mutex);\n    pending_launch.clear();\n"
              "    return std::exchange(pending_relaunch, std::string());")
    stage.cut(name, "std::string resolve_custom_storage(std::string &note) {", "\n}\n",
              "std::string resolve_custom_storage(std::string &) {\n    return {}; // Xenith: its files are in Xenith's folder")
    stage.everywhere(name, "NSUserDefaults.standardUserDefaults", "XenithVitaDefaults()")
    stage.cut(name, "// Launch links and Home Screen quick actions ---", "",
              "// Xenith: no launch links, quick actions or scenes of its own\n"
              'extern "C" void v3k_tv_placeholder(bool) {}\nextern "C" char *v3k_take_import_request(void) { return nullptr; }\n'
              'extern "C" char *v3k_take_launch_request(void) { return nullptr; }\n')


def interface(stage: Stage) -> None:
    for page in ("AutoCheckpoint", "PerformanceHUD", "TouchControls", "TouchExtras", "TrophyBanner"):
        stage.everywhere(f"{UI}/{page}.swift", "UserDefaults.standard", "UserDefaults.vita")
    stage.changed[f"{UI}/TouchExtras.swift"] = re.sub(r'@AppStorage\(([^()]+)\)', r"@AppStorage(\1, store: .vita)",
                                                      stage.text(f"{UI}/TouchExtras.swift"))
    stage.change(f"{UI}/Localization.swift", ('    NSLocalizedString(key, comment: "")',
                                              '    NSLocalizedString(key, bundle: XenithVita.bundle, comment: "")'))
    stage.cut(f"{UI}/AutoCheckpoint.swift", "// MARK: - Resume after an interruption", "")
    name = f"{UI}/SaveStates.swift"
    stage.change(name, ('Updater.isReleaseBuild ? Updater.currentVersion : "test \\(Updater.commit ?? "")"', "XenithVita.version"))
    stage.cut(name, "    static func checkpoints(for app: GameApp) -> [Slot] {", "    @MainActor\n    static func saveCheckpoint(")
    stage.cut(name, "    @MainActor\n    static func launch(_ app: GameApp", "    static func delete(")
    stage.cut(name, "// MARK: - Library", "")
    stage.change(f"{UI}/TrophyBanner.swift", (
        "If it stays like this, quit, then Settings › About › Report on GitHub: the report says what the game was doing.",
        "If it stays like this, quit and try other settings for this game."))

    stage.cut(f"{UI}/PerformanceHUD.swift", "            // RAM helpers: what they carry of the game's memory right now",
              '        }\n        if HUDSettings.isOn("thermal") {')

    name = f"{UI}/TouchControls.swift"
    stage.change(name, ("        let manualPages = VitaSession.gamePath.map { VitaManual.pages(appPath: $0) } ?? []\n", ""),
                 # A second screen (the inner one of a folding iPhone among them) only mirrors, unless it is chosen
                 # TV mode is Xenith's: it says when and where, and Hinoki moves its window there
                 ('        UserDefaults.vita.object(forKey: "v3k.tvMode") as? Bool ?? true\n    }\n',
                  '        false\n    }\n\n'
                  '    /// The game in `place`, a view on the television Xenith gives, or back on the phone for nil.\n'
                  '    static func xenithShow(in place: UIView?) {\n'
                  '        guard let place, let scene = place.window?.windowScene else {\n'
                  '            leave()\n            return\n        }\n'
                  '        if !active || gameWindow?.windowScene !== scene { enter(scene) }\n'
                  '        gameWindow?.windowLevel = (place.window?.windowLevel ?? .normal) + 1\n'
                  '        gameWindow?.frame = place.convert(place.bounds, to: nil)\n'
                  '    }\n\n'
                  '    static var xenithPicture: UIView? { gameWindow }\n'),
                 # the television's mode is Xenith's to choose
                 ("            mode != screen.currentMode {\n            screen.currentMode = mode\n", "            mode != screen.currentMode {\n            _ = mode  // Xenith\n"),
                 ("        if let phone = PhoneScene.current {\n            window.windowScene = phone\n            window.frame = phone.coordinateSpace.bounds\n        }\n        window.isHidden = false\n",
                  "        if let phone = PhoneScene.current {\n            window.windowScene = phone\n            window.frame = phone.coordinateSpace.bounds\n        }\n        window.windowLevel = (ControlsHost.window?.windowLevel ?? .normal) - 0.5  // Xenith: as before\n        window.isHidden = false\n"))
    stage.cut(name, '            .init(symbol: "film.stack", title: L("Save clip")', '            .init(symbol: "gamecontroller", title: L("Input overlay")')
    stage.cut(name, "        if !manualPages.isEmpty {\n", "        return items\n    }\n\n    /// Quick menu › Touch settings")
    stage.cut(name, "    private func showManual(", "    /// Same switch as Settings › Performance overlay", SKIN_HOOK.lstrip("\n"))
    stage.change(
        name,
        ("        applyPlacements(in: controls)\n        applyStickStyle(zones: stickZones(top: controls.minY + unit))\n"
         "        if let editor { bringSubviewToFront(editor); editor.refresh() }\n",
         "        applyPlacements(in: controls)\n        xenithPlace(from: gameBottom.rounded(.up))\n        let xenithSticks = [leftStick.frame, rightStick.frame]\n"
         "        applyStickStyle(zones: stickZones(top: controls.minY + unit))\n"
         "        xenithDress(from: gameBottom.rounded(.up), sticks: xenithSticks)\n"
         "        if let editor { bringSubviewToFront(editor); editor.refresh() }\n"),
        ("        v3k_set_portrait_top(-1)\n", "        v3k_set_portrait_top(-1)\n        xenithDress(from: nil)\n"),
        ("        if hidden { releaseAll() }\n    }\n", "        if hidden { releaseAll() }\n        setNeedsLayout() // Xenith: its skin\n    }\n"),
        # What the skin draws for a finger on a button or a stick
        ("    /// Set for L2 / R2 (PS TV mode): the trigger axis this button pushes all the way\n",
         "    /// Xenith: its skin shows the button held\n    var xenithHeld: ((Bool) -> Void)?\n"
         "    /// Set for L2 / R2 (PS TV mode): the trigger axis this button pushes all the way\n"),
        ("    private let base = UIView()\n    private let knob = UIView()\n",
         "    private let base = UIView()\n    private let knob = UIView()\n    /// Xenith: its skin shows how far the stick is pushed\n"
         "    var xenithMoved: ((CGPoint) -> Void)?\n    private func xenithTell() {\n"
         "        xenithMoved?(CGPoint(x: knob.center.x - base.center.x, y: knob.center.y - base.center.y))\n    }\n"),
        ("        if !tracking { knob.center = center }\n", "        if !tracking { knob.center = center; xenithTell() }\n"),
        ("        knob.center = CGPoint(x: center.x + dx, y: center.y + dy)\n",
         "        knob.center = CGPoint(x: center.x + dx, y: center.y + dy)\n        xenithTell()\n"),
        ("        knob.center = CGPoint(x: center.x + x * radius, y: center.y + y * radius)\n",
         "        knob.center = CGPoint(x: center.x + x * radius, y: center.y + y * radius)\n        xenithTell()\n"),
        # Under Xenith's cover, which is one level above the game's window
        ("        overlay.windowLevel = gameWindow.windowLevel + 1\n", "        overlay.windowLevel = gameWindow.windowLevel + 0.5\n"),
        # Xenith's way back to the library
        ("        overlay.isHidden = false // shown but not key: the game window keeps keyboard/gamepad focus\n",
         "        overlay.isHidden = false // shown but not key: the game window keeps keyboard/gamepad focus\n"
         "        XenithVitaLibraryTab.put(on: overlay)\n"))
    stage.everywhere(name, "backgroundColor = pressed ? pressedFill : baseFill\n",
                     "backgroundColor = pressed ? pressedFill : baseFill\n        xenithHeld?(pressed)\n")


def drawing(stage: Stage) -> None:
    """Faults seen in Need for Speed: Most Wanted, looked for on the Mac with the phone's save state."""
    # A plain sceGxmDraw took no notice of a precomputed state the game had set: its trees and plants were drawn
    # with the texture of whatever came before them (the car's badge) and stood far away as purple blocks.
    # The soft shadow under the car is drawn this way too: in a tunnel its place showed the badge's letters.
    stage.change("vita3k/modules/SceGxm/SceGxm.cpp",
        ("""    if (!context->state.fragment_program || !context->state.vertex_program) {
        return RET_ERROR(SCE_GXM_ERROR_NULL_PROGRAM);
    }

    // vitaGL packs""", """    // a precomputed state that is set counts for this kind of draw too (the game takes it away with a
    // null pointer): its program, textures and buffers are used in place of the context's own
    const SceGxmPrecomputedVertexState *vertex_state = context->state.precomputed_vertex_state.get(emuenv.mem);
    const SceGxmPrecomputedFragmentState *fragment_state = context->state.precomputed_fragment_state.get(emuenv.mem);
    const Ptr<const SceGxmFragmentProgram> fragment_program_gptr = fragment_state ? fragment_state->program : context->state.fragment_program;
    const Ptr<const SceGxmVertexProgram> vertex_program_gptr = vertex_state ? vertex_state->program : context->state.vertex_program;

    if (!fragment_program_gptr || !vertex_program_gptr) {
        return RET_ERROR(SCE_GXM_ERROR_NULL_PROGRAM);
    }

    // vitaGL packs"""),
        ("""    const SceGxmFragmentProgram &gxm_fragment_program = *context->state.fragment_program.get(emuenv.mem);
    const SceGxmVertexProgram &gxm_vertex_program = *context->state.vertex_program.get(emuenv.mem);

    // Set uniforms""", """    const SceGxmFragmentProgram &gxm_fragment_program = *fragment_program_gptr.get(emuenv.mem);
    const SceGxmVertexProgram &gxm_vertex_program = *vertex_program_gptr.get(emuenv.mem);

    // Set uniforms"""),
        ("""    gxmSetUniformBuffers(*emuenv.renderer, emuenv.gxm, context, vertex_program_gxp, context->state.vertex_uniform_buffers, gxm_vertex""",
         """    std::span<UniformBuffer> vertex_buffers = vertex_state ? std::span(vertex_state->uniform_buffers.get(emuenv.mem), vertex_state->buffer_count) : context->state.vertex_uniform_buffers;
    std::span<UniformBuffer> fragment_buffers = fragment_state ? std::span(fragment_state->uniform_buffers.get(emuenv.mem), fragment_state->buffer_count) : context->state.fragment_uniform_buffers;
    gxmSetUniformBuffers(*emuenv.renderer, emuenv.gxm, context, vertex_program_gxp, vertex_buffers, gxm_vertex"""),
        ("""    gxmSetUniformBuffers(*emuenv.renderer, emuenv.gxm, context, fragment_program_gxp, context->state.fragment_uniform_buffers, gxm_fragment""",
         """    gxmSetUniformBuffers(*emuenv.renderer, emuenv.gxm, context, fragment_program_gxp, fragment_buffers, gxm_fragment"""),
        ("""    if (context->last_precomputed) {
        // Need to re-set the data

        renderer::set_program(*emuenv.renderer, context->renderer.get(), context->state.vertex_program, false);
        renderer::set_program(*emuenv.renderer, context->renderer.get(), context->state.fragment_program, true);

        context->last_precomputed = false;
    }
""", """    if (context->last_precomputed || vertex_state || fragment_state) {
        // Need to re-set the data

        renderer::set_program(*emuenv.renderer, context->renderer.get(), vertex_program_gptr, false);
        renderer::set_program(*emuenv.renderer, context->renderer.get(), fragment_program_gptr, true);

        context->last_precomputed = vertex_state || fragment_state;
    }

    // the textures of a precomputed state are all set, and the context's own are due again after it
    if (vertex_state)
        context->is_vert_texture_dirty |= gxm_vertex_program.renderer_data->textures_used;
    if (fragment_state)
        context->is_frag_texture_dirty |= gxm_fragment_program.renderer_data->textures_used;
"""),
        ("""    const auto &textures = context->state.textures;
    for (uint16_t""", """    if (vertex_state)
        context->is_vert_texture_dirty |= vert_textures_sync;
    if (fragment_state)
        context->is_frag_texture_dirty |= frag_textures_sync;
    const SceGxmTexture *vert_textures = vertex_state ? vertex_state->textures.get(emuenv.mem) : (context->state.textures.data() + SCE_GXM_MAX_TEXTURE_UNITS);
    const SceGxmTexture *frag_textures = fragment_state ? fragment_state->textures.get(emuenv.mem) : context->state.textures.data();
    for (uint16_t"""),
        ("index_position, textures[index_position]);", "index_position, vert_textures[texture_index]);"),
        ("texture_index, textures[texture_index]);", "texture_index, frag_textures[texture_index]);"))
    # Glass looked like a mirror: seven of the game's shaders ask for the side of the triangle (global register
    # 16) to turn the normal of a back side round. The translator answered 0, "back", for all of them, so the
    # normals pointed away from the viewer and the glass took its strongest reflection and its full opacity.
    stage.change("vita3k/shader/include/shader/usse_utilities.h",
        ("""    bool drop_buffer_stores = false;
};""", """    bool drop_buffer_stores = false;

    // gl_FrontFacing, made when a fragment program reads the side of its triangle
    spv::Id front_facing{};
};"""))
    stage.change("vita3k/shader/src/usse_utilities.cpp",
        ("""    if (op.bank == RegisterBank::IMMEDIATE || !get_reg_bank(params, op.bank)) {
""", """    // global register 16 of a fragment program: not zero on the front side of a triangle
    if (op.bank == RegisterBank::GLOBAL && op.num == 16 && dest_comp_count == 1 && params.frag_coord_id != spv::NoResult) {
        if (utils.front_facing == spv::NoResult) {
            utils.front_facing = b.createVariable(spv::NoPrecision, spv::StorageClassInput, b.makeBoolType(), "gl_FrontFacing");
            b.addDecoration(utils.front_facing, spv::DecorationBuiltIn, spv::BuiltInFrontFacing);
        }
        spv::Id front, back;
        if (is_unsigned_integer_data_type(op.type)) {
            front = b.makeUintConstant(1);
            back = b.makeUintConstant(0);
        } else if (is_signed_integer_data_type(op.type)) {
            front = b.makeIntConstant(1);
            back = b.makeIntConstant(0);
        } else {
            front = b.makeFloatConstant(1.0f);
            back = b.makeFloatConstant(0.0f);
        }
        const spv::Id side = b.createTriOp(spv::OpSelect, b.getTypeId(front), b.createLoad(utils.front_facing, spv::NoPrecision), front, back);
        return apply_modifiers(b, utils, op.flags, side);
    }

    if (op.bank == RegisterBank::IMMEDIATE || !get_reg_bank(params, op.bank)) {
"""))
    stage.change("vita3k/shader/src/usse_translator_entry.cpp",
        ("""    if (recomp.visitor.frag_depth_id != 0) {
""", """    if (utils.front_facing != spv::NoResult)
        interfaces.push_back(utils.front_facing);

    if (recomp.visitor.frag_depth_id != 0) {
"""))
    # the shaders kept from before have the fault in them
    stage.change("vita3k/shader/include/shader/spirv_recompiler.h",
        ("CURRENT_VERSION = 26;", "CURRENT_VERSION = 27;"))


def main() -> None:
    free = "--free" in sys.argv
    given = [each for each in sys.argv[1:] if each != "--free"]
    if len(given) != 2:
        sys.exit(__doc__)
    source, out = Path(given[0]).resolve(), Path(given[1]).resolve()
    if not (source / IOS / "main_ios.cpp").exists():
        sys.exit(f"stage.py: no Hinoki source in {source}")
    if not (source / "external/dynarmic/CMakeLists.txt").exists():
        sys.exit(f"stage.py: {source} is without its submodules (see fetch.sh)")
    stage = Stage(source, out)
    copy_tree(source, out)
    build_files(stage, free)
    jit(stage)
    main_program(stage)
    interface(stage)
    drawing(stage)
    for name, text in stage.changed.items():
        write(out / name, noted(name, text))
    for name, text in ((f"{IOS}/n3ds/n3ds.h", NONE_N3DS), (f"{IOS}/patcher/archive_7z.h", NONE_7Z),
                       (f"{IOS}/ramhelper/ram_helpers.h", NONE_HELPERS), (f"{UI}/Vita3K-Bridging-Header.h", BRIDGING)):
        write(out / name, text)
    write(out / "xenith/prefix.h",
          "// Xenith: SDL's and Hinoki's Objective-C classes under names of their own (emulators/vita/stage.py).\n#pragma once\n"
          + "".join(f"#define {name} XenithVita{name}\n" for name in classes(source)))
    for name in XENITH:
        write(out / IOS / "xenith" / name, (HERE / name).read_text())
    write(out / IOS / "xenith/XenithVitaPackages.h",
          f"// Whether encrypted games (.pkg) can be imported: not without psvpfstools (stage.py --free).\n#define XENITH_VITA_PACKAGES {int(not free)}\n")
    if free:
        for file in sorted((HERE / "nopfs").rglob("*.*")):
            if file.is_file():
                write(out / "xenith/nopfs" / file.relative_to(HERE / "nopfs"), file.read_text())
    for name in ("XenithEmulatorPart.h", "XenithJITRoom.h"):
        write(out / IOS / "xenith" / name, (HERE.parent / name).read_text())
    print(f"Hinoki staged in {out.name}: {len(stage.changed)} files changed")


if __name__ == "__main__":
    main()
