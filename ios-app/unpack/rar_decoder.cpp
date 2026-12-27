/* Copyright  (C) 2010-2026 The RetroArch team
 *
 * ---------------------------------------------------------------------------------------
 * The following license statement only applies to this file (rrar_archive.c, which this one is made from).
 * ---------------------------------------------------------------------------------------
 *
 * Permission is hereby granted, free of charge,
 * to any person obtaining a copy of this software and associated documentation files (the "Software"),
 * to deal in the Software without restriction, including without limitation the rights to
 * use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software,
 * and to permit persons to whom the Software is furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
 * INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
 * WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
 */

/* The unpacking of RAR 2.9 data here - the block header and code tables,
 * the symbols of the LZ coder with their length and distance tables, how
 * a filter is read, which program it is, and what the standard filters
 * do - follows libarchive's archive_read_support_format_rar.c:
 *
 * Copyright (c) 2003-2007 Tim Kientzle
 * Copyright (c) 2011 Andres Mejia
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR(S) ``AS IS'' AND ANY EXPRESS OR
 * IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES
 * OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
 * IN NO EVENT SHALL THE AUTHOR(S) BE LIABLE FOR ANY DIRECT, INDIRECT,
 * INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT
 * NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
 * DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
 * THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
 * THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 *
 * The unpacking of RAR 5 data - the block header, the code tables, the
 * symbols and how lengths and distances are made up from them, and the
 * four filters - follows libarchive's archive_read_support_format_rar5.c:
 *
 * Copyright (c) 2018 Grzegorz Antoniak (http://antoniak.org)
 * All rights reserved.
 *
 * (under the same two-clause licence as above)
 *
 * Changed for Xenith, 2026-12-26. libretro-common unpacks a member whole into memory. Here it goes through a window again,
 * which is a ring of memory mapped three times in a row, so that a match and a filter's block are always in one piece. The
 * packed bytes come through a function, what is unpacked goes out as soon as no filter is still to change it, and the state
 * stays for the next member of a solid archive. The container is read in unpack_rar.cpp.
 */

#include "rar_decoder.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <algorithm>
#include <vector>

#include <fcntl.h>
#include <mach/mach.h>
#include <sys/mman.h>
#include <fcntl.h>
#include <unistd.h>
#include <zlib.h>

#include "rar_ppmd.h"

