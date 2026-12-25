#!/usr/bin/env python3
"""Copies DukeX's source (xemu for iOS) into a work folder and makes the changes it needs to run inside Xenith.

DukeX itself is not changed. Every change names the text it replaces and stops when the source no longer has it exactly
once, so a newer DukeX is either staged completely or not at all. A changed file is written only when its text differs,
so a second run does not make the build start over.
  usage: stage.py <folder of fetch.sh> <work folder>

DukeX, xemu and QEMU are under the GPL-2.0, which asks that a changed file says so, and when: every file changed here gets
CHANGED_NOTE after its first comment block.

What changes:
- It is a library with the functions of core/XenithXboxCore.h in place of a program. xemu's window, menus, settings file,
  controllers, network, update check and headset are not built; core/core_main.c stands in for them.
- It can be started again: core/core_image.c. The threads that lasted as long as the process
  (the CPU's, RCU's) end, and the picture and sound chips are taken down when the console is switched off.
- JIT: it never asks a debugger itself and maps no code region. It is given one that is mapped twice (region.c).
- Coroutines switch without signals (core/coroutine-xenith.c).
- The picture sits where Xenith says, Fit, Fill or Zoom, and stops for a pause.
"""

import shutil
import subprocess
import sys
from pathlib import Path

CHANGED_NOTE = ("Changed for Xenith (https://github.com/ibuhs/Xenith) in December 2026: see Xenith's "
                "emulators/xbox/stage.py.")
HERE = Path(__file__).resolve().parent
SKIP = {".git", ".github", ".gitlab-ci.d", ".DS_Store", "__pycache__"}
SKIP_PATHS = {"ios", "android", "roms", "tests/functional", "tests/tcg", "tests/unit", "tests/vm", "tests/qemu-iotests"}
VK = "hw/xbox/nv2a/pgraph/vk"
APU = "hw/xbox/mcpx/apu"


def copy_tree(source: Path, out: Path, base: str = "") -> None:
    out.mkdir(parents=True, exist_ok=True)
    for entry in sorted(source.iterdir()):
        path = f"{base}{entry.name}"
        target = out / entry.name
        if entry.name in SKIP or path in SKIP_PATHS or target.is_symlink():
            continue
        if entry.is_dir() and not entry.is_symlink():
            if target.exists() or any(skip.startswith(path + "/") for skip in SKIP_PATHS):
                copy_tree(entry, target, path + "/")
            else:
                subprocess.run(["cp", "-cRp", str(entry), str(target)], check=True)
                for git in list(target.rglob(".git")):
                    shutil.rmtree(git) if git.is_dir() else git.unlink()
        elif not target.exists():
            subprocess.run(["cp", "-cPp", str(entry), str(target)], check=True)


def noted(name: str, text: str) -> str:
    """The text with CHANGED_NOTE after its header comment, once."""
    if CHANGED_NOTE in text:
        return text
    if name == "configure":  # its first line has to stay the first
        first, rest = text.split("\n", 1)
        return f"{first}\n# {CHANGED_NOTE}\n{rest}"
    if name.endswith("meson.build"):
        return f"# {CHANGED_NOTE}\n{text}"
    note = f"/* {CHANGED_NOTE} */\n"
    start = text.lstrip()
    if start.startswith("/*"):
        end = text.index("*/") + 2
        return text[:end] + "\n" + note.rstrip("\n") + text[end:]
    return note + text


def write(target: Path, text: str) -> None:
    if not target.exists() or target.read_text() != text:
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.exists():
            mode = target.stat().st_mode
            target.unlink()  # a clone of the source: never written through
            target.write_text(text)
            target.chmod(mode)
        else:
            target.write_text(text)


class Stage:
    """The changed files' texts, each started from the file as DukeX has it; written at the end."""

    def __init__(self, source: Path, out: Path) -> None:
        self.source, self.out = source, out
        self.changed: dict[str, str] = {}

    def text(self, name: str) -> str:
        return self.changed.get(name) or (self.source / name).read_text()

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
        stop = text.find(end, at + len(start))
        if stop < 0:
            sys.exit(f"stage.py: {name} has no end for the part from:\n{start}\nto:\n{end}")
        self.changed[name] = text[:at] + new + text[stop:]


