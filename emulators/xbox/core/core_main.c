/*
 * xemu's frontend for Xenith: what ui/xemu.c is with a window of SDL's, without the window. The part (XenithXbox.mm)
 * calls the functions of XenithXboxCore.h; the threads, and the end, are here.
 *
 * Follows ui/xemu.c and ui/xemu-input.c (Copyright 2020-2025 Matt Borgerson, and of QEMU's SDL display, Fabrice
 * Bellard), changed for Xenith in December 2026. GPL-2.0-or-later.
 */
#include "qemu/osdep.h"
#include "qemu/main-loop.h"
#include "qemu/option.h"
#include "qemu/config-file.h"
#include "qemu/rcu.h"
#include "qemu/thread.h"
#include "qemu/timer.h"
#include "qemu/datadir.h"
#include "block/aio.h"
#include "hw/qdev-core.h"
#include "block/snapshot.h"
#include "block/thread-pool.h"
#include "migration/snapshot.h"
#include "monitor/qdev.h"
#include "qobject/qdict.h"
#include "qobject/qjson.h"
#include "qapi/error.h"
#include "qapi/qapi-commands-block.h"
#include "system/runstate.h"
#include "system/system.h"
#include "ui/console.h"
#include "ui/surface.h"
#include "hw/xbox/smbus.h"
#include "hw/xbox/nv2a/nv2a.h"
#include "ui/xemu-input.h"
#include "ui/xemu-notifications.h"
#include "ui/xemu-net.h"
#include "ui/xemu-settings.h"
#include "SDL3/SDL.h"

#include <mach/mach_time.h>

#include "XenithXboxCore.h"
#include "core_image.h"

#define EXPORT __attribute__((visibility("default")))
#define FRAME_NS 16666667LL

struct config g_config;

/* In files stage.py changed. */
void xenith_nv2a_shutdown(void);
void xenith_nv2a_pause(bool paused);
void xenith_apu_shutdown(void);
void xenith_vcpu_shutdown(void);
void xenith_rcu_shutdown(void);
void xenith_jit_set_region(void *run, void *write, size_t size);
void xenith_presenter_place(int mode, int x, int y, int width, int height);
void xenith_presenter_rates(float *shown, float *made);
void xenith_vk_give_back(void);

/*
 * The state has to outlive xenith_image_reset, which puts back all other data of the image.
 */
#define KEEP __attribute__((section("__DATA,__xenith_keep")))
KEEP static int core_state = 0;
KEEP static int core_phase = 0; /* of this session, below */
KEEP static bool stop_asked = false;

enum { PHASE_NONE, PHASE_STARTING, PHASE_UP, PHASE_ENDING };

static QemuThread main_thread, frame_thread, vblank_thread;
static DisplayChangeListener listener;
static QemuConsole *console;
static bool loops_end;
static void *metal_layer;
static char *cache_folder;
static void (*rumble_callback)(int, uint16_t, uint16_t);

static void set_state(int state)
{
    qatomic_set_mb(&core_state, state);
}

void xenith_core_failed(void)
{
    set_state(XBOX_CORE_FAILED);
}

/* ---- What xemu's hardware asks its frontend ------------------------------------------------------------------- */

const char *xemu_settings_get_base_path(void)
{
    return cache_folder;
}

const char *xemu_settings_get_default_eeprom_path(void)
{
    return g_config.sys.files.eeprom_path;
}

void xemu_queue_notification(const char *msg)
{
    fprintf(stderr, "%s\n", msg);
}

/* xemu shows these and waits at its settings; without a file there is no game. */
void xemu_queue_error_message(const char *msg)
{
    xenith_image_fail(msg);
}

void xemu_net_enable(void)
{
}

void xemu_net_disable(void)
{
}

bool xemu_ios_vulkan_presenter_enabled(void);
bool xemu_ios_vulkan_presenter_enabled(void)
{
    return true;
}

void *xemu_ios_get_metal_layer(void);
void *xemu_ios_get_metal_layer(void)
{
    return metal_layer;
}

