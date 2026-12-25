/*
 * xemu's settings without its settings file: see xemu-config.h.
 *
 * Copyright 2026 the Xenith project. GPL-2.0-or-later, like xemu.
 */
#ifndef XEMU_SETTINGS_H
#define XEMU_SETTINGS_H

#include <assert.h>
#include <stdlib.h>
#include <string.h>

#include "xemu-config.h"

#ifdef __cplusplus
extern "C" {
#endif

extern struct config g_config;

/* The folder of the caches, with a slash at its end. */
const char *xemu_settings_get_base_path(void);
const char *xemu_settings_get_default_eeprom_path(void);

static inline void xemu_settings_set_string(const char **str, const char *new_str)
{
    assert(new_str);
    free((char *)*str);
    *str = strdup(new_str);
}

#ifdef __cplusplus
}
#endif

#endif
