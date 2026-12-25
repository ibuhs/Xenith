/* Part of Xenith's changes to ScummVM's libretro backend: Xenith keeps running when a game ends or fails.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

#ifndef LIBRETRO_XENITH_H
#define LIBRETRO_XENITH_H

#include "common/str.h"

/* Fibers in place of libco's: those do not keep d8 to d15, which a call has to keep, and have no guard page. */
struct XenithFiber;
XenithFiber *xenith_fiber_create(size_t stack, void (*entry)(void));
void xenith_fiber_delete(XenithFiber *fiber);
void xenith_fiber_enter(XenithFiber *fiber); /* from the frontend's side */
void xenith_fiber_leave(void);               /* from the fiber's side */
bool xenith_on_fiber(void);

/* error(), a failed assert(), abort() and exit() inside the core all come here: the game's fiber is left for good. */
void retro_abandon_emu_thread(void);
bool xenith_guarded(void (*work)(void));
void xenith_forget_game(void);            /* what an abandoned game left in ScummVM's globals */
void xenith_note_error(const char *text); /* the last error, told to the player if the game ends by it */

/* The target (an entry in scummvm.ini) for the game in a folder; made if there is none. Empty: no such game. */
Common::String xenith_target_for(const Common::String &folder, const Common::String &wanted);

/* Called where the engine may save: does what xenith_scummvm_autosave() asked for. */
void xenith_autosave_if_asked(void);
void xenith_resume_autosave(void);

bool retro_setting_get_resume_autosave(void);
bool retro_started_with_game(void); /* then there is no launcher to go back to */

#endif