int SDL_GetNumLogicalCPUCores(void)
{
    return MAX(1, (int)sysconf(_SC_NPROCESSORS_ONLN));
}

uint64_t SDL_GetTicks(void)
{
    return qemu_clock_get_ms(QEMU_CLOCK_REALTIME);
}

/* ---- Sound: one writer (the APU's thread), one reader (the part's audio unit) ---------------------------------- */

#define RING_FRAMES 8192 /* 170 ms, a power of two; the APU stops filling long before */

static int16_t ring[RING_FRAMES][2];
static uint32_t ring_written, ring_read;

struct SDL_AudioStream {
    int unused;
};
static SDL_AudioStream the_stream;

SDL_AudioStream *xenith_sound_open(void)
{
    return &the_stream;
}

int SDL_GetAudioStreamQueued(SDL_AudioStream *stream)
{
    return (qatomic_read(&ring_written) - qatomic_read(&ring_read)) * 4;
}

bool SDL_PutAudioStreamData(SDL_AudioStream *stream, const void *data, int size)
{
    const int16_t (*from)[2] = data;
    uint32_t at = qatomic_read(&ring_written);
    uint32_t room = RING_FRAMES - (at - qatomic_load_acquire(&ring_read));
    uint32_t frames = MIN((uint32_t)size / 4, room);

    for (uint32_t i = 0; i < frames; i++) {
        ring[(at + i) % RING_FRAMES][0] = from[i][0];
        ring[(at + i) % RING_FRAMES][1] = from[i][1];
    }
    qatomic_store_release(&ring_written, at + frames);
    return true;
}

EXPORT void XboxCoreSound(int16_t *samples, int frames)
{
    uint32_t at = qatomic_read(&ring_read);
    uint32_t there = 0;

    if (qatomic_read(&core_state) == XBOX_CORE_RUNNING) {
        there = qatomic_load_acquire(&ring_written) - at;
    }
    there = MIN(there, (uint32_t)frames);
    for (uint32_t i = 0; i < there; i++) {
        samples[i * 2] = ring[(at + i) % RING_FRAMES][0];
        samples[i * 2 + 1] = ring[(at + i) % RING_FRAMES][1];
    }
    memset(samples + there * 2, 0, (frames - there) * 4);
    qatomic_store_release(&ring_read, at + there);
}

/* ---- Controllers ----------------------------------------------------------------------------------------------- */

static ControllerState controllers[4];
static bool plugged[4]; /* the main loop's */
/* What the part said last. Written a field at a time: a torn read is a stick's position 4 ms early. */
static struct {
    bool there;
    XboxPad pad;
} pads[4];
static bool pads_changed;

ControllerState *xemu_input_get_bound(int index)
{
    return &controllers[index & 3];
}

int xemu_input_get_test_mode(void)
{
    return 0;
}

void xemu_input_update_controller(ControllerState *state)
{
    const XboxPad *pad = &pads[state - controllers].pad;

    state->buttons = pad->buttons;
    state->axis[CONTROLLER_AXIS_LTRIG] = pad->left_trigger * 32767 / 255;
    state->axis[CONTROLLER_AXIS_RTRIG] = pad->right_trigger * 32767 / 255;
    state->axis[CONTROLLER_AXIS_LSTICK_X] = pad->left_x;
    state->axis[CONTROLLER_AXIS_LSTICK_Y] = pad->left_y;
    state->axis[CONTROLLER_AXIS_RSTICK_X] = pad->right_x;
    state->axis[CONTROLLER_AXIS_RSTICK_Y] = pad->right_y;
}

void xemu_input_update_rumble(ControllerState *state)
{
    if (rumble_callback) {
        rumble_callback((int)(state - controllers), state->rumble_r, state->rumble_l);
    }
}

static DeviceState *add_device(QDict *settings)
{
    QemuOpts *opts = qemu_opts_from_qdict(qemu_find_opts("device"), settings, &error_abort);
    DeviceState *device = qdev_device_add(opts, &error_abort);

    qobject_unref(settings);
    return device;
}