namespace xenith::rar {

namespace {

enum { kOk = 0, kData = -1, kMemory = -2, kUnsupported = -3, kStopped = -4, kRead = -5 };

#define MAINCODE_SIZE       299
/* RAR 5's four codes, and the largest any code here has */
#define MAINCODE5_SIZE      306
#define OFFSETCODE5_SIZE    64
#define LOWOFFSETCODE5_SIZE 16
#define LENGTHCODE5_SIZE    44
#define HUFFMAN_TABLE5_SIZE (MAINCODE5_SIZE + OFFSETCODE5_SIZE + LOWOFFSETCODE5_SIZE + LENGTHCODE5_SIZE)
#define MAX_CODE_SIZE       MAINCODE5_SIZE
/* a RAR 5 filter's block may be this long */
#define FILTER5_BLOCK_MAX   0x400000
#define OFFSETCODE_SIZE     60
#define LOWOFFSETCODE_SIZE  17
#define LENGTHCODE_SIZE     28
#define HUFFMAN_TABLE_SIZE  (MAINCODE_SIZE + OFFSETCODE_SIZE + LOWOFFSETCODE_SIZE + LENGTHCODE_SIZE)
#define PRECODE_SIZE        20
#define MAX_CODE_LENGTH     15
#define QUICK_BITS          10

/* The memory a filter has: its block may be no longer. */
#define VM_MEMORY_SIZE      0x40000
#define FILTER_WORK_SIZE    0x3c000
#define FILTER_GLOBAL_MAX   (0x2000 - 0x40)

enum
{
   FILTER_DELTA = 1,
   FILTER_E8,
   FILTER_E8E9,
   FILTER_RGB,
   FILTER_AUDIO,
   /* RAR 5's: told by a number in the data, not by a program */
   FILTER5_DELTA,
   FILTER5_E8,
   FILTER5_E8E9,
   FILTER5_ARM
};

typedef struct rrar_huff
{
   uint16_t count[MAX_CODE_LENGTH + 1];
   uint16_t first[MAX_CODE_LENGTH + 1];   /* first code of each length */
   uint16_t index[MAX_CODE_LENGTH + 1];   /* and where its symbols start */
   uint32_t limit[MAX_CODE_LENGTH + 1];   /* one past the last, as 16 bits from the top */
   uint16_t symbol[MAX_CODE_SIZE];
   uint16_t quick[1 << QUICK_BITS];       /* length << 12 | symbol, 0: longer */
} rrar_huff_t;


static inline uint32_t rd32(const uint8_t *p)
{
   return (uint32_t)p[0] | ((uint32_t)p[1] << 8)
        | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline void wr32(uint8_t *p, uint32_t v)
{
   p[0] = (uint8_t)v;
   p[1] = (uint8_t)(v >> 8);
   p[2] = (uint8_t)(v >> 16);
   p[3] = (uint8_t)(v >> 24);
}


// ---- The packed bytes, a buffer of them at a time ---

constexpr size_t kBack = 16;             // kept before the place being read, for ppmd_range_start
constexpr size_t kInput = 1 << 20;
constexpr size_t kLow = 1024;            // more than a symbol of any kind takes
constexpr size_t kMost = 80 * 1024;      // more than a filter's description and tables take

/* Bits, the first of a byte first. */
typedef struct rrar_bits
{
   const uint8_t *p;
   const uint8_t *end;
   uint64_t       buf;     /* the bits to come, from the top */
   int            bits;    /* how many of them */
   uint32_t       past;    /* bytes made up after the end */
} rrar_bits_t;

static inline void rrar_br_fill(rrar_bits_t *br)
{
   if (br->bits > 32)
      return;
   if (br->end - br->p >= 4)
   {
      uint32_t w;
      memcpy(&w, br->p, 4);
      br->buf  |= (uint64_t)__builtin_bswap32(w) << (32 - br->bits);
      br->p    += 4;
      br->bits += 32;
      return;
   }
   while (br->bits <= 56)
   {
      uint64_t byte = 0;
      if (br->p < br->end)
         byte = *br->p++;
      else
         br->past++;
      br->buf  |= byte << (56 - br->bits);
      br->bits += 8;
   }
}

/* The next @n bits, 1 to 32, without taking them. */
static inline uint32_t rrar_br_peek(rrar_bits_t *br, int n)
{
   rrar_br_fill(br);
   return (uint32_t)(br->buf >> (64 - n));
}

static inline void rrar_br_skip(rrar_bits_t *br, int n)
{
   br->buf  <<= n;
   br->bits  -= n;
}

static inline uint32_t rrar_br_get(rrar_bits_t *br, int n)
{
   uint32_t v = rrar_br_peek(br, n);
   rrar_br_skip(br, n);
   return v;
}

/* More was read than the data had: up to 8 bytes are looked at ahead of
 * where the reading is, so that many past the end mean nothing yet. */
static inline int rrar_br_overrun(const rrar_bits_t *br)
{
   return br->past > 8;
}

/* --------------------------------------------------------------- Huffman */

/* The code RAR means by a list of lengths: codes of a length in the
 * order of their symbols, shorter lengths first. false if the lengths
 * are of no prefix code. */
static int huff_build(rrar_huff_t *h, const uint8_t *lengths, unsigned n)
{
   uint16_t next[MAX_CODE_LENGTH + 1];
   uint32_t code  = 0;
   uint32_t space = 1u << MAX_CODE_LENGTH;
   unsigned i, len, total = 0;

   memset(h->count, 0, sizeof(h->count));
   memset(h->quick, 0, sizeof(h->quick));
   for (i = 0; i < n; i++)
      h->count[lengths[i] & 15]++;
   h->count[0] = 0;

   for (len = 1; len <= MAX_CODE_LENGTH; len++)
   {
      uint32_t need = (uint32_t)h->count[len] << (MAX_CODE_LENGTH - len);
      if (need > space)
         return 0;
      space        -= need;
      h->first[len] = (uint16_t)code;
      h->index[len] = (uint16_t)total;
      next[len]     = (uint16_t)total;
      total        += h->count[len];
      code          = code + h->count[len];
      h->limit[len] = code << (16 - len);
      code        <<= 1;
   }

   for (i = 0; i < n; i++)
   {
      len = lengths[i] & 15;
      if (!len)
         continue;
      h->symbol[next[len]] = (uint16_t)i;
      if (len <= QUICK_BITS)
      {
         uint32_t c    = h->first[len] + (next[len] - h->index[len]);
         uint32_t from = c << (QUICK_BITS - len);
         uint32_t to   = from + (1u << (QUICK_BITS - len));
         for (; from < to; from++)
            h->quick[from] = (uint16_t)((len << 12) | i);
      }
      next[len]++;
   }
   return 1;
}

/* The next symbol, or -1 if the bits are no code of this table. */
static inline int huff_decode(rrar_bits_t *br, const rrar_huff_t *h)
{
   uint32_t v = rrar_br_peek(br, 16);
   uint32_t e = h->quick[v >> (16 - QUICK_BITS)];
   unsigned len;

   if (e)
   {
      rrar_br_skip(br, (int)(e >> 12));
      return (int)(e & 0xfff);
   }
   for (len = QUICK_BITS + 1; len <= MAX_CODE_LENGTH; len++)
   {
      if (v < h->limit[len])
      {
         unsigned i = h->index[len] + ((v >> (16 - len)) - h->first[len]);
         rrar_br_skip(br, (int)len);
         return h->symbol[i];
      }
   }
   return -1;
}


// ---- The window ---

// The same memory three times in a row. Small ones are plain memory; a large dictionary is a file that has no name, which the
// system can write out when memory is short.
class Ring {
 public:
  ~Ring() { Drop(); }

  bool Make(size_t size) {
    const size_t page = vm_page_size;
    size = (size + page - 1) / page * page;
    if (base_ && size <= size_) {
      return true;
    }
    Drop();
    vm_address_t at = 0;
    if (vm_allocate(mach_task_self(), &at, size * 3, VM_FLAGS_ANYWHERE) != KERN_SUCCESS) {
      return false;
    }
    base_ = reinterpret_cast<uint8_t*>(at);
    size_ = size;
    if (size > (80u << 20)) {
      const char* folder = std::getenv("TMPDIR");
      std::string name = std::string(folder ? folder : "/tmp") + "/window.XXXXXX";
      const int file = mkstemp(name.data());
      if (file < 0) {
        Drop();
        return false;
      }
      unlink(name.c_str());
      // All of it now: a write into a hole of a full disk would end the app.
      fstore_t room = {.fst_flags = F_ALLOCATEALL, .fst_posmode = F_PEOFPOSMODE, .fst_offset = 0, .fst_length = off_t(size)};
      bool good = fcntl(file, F_PREALLOCATE, &room) != -1 && ftruncate(file, off_t(size)) == 0;
      for (size_t i = 0; i < 3 && good; ++i) {
        good = mmap(base_ + i * size, size, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_FIXED, file, 0) != MAP_FAILED;
      }
      close(file);
      if (!good) {
        Drop();
      }
      return good;
    }
    for (size_t i = 1; i < 3; ++i) {
      vm_address_t copy = at + i * size;
      vm_prot_t now = 0, most = 0;
      if (vm_remap(mach_task_self(), &copy, size, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE, mach_task_self(), at, FALSE, &now, &most, VM_INHERIT_NONE) != KERN_SUCCESS) {
        Drop();
        return false;
      }
    }
    return true;
  }
  void Drop() {
    if (base_) {
      vm_deallocate(mach_task_self(), reinterpret_cast<vm_address_t>(base_), size_ * 3);
    }
    base_ = nullptr;
    size_ = 0;
  }
  // The byte at a position of the stream; one ring's length is readable and writable on both sides of it.
  uint8_t* At(uint64_t position) const { return base_ + size_ + position % size_; }
  size_t Size() const { return size_; }

 private:
  uint8_t* base_ = nullptr;
  size_t size_ = 0;
};

struct Program {
  uint32_t kind = 0, usage = 0, old_length = 0;
};
struct Filter {
  uint64_t start = 0;  // in the stream
  uint32_t length = 0, kind = 0;
  uint32_t r0 = 0, r1 = 0, r4 = 0;  // the registers the standard filters read
};

constexpr uint64_t kStep = 1 << 20;        // what is decoded between two looks at the filters
constexpr uint64_t kSlack = 8 << 20;       // a filter's block, a step, and what a match writes too much

}  // namespace

struct Decoder::State {
  rrar_bits_t br{};
  Ring ring;
  uint64_t pos = 0;      // in the stream, which a solid archive's members share
  uint64_t begun = 0;    // where the stream began
  uint64_t member = 0;   // where this member began
  uint64_t size = 0;     // where it ends
  uint64_t given = 0;    // how far it was handed out
  uint64_t window = 0;

  rrar_huff_t main_code, offset_code, low_offset_code, length_code;
  uint8_t lengths[HUFFMAN_TABLE5_SIZE] = {};
  uint32_t old_offset[4] = {};
  uint32_t last_offset = 0, last_length = 0, last_low_offset = 0, low_offset_repeats = 0;

  bool tables = false;   // there are some, and they are good for what comes next
  int is_ppmd = 0, ppmd_valid = 0, ppmd_escape = 2;
  rrar_ppmd7_t ppmd;
  rrar_ppmd7_range_t range{};

  std::vector<Program> programs;
  uint32_t last_program = 0;
  std::vector<Filter> filters;
  size_t next_filter = 0;
  std::vector<uint8_t> work, work2;

  std::vector<uint8_t> input;
  bool input_over = false, input_failed = false;
  const Packed* packed = nullptr;
  bool started = false, was5 = false;

  State() {
    rrar_ppmd7_construct(&ppmd);
    input.resize(kBack + kMost + kInput);
  }
  ~State() { rrar_ppmd7_free(&ppmd); }

  // Has at least `most` packed bytes in the buffer from `p` on, unless the member has fewer left.
  void Refill(const uint8_t*& p, const uint8_t*& end, size_t most) {
    if (size_t(end - p) >= most || input_over) {
      return;
    }
    const size_t left = size_t(end - p), back = std::min<size_t>(kBack, size_t(p - input.data()));
    uint8_t* const to = input.data() + kBack;
    memmove(to - back, p - back, back + left);
    size_t have = left;
    while (have < kMost + kInput && !input_over) {
      const size_t got = packed->read(to + have, kMost + kInput - have);
      if (got == size_t(-1)) {
        input_failed = input_over = true;
      } else if (got == 0) {
        input_over = true;
      } else {
        have += got;
      }
    }
    p = to;
    end = to + have;
  }
  void Need(size_t most) { is_ppmd ? Refill(range.p, range.end, most) : Refill(br.p, br.end, most); }

