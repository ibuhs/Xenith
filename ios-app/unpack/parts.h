// Between unpack.cpp and the readers of each kind.
#pragma once

#include <functional>
#include <string>

#include "unpack.h"

namespace xenith::unpack {

struct Entry {
  std::string path;     // as the archive has it
  uint64_t size = 0;
  bool size_known = true;
  bool folder = false;
  bool link = false;    // or a device, or another thing that is not a file
};

// One archive, opened. Walk goes through its entries in their order; `begin` says whether the entry's bytes are wanted, which
// `write` then gets, and `end` comes after them. All return false to stop.
struct Taker {
  std::function<bool(const Entry&, bool& wanted)> begin;
  std::function<bool(const uint8_t*, size_t)> write;
  std::function<bool()> end;
};
class Reader {
 public:
  virtual ~Reader() = default;
  virtual UnpackResult Open() = 0;
  virtual UnpackResult List(const std::function<bool(const Entry&)>& each) = 0;
  virtual UnpackResult Walk(const Taker& taker) = 0;
};
std::unique_ptr<Reader> RarReader(const ArchiveParts& parts);
// Opened already. Null when it is packed in a way this reader does not know, for the other one to try.
std::unique_ptr<Reader> ZipReader(const ArchiveParts& parts, UnpackResult& problem);
std::unique_ptr<Reader> SystemReader(const ArchiveParts& parts);

UnpackResult Damaged(const std::string& what = "");
UnpackResult Locked();
UnpackResult SourceGone();
UnpackResult MissingPart(size_t number);

inline uint64_t Le(const uint8_t* at, int bytes) {
  uint64_t value = 0;
  for (int i = bytes; i-- > 0;) {
    value = value << 8 | at[i];
  }
  return value;
}

}  // namespace xenith::unpack