/* The console's ports are 3, 4, 1 and 2 of its hub; a controller is a hub with the pad at its first port. */
static void plug(int index)
{
    static const int port_map[4] = { 3, 4, 1, 2 };
    static int counter;
    g_autofree char *hub_port = g_strdup_printf("1.%d", port_map[index]);
    g_autofree char *pad_port = g_strdup_printf("1.%d.1", port_map[index]);
    g_autofree char *id = g_strdup_printf("gamepad_%d", counter++);
    QDict *hub = qdict_new();
    QDict *pad = qdict_new();
    DeviceState *hub_device;

    qdict_put_str(hub, "driver", "usb-hub");
    qdict_put_str(hub, "port", hub_port);
    qdict_put_int(hub, "ports", 3);
    hub_device = add_device(hub);
    qdict_put_str(pad, "driver", DRIVER_S);
    qdict_put_str(pad, "id", id);
    qdict_put_int(pad, "index", index);
    qdict_put_str(pad, "port", pad_port);
    object_unref(OBJECT(add_device(pad)));
    object_unref(OBJECT(hub_device));
    controllers[index].bound = index;
    controllers[index].device = hub_device;
    plugged[index] = true;
}

static void update_plugs(void *opaque)
{
    if (qatomic_read(&core_phase) != PHASE_UP) {
        return;
    }
    for (int i = 0; i < 4; i++) {
        bool there = qatomic_read(&pads[i].there);

        if (there && !plugged[i]) {
            plug(i);
        } else if (!there && plugged[i]) {
            qdev_unplug(controllers[i].device, &error_abort);
            controllers[i].device = NULL;
            plugged[i] = false;
        }
    }
}

EXPORT void XboxCorePad(int port, const XboxPad *pad)
{
    if (port < 0 || port > 3 || qatomic_read(&core_state) != XBOX_CORE_RUNNING) {
        return;
    }
    if (pad) {
        pads[port].pad = *pad;
    } else {
        memset(&pads[port].pad, 0, sizeof(pads[port].pad));
    }
    if (qatomic_read(&pads[port].there) != (pad != NULL)) {
        qatomic_set(&pads[port].there, pad != NULL);
        qatomic_set(&pads_changed, true); /* the picture thread looks */
    }
}

/* ---- Display ------------------------------------------------------------------------------------------------------ */

/* What the console's software draws by itself; both with the BQL. */
static DisplaySurface *plain_surface;
static bool plain_changed, plain_shown;
static void (*plain_callback)(const void *, int, int, int);

static void gfx_switch(DisplayChangeListener *dcl, struct DisplaySurface *surface)
{
    plain_surface = surface;
    plain_changed = true;
}

static void gfx_update(DisplayChangeListener *dcl, int x, int y, int w, int h)
{
    plain_changed = true;
}

static void show_plain(bool chip)
{
    if (!plain_callback) {
        return;
    }
    if (chip || nv2a_get_screen_off()) {
        if (plain_shown) {
            plain_callback(NULL, 0, 0, 0);
            plain_shown = false;
        }
        return;
    }
    bql_lock();
    if (plain_surface && (plain_changed || !plain_shown) && surface_bits_per_pixel(plain_surface) == 32) {
        plain_callback(surface_data(plain_surface), surface_width(plain_surface), surface_height(plain_surface),
                       surface_stride(plain_surface));
        plain_shown = true;
    }
    plain_changed = false;
    bql_unlock();
}

static bool check_format(DisplayChangeListener *dcl, pixman_format_code_t format)
{
    return true;
}

static const DisplayChangeListenerOps listener_ops = {
    .dpy_name = "xenith",
    .dpy_gfx_switch = gfx_switch,
    .dpy_gfx_update = gfx_update,
    .dpy_gfx_check_format = check_format,
};

