#ifndef RC_MD5_H
#define RC_MD5_H

/* Changed for Xenith: rcheevos's own md5.h and md5.c are left out, the system has the same. */
#include <CommonCrypto/CommonDigest.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#define md5_state_t CC_MD5_CTX
#define md5_byte_t unsigned char
#define md5_init(state) CC_MD5_Init(state)
#define md5_append(state, buffer, size) CC_MD5_Update(state, buffer, (CC_LONG)(size))
#define md5_finish(state, hash) CC_MD5_Final(hash, state)

#endif
