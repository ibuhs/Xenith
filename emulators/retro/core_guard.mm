#include "core_guard.h"

#include <dlfcn.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <unistd.h>

#include <cstring>

#include "retro.h"

namespace xr {

thread_local jmp_buf* t_core_out = nullptr;

namespace {

[[noreturn]] void GaveUp(const char* how) {
  Trace([NSString stringWithFormat:@"the core called %s", how]);
  if (t_core_out) {
    longjmp(*t_core_out, 1);
  }
  // A thread of the core's own: it stops here, and the game's thread ends the game when it is back from the core.
  if (g_run) {
    g_run->broken = true;
    g_run->quit = true;
  }
  dispatch_async(dispatch_get_main_queue(), ^{ WatchEnd(); });
  for (;;) {
    pause();
  }
}

[[noreturn]] void CoreExit(int) { GaveUp("exit"); }
[[noreturn]] void CoreAbort() { GaveUp("abort"); }
[[noreturn]] void CoreAssert(const char* function, const char* file, int line, const char* what) {
  Trace([NSString stringWithFormat:@"%s, line %d, %s: %s", file ?: "?", line, function ?: "?", what ?: "?"]);
  GaveUp("assert");
}

void* Ours(const char* name) {
  if (!strcmp(name, "_exit") || !strcmp(name, "__exit") || !strcmp(name, "__Exit") || !strcmp(name, "_quick_exit")) {
    return reinterpret_cast<void*>(CoreExit);
  }
  return !strcmp(name, "_abort") ? reinterpret_cast<void*>(CoreAbort) : !strcmp(name, "___assert_rtn") ? reinterpret_cast<void*>(CoreAssert) : nullptr;
}

bool Put(void** place, void* value, bool constant) {
  const vm_address_t page = vm_address_t(place) & ~vm_address_t(vm_page_size - 1);
  if (vm_protect(mach_task_self(), page, vm_page_size, false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) {
    return false;
  }
  *place = value;
  if (constant) {  // else the core's own variables may be on the same page
    vm_protect(mach_task_self(), page, vm_page_size, false, VM_PROT_READ);
  }
  return true;
}

}  // namespace

void GuardCore(const void* function) {
  Dl_info info{};
  if (!dladdr(function, &info)) {
    return;
  }
  const auto* header = static_cast<const mach_header_64*>(info.dli_fbase);
  const symtab_command* symbols = nullptr;
  const dysymtab_command* indirect = nullptr;
  uintptr_t text = 0, link = 0;
  const auto each = [&](auto&& take) {
    const auto* at = reinterpret_cast<const uint8_t*>(header + 1);
    for (uint32_t i = 0; i < header->ncmds; ++i) {
      const auto* command = reinterpret_cast<const load_command*>(at);
      take(command);
      at += command->cmdsize;
    }
  };
  each([&](const load_command* command) {
    if (command->cmd == LC_SYMTAB) {
      symbols = reinterpret_cast<const symtab_command*>(command);
    } else if (command->cmd == LC_DYSYMTAB) {
      indirect = reinterpret_cast<const dysymtab_command*>(command);
    } else if (command->cmd == LC_SEGMENT_64) {
      const auto* segment = reinterpret_cast<const segment_command_64*>(command);
      if (!strcmp(segment->segname, SEG_TEXT)) {
        text = segment->vmaddr;
      } else if (!strcmp(segment->segname, SEG_LINKEDIT)) {
        link = segment->vmaddr - segment->fileoff;
      }
    }
  });
  if (!symbols || !indirect || !link) {
    return;
  }
  const uintptr_t slide = reinterpret_cast<uintptr_t>(header) - text;
  const auto* list = reinterpret_cast<const nlist_64*>(slide + link + symbols->symoff);
  const auto* names = reinterpret_cast<const char*>(slide + link + symbols->stroff);
  const auto* numbers = reinterpret_cast<const uint32_t*>(slide + link + indirect->indirectsymoff);
  int found = 0, put = 0;
  each([&](const load_command* command) {
    if (command->cmd != LC_SEGMENT_64) {
      return;
    }
    const auto* segment = reinterpret_cast<const segment_command_64*>(command);
    const auto* section = reinterpret_cast<const section_64*>(segment + 1);
    for (uint32_t s = 0; s < segment->nsects; ++s, ++section) {
      const uint32_t type = section->flags & SECTION_TYPE;
      if (type != S_NON_LAZY_SYMBOL_POINTERS && type != S_LAZY_SYMBOL_POINTERS) {
        continue;
      }
      auto* places = reinterpret_cast<void**>(slide + section->addr);
      for (uint64_t i = 0; i < section->size / sizeof(void*); ++i) {
        const uint32_t number = numbers[section->reserved1 + i];
        if (number & (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS) || number >= symbols->nsyms) {
          continue;
        }
        if (void* ours = Ours(names + list[number].n_un.n_strx)) {
          ++found;
          put += Put(places + i, ours, segment->flags & SG_READ_ONLY);
        }
      }
    }
  });
  if (found != put) {
    Trace([NSString stringWithFormat:@"%d of %d ways out of a core could not be closed", found - put, found]);
  }
}

}  // namespace xr