static void sleep_until(int64_t when)
{
    int64_t now = qemu_clock_get_ns(QEMU_CLOCK_REALTIME);

    if (when > now) {
        struct timespec t = { (when - now) / NANOSECONDS_PER_SECOND, (when - now) % NANOSECONDS_PER_SECOND };
        nanosleep(&t, NULL);
    }
}

/* The next of evenly spaced points in time; after a delay of more than one, they start anew. */
static int64_t next_point(int64_t last)
{
    int64_t now = qemu_clock_get_ns(QEMU_CLOCK_REALTIME);

    return now > last + 2 * FRAME_NS ? now + FRAME_NS : last + FRAME_NS;
}

static void *vblank_loop(void *opaque)
{
    int64_t at = qemu_clock_get_ns(QEMU_CLOCK_REALTIME);

    while (!qatomic_read(&loops_end)) {
        at = next_point(at);
        sleep_until(at);
        if (!qatomic_read(&loops_end)) {
            bql_lock();
            graphic_hw_update(console);
            bql_unlock();
        }
    }
    return NULL;
}

static bool paused_asked, paused_done;
static int scale_asked;

static void apply_pause(void *opaque)
{
    if (qatomic_read(&paused_asked)) {
        if (runstate_is_running()) {
            vm_stop(RUN_STATE_PAUSED);
        }
    } else if (!runstate_is_running() && !runstate_check(RUN_STATE_SHUTDOWN)) {
        vm_start();
    }
}

static void on_main_loop(QEMUBHFunc *function, void *opaque)
{
    aio_bh_schedule_oneshot(qemu_get_aio_context(), function, opaque);
}

/* Shows the pictures, as xemu's window does; the drawing itself is on the NV2A's own thread. */
static void *frame_loop(void *opaque)
{
    int64_t at = qemu_clock_get_ns(QEMU_CLOCK_REALTIME);

    while (!qatomic_read(&loops_end)) {
        if (qatomic_xchg(&pads_changed, false)) {
            on_main_loop(update_plugs, NULL);
        }
        if (qatomic_read(&paused_asked)) {
            if (!qatomic_read(&paused_done)) {
                /* Nothing may be drawn in the background: iOS ends the app's use of the GPU for it. */
                xenith_nv2a_pause(true);
                qatomic_set_mb(&paused_done, true);
            }
            g_usleep(8000);
            continue;
        }
        if (qatomic_read(&paused_done)) {
            xenith_nv2a_pause(false);
            qatomic_set_mb(&paused_done, false);
        }
        int scale = qatomic_xchg(&scale_asked, 0);
        if (scale && scale != g_config.display.quality.surface_scale) {
            bql_lock();
            g_config.display.quality.surface_scale = scale;
            nv2a_set_surface_scale_factor(scale);
            bql_unlock();
        }
        bool chip = nv2a_get_framebuffer_surface() != 0;
        nv2a_release_framebuffer_surface();
        show_plain(chip);
        at = next_point(at);
        sleep_until(at);
    }
    return NULL;
}

static void display_early(DisplayOptions *options)
{
    display_opengl = 0;
}

static void display_start(DisplayState *state, DisplayOptions *options)
{
    console = qemu_console_lookup_by_index(0);
    assert(console != NULL);
    listener.ops = &listener_ops;
    listener.con = console;
    register_displaychangelistener(&listener);
}

static QemuDisplay the_display = {
    .type = DISPLAY_TYPE_XEMU,
    .early_init = display_early,
    .init = display_start,
};

static void register_display(void)
{
    qemu_display_register(&the_display);
}
type_init(register_display);

/* ---- A session ------------------------------------------------------------------------------------------------------ */

static void ask_stop(void)
{
    qemu_system_shutdown_request(SHUTDOWN_CAUSE_HOST_UI);
}