def build_files(s: Stage) -> None:
    main = "meson.build"
    s.change(main,
             # The same core on a Mac and in the simulator, for tests: xemu's iOS side everywhere.
             ("#if !TARGET_OS_IPHONE || TARGET_OS_SIMULATOR\n    #error Not an iPhoneOS device target", "#if !__APPLE__\n    #error Not a Mac or iPhone"),
             # Its own search finds a Mac's Vulkan headers, of another version, before those of build-core.sh.
             ("{'VOLK_STATIC_DEFINES': 'VK_NO_PROTOTYPES'}", "{'VOLK_STATIC_DEFINES': 'VK_NO_PROTOTYPES', 'VULKAN_HEADERS_INSTALL_DIR': vulkan_dep.get_variable(pkgconfig: 'prefix')}"),
             # Never a library of the Mac that builds, which its CMake packages would offer for a phone too.
             ("  sdl = dependency('sdl3', required: false, allow_fallback: false)\n", "  sdl = not_found\n"),
             ("  libglslang = dependency('glslang', version: '>=15.0.0', required: false)\n", ""),
             ("xxhash = dependency('libxxhash', fallback: ['xxhash', 'xxhash_dep'], default_options: ['default_library=static'])",
              "xxhash = subproject('xxhash', default_options: ['default_library=static']).get_variable('xxhash_dep')"),
             ("epoxy = dependency('epoxy', required: true)\n", "epoxy = not_found\n"),
             ("  supported_backends += ['sigaltstack']\nendif", "  supported_backends = ['xenith']\nendif"),
             ("  libpcap = dependency('libpcap', method: 'pkg-config', required: true)", "  libpcap = not_found"),
             ("tomlplusplus = dependency('tomlplusplus', fallback: ['tomlplusplus', 'tomlplusplus_dep'], default_options: ['default_library=static'])\n", ""),
             ("genh += xemu_config\n", ""),
             ("specific_ss.add(files('xemu-xbe.c', 'xemu-version.c'))\n\ncommon_ss.add(genconfig)\n", "specific_ss.add(files('xemu-version.c'))\n"),
             ("host_is_ios ? files('ios/xemu-ios-main.c') : files('system/main.c')", "files('system/main.c')"),
             ("subdir('data')\n", ""),
             ("  subdir('tests')\n", ""),
             ("""      shared_library('xemu-ios-core',
                     files('ios/xemu-ios-core.c'),
""", """      # The program next to it is never linked. -init: core_image.c copies the data before the other initializers.
      shared_library('XenithXboxCore',
                     files('xenith/core_image.c', 'xenith/core_main.c') + genh,
                     include_directories: target_inc,
"""),
             ("link_args: link_args + ['-Wl,-install_name,@rpath/libxemu-ios-core.dylib'])",
              "link_args: link_args + ['-Wl,-install_name,@rpath/XenithXboxCore.framework/XenithXboxCore',\n"
              "                                               '-Wl,-exported_symbols_list,' + meson.current_source_dir() / 'xenith/exports.txt',\n"
              "                                               '-Wl,-init,_xenith_image_loads', '-Wl,-dead_strip'])"))
    s.cut(main, "curl = dependency('libcurl'", "libudev = not_found", "curl = not_found\n")
    s.cut(main, "if not get_option('opengl').auto() or have_system or have_vhost_user_gpu", "gbm = not_found", "")
    s.cut(main, "imgui_proj = subproject('imgui'", "subdir('thirdparty')", "")
    s.cut(main, "xemu_config = custom_target('xemu-config.h'", "genh += qemu_version", "")
    # meson looks for CMake, which the Vulkan libraries are built with, only where a cross file names it.
    s.change("configure", ('  echo "widl = [$(meson_quote $widl)]" >> $cross\n',
                           '  echo "widl = [$(meson_quote $widl)]" >> $cross\n  echo "cmake = [\'cmake\']" >> $cross\n'))
    s.change("util/meson.build", ("util_ss.add([curl, files('http.c')])\n", ""))
    s.change("net/meson.build", ("system_ss.add([libpcap, files('pcap.c')])\n", ""))
    s.change("net/net.c", ("        [NET_CLIENT_DRIVER_PCAP]      = net_init_pcap,\n", ""))
    s.change("ui/meson.build", ("subdir('thirdparty')\n", ""), ("subdir('shader')\n", ""))
    s.cut("ui/meson.build", "xemu_ss = ss.source_set()", "system_ss.add(when: pixman, if_true: files('console-vc.c')",
          "system_ss.add(files('xemu-widescreen.c'))\n\n")
    s.change("hw/xbox/meson.build", ("\t'xblc.c',\n\t'xbox-camera.c',\n", ""))
    s.change("hw/xbox/nv2a/pgraph/thirdparty/meson.build", ("""
libgloffscreen = static_library('libgloffscreen',
                          sources: files('gloffscreen/common.c', 'gloffscreen/sdl.c'),
                          dependencies: sdl)
gloffscreen = declare_dependency(link_with: libgloffscreen,
                           include_directories: ['gloffscreen'])
""", ""))


