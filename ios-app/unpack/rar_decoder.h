// Decodes the packed data of RAR 2.9 to 4 and RAR 5 members, one after the other, through a window, so that a member can be
// larger than the memory and a solid archive's members go on from each other. rar_decoder.cpp says whose work it is made from.
#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>

namespace xenith::rar {

enum class Fault { None, Data, Memory, Unsupported, Stopped, Read };

struct Packed {
  bool rar5 = false;
  bool solid = false;     // goes on from the member before
  uint64_t window = 0;    // the dictionary's size
  uint64_t size = 0;      // unpacked
  std::function<size_t(uint8_t*, size_t)> read;  // the member's packed bytes in order; 0 at their end, size_t(-1) for a fault
  std::function<bool(const uint8_t*, size_t)> write;  // the unpacked ones, in order; false to stop
};

class Decoder {
 public:
  Decoder();
  ~Decoder();
  Decoder(const Decoder&) = delete;
  Decoder& operator=(const Decoder&) = delete;
  Fault Decode(const Packed& member);

  struct State;

 private:
  std::unique_ptr<State> state_;
};

std::string UnicodeName(const uint8_t* name, size_t length);  // RAR 4's packed UTF-16 form, as UTF-8; empty when it is a bad one

}  // namespace xenith::rar