static void *run_console(void *opaque)
{
    static const char *arguments[] = {
        "xemu", "-accel", NULL, "-nodefaults", "-no-user-config", "-monitor", "none", "-serial", "none", "-audio", "none", NULL,
    };
    size_t code_size = (size_t)(uintptr_t)opaque;
    int status;

    rcu_register_thread();
    arguments[2] = g_strdup_printf("tcg,thread=single,tb-size=%zu", code_size >> 20);
    /* vl.c changes the list it gets. */
    char **list = g_strdupv((char **)arguments);
    qemu_init(g_strv_length(list), list);

    qatomic_set_mb(&core_phase, PHASE_UP);
    qatomic_set(&pads_changed, true);
    if (qatomic_read(&stop_asked)) {
        ask_stop();
    }
    qemu_thread_create(&vblank_thread, "xbox.vblank", vblank_loop, NULL, QEMU_THREAD_JOINABLE);
    qemu_thread_create(&frame_thread, "xbox.picture", frame_loop, NULL, QEMU_THREAD_JOINABLE);

    status = qemu_main_loop();
    qatomic_set_mb(&core_phase, PHASE_ENDING);
    fprintf(stderr, "The console was switched off (%d)\n", status);

    /* What QEMU leaves to the end of the process follows here, too: its devices' threads, the CPU's and RCU's. */
    qatomic_set_mb(&loops_end, true);
    bql_unlock();
    qemu_mutex_unlock_main_loop();
    qemu_thread_join(&frame_thread);
    qemu_thread_join(&vblank_thread);
    xenith_nv2a_pause(false);
    qemu_mutex_lock_main_loop();
    bql_lock();
    qemu_cleanup(status);
    xenith_vcpu_shutdown();
    xenith_apu_shutdown();
    xenith_nv2a_shutdown();
    /* The disk's helper threads would stay ten seconds longer for more work, and the way back to the library with them. */
    AioContext *context = qemu_get_aio_context();
    thread_pool_free_aio(g_steal_pointer(&context->thread_pool));
    bql_unlock();
    qemu_mutex_unlock_main_loop();
    xenith_image_run_atexit();
    rcu_unregister_thread();
    xenith_rcu_shutdown();
    fprintf(stderr, "The console's parts have ended\n");
    set_state(XBOX_CORE_ENDED);
    return NULL;
}

EXPORT int XboxCoreState(void)
{
    return qatomic_read(&core_state);
}

EXPORT const char *XboxCoreError(void)
{
    return xenith_image_error();
}

/* A whole disc's image: only the part with the game, as xemu knows no other. */
static const char *disc_name(const char *path, uint64_t offset)
{
    if (!path || !path[0] || !offset) {
        return strdup(path ? path : "");
    }
    g_autoptr(QDict) file = qdict_new();
    QDict *disc = qdict_new();
    qdict_put_str(file, "driver", "file");
    qdict_put_str(file, "filename", path);
    qdict_put_str(disc, "driver", "raw");
    qdict_put_int(disc, "offset", (int64_t)offset);
    qdict_put(disc, "file", qobject_ref(file));
    g_autoptr(GString) text = qobject_to_json(QOBJECT(disc));
    qobject_unref(disc);
    return g_strdup_printf("json:%s", text->str);
}

static const char *copy_of(const char *text)
{
    return strdup(text ? text : "");
}

