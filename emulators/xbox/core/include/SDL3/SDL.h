/*
 * The few names of SDL that xemu's hardware uses, for a core without SDL: Xenith has another SDL already, and the
 * screen, the sound and the controllers are the part's. The sound stream is a ring the part's audio unit reads
 * (core_main.c).
 *
 * Copyright 2026 the Xenith project. GPL-2.0-or-later, like xemu.
 */
#ifndef XENITH_XBOX_SDL_H
#define XENITH_XBOX_SDL_H

#include <stdbool.h>
#include <stdint.h>

typedef struct SDL_AudioStream SDL_AudioStream;

int SDL_GetAudioStreamQueued(SDL_AudioStream *stream);
bool SDL_PutAudioStreamData(SDL_AudioStream *stream, const void *data, int size);
SDL_AudioStream *xenith_sound_open(void);
int SDL_GetNumLogicalCPUCores(void);
uint64_t SDL_GetTicks(void);

#endif