def endings(s: Stage) -> None:
    # The app's signals (Ctrl-C, a request to end, alarms) are not the console's. Its thread for them never ended.
    s.change("util/main-loop.c", ("    pthread_sigmask(SIG_BLOCK, &set, NULL);\n",
                                  "    pthread_sigmask(SIG_BLOCK, &set, NULL);\n    if (xenith_no_signals) {\n        return 0;\n    }\n"),
             ("#ifndef _WIN32\n#include <sys/wait.h>\n",
              "/* Xenith: signals belong to the app. */\nstatic const bool xenith_no_signals = true;\n\n#ifndef _WIN32\n#include <sys/wait.h>\n"))
    """The parts that lasted as long as the process."""
    s.change("util/rcu.c",
             # In the app the thread that loads this code ends soon, and its memory with it. The console's own thread says so itself.
             ("                       NULL, QEMU_THREAD_DETACHED);\n\n    rcu_register_thread();\n}", "                       NULL, QEMU_THREAD_DETACHED);\n}"),
             ("static void *call_rcu_thread(void *opaque)\n{", """static bool xenith_rcu_ends;

/* Xenith: the console is off. The thread ends; what still waits to be freed goes with all other memory. */
void xenith_rcu_shutdown(void);
void xenith_rcu_shutdown(void)
{
    qatomic_set_mb(&xenith_rcu_ends, true);
    qemu_event_set(&rcu_call_ready_event);
}

static void *call_rcu_thread(void *opaque)
{"""),
             ("""            qemu_event_reset(&rcu_call_ready_event);
            n = qatomic_read(&rcu_call_count);
            if (n) {""", """            qemu_event_reset(&rcu_call_ready_event);
            if (qatomic_read(&xenith_rcu_ends)) {
                rcu_unregister_thread();
                return NULL;
            }
            n = qatomic_read(&rcu_call_count);
            if (n) {"""))
    s.change("accel/tcg/tcg-accel-ops-rr.c",
             ("    while (all_cpu_threads_idle()) {\n", "    while (all_cpu_threads_idle() && !qatomic_read(&xenith_vcpu_ends)) {\n"),
             ("static void rr_wait_io_event(void)\n{", """static bool xenith_vcpu_ends;

static void rr_wait_io_event(void)
{"""),
             ("        rr_wait_io_event();\n        rr_deal_with_unplugged_cpus();\n", """        rr_wait_io_event();
        if (qatomic_read(&xenith_vcpu_ends)) {
            rcu_remove_force_rcu_notifier(&force_rcu);
            bql_unlock();
            rcu_unregister_thread();
            return NULL;
        }
        rr_deal_with_unplugged_cpus();
"""),
             ("void rr_start_vcpu_thread(CPUState *cpu)\n{", """/* Xenith: the console is off, so its CPU's thread ends. Called with the BQL. */
void xenith_vcpu_shutdown(void);
void xenith_vcpu_shutdown(void)
{
    if (!first_cpu || !first_cpu->thread) {
        return;
    }
    qatomic_set_mb(&xenith_vcpu_ends, true);
    cpu_exit(first_cpu);
    qemu_cond_broadcast(first_cpu->halt_cond);
    bql_unlock();
    qemu_thread_join(first_cpu->thread);
    bql_lock();
}

void rr_start_vcpu_thread(CPUState *cpu)
{"""))
    s.change("hw/xbox/nv2a/nv2a.c", ("static void nv2a_reset_hold(Object *obj, ResetType type)", """/* Xenith: QEMU takes this chip down only when it is unplugged. Called with the BQL. */
void xenith_nv2a_shutdown(void);
void xenith_nv2a_shutdown(void)
{
    NV2AState *d = g_nv2a;

    if (!d) {
        return;
    }
    bql_unlock(); /* the thread may be waiting for it */
    qemu_mutex_lock(&d->pfifo.lock);
    d->exiting = true;
    d->pfifo.fifo_kick = true;
    qemu_cond_broadcast(&d->pfifo.fifo_cond);
    qemu_mutex_unlock(&d->pfifo.lock);
    qemu_thread_join(&d->pfifo.thread);
    bql_lock();
    pgraph_destroy(&d->pgraph);
}

static void nv2a_reset_hold(Object *obj, ResetType type)"""))
    s.change("hw/xbox/nv2a/pfifo.c",
             ("void *pfifo_thread(void *arg)\n{", """/* Xenith: while paused nothing is given to the GPU. In the background iOS ends an app's use of it. */
static bool xenith_paused, xenith_parked;
void xenith_vk_wait_idle(NV2AState *d);

void xenith_nv2a_pause(bool paused);
void xenith_nv2a_pause(bool paused)
{
    NV2AState *d = g_nv2a;

    if (!d) {
        return;
    }
    qemu_mutex_lock(&d->pfifo.lock);
    xenith_paused = paused;
    d->pfifo.fifo_kick = true;
    qemu_cond_broadcast(&d->pfifo.fifo_cond);
    qemu_mutex_unlock(&d->pfifo.lock);
    for (int i = 0; paused && i < 500 && !qatomic_read(&xenith_parked); i++) {
        g_usleep(1000);
    }
}

void *pfifo_thread(void *arg)
{"""),
             ("        if (d->exiting) {\n            break;\n        }\n", """        if (xenith_paused && !d->exiting) {
            xenith_vk_wait_idle(d);
            while (xenith_paused && !d->exiting) {
                qatomic_set(&xenith_parked, true);
                /* Loading a state while paused resets this chip, and the reset waits for what it asked for here. */
                d->pfifo.fifo_kick = false;
                pgraph_process_pending(d);
                if (d->pfifo.fifo_kick) {
                    continue;
                }
                qemu_cond_broadcast(&d->pfifo.fifo_idle_cond);
                qemu_cond_wait(&d->pfifo.fifo_cond, &d->pfifo.lock);
            }
            qatomic_set(&xenith_parked, false);
        }

        if (d->exiting) {
            break;
        }
"""))
    s.change(f"{APU}/apu.c", ("static void mcpx_apu_exitfn(PCIDevice *dev)\n{", """static void mcpx_apu_exitfn(PCIDevice *dev);

/* Xenith: QEMU takes this chip down only when it is unplugged. Called with the BQL. */
void xenith_apu_shutdown(void);
void xenith_apu_shutdown(void)
{
    if (g_state) {
        mcpx_apu_exitfn(PCI_DEVICE(g_state));
    }
}

static void mcpx_apu_exitfn(PCIDevice *dev)
{"""))