  int PpmdStart();
  void PpmdEnd();
  bool Overrun() const { return is_ppmd ? range.past > 8 : rrar_br_overrun(&br); }
  int Byte() {
    if (!is_ppmd) {
      return int(rrar_br_get(&br, 8));
    }
    Refill(range.p, range.end, kLow);
    return rrar_ppmd7_decode_symbol(&ppmd, &range);
  }
  int Tables29();
  int FilterParse(const uint8_t* bytes, uint32_t length, unsigned flags);
  int FilterRead();
  int FilterApply(const Filter& filter, std::vector<uint8_t>& block);
  int GiveOut();
  int Match(uint64_t offset, uint32_t length);
  int Lz29(uint64_t until);
  int Unpack29();
  int End29();
  int Tables5(rrar_bits_t* bits);
  int Filter5(rrar_bits_t* bits, uint64_t at);
  int Unpack50();
  int Run(const Packed& what);
};

namespace {

using State = Decoder::State;

/* Which of the standard filters a program is: they are told by their
 * length and checksum, and run as what they are known to do. */
uint32_t FilterKind(const std::vector<uint8_t>& code) {
  const uint32_t crc = uint32_t(crc32(0, code.data(), uInt(code.size())));
  switch (code.size()) {
    case 0x1d: return crc == 0x0e06077du ? FILTER_DELTA : 0;
    case 0x35: return crc == 0xad576887u ? FILTER_E8 : 0;
    case 0x39: return crc == 0x3cd7e57eu ? FILTER_E8E9 : 0;
    case 0x95: return crc == 0x1c2c5dc8u ? FILTER_RGB : 0;
    case 0xd8: return crc == 0xbc85e701u ? FILTER_AUDIO : 0;
  }
  return 0;
}

/* A number as the filters' virtual machine writes them. */
uint32_t VmNumber(rrar_bits_t* br) {
  switch (rrar_br_get(br, 2)) {
    case 0: return rrar_br_get(br, 4);
    case 1: {
      const uint32_t value = rrar_br_get(br, 8);
      return value >= 16 ? value : 0xffffff00u | (value << 4) | rrar_br_get(br, 4);
    }
    case 2: return rrar_br_get(br, 16);
  }
  return rrar_br_get(br, 32);
}

/* x86: the 32-bit addresses after CALL (and JMP), which were made
 * absolute for packing, are relative again. */
static void filter_e8(uint8_t *mem, uint32_t length, uint32_t pos, int e9_also)
{
   const uint32_t file_size = 0x1000000;
   uint32_t i;

   if (length <= 4)
      return;
   for (i = 0; i <= length - 5; i++)
   {
      if (mem[i] == 0xe8 || (e9_also && mem[i] == 0xe9))
      {
         uint32_t cur     = pos + i + 1;
         uint32_t address = rd32(mem + i + 1);

         if (address & 0x80000000u)
         {
            /* negative: within the file if no further back than here */
            if (cur >= (0u - address))
               wr32(mem + i + 1, address + file_size);
         }
         else if (address < file_size)
            wr32(mem + i + 1, address - cur);
         i += 4;
      }
   }
}

/* Bytes that were stored as differences from the byte @channels back. */
static void filter_delta(const uint8_t *src, uint8_t *dst, uint32_t length, uint32_t channels)
{
   uint32_t i, idx;

   for (i = 0; i < channels; i++)
   {
      uint8_t last = 0;
      for (idx = i; idx < length; idx += channels)
         last = dst[idx] = (uint8_t)(last - *src++);
   }
}

static inline uint32_t abs_diff(int v)
{
   return (uint32_t)(v < 0 ? -v : v);
}

/* A picture of 3 bytes to a pixel, @stride bytes to a row, stored as
 * what was left after predicting each byte from its neighbours. */
static void filter_rgb(const uint8_t *src, uint8_t *dst, uint32_t length,
      uint32_t stride, uint32_t byte_offset)
{
   uint32_t i, j;

   for (i = 0; i < 3; i++)
   {
      uint8_t byte = 0;
      for (j = i; j < length; j += 3)
      {
         if (j >= stride)
         {
            const uint8_t *prev = dst + j - stride;
            if (j - stride + 3 < length)
            {
               uint32_t d1 = abs_diff((int)prev[3] - prev[0]);
               uint32_t d2 = abs_diff((int)byte - prev[0]);
               uint32_t d3 = abs_diff((int)prev[3] - prev[0] + byte - prev[0]);
               if (d1 > d2 || d1 > d3)
                  byte = d2 <= d3 ? prev[3] : prev[0];
            }
         }
         byte  -= *src++;
         dst[j] = byte;
      }
   }
   for (i = byte_offset; i + 2 < length; i += 3)
   {
      dst[i]     = (uint8_t)(dst[i] + dst[i + 1]);
      dst[i + 2] = (uint8_t)(dst[i + 2] + dst[i + 1]);
   }
}

/* Sound, @channels of it, each byte stored as its difference from a
 * prediction that adapts as it goes. */
static void filter_audio(const uint8_t *src, uint8_t *dst, uint32_t length, uint32_t channels)
{
   uint32_t i, j;

   for (i = 0; i < channels; i++)
   {
      int8_t   weight[5];
      int16_t  delta[4];
      int8_t   last_delta = 0;
      int      error[11];
      uint32_t count = 0;
      uint8_t  last_byte = 0;

      memset(weight, 0, sizeof(weight));
      memset(delta, 0, sizeof(delta));
      memset(error, 0, sizeof(error));

      for (j = i; j < length; j += channels)
      {
         int8_t  d = (int8_t)*src++;
         uint8_t pred, byte;
         int     pred_error;

         delta[2] = delta[1];
         delta[1] = (int16_t)(last_delta - delta[0]);
         delta[0] = last_delta;
         pred     = (uint8_t)(((8 * last_byte + weight[0] * delta[0]
                     + weight[1] * delta[1] + weight[2] * delta[2]) >> 3) & 0xff);
         byte     = (uint8_t)((pred - d) & 0xff);

         pred_error = d * 8;
         error[0]  += (int)abs_diff(pred_error);
         error[1]  += (int)abs_diff(pred_error - delta[0]);
         error[2]  += (int)abs_diff(pred_error + delta[0]);
         error[3]  += (int)abs_diff(pred_error - delta[1]);
         error[4]  += (int)abs_diff(pred_error + delta[1]);
         error[5]  += (int)abs_diff(pred_error - delta[2]);
         error[6]  += (int)abs_diff(pred_error + delta[2]);

         last_delta = (int8_t)(byte - last_byte);
         dst[j]     = last_byte = byte;

         if (!(count++ & 0x1f))
         {
            unsigned k, best = 0;
            for (k = 1; k < 7; k++)
               if (error[k] < error[best])
                  best = k;
            memset(error, 0, sizeof(error));
            switch (best)
            {
               case 1: if (weight[0] >= -16) weight[0]--; break;
               case 2: if (weight[0] < 16)   weight[0]++; break;
               case 3: if (weight[1] >= -16) weight[1]--; break;
               case 4: if (weight[1] < 16)   weight[1]++; break;
               case 5: if (weight[2] >= -16) weight[2]--; break;
               case 6: if (weight[2] < 16)   weight[2]++; break;
            }
         }
      }
   }
}

/* RAR 5's x86 filter: as RAR 2.9's, with the position taken within 16 MB. */
static void filter5_e8(uint8_t *mem, uint32_t length, uint64_t start, int e9_also)
{
   const uint32_t file_size = 0x1000000;
   uint32_t i;

   for (i = 0; i + 4 < length;)
   {
      uint8_t b = mem[i++];
      if (b == 0xe8 || (e9_also && b == 0xe9))
      {
         uint32_t offset  = (uint32_t)((start + i) % file_size);
         uint32_t address = rd32(mem + i);

         if (address & 0x80000000u)
         {
            if (!((address + offset) & 0x80000000u))
               wr32(mem + i, address + file_size);
         }
         else if ((address - file_size) & 0x80000000u)
            wr32(mem + i, address - offset);
         i += 4;
      }
   }
}

/* ARM: the 24-bit word addresses after BL are relative again. */
static void filter5_arm(uint8_t *mem, uint32_t length, uint64_t start)
{
   uint32_t i;

   for (i = 0; i + 3 < length; i += 4)
   {
      if (mem[i + 3] == 0xeb)
      {
         uint32_t offset = rd32(mem + i) & 0x00ffffffu;
         offset -= (uint32_t)((start + i) / 4);
         wr32(mem + i, (offset & 0x00ffffffu) | 0xeb000000u);
      }
   }
}


// `length` bytes from `offset` back. The few written too many are the window's oldest, or come again.
inline void Copy(uint8_t* to, uint64_t offset, uint32_t length) {
  const uint8_t* from = to - offset;
  if (offset >= 8) {
    uint8_t* const end = to + length;
    do {
      memcpy(to, from, 8);
      to += 8;
      from += 8;
    } while (to < end);
  } else {
    while (length--) {
      *to++ = *from++;
    }
  }
}

}  // namespace

// ---- What both kinds do ---

int State::Match(uint64_t offset, uint32_t length) {
  length = uint32_t(std::min<uint64_t>(length, size - pos));
  if (offset > window) {
    return kData;
  }
  uint8_t* to = ring.At(pos);
  pos += length;
  if (offset == 0) {
    memset(to, 0, length);
  } else if (offset > pos - length - begun) {  // from before the beginning, where there are zeros
    for (uint64_t at = pos - length; length--; ++at, ++to) {
      *to = at - begun >= offset ? to[-ptrdiff_t(offset)] : 0;
    }
  } else {
    Copy(to, offset, length);
  }
  return kOk;
}

int State::FilterApply(const Filter& f, std::vector<uint8_t>& block) {
  const uint32_t length = f.length;
  const uint64_t start = f.start - member;
  if (f.kind >= FILTER5_DELTA) {
    if (f.kind == FILTER5_DELTA) {
      work2.resize(length);
      filter_delta(block.data(), work2.data(), length, f.r0);
      std::swap(block, work2);
    } else if (f.kind == FILTER5_ARM) {
      filter5_arm(block.data(), length, start);
    } else {
      filter5_e8(block.data(), length, start, f.kind == FILTER5_E8E9);
    }
    return kOk;
  }
  if (f.r4 != length) {
    return kData;  // it would move everything after it
  }
  if (f.kind == FILTER_E8 || f.kind == FILTER_E8E9) {
    if (length > FILTER_WORK_SIZE) {
      return kData;
    }
    filter_e8(block.data(), length, uint32_t(start), f.kind == FILTER_E8E9);
    return kOk;
  }
  if (length > FILTER_WORK_SIZE / 2) {
    return kData;
  }
  work2.assign(length, 0);
  if (f.kind == FILTER_DELTA && f.r0 && f.r0 <= 128) {
    filter_delta(block.data(), work2.data(), length, f.r0);
  } else if (f.kind == FILTER_RGB && f.r0 <= length && length >= 3 && f.r1 <= 2) {
    filter_rgb(block.data(), work2.data(), length, f.r0, f.r1);
  } else if (f.kind == FILTER_AUDIO && f.r0 && f.r0 <= 128) {
    filter_audio(block.data(), work2.data(), length, f.r0);
  } else {
    return kData;
  }
  std::swap(block, work2);
  return kOk;
}

// Hands out what no filter is still to change. The window keeps the bytes as they were before any filter, as later matches
// refer to those.
int State::GiveOut() {
  const auto plain = [&](uint64_t until) {
    while (given < until) {
      const size_t now = size_t(std::min<uint64_t>(until - given, ring.Size() / 2));
      if (!packed->write(ring.At(given), now)) {
        return false;
      }
      given += now;
    }
    return true;
  };
  while (next_filter < filters.size()) {
    const Filter first = filters[next_filter];
    if (first.start < given) {
      return kData;  // over what is out already
    }
    if (first.start + first.length > pos) {
      return plain(std::min(first.start, pos)) ? kOk : kStopped;
    }
    if (!plain(first.start)) {
      return kStopped;
    }
    work.assign(ring.At(first.start), ring.At(first.start) + first.length);
    do {  // several for the same block are one after the other on it
      if (const int r = FilterApply(filters[next_filter], work)) {
        return r;
      }
      ++next_filter;
    } while (next_filter < filters.size() && filters[next_filter].start == first.start && filters[next_filter].length == first.length);
    if (first.length && !packed->write(work.data(), work.size())) {
      return kStopped;
    }
    given += first.length;
    if (next_filter == filters.size()) {
      filters.clear();
      next_filter = 0;
    }
  }
  return plain(pos) ? kOk : kStopped;
}

// ---- RAR 2.9 to 4 ---

/* A PPMd block reads its bytes straight from the data. At its start the
 * bit reader is on a byte boundary: the bytes it holds and has not given
 * out go back, made-up ones past the end staying counted. */
int State::PpmdStart() {
  const uint8_t* p = br.p;
  uint32_t past = br.past;
  const uint32_t buffered = uint32_t(br.bits >> 3);
  if (buffered <= past) {
    past -= buffered;
  } else {
    p -= buffered - past;
    past = 0;
  }
  return rrar_ppmd7_range_init(&range, p, br.end, past);
}

void State::PpmdEnd() {
  br = {.p = range.p, .end = range.end, .buf = 0, .bits = 0, .past = range.past};
}

/* Where a block starts: which coder it is in, and that coder's tables or
 * model. */
int State::Tables29() {
  if (is_ppmd) {
    PpmdEnd();
  }
  is_ppmd = 0;
  Need(kMost);
  rrar_br_skip(&br, br.bits & 7);
  if (rrar_br_get(&br, 1)) {
    const unsigned flags = rrar_br_get(&br, 7);
    const unsigned mb = flags & 0x20 ? rrar_br_get(&br, 8) + 1 : 0;
    if (flags & 0x40) {
      ppmd_escape = int(rrar_br_get(&br, 8));
    }
    if (flags & 0x20) {
      unsigned order = (flags & 0x1f) + 1;
      order = order > 16 ? 16 + (order - 16) * 3 : order;
      if (order == 1) {
        return kData;
      }
      if (!rrar_ppmd7_alloc(&ppmd, mb << 20)) {
        return kMemory;
      }
      if (!PpmdStart()) {
        return kData;
      }
      rrar_ppmd7_init(&ppmd, order);
      ppmd_valid = 1;
    } else if (!ppmd_valid || !PpmdStart()) {
      return kData;
    }
    is_ppmd = 1;
    return Overrun() ? kData : kOk;
  }
  /* (what the low distance bits repeat belongs to the tables) */
  last_low_offset = low_offset_repeats = 0;
  /* the lengths are differences from the last tables', unless told not */
  if (!rrar_br_get(&br, 1)) {
    memset(lengths, 0, sizeof(lengths));
  }
  uint8_t pre_lengths[PRECODE_SIZE] = {};
  for (int i = 0; i < PRECODE_SIZE;) {
    const unsigned value = rrar_br_get(&br, 4);
    if (const unsigned zeros = value == 15 ? rrar_br_get(&br, 4) : 0) {
      i = std::min<int>(PRECODE_SIZE, i + int(zeros) + 2);
    } else {
      pre_lengths[i++] = uint8_t(value);
    }
  }
  const auto pre = std::make_unique<rrar_huff_t>();
  if (!huff_build(pre.get(), pre_lengths, PRECODE_SIZE)) {
    return kData;
  }
  for (int i = 0; i < HUFFMAN_TABLE_SIZE;) {
    const int value = huff_decode(&br, pre.get());
    if (value < 0 || rrar_br_overrun(&br) || ((value == 16 || value == 17) && i == 0)) {
      return kData;
    }
    if (value < 16) {
      lengths[i] = uint8_t((lengths[i] + value) & 15);
      ++i;
      continue;
    }
    const int n = value & 1 ? int(rrar_br_get(&br, 7)) + 11 : int(rrar_br_get(&br, 3)) + 3;
    for (int j = 0; j < n && i < HUFFMAN_TABLE_SIZE; ++j, ++i) {
      lengths[i] = value < 18 ? lengths[i - 1] : 0;
    }
  }
  const uint8_t* at = lengths;
  const bool good = huff_build(&main_code, at, MAINCODE_SIZE) && huff_build(&offset_code, at + MAINCODE_SIZE, OFFSETCODE_SIZE) &&
                    huff_build(&low_offset_code, at + MAINCODE_SIZE + OFFSETCODE_SIZE, LOWOFFSETCODE_SIZE) &&
                    huff_build(&length_code, at + MAINCODE_SIZE + OFFSETCODE_SIZE + LOWOFFSETCODE_SIZE, LENGTHCODE_SIZE);
  return good ? kOk : kData;
}

/* A filter's description, @length bytes of it: which program (a new one
 * comes with its code), the block it is for, and its registers. */
int State::FilterParse(const uint8_t* bytes, uint32_t length, unsigned flags) {
  rrar_bits_t in = {.p = bytes, .end = bytes + length, .buf = 0, .bits = 0, .past = 0};
  uint32_t regs[7] = {}, num = last_program;
  if (flags & 0x80) {
    num = VmNumber(&in);
    if (num == 0) {
      programs.clear(); /* the programs so far are forgotten */
    } else {
      --num;
    }
    if (num > programs.size()) {
      return kData;
    }
    last_program = num;
  }
  const bool known = num < programs.size();
  if (known) {
    ++programs[num].usage;
  } else if (num != programs.size() || num > 4096) {
    return kData;
  }
  uint64_t start = uint64_t(VmNumber(&in)) + pos;
  if (flags & 0x40) {
    start += 258;
  }
  const uint32_t block = flags & 0x20 ? VmNumber(&in) : known ? programs[num].old_length : 0;
  regs[4] = block;
  if (flags & 0x10) {
    const unsigned mask = rrar_br_get(&in, 7);
    for (int i = 0; i < 7; ++i) {
      if (mask & (1u << i)) {
        regs[i] = VmNumber(&in);
      }
    }
  }
  if (!known) {
    const uint32_t size = VmNumber(&in);
    if (size == 0 || size > 0x10000 || rrar_br_overrun(&in)) {
      return kData;
    }
    std::vector<uint8_t> code(size);
    uint8_t sum = 0;
    for (uint32_t i = 0; i < size; ++i) {
      code[i] = uint8_t(rrar_br_get(&in, 8));
      sum ^= i ? code[i] : 0;
    }
    if (sum != code[0] || rrar_br_overrun(&in)) {
      return kData;
    }
    const uint32_t kind = FilterKind(code);
    if (!kind) {
      return kUnsupported; /* a program of the archive's own */
    }
    programs.push_back({.kind = kind});
  }
  programs[num].old_length = block;
  if (flags & 0x08) {
    /* data of the program's own: the standard ones take none */
    const uint32_t size = VmNumber(&in);
    if (size > FILTER_GLOBAL_MAX) {
      return kData;
    }
    for (uint32_t i = 0; i < size; ++i) {
      rrar_br_get(&in, 8);
    }
  }
  if (rrar_br_overrun(&in) || block > VM_MEMORY_SIZE || start > size || block > size - start) {
    return kData;
  }
  if (next_filter < filters.size() && start < filters.back().start) {
    return kData;
  }
  filters.push_back({.start = start, .length = block, .kind = programs[num].kind, .r0 = regs[0], .r1 = regs[1], .r4 = regs[4]});
  return kOk;
}

/* A filter in the data: a byte of flags, its length, and the description. */
int State::FilterRead() {
  Need(kMost);
  const int flags = Byte();
  if (flags < 0) {
    return kData;
  }
  uint32_t length = (unsigned(flags) & 7) + 1;
  for (int more = length == 7 ? 1 : length == 8 ? 2 : 0, value = 0; more > 0; --more) {
    const int byte = Byte();
    if (byte < 0) {
      return kData;
    }
    value = value << 8 | byte;
    length = more == 1 ? uint32_t(value) + (length == 7 ? 7 : 0) : length;
  }
  std::vector<uint8_t> code(length);
  for (uint8_t& each : code) {
    const int byte = Byte();
    if (byte < 0 || Overrun()) {
      return kData;
    }
    each = uint8_t(byte);
  }
  return FilterParse(code.data(), length, unsigned(flags));
}

enum { kBlockEnd = 1, kPause = 2 };

/* The symbols of an LZ block, to @until or until it is over. The reading
 * and the writing are kept in local variables: a store of a byte through
 * the state's pointer would have the compiler read every field of the
 * state again after it. */
int State::Lz29(uint64_t until) {
  static const uint8_t length_bases[] = {0,  1,  2,  3,  4,  5,  6,  7,  8,  10,  12,  14,  16,  20,
                                         24, 28, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224};
  static const uint8_t length_bits[] = {0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5};
  static const uint32_t offset_bases[] = {
      0,      1,      2,      3,      4,      6,      8,      12,      16,      24,      32,      48,      64,      96,      128,
      192,    256,    384,    512,    768,    1024,   1536,   2048,    3072,    4096,    6144,    8192,    12288,   16384,   24576,
      32768,  49152,  65536,  98304,  131072, 196608, 262144, 327680,  393216,  458752,  524288,  589824,  655360,  720896,  786432,
      851968, 917504, 983040, 1048576, 1310720, 1572864, 1835008, 2097152, 2359296, 2621440, 2883584, 3145728, 3407872, 3670016, 3932160};
  static const uint8_t offset_bits[] = {0,  0,  0,  0,  1,  1,  2,  2,  3,  3,  4,  4,  5,  5,  6,  6,  7,  7,  8,  8,
                                        9,  9,  10, 10, 11, 11, 12, 12, 13, 13, 14, 14, 15, 15, 16, 16, 16, 16, 16, 16,
                                        16, 16, 16, 16, 16, 16, 16, 16, 18, 18, 18, 18, 18, 18, 18, 18, 18, 18, 18, 18};
  static const uint8_t short_bases[] = {0, 4, 8, 16, 32, 64, 128, 192};
  static const uint8_t short_bits[] = {2, 2, 3, 4, 5, 6, 6, 6};

  Need(kInput / 2);
  rrar_bits_t bits = br;
  uint8_t* to = ring.At(pos);
  uint8_t* const stop = to + (until - pos);
  uint8_t* const first = to;
  const uint64_t from = pos;
  const uint8_t* const low = input_over ? bits.end + 1 : bits.end - kLow;
  int r = kPause;
  const auto keep = [&] {
    br = bits;
    pos = from + uint64_t(to - first);
  };

  while (to < stop && bits.p < low) {
    const int symbol = huff_decode(&bits, &main_code);
    uint32_t offs, len;
    if (symbol < 256) {
      if (symbol < 0) {
        r = kData;
        break;
      }
      *to++ = uint8_t(symbol);
      continue;
    }
    /* (bytes are made up past the end of the data: an archive that is
     * cut short is seen here, or by the caller) */
    if (rrar_br_overrun(&bits)) {
      r = kData;
      break;
    }
    if (symbol == 256) {
      r = kBlockEnd;
      break;
    }
    if (symbol == 257) {
      keep();
      r = FilterRead();
      if (r == kOk) {
        r = kPause;  // the buffer may be another one now
      }
      return r;
    }
    if (symbol == 258) {
      /* the last match again */
      if (last_length == 0) {
        continue;
      }
      offs = last_offset;
      len = last_length;
    } else if (symbol <= 262) {
      /* one of the last four distances */
      const int idx = symbol - 259;
      offs = old_offset[idx];
      const int slot = huff_decode(&bits, &length_code);
      if (slot < 0 || slot >= int(sizeof(length_bases))) {
        r = kData;
        break;
      }
      len = length_bases[slot] + 2u;
      if (length_bits[slot]) {
        len += rrar_br_get(&bits, length_bits[slot]);
      }
      for (int i = idx; i > 0; --i) {
        old_offset[i] = old_offset[i - 1];
      }
      old_offset[0] = offs;
    } else {
      if (symbol <= 270) {
        /* two bytes from close by */
        offs = short_bases[symbol - 263] + 1u + rrar_br_get(&bits, short_bits[symbol - 263]);
        len = 2;
      } else {
        if (symbol - 271 >= int(sizeof(length_bases))) {
          r = kData;
          break;
        }
        len = length_bases[symbol - 271] + 3u;
        if (length_bits[symbol - 271]) {
          len += rrar_br_get(&bits, length_bits[symbol - 271]);
        }
        const int slot = huff_decode(&bits, &offset_code);
        if (slot < 0 || slot >= int(std::size(offset_bases))) {
          r = kData;
          break;
        }
        offs = offset_bases[slot] + 1;
        if (slot > 9) {
          /* the low four bits have a code of their own, and repeat */
          if (offset_bits[slot] > 4) {
            offs += rrar_br_get(&bits, offset_bits[slot] - 4) << 4;
          }
          if (low_offset_repeats) {
            --low_offset_repeats;
            offs += last_low_offset;
          } else {
            const int value = huff_decode(&bits, &low_offset_code);
            if (value < 0) {
              r = kData;
              break;
            }
            if (value == 16) {
              low_offset_repeats = 15;
              offs += last_low_offset;
            } else {
              offs += uint32_t(value);
              last_low_offset = uint32_t(value);
            }
          }
        } else if (offset_bits[slot]) {
          offs += rrar_br_get(&bits, offset_bits[slot]);
        }
        len += (offs >= 0x40000) + (offs >= 0x2000);
      }
      old_offset[3] = old_offset[2];
      old_offset[2] = old_offset[1];
      old_offset[1] = old_offset[0];
      old_offset[0] = offs;
    }
    last_offset = offs;
    last_length = len;
    const uint64_t at = from + uint64_t(to - first);
    if (offs == 0 || offs > at - begun || len > size - at) {
      pos = at;
      if ((r = Match(offs, len)) != kOk) {
        to = first + (pos - from);
        break;
      }
      r = kPause;
      to = first + (pos - from);
      continue;
    }
    Copy(to, offs, len);
    to += len;
  }
  keep();
  if (r == kPause && rrar_br_overrun(&br)) {
    r = kData;
  }
  return r;
}

int State::Unpack29() {
  uint64_t look = pos + kStep;
  while (pos < size) {
    int r;
    if (Overrun()) {
      return kData;
    }
    if (pos >= look) {
      if ((r = GiveOut()) != kOk) {
        return r;
      }
      look = pos + kStep;
    }
    if (!tables) {
      if ((r = Tables29()) != kOk) {
        return r;
      }
      tables = true;
    }
    if (!is_ppmd) {
      r = Lz29(std::min(size, look));
      if (r == kBlockEnd) {
        /* new tables, or the end of the file too, which may say that the next has its own */
        if (rrar_br_get(&br, 1)) {
          tables = false;
        } else {
          tables = !rrar_br_get(&br, 1);
          return kOk;
        }
      } else if (r != kPause) {
        return r;
      }
      continue;
    }

    const auto next = [&] {
      Refill(range.p, range.end, kLow);
      return rrar_ppmd7_decode_symbol(&ppmd, &range);
    };
    uint8_t* to = ring.At(pos);
    const uint64_t until = std::min(size, look);
    int symbol = 0;
    while (pos < until && (symbol = next()) >= 0 && symbol != ppmd_escape) {
      *to++ = uint8_t(symbol);
      ++pos;
    }
    if (symbol < 0) {
      return kData;
    }
    if (symbol != ppmd_escape || pos >= until) {
      continue;
    }
    /* the escape byte: what comes after says what is meant */
    switch (const int code = next()) {
      case 0: /* a new block */
        tables = false;
        break;
      case 2: /* the end of the data */
        tables = false;
        return kOk;
      case 3:
        if ((r = FilterRead()) != kOk) {
          return r;
        }
        break;
      case 4: { /* a match: three bytes of distance, one of length */
        uint32_t offs = 0;
        int byte = 0;
        for (int i = 2; i >= 0 && byte >= 0; --i) {
          byte = next();
          offs |= uint32_t(byte) << (i * 8);
        }
        const int len = byte < 0 ? -1 : next();
        if (len < 0) {
          return kData;
        }
        if ((r = Match(offs + 2, uint32_t(len) + 32)) != kOk) {
          return r;
        }
        break;
      }
      case 5: { /* the last byte again */
        const int len = next();
        if (len < 0) {
          return kData;
        }
        if ((r = Match(1, uint32_t(len) + 4)) != kOk) {
          return r;
        }
        break;
      }
      default: /* the escape byte itself */
        if (code < 0) {
          return kData;
        }
        *ring.At(pos++) = uint8_t(symbol);
        break;
    }
  }
  return End29();
}

// The member is full, and its end mark still to come: it says whether the next member of a solid archive has tables of its own.
// An empty member of one is nothing else. What comes after the last member's bytes need not be right.
int State::End29() {
  for (int blocks = 0; blocks < 16 && !Overrun(); ++blocks) {
    if (!tables) {
      if (Tables29() != kOk) {
        return size > member ? kOk : kData;
      }
      tables = true;
    }
    if (is_ppmd) {
      Refill(range.p, range.end, kLow);
      tables = false;  // the next member begins with a block of its own, whatever ends this one
      if (rrar_ppmd7_decode_symbol(&ppmd, &range) != ppmd_escape || rrar_ppmd7_decode_symbol(&ppmd, &range) != 0) {
        return kOk;
      }
      continue;
    }
    Need(kLow);
    if (huff_decode(&br, &main_code) != 256) {
      return kOk;
    }
    if (!rrar_br_get(&br, 1)) {
      tables = !rrar_br_get(&br, 1);
      return kOk;
    }
    tables = false;
  }
  return kOk;
}

// ---- RAR 5 ---

namespace {

/* A length, from its code: the first eight are themselves, the rest a
 * few bits more each. */
inline uint32_t Length5(rrar_bits_t* br, unsigned slot) {
  if (slot < 8) {
    return 2 + slot;
  }
  const unsigned bits = slot / 4 - 1;
  return 2 + ((4 | (slot & 3)) << bits) + rrar_br_get(br, int(bits));
}

/* A number in a filter's description: one to four bytes, the low one
 * first. */
uint32_t Number5(rrar_bits_t* br) {
  const unsigned bytes = rrar_br_get(br, 2) + 1;
  uint32_t value = 0;
  for (unsigned i = 0; i < bytes; ++i) {
    value += rrar_br_get(br, 8) << (i * 8);
  }
  return value;
}

}  // namespace

/* The code tables a block starts with. Unlike RAR 2.9's they are whole
 * lengths, not differences from the last. */
int State::Tables5(rrar_bits_t* bits) {
  uint8_t pre_lengths[PRECODE_SIZE] = {};
  for (int i = 0; i < PRECODE_SIZE;) {
    const unsigned value = rrar_br_get(bits, 4);
    if (const unsigned zeros = value == 15 ? rrar_br_get(bits, 4) : 0) {
      i = std::min<int>(PRECODE_SIZE, i + int(zeros) + 2);
    } else {
      pre_lengths[i++] = uint8_t(value);
    }
  }
  const auto pre = std::make_unique<rrar_huff_t>();
  if (!huff_build(pre.get(), pre_lengths, PRECODE_SIZE)) {
    return kData;
  }
  for (int i = 0; i < HUFFMAN_TABLE5_SIZE;) {
    const int value = huff_decode(bits, pre.get());
    if (value < 0 || rrar_br_overrun(bits) || ((value == 16 || value == 17) && i == 0)) {
      return kData;
    }
    if (value < 16) {
      lengths[i++] = uint8_t(value);
      continue;
    }
    const int n = value & 1 ? int(rrar_br_get(bits, 7)) + 11 : int(rrar_br_get(bits, 3)) + 3;
    for (int j = 0; j < n && i < HUFFMAN_TABLE5_SIZE; ++j, ++i) {
      lengths[i] = value < 18 ? lengths[i - 1] : 0;
    }
  }
  const uint8_t* at = lengths;
  const bool good = huff_build(&main_code, at, MAINCODE5_SIZE) && huff_build(&offset_code, at + MAINCODE5_SIZE, OFFSETCODE5_SIZE) &&
                    huff_build(&low_offset_code, at + MAINCODE5_SIZE + OFFSETCODE5_SIZE, LOWOFFSETCODE5_SIZE) &&
                    huff_build(&length_code, at + MAINCODE5_SIZE + OFFSETCODE5_SIZE + LOWOFFSETCODE5_SIZE, LENGTHCODE5_SIZE);
  return good ? kOk : kData;
}

/* A filter in the data: where its block starts from here, how long it
 * is, and which of four it is. */
int State::Filter5(rrar_bits_t* bits, uint64_t at) {
  const uint64_t start = at + Number5(bits);
  const uint32_t length = Number5(bits);
  const unsigned type = rrar_br_get(bits, 3);
  const uint32_t channels = type == 0 ? rrar_br_get(bits, 5) + 1 : 0;
  if (rrar_br_overrun(bits) || length < 4 || length > FILTER5_BLOCK_MAX || start > size || length > size - start) {
    return kData;
  }
  if (type > 3) {
    return kUnsupported;
  }
  if (next_filter < filters.size() && start < filters.back().start + filters.back().length) {
    return kData;
  }
  filters.push_back({.start = start, .length = length, .kind = FILTER5_DELTA + type, .r0 = channels, .r1 = 0, .r4 = length});
  return kOk;
}

/* RAR 5: blocks, each with a header of its own length in bytes and bits,
 * of the symbols of one LZ coder - there is no PPMd, and the filters are
 * four fixed ones. */
int State::Unpack50() {
  std::vector<uint8_t> block;
  uint64_t look = pos + kStep;
  const auto take = [&](uint8_t* to, size_t n) {  // the next n packed bytes
    while (n) {
      Refill(br.p, br.end, 1);
      const size_t now = std::min(n, size_t(br.end - br.p));
      if (!now) {
        return false;
      }
      memcpy(to, br.p, now);
      br.p += now;
      to += now;
      n -= now;
    }
    return true;
  };

  while (pos < size) {
    int r;
    uint8_t head[5];
    if (!take(head, 2)) {
      return kData;
    }
    const unsigned flags = head[0], count = ((flags >> 3) & 7) + 1;
    if (count > 3 || !take(head + 2, count)) {
      return kData;
    }
    uint8_t sum = uint8_t(0x5a ^ flags);
    uint32_t bytes = 0;
    for (unsigned i = 0; i < count; ++i) {
      bytes |= uint32_t(head[2 + i]) << (i * 8);
      sum ^= head[2 + i];
    }
    if (sum != head[1]) {
      return kData;
    }
    const uint8_t* data;  // where it lies, when all of it does
    if (Refill(br.p, br.end, std::min<size_t>(bytes, kMost)); size_t(br.end - br.p) >= bytes) {
      data = br.p;
      br.p += bytes;
    } else {
      block.resize(bytes);
      if (!take(block.data(), bytes)) {
        return kData;
      }
      data = block.data();
    }
    /* the last byte's bits are not all the block's */
    const uint64_t end_bits = bytes ? uint64_t(bytes - 1) * 8 + (flags & 7) + 1 : 0;
    rrar_bits_t bits = {.p = data, .end = data + bytes, .buf = 0, .bits = 0, .past = 0};
    if (flags & 0x80) {
      if ((r = Tables5(&bits)) != kOk) {
        return r;
      }
      tables = true;
    } else if (!tables) {
      return kData;
    }

    bool over = false;
    while (pos < size && !over) {
      if (pos >= look) {
        if ((r = GiveOut()) != kOk) {
          return r;
        }
        look = pos + kStep;
      }
      uint8_t* to = ring.At(pos);
      uint8_t* const first = to;
      uint8_t* const stop = to + (std::min(size, look) - pos);
      const uint64_t from = pos;
      while (to < stop) {
        /* (the bits read ahead are at most 8 bytes: further than that
         * from the block's end, it has not been reached) */
        if (bits.end - bits.p <= 8 && uint64_t(bits.p - data) * 8 + uint64_t(bits.past) * 8 - uint64_t(bits.bits) >= end_bits) {
          over = true;
          break;
        }
        const int symbol = huff_decode(&bits, &main_code);
        uint32_t len;
        uint64_t dist;
        if (symbol < 256) {
          if (symbol < 0) {
            return kData;
          }
          *to++ = uint8_t(symbol);
          continue;
        }
        if (symbol >= 262) {
          len = Length5(&bits, unsigned(symbol) - 262);
          const int slot = huff_decode(&bits, &offset_code);
          if (slot < 0) {
            return kData;
          }
          dist = 1;
          if (slot < 4) {
            dist += unsigned(slot);
          } else {
            const unsigned extra = unsigned(slot) / 2 - 1;
            dist += uint64_t(2 | (slot & 1)) << extra;
            if (extra >= 4) {
              /* the low four bits have a code of their own */
              if (extra > 4) {
                dist += uint64_t(rrar_br_get(&bits, int(extra) - 4)) << 4;
              }
              const int low = huff_decode(&bits, &low_offset_code);
              if (low < 0) {
                return kData;
              }
              dist += unsigned(low);
            } else {
              dist += rrar_br_get(&bits, int(extra));
            }
          }
          len += (dist > 0x100) + (dist > 0x2000) + (dist > 0x40000);
          dist = std::min<uint64_t>(dist, 0xffffffffu);
          old_offset[3] = old_offset[2];
          old_offset[2] = old_offset[1];
          old_offset[1] = old_offset[0];
          old_offset[0] = uint32_t(dist);
          last_length = len;
        } else if (symbol == 256) {
          if ((r = Filter5(&bits, from + uint64_t(to - first))) != kOk) {
            return r;
          }
          continue;
        } else if (symbol == 257) {
          /* the last match again */
          if (!last_length) {
            continue;
          }
          len = last_length;
          dist = old_offset[0];
        } else {
          /* one of the last four distances, which becomes the first */
          const int idx = symbol - 258;
          dist = old_offset[idx];
          for (int i = idx; i > 0; --i) {
            old_offset[i] = old_offset[i - 1];
          }
          old_offset[0] = uint32_t(dist);
          const int slot = huff_decode(&bits, &length_code);
          if (slot < 0) {
            return kData;
          }
          len = last_length = Length5(&bits, unsigned(slot));
        }
        if (rrar_br_overrun(&bits)) {
          return kData;
        }
        const uint64_t at = from + uint64_t(to - first);
        if (dist == 0 || dist > at - begun || dist > window || len > size - at) {
          pos = at;
          if ((r = Match(dist, len)) != kOk) {
            return r;
          }
          to = first + (pos - from);
          continue;
        }
        Copy(to, dist, len);
        to += len;
      }
      pos = from + uint64_t(to - first);
      if (rrar_br_overrun(&bits)) {
        return kData;
      }
    }
    if (over && (flags & 0x40)) {
      break; /* the last block */
    }
  }
  return kOk;
}

int State::Run(const Packed& what) {
  packed = &what;
  if (!what.solid || !started || was5 != what.rar5) {
    if (what.solid && started) {
      return kData;
    }
    pos = begun = 0;
    window = std::max<uint64_t>(what.window, 1 << 18);
    if (window > (uint64_t(4) << 30) || !ring.Make(size_t(window + kSlack))) {
      return kMemory;
    }
    tables = false;
    is_ppmd = ppmd_valid = 0;
    ppmd_escape = 2;
    memset(lengths, 0, sizeof(lengths));
    memset(old_offset, 0, sizeof(old_offset));
    last_offset = last_length = last_low_offset = low_offset_repeats = 0;
    programs.clear();
    last_program = 0;
    started = true;
    was5 = what.rar5;
  } else if (what.window > window) {
    return kData;
  }
  filters.clear();
  next_filter = 0;
  member = given = pos;
  size = pos + what.size;
  input_over = input_failed = false;
  const uint8_t* const empty = input.data() + kBack;
  br = {.p = empty, .end = empty, .buf = 0, .bits = 0, .past = 0};
  is_ppmd = 0;  // (its model stays)
  int r = what.rar5 ? Unpack50() : Unpack29();
  if (r == kOk && pos != size) {
    r = kData;
  }
  if (r == kOk && (r = GiveOut()) == kOk && given != size) {
    r = kData;
  }
  return r != kOk && r != kStopped && input_failed ? kRead : r;
}

Decoder::Decoder() : state_(std::make_unique<State>()) {}
Decoder::~Decoder() = default;

Fault Decoder::Decode(const Packed& member) {
  switch (state_->Run(member)) {
    case kOk: return Fault::None;
    case kMemory: return Fault::Memory;
    case kUnsupported: return Fault::Unsupported;
    case kStopped: return Fault::Stopped;
    case kRead: return Fault::Read;
  }
  state_->started = false;  // nothing can go on from it
  return Fault::Data;
}

namespace {
/* A name with the Unicode flag: the name in the system's code page, a
 * zero, and then its UTF-16 form packed against it. To UTF-8. Returns
 * the bytes written, without the terminator, or 0 if they do not fit. */
static size_t name_unicode(const uint8_t *name, size_t name_len, size_t ascii_len,
      char *out, size_t out_cap)
{
   const uint8_t *p   = name + ascii_len + 1;
   size_t         end = name_len - ascii_len - 1;
   size_t         off = 0, n = 0, chars = 0;
   unsigned       high, flag_byte = 0, flag_bits = 0;
   uint32_t       pending = 0;      /* a leading surrogate waiting for its pair */

   if (end < 1)
      return 0;
   high = p[off++];

   /* (it has as many characters as the code-page name, at most) */
   while ((off < end && chars < ascii_len) || pending)
   {
      uint32_t c[130];
      unsigned count = 0, k;

      if (off < end && chars < ascii_len)
      {
         if (!flag_bits)
         {
            flag_byte = p[off++];
            flag_bits = 8;
            if (off >= end)
               break;
         }
         flag_bits -= 2;
         switch ((flag_byte >> flag_bits) & 3)
         {
            case 0:
               c[count++] = p[off++];
               break;
            case 1:
               c[count++] = p[off++] | (high << 8);
               break;
            case 2:
               if (off + 1 >= end)
                  return 0;
               c[count++] = p[off] | ((uint32_t)p[off + 1] << 8);
               off += 2;
               break;
            default:
            {
               /* a run taken from the code-page name, shifted */
               unsigned length = p[off++];
               unsigned extra  = 0, hi = 0;
               if (length & 0x80)
               {
                  if (off >= end)
                     return 0;
                  extra = p[off++];
                  hi    = high;
               }
               length = (length & 0x7f) + 2;
               while (length-- && chars + count < ascii_len)
               {
                  c[count] = ((name[chars + count] + extra) & 0xff) | (hi << 8);
                  count++;
               }
               break;
            }
         }
      }
      else
      {
         /* a lone surrogate at the end */
         pending = 0;
         break;
      }

      for (k = 0; k < count; k++)
      {
         uint32_t cp = c[k];
         chars++;
         if (pending)
         {
            if (cp >= 0xdc00 && cp < 0xe000)
               cp = 0x10000 + ((pending - 0xd800) << 10) + (cp - 0xdc00);
            pending = 0;
         }
         else if (cp >= 0xd800 && cp < 0xdc00)
         {
            pending = cp;
            continue;
         }
         if (n + 4 >= out_cap)
            return 0;
         if (cp < 0x80)
            out[n++] = (char)cp;
         else if (cp < 0x800)
         {
            out[n++] = (char)(0xc0 | (cp >> 6));
            out[n++] = (char)(0x80 | (cp & 0x3f));
         }
         else if (cp < 0x10000)
         {
            out[n++] = (char)(0xe0 | (cp >> 12));
            out[n++] = (char)(0x80 | ((cp >> 6) & 0x3f));
            out[n++] = (char)(0x80 | (cp & 0x3f));
         }
         else
         {
            out[n++] = (char)(0xf0 | (cp >> 18));
            out[n++] = (char)(0x80 | ((cp >> 12) & 0x3f));
            out[n++] = (char)(0x80 | ((cp >> 6) & 0x3f));
            out[n++] = (char)(0x80 | (cp & 0x3f));
         }
      }
   }
   return n;
}

}  // namespace

std::string UnicodeName(const uint8_t* name, size_t length) {
  const size_t plain = size_t(std::find(name, name + length, 0) - name);
  std::string text(length * 3 + 8, 0);
  text.resize(plain < length ? name_unicode(name, length, plain, text.data(), text.size()) : 0);
  return text;
}

}  // namespace xenith::rar
