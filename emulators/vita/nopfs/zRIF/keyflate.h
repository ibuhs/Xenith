#pragma once
#include <stddef.h>
#include <stdint.h>
int inflateKey(const uint8_t *in, size_t in_size, uint8_t *license, size_t out_size);
