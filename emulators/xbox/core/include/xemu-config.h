/*
 * xemu's settings, as far as the hardware reads them. xemu makes this file from config_spec.yml with a reader and
 * writer for a settings file; here core_main.c fills it in for each game.
 *
 * Copyright 2026 the Xenith project. GPL-2.0-or-later, like xemu.
 */
#ifndef XEMU_CONFIG_H
#define XEMU_CONFIG_H

#include <stdbool.h>

typedef enum {
    CONFIG_DISPLAY_RENDERER_NULL = 0,
    CONFIG_DISPLAY_RENDERER_OPENGL,
    CONFIG_DISPLAY_RENDERER_VULKAN,
    CONFIG_DISPLAY_RENDERER__COUNT,
} CONFIG_DISPLAY_RENDERER;

typedef enum {
    CONFIG_DISPLAY_FILTERING_LINEAR = 0,
    CONFIG_DISPLAY_FILTERING_NEAREST,
    CONFIG_DISPLAY_FILTERING__COUNT,
} CONFIG_DISPLAY_FILTERING;

typedef enum {
    CONFIG_SYS_MEM_LIMIT_64 = 0,
    CONFIG_SYS_MEM_LIMIT_128,
    CONFIG_SYS_MEM_LIMIT__COUNT,
} CONFIG_SYS_MEM_LIMIT;

typedef enum {
    CONFIG_SYS_AVPACK_SCART = 0,
    CONFIG_SYS_AVPACK_HDTV,
    CONFIG_SYS_AVPACK_VGA,
    CONFIG_SYS_AVPACK_RFU,
    CONFIG_SYS_AVPACK_SVIDEO,
    CONFIG_SYS_AVPACK_COMPOSITE,
    CONFIG_SYS_AVPACK_NONE,
    CONFIG_SYS_AVPACK__COUNT,
} CONFIG_SYS_AVPACK;

struct config {
    struct {
        bool show_welcome;
        bool skip_boot_anim;
    } general;
    struct {
        CONFIG_DISPLAY_RENDERER renderer;
        struct {
            bool validation_layers;
            bool debug_shaders;
            bool assert_on_validation_msg;
            const char *preferred_physical_device;
        } vulkan;
        struct {
            int surface_scale;
        } quality;
        CONFIG_DISPLAY_FILTERING filtering;
    } display;
    struct {
        struct {
            int num_workers;
        } vp;
        bool use_dsp;
        bool hrtf;
        float volume_limit;
    } audio;
    struct {
        bool enable;
    } net;
    struct {
        CONFIG_SYS_MEM_LIMIT mem_limit;
        CONFIG_SYS_AVPACK avpack;
        struct {
            const char *bootrom_path;
            const char *flashrom_path;
            const char *eeprom_path;
            const char *hdd_path;
            const char *dvd_path;
        } files;
    } sys;
    struct {
        bool hard_fpu;
        bool cache_shaders;
    } perf;
};

#endif