def jit(s: Stage) -> None:
    s.cut("tcg/region.c", "static int alloc_code_gen_buffer(size_t size, int splitwx, Error **errp)\n{\n    ERRP_GUARD();", "#endif /* USE_STATIC_CODE_GEN_BUFFER, WIN32, POSIX */",
          """/*
 * Xenith: the region is given, prepared for execution and mapped a second time for writing. Nothing is mapped, asked of a
 * debugger or unmapped here.
 */
static void *xenith_code_run, *xenith_code_write;
static size_t xenith_code_size;

void xenith_jit_set_region(void *run, void *write, size_t size);
void xenith_jit_set_region(void *run, void *write, size_t size)
{
    xenith_code_run = run;
    xenith_code_write = write;
    xenith_code_size = size;
}

static int alloc_code_gen_buffer(size_t size, int splitwx, Error **errp)
{
    if (!xenith_code_write || size > xenith_code_size) {
        error_setg(errp, "no memory for the console's code");
        return -1;
    }
    region.start_aligned = xenith_code_write;
    region.total_size = size;
    tcg_splitwx_diff = xenith_code_run - xenith_code_write;
    return PROT_READ | PROT_WRITE;
}
""")


def screen(s: Stage) -> None:
    s.change(f"{VK}/display.c",
             ("static bool ios_display_perf_stats_enabled(void)\n{", """/* Xenith: the two rates its counter shows. */
void xenith_presenter_rates(float *shown, float *made);
void xenith_presenter_rates(float *shown, float *made)
{
    *shown = ios_latest_display_stats.presenter_fps;
    *made = ios_latest_display_stats.nv2a_fps;
}

static bool ios_display_perf_stats_enabled(void)
{"""))
    s.cut(f"{VK}/display.c", "static VkRect2D ios_presenter_fit_rect(PGRAPHVkDisplayState *d)\n{", "static VkSurfaceFormatKHR ios_choose_swapchain_format(",
          """/*
 * Xenith: where the picture goes. The area is in the layer's pixels, or all of it; Fit keeps the shape inside it, Fill
 * stretches, Zoom keeps the shape and covers it.
 */
static int xenith_place[5]; /* mode, x, y, width, height */

void xenith_presenter_place(int mode, int x, int y, int width, int height);
void xenith_presenter_place(int mode, int x, int y, int width, int height)
{
    const int place[5] = { mode, x, y, width, height };

    for (int i = 0; i < 5; i++) {
        qatomic_set(&xenith_place[i], place[i]);
    }
}

static VkRect2D ios_presenter_fit_rect(PGRAPHVkDisplayState *d)
{
    const int mode = qatomic_read(&xenith_place[0]);
    const float layer_width = d->swapchain_extent.width;
    const float layer_height = d->swapchain_extent.height;
    float x = qatomic_read(&xenith_place[1]), y = qatomic_read(&xenith_place[2]);
    float width = qatomic_read(&xenith_place[3]), height = qatomic_read(&xenith_place[4]);
    const float shape = ios_presenter_aspect_ratio(d);

    if (width < 1 || height < 1 || x < 0 || y < 0 || x + width > layer_width || y + height > layer_height) {
        x = y = 0; /* nothing said, or said for a layer that has another size by now */
        width = layer_width;
        height = layer_height;
    }
    float picture_width = width, picture_height = height;
    if (mode != 1) {
        const bool wide = width > height * shape;
        if (wide == (mode == 0)) {
            picture_width = height * shape;
        } else {
            picture_height = width / shape;
        }
    }
    return (VkRect2D){
        .offset = { lroundf(x + (width - picture_width) / 2), lroundf(y + (height - picture_height) / 2) },
        .extent = { MAX(1, (uint32_t)lroundf(picture_width)), MAX(1, (uint32_t)lroundf(picture_height)) },
    };
}

""")
    # Whether there is a picture of the graphics chip: without one core_main.c shows what the console's software drew.
    s.change(f"{VK}/renderer.c", ("        qemu_event_wait(&d->pgraph.sync_complete);\n        return 0;\n",
                                  "        qemu_event_wait(&d->pgraph.sync_complete);\n        return 1;\n"))
    s.change(f"{VK}/renderer.c", ("static void pgraph_vk_finalize(NV2AState *d)\n{", """/* Xenith: before a pause. On the thread that submits. */
void xenith_vk_wait_idle(NV2AState *d);
void xenith_vk_wait_idle(NV2AState *d)
{
    PGRAPHVkState *r = d->pgraph.vk_renderer_state;

    if (r && r->device) {
        vkDeviceWaitIdle(r->device);
    }
}

static void pgraph_vk_finalize(NV2AState *d)
{"""),
             # The game may have been in the middle of a picture; xemu's own end never comes there.
             ("    pgraph_vk_finalize_display(pg);\n",
              "    pgraph_vk_finish(pg, VK_FINISH_REASON_FLUSH);\n    vkDeviceWaitIdle(pg->vk_renderer_state->device);\n\n"
              "    pgraph_vk_finalize_display(pg);\n"))
    # The simulator's graphics device lacks features every phone's has: there, for tests, it goes without.
    s.change(f"{VK}/instance.c",
             ("        F(depthClamp, true),\n", "        F(depthClamp, !XENITH_SIMULATOR),\n"),
             ("        F(occlusionQueryPrecise, true),\n", "        F(occlusionQueryPrecise, !XENITH_SIMULATOR),\n"))
    # Went round for ever where the device allows less than 1024.
    s.change(f"{VK}/surface-compute.c",
             ("maxComputeWorkGroupSize[0]) {\n            continue;\n", "maxComputeWorkGroupSize[0]) {\n            group_size /= 2;\n            continue;\n"))
    # Nor can it draw into pictures of 16 bits a point.
    s.change(f"{VK}/surface.c", ("    assert(color_formats_supported);\n", "    assert(color_formats_supported || XENITH_SIMULATOR);\n"))
    s.change(f"{VK}/draw.c",
             ("        .depthClampEnable = VK_TRUE,\n", "        .depthClampEnable = !XENITH_SIMULATOR,\n"),
             ("                    VK_QUERY_CONTROL_PRECISE_BIT);", "                    XENITH_SIMULATOR ? 0 : VK_QUERY_CONTROL_PRECISE_BIT);"))
    # After an error the renderer cannot take itself down, but its memory (hundreds of MB) has to go: it is listed here.
    s.change(f"{VK}/instance.c", ("static bool create_logical_device(", """/* Xenith: what holds the device's memory, listed so that it can be given back after an error. */
static pthread_mutex_t kept_lock = PTHREAD_MUTEX_INITIALIZER;
static VkDevice kept_device;

static void keep(GHashTable *list, void *what, bool is_there)
{
    pthread_mutex_lock(&kept_lock);
    if (is_there) {
        g_hash_table_add(list, what);
    } else {
        g_hash_table_remove(list, what);
    }
    pthread_mutex_unlock(&kept_lock);
}

#define KEPT(Thing, Create, Destroy, Info)                                                                         \\
    static GHashTable *kept_##Thing;                                                                               \\
    static PFN_vk##Create real_##Create;                                                                           \\
    static PFN_vk##Destroy real_##Destroy;                                                                         \\
    static VKAPI_ATTR VkResult VKAPI_CALL kept_##Create(VkDevice device, const Info *info,                         \\
                                                        const VkAllocationCallbacks *callbacks, Vk##Thing *out)    \\
    {                                                                                                              \\
        VkResult result = real_##Create(device, info, callbacks, out);                                             \\
        if (result == VK_SUCCESS) {                                                                                \\
            keep(kept_##Thing, *out, true);                                                                        \\
        }                                                                                                          \\
        return result;                                                                                             \\
    }                                                                                                              \\
    static VKAPI_ATTR void VKAPI_CALL kept_##Destroy(VkDevice device, Vk##Thing it,                                \\
                                                     const VkAllocationCallbacks *callbacks)                       \\
    {                                                                                                              \\
        keep(kept_##Thing, it, false);                                                                             \\
        real_##Destroy(device, it, callbacks);                                                                     \\
    }                                                                                                              \\
    static void start_##Thing(void)                                                                                \\
    {                                                                                                              \\
        kept_##Thing = g_hash_table_new(NULL, NULL);                                                               \\
        real_##Create = vk##Create;                                                                                \\
        real_##Destroy = vk##Destroy;                                                                              \\
        vk##Create = kept_##Create;                                                                                \\
        vk##Destroy = kept_##Destroy;                                                                              \\
    }                                                                                                              \\
    static void give_##Thing(void)                                                                                 \\
    {                                                                                                              \\
        GHashTableIter each;                                                                                       \\
        void *it;                                                                                                  \\
        g_hash_table_iter_init(&each, kept_##Thing);                                                               \\
        while (g_hash_table_iter_next(&each, &it, NULL)) {                                                         \\
            real_##Destroy(kept_device, it, NULL);                                                                 \\
        }                                                                                                          \\
    }
KEPT(Framebuffer, CreateFramebuffer, DestroyFramebuffer, VkFramebufferCreateInfo)
KEPT(ImageView, CreateImageView, DestroyImageView, VkImageViewCreateInfo)
KEPT(Image, CreateImage, DestroyImage, VkImageCreateInfo)
KEPT(Buffer, CreateBuffer, DestroyBuffer, VkBufferCreateInfo)
KEPT(DeviceMemory, AllocateMemory, FreeMemory, VkMemoryAllocateInfo)

static void keep_from_here(VkDevice device)
{
    kept_device = device;
    start_Framebuffer();
    start_ImageView();
    start_Image();
    start_Buffer();
    start_DeviceMemory();
}

/* When every other thread of the console rests for good. May itself never come back, if one rests inside MoltenVK. */
void xenith_vk_give_back(void);
void xenith_vk_give_back(void)
{
    if (!kept_device) {
        return;
    }
    vkDeviceWaitIdle(kept_device);
    give_Framebuffer();
    give_ImageView();
    give_Image();
    give_Buffer();
    give_DeviceMemory();
    kept_device = VK_NULL_HANDLE;
}

static bool create_logical_device("""),
             ("    volkLoadDevice(r->device);\n", "    volkLoadDevice(r->device);\n    keep_from_here(r->device);\n"),
             ("    create_info.pVulkanFunctions = &vulkan_functions;\n",
              "    vulkan_functions.vkAllocateMemory = kept_AllocateMemory;\n    vulkan_functions.vkFreeMemory = kept_FreeMemory;\n"
              "    vulkan_functions.vkCreateImage = kept_CreateImage;\n    vulkan_functions.vkDestroyImage = kept_DestroyImage;\n"
              "    vulkan_functions.vkCreateBuffer = kept_CreateBuffer;\n    vulkan_functions.vkDestroyBuffer = kept_DestroyBuffer;\n"
              "    create_info.pVulkanFunctions = &vulkan_functions;\n"),
             # DukeX asks for it with MVK_CONFIG_SYNCHRONOUS_QUEUE_SUBMITS in the environment, which would change it for every
             # emulator in the app: here only for this instance.
             ("    result = vkCreateInstance(&create_info, NULL, &r->instance);\n", """    const VkBool32 synchronous = VK_FALSE;
    const VkLayerSettingEXT setting = {
        .pLayerName = "MoltenVK",
        .pSettingName = "MVK_CONFIG_SYNCHRONOUS_QUEUE_SUBMITS",
        .type = VK_LAYER_SETTING_TYPE_BOOL32_EXT,
        .valueCount = 1,
        .pValues = &synchronous,
    };
    const VkLayerSettingsCreateInfoEXT settings = {
        .sType = VK_STRUCTURE_TYPE_LAYER_SETTINGS_CREATE_INFO_EXT,
        .settingCount = 1,
        .pSettings = &setting,
    };
    if (!create_info.pNext &&
        add_extension_if_available(available_extensions, enabled_extension_names, VK_EXT_LAYER_SETTINGS_EXTENSION_NAME)) {
        create_info.enabledExtensionCount = enabled_extension_names->len;
        create_info.ppEnabledExtensionNames = &g_array_index(enabled_extension_names, const char *, 0);
        create_info.pNext = &settings;
    }

    result = vkCreateInstance(&create_info, NULL, &r->instance);
"""))


