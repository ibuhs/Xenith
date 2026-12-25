/*
 * Takes the place of DukeX's own JIT set-up, which asks the debugger for a code region with break instructions. In Xenith
 * the region is given to region.c, mapped twice, so there is nothing to ask and nothing to copy.
 *
 * Copyright 2026 the Xenith project. GPL-2.0-or-later, like xemu.
 */
#include "qemu/osdep.h"
#include "tcg/ios-jit.h"

void xemu_ios_universal_jit_set_enabled(bool enabled)
{
}

void xemu_ios_universal_jit_set_alias_backed(bool enabled)
{
}

/* False: the callers copy code only when it is true, and TCG's own cache flushing does the rest. */
bool xemu_ios_universal_jit_is_enabled(void)
{
    return false;
}

bool xemu_ios_universal_jit_copy_code(void *dst, const void *src, size_t size)
{
    return true;
}