EXPORT int XboxCoreStart(const XboxCoreOptions *o)
{
    static const char *const settings[][2] = {
        { "XEMU_IOS_PRESENTER_FLIP_X", "0" },
        { "XEMU_IOS_PRESENTER_FLIP_Y", "1" },
        { "XEMU_IOS_PRESENTER_LANDSCAPE_SCALE", "1" },
        { "XEMU_IOS_PRESENTER_PORTRAIT_SCALE", "1" },
        { "XEMU_IOS_DISABLE_SHADER_DEPTH", "1" },
        { "XEMU_IOS_HOST_DEPTH_INTERPOLATION", "0" },
        { "XEMU_IOS_HOST_DEPTH_INTERPOLATION_MODE", "perspective" },
        { "XEMU_IOS_STRICT_SURFACE_TEXTURE_FORMATS", "0" },
        { "XEMU_IOS_TCG_WATCHDOG", "off" },
        { "XEMU_IOS_DISPLAY_PERF_STATS", "1" },
    };
    XenithImageStart image = { o->code_run, o->code_write, o->code_size, o->log };
    size_t code_size = o->code_size;

    if (qatomic_read(&core_state) != XBOX_CORE_IDLE) {
        return -1;
    }
    xenith_image_begin(&image);
    qatomic_set(&stop_asked, false);
    for (int i = 0; i < ARRAY_SIZE(settings); i++) {
        xenith_image_setenv(settings[i][0], settings[i][1]);
    }
    xenith_image_setenv("XEMU_IOS_MOLTENVK_PATH", o->moltenvk);
    cache_folder = g_strdup_printf("%s/", o->cache_folder);
    g_autofree char *pipelines = g_strdup_printf("%s/pipelines.bin", o->cache_folder);
    xenith_image_setenv("XEMU_IOS_VK_PIPELINE_CACHE_PATH", pipelines);

    g_config = (struct config){
        .general.skip_boot_anim = o->skip_animation,
        .display.renderer = CONFIG_DISPLAY_RENDERER_VULKAN,
        .display.vulkan.preferred_physical_device = copy_of(""),
        .display.quality.surface_scale = MAX(1, MIN(4, o->scale)),
        .audio.hrtf = o->hrtf,
        .audio.volume_limit = 1,
        /* xemu takes one per core. Two leave the fast cores to the CPU and the GPU's thread. */
        .audio.vp.num_workers = 2,
        .sys.mem_limit = o->memory_mb >= 128 ? CONFIG_SYS_MEM_LIMIT_128 : CONFIG_SYS_MEM_LIMIT_64,
        .sys.avpack = CONFIG_SYS_AVPACK_HDTV,
        .sys.files.bootrom_path = copy_of(o->boot_rom),
        .sys.files.flashrom_path = copy_of(o->flash),
        .sys.files.eeprom_path = copy_of(o->eeprom),
        .sys.files.hdd_path = copy_of(o->hard_disk),
        .sys.files.dvd_path = disc_name(o->disc, o->disc_offset),
        .perf.hard_fpu = true,
        .perf.cache_shaders = true,
    };
    metal_layer = o->metal_layer;
    rumble_callback = o->rumble;
    plain_callback = o->plain;
    xenith_jit_set_region(o->code_run, o->code_write, code_size);
    qatomic_set(&core_phase, PHASE_STARTING);
    set_state(XBOX_CORE_RUNNING);
    qemu_thread_create(&main_thread, "xbox.main", run_console, (void *)(uintptr_t)code_size, QEMU_THREAD_DETACHED);
    return 0;
}

EXPORT void XboxCoreStop(void)
{
    if (qatomic_read(&core_state) != XBOX_CORE_RUNNING) {
        return;
    }
    qatomic_set_mb(&stop_asked, true);
    if (qatomic_read(&core_phase) == PHASE_UP) {
        ask_stop();
    }
}

EXPORT void XboxCoreGiveUp(const char *why)
{
    if (qatomic_read(&core_state) == XBOX_CORE_RUNNING) {
        xenith_image_give_up(why);
    }
}

static void *give_back(void *opaque)
{
    xenith_vk_give_back();
    return NULL;
}

EXPORT int XboxCoreFinish(void)
{
    int state = qatomic_read(&core_state);

    if (state != XBOX_CORE_ENDED && state != XBOX_CORE_FAILED) {
        return state;
    }
    bool settled = xenith_image_settle(state == XBOX_CORE_ENDED ? 3000 : 200, true);
    if (settled && state == XBOX_CORE_FAILED) {
        QemuThread giver;
        xenith_image_all_rest();
        qemu_thread_create(&giver, "xbox.giver", give_back, NULL, QEMU_THREAD_DETACHED);
        settled = xenith_image_settle(2000, true);
    }
    if (!settled) {
        set_state(XBOX_CORE_STUCK);
        return XBOX_CORE_STUCK;
    }
    xenith_image_reset();
    qatomic_set(&core_phase, PHASE_NONE);
    set_state(XBOX_CORE_IDLE);
    return XBOX_CORE_IDLE;
}