def devices(s: Stage) -> None:
    # A voice worker ended with the lock: with two of them the second never could. xemu itself never ends them.
    s.change(f"{APU}/vp/vp.c", ("    } while (!vwd->workers_should_exit);\n\n",
                                "    } while (!vwd->workers_should_exit);\n    qemu_mutex_unlock(&vwd->lock);\n\n"))
    s.change(f"{APU}/apu_int.h", ("#include <SDL3/SDL.h>", '#include "SDL3/SDL.h"'))
    s.cut(f"{APU}/monitor.c", "    SDL_AudioSpec spec = {", "}\n\nvoid mcpx_apu_monitor_finalize", """    /* Xenith: a ring that the part's audio unit reads (core_main.c). */
    int frame_bytes = sizeof(d->monitor.frame_buf);

    d->monitor.stream = xenith_sound_open();
    d->monitor.queued_bytes_low = frame_bytes;
    d->monitor.queued_bytes_high = 3 * frame_bytes;
""")
    s.change(f"{APU}/monitor.c",
             ("    if (d->monitor.stream) {\n        SDL_DestroyAudioStream(d->monitor.stream);\n    }\n", "    d->monitor.stream = NULL;\n"),
             ("        float vu = pow(fmax(0.0, fmin(g_config.audio.volume_limit, 1.0)), M_E);\n"
              "        SDL_SetAudioStreamGain(d->monitor.stream, vu);\n", ""))
    s.change("hw/xbox/xid.c", ("#ifdef CONFIG_IOS\nstatic unsigned int s_ios_xid_poll_log_counter;\n#endif\n\n", ""))
    s.cut("hw/xbox/xid.c", "#ifdef CONFIG_IOS\n    if (state->type == INPUT_DEVICE_IOS_TOUCH_CONTROLLER) {", "}\n\n", "")
    s.change("migration/savevm.c",
             ("#ifdef XBOX\n    xemu_snapshots_save_extra_data(f);\n#endif\n\n", ""),
             ("#ifdef XBOX\n    if (!xemu_snapshots_offset_extra_data(f)) {\n        return -EINVAL;\n    }\n#endif\n\n", ""))


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    fetched, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    source = fetched / "DukeX"
    if not (source / "hw/xbox/nv2a/nv2a.c").exists():
        sys.exit(f"stage.py: {source} has no DukeX source: run fetch.sh")
    copy_tree(source, out)
    s = Stage(source, out)
    build_files(s)
    endings(s)
    jit(s)
    screen(s)
    devices(s)
    for name, text in s.changed.items():
        write(out / name, noted(name, text))
    # The files that take xemu's place, and Xenith's own.
    write(out / "include/xemu-config.h", (HERE / "core/include/xemu-config.h").read_text())
    for name in ("xemu-settings.h", "xemu-input.h", "xemu-snapshots.h"):
        write(out / "ui" / name, (HERE / "core/ui" / name).read_text())
    for name in ("core_image.c", "core_image.h", "core_main.c", "XenithXboxCore.h", "exports.txt"):
        write(out / "xenith" / name, (HERE / "core" / name).read_text())
    write(out / "util/coroutine-xenith.c", (HERE / "core/coroutine-xenith.c").read_text())
    write(out / "include/SDL3/SDL.h", (HERE / "core/include/SDL3/SDL.h").read_text())
    write(out / "tcg/ios-jit.c", (HERE / "core/ios-jit.c").read_text())
    for name, text in (("XEMU_COMMIT", "56898d11be3eca4d50961fba4f5e12b27eddb634"), ("XEMU_VERSION", "0.8.0")):
        write(out / name, text)
    # Libraries: meson finds them under subprojects/ and fetches nothing (build.sh passes --wrap-mode=nodownload).
    for library in sorted((fetched / "wraps").iterdir()):
        copy_tree(library, out / "subprojects" / library.name)
    softfloat = out / "subprojects/berkeley-softfloat-3"
    copy_tree(source / "subprojects/packagefiles/berkeley-softfloat-3", softfloat)
    if not (out / "subprojects/xxHash-0.8.3/meson.build").exists():
        subprocess.run(["tar", "xf", str(fetched / "files/xxHash-0.8.3.tar.gz"), "-C", str(out / "subprojects")], check=True)
        subprocess.run(["unzip", "-qo", str(fetched / "files/xxhash_0.8.3-2_patch.zip"), "-d", str(out / "subprojects")], check=True)
    print(f"staged: {out} ({len(s.changed)} files changed)")


if __name__ == "__main__":
    main()
