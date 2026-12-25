// A core that ends the program ends only its game: its calls of exit, abort and a failed assert come here instead.
#pragma once

#include <csetjmp>

namespace xr {

void GuardCore(const void* function);  // of the core's library, once it is loaded; before anything of it runs
extern thread_local jmp_buf* t_core_out;  // where the thread that calls the core goes on when the core gave up

}  // namespace xr