EXPORT void XboxCorePause(int paused)
{
    if (qatomic_read(&core_state) != XBOX_CORE_RUNNING || qatomic_read(&core_phase) != PHASE_UP) {
        return;
    }
    qatomic_set_mb(&paused_asked, paused != 0);
    on_main_loop(apply_pause, NULL);
    for (int i = 0; paused && i < 200 && !qatomic_read(&paused_done) &&
                    qatomic_read(&core_state) == XBOX_CORE_RUNNING; i++) {
        g_usleep(5000);
    }
}

EXPORT void XboxCorePicture(int mode, int x, int y, int width, int height)
{
    xenith_presenter_place(mode, x, y, width, height);
}

EXPORT void XboxCoreScale(int scale)
{
    if (qatomic_read(&core_state) == XBOX_CORE_RUNNING) {
        qatomic_set(&scale_asked, MAX(1, MIN(4, scale)));
    }
}

EXPORT void XboxCoreRate(float *shown, float *made)
{
    *shown = *made = 0;
    if (qatomic_read(&core_state) == XBOX_CORE_RUNNING) {
        xenith_presenter_rates(shown, made);
    }
}

static void change_disc(void *opaque)
{
    char *path = opaque;
    Error *error = NULL;

    /* The console has to see the tray open, or its software does not read the new disc. */
    xbox_smc_eject_button();
    if (path[0]) {
        qmp_blockdev_change_medium("ide0-cd1", NULL, path, "raw", false, false, false, 0, &error);
    } else {
        qmp_eject("ide0-cd1", NULL, true, false, &error);
    }
    if (error) {
        error_report_err(error);
    }
    xbox_smc_update_tray_state();
    g_free(path);
}

EXPORT void XboxCoreDisc(const char *path, uint64_t offset)
{
    if (qatomic_read(&core_state) == XBOX_CORE_RUNNING && qatomic_read(&core_phase) == PHASE_UP) {
        on_main_loop(change_disc, (void *)disc_name(path, offset));
    }
}

typedef struct {
    char *name;
    bool load;
    void (*done)(void *, const char *);
    void *context;
} StateJob;

static void run_state_job(void *opaque)
{
    StateJob *job = opaque;
    Error *error = NULL;
    bool running = runstate_is_running();

    if (job->load) {
        /* A state that is not there changes nothing. One that breaks off leaves half a console: nothing can go on. */
        if (bdrv_all_has_snapshot(job->name, false, NULL, &error) != 1) {
            if (!error) {
                error_setg(&error, "there is no such state");
            }
        } else {
            vm_stop(RUN_STATE_RESTORE_VM);
            if (!load_snapshot(job->name, NULL, false, NULL, &error)) {
                xenith_image_give_up("a state could not be loaded");
            } else if (running) {
                vm_start();
            }
        }
    } else {
        save_snapshot(job->name, true, NULL, false, NULL, &error);
    }
    job->done(job->context, error ? error_get_pretty(error) : NULL);
    error_free(error);
    g_free(job->name);
    g_free(job);
}

static void state_job(const char *name, bool load, void (*done)(void *, const char *), void *context)
{
    StateJob *job;

    if (qatomic_read(&core_state) != XBOX_CORE_RUNNING || qatomic_read(&core_phase) != PHASE_UP) {
        done(context, "the console does not run");
        return;
    }
    job = g_new0(StateJob, 1);
    *job = (StateJob){ g_strdup(name), load, done, context };
    on_main_loop(run_state_job, job);
}

EXPORT void XboxCoreSaveState(const char *name, void (*done)(void *context, const char *error), void *context)
{
    state_job(name, false, done, context);
}

EXPORT void XboxCoreLoadState(const char *name, void (*done)(void *context, const char *error), void *context)
{
    state_job(name, true, done, context);
}
