/*
 * QEMU's coroutines on stacks of their own, switched by a few instructions.
 *
 * iOS has no ucontext, and the other portable way (sigaltstack) sends the process SIGUSR2 to get onto a new stack:
 * a signal of the whole app, which a debugger may catch as well. AArch64 only.
 *
 * Copyright 2026 the Xenith project. GPL-2.0-or-later, like xemu.
 */
#include "qemu/osdep.h"
#include "qemu/coroutine_int.h"
#include "qemu/coroutine-tls.h"

#ifndef __aarch64__
#error "written for arm64"
#endif

typedef struct {
    Coroutine base;
    void *stack;
    size_t stack_size;
    void *sp;
} CoroutineXenith;

QEMU_DEFINE_STATIC_CO_TLS(Coroutine *, current);
QEMU_DEFINE_STATIC_CO_TLS(CoroutineXenith, leader);

/* Saves what a call must keep, leaves the stack in *from, goes on at to; returns action there. */
extern uint64_t xenith_coroutine_switch(void **from, void *to, uint64_t action);
extern void xenith_coroutine_begin(void);
__asm__(
    ".text\n"
    ".p2align 2\n"
    ".private_extern _xenith_coroutine_switch\n"
    "_xenith_coroutine_switch:\n"
    "  sub sp, sp, #176\n"
    "  stp x19, x20, [sp, #0]\n"
    "  stp x21, x22, [sp, #16]\n"
    "  stp x23, x24, [sp, #32]\n"
    "  stp x25, x26, [sp, #48]\n"
    "  stp x27, x28, [sp, #64]\n"
    "  stp x29, x30, [sp, #80]\n"
    "  stp d8, d9, [sp, #96]\n"
    "  stp d10, d11, [sp, #112]\n"
    "  stp d12, d13, [sp, #128]\n"
    "  stp d14, d15, [sp, #144]\n"
    "  mov x9, sp\n"
    "  str x9, [x0]\n"
    "  mov sp, x1\n"
    "  mov x0, x2\n"
    "  ldp x19, x20, [sp, #0]\n"
    "  ldp x21, x22, [sp, #16]\n"
    "  ldp x23, x24, [sp, #32]\n"
    "  ldp x25, x26, [sp, #48]\n"
    "  ldp x27, x28, [sp, #64]\n"
    "  ldp x29, x30, [sp, #80]\n"
    "  ldp d8, d9, [sp, #96]\n"
    "  ldp d10, d11, [sp, #112]\n"
    "  ldp d12, d13, [sp, #128]\n"
    "  ldp d14, d15, [sp, #144]\n"
    "  add sp, sp, #176\n"
    "  ret\n"
    ".private_extern _xenith_coroutine_begin\n"
    "_xenith_coroutine_begin:\n"
    "  mov x0, x19\n"
    "  mov x29, xzr\n"
    "  mov x30, xzr\n"
    "  b _xenith_coroutine_main\n");

__attribute__((used, noreturn, visibility("hidden"))) void xenith_coroutine_main(CoroutineXenith *self);
void xenith_coroutine_main(CoroutineXenith *self)
{
    Coroutine *co = &self->base;

    while (true) {
        co->entry(co->entry_arg);
        qemu_coroutine_switch(co, co->caller, COROUTINE_TERMINATE);
    }
}

Coroutine *qemu_coroutine_new(void)
{
    CoroutineXenith *co = g_malloc0(sizeof(*co));
    uint64_t *frame;

    co->stack_size = COROUTINE_STACK_SIZE;
    co->stack = qemu_alloc_stack(&co->stack_size);
    /* What the first switch to it loads: x19 the coroutine, x30 where it begins. */
    frame = (uint64_t *)(((uintptr_t)co->stack + co->stack_size - 32) & ~(uintptr_t)15) - 22;
    memset(frame, 0, 176);
    frame[0] = (uintptr_t)co;
    frame[11] = (uintptr_t)xenith_coroutine_begin;
    co->sp = frame;
    return &co->base;
}

void qemu_coroutine_delete(Coroutine *co_)
{
    CoroutineXenith *co = DO_UPCAST(CoroutineXenith, base, co_);

    qemu_free_stack(co->stack, co->stack_size);
    g_free(co);
}

/* Not inlined: the caller may go on in another thread. */
CoroutineAction coroutine_fn __attribute__((noinline))
qemu_coroutine_switch(Coroutine *from_, Coroutine *to_, CoroutineAction action)
{
    CoroutineXenith *from = DO_UPCAST(CoroutineXenith, base, from_);
    CoroutineXenith *to = DO_UPCAST(CoroutineXenith, base, to_);

    set_current(to_);
    return (CoroutineAction)xenith_coroutine_switch(&from->sp, to->sp, action);
}

Coroutine *qemu_coroutine_self(void)
{
    Coroutine *self = get_current();

    if (!self) {
        self = &get_ptr_leader()->base;
        set_current(self);
    }
    return self;
}

bool qemu_in_coroutine(void)
{
    Coroutine *self = get_current();

    return self && self->caller;
}
