// .zip with nothing but stored, Deflate and Deflate64 members, which is nearly all of them: Windows packs files over 2 GB with
// Deflate64, which the system's libarchive does not know, and neither does it take the .z01 parts of a divided one.

#include <sys/stat.h>
#include <zlib.h>

#include <algorithm>
#include <cstring>

#include "parts.h"

namespace xenith::unpack {

namespace {

// Deflate64: Deflate with a window of 64 KB, two more distances, and lengths up to 65538.
class Inflate64 {
 public:
  std::function<size_t(uint8_t*, size_t)> read;             // 0 at the end
  std::function<bool(const uint8_t*, size_t)> write;
  bool stopped = false;

  bool Run() {
    window_.resize(kWindow * 2);
    input_.resize(1 << 18);
    for (bool last = false; !last;) {
      last = Bits(1);
      const unsigned type = Bits(2);
      if (type == 0) {
        Drop(count_ & 7);
        const unsigned size = Bits(16);
        if ((size ^ Bits(16)) != 0xffff || !Stored(size)) {
          return false;
        }
        continue;
      }
      if (type == 3 || !(type == 1 ? Fixed() : Dynamic()) || !Block()) {
        return false;
      }
    }
    return made_up_ <= 8 && Flush();
  }

 private:
  static constexpr size_t kWindow = 1 << 18;  // more than is looked back, to be moved seldom

  struct Code {
    std::vector<uint16_t> table = std::vector<uint16_t>(1 << 15);  // symbol << 4 | length, for the next 15 bits
    bool Make(const uint8_t* lengths, size_t n) {
      unsigned count[16] = {}, next[16] = {}, code = 0;
      for (size_t i = 0; i < n; ++i) {
        ++count[lengths[i]];
      }
      count[0] = 0;
      for (int bits = 1; bits < 16; ++bits) {
        code = (code + count[bits - 1]) << 1;
        next[bits] = code;
        if (code + count[bits] > 1u << bits) {
          return false;
        }
      }
      std::ranges::fill(table, 0);
      for (size_t i = 0; i < n; ++i) {
        if (const unsigned bits = lengths[i]) {
          const unsigned back = __builtin_bitreverse16(uint16_t(next[bits]++)) >> (16 - bits);
          for (unsigned at = back; at < table.size(); at += 1u << bits) {
            table[at] = uint16_t(i << 4 | bits);
          }
        }
      }
      return true;
    }
  };

  void Fill() {
    while (count_ <= 56) {
      if (at_ == end_) {
        const size_t got = over_ ? 0 : read(input_.data(), input_.size());
        at_ = 0;
        end_ = got;
        if (!got) {
          over_ = true;
          ++made_up_;
          count_ += 8;
          continue;
        }
      }
      hold_ |= uint64_t(input_[at_++]) << count_;
      count_ += 8;
    }
  }
  void Drop(unsigned n) {
    hold_ >>= n;
    count_ -= n;
  }
  unsigned Bits(unsigned n) {
    if (count_ < n) {
      Fill();
    }
    const unsigned value = unsigned(hold_ & ((uint64_t(1) << n) - 1));
    Drop(n);
    return value;
  }
  int Symbol(const Code& code) {
    if (count_ < 15) {
      Fill();
    }
    const unsigned found = code.table[hold_ & 0x7fff];
    if (!found) {
      return -1;
    }
    Drop(found & 15);
    return int(found >> 4);
  }
  bool Flush() {
    if (out_ > given_ && !write(window_.data() + given_, out_ - given_)) {
      stopped = true;
      return false;
    }
    given_ = out_;
    return true;
  }
  // Room for the longest match, with the 64 KB before it kept.
  bool Room() {
    if (out_ + 65538 <= window_.size()) {
      return true;
    }
    if (!Flush()) {
      return false;
    }
    memmove(window_.data(), window_.data() + out_ - 65536, 65536);
    out_ = given_ = 65536;
    return true;
  }
  bool Stored(unsigned size) {
    if (!Room()) {
      return false;
    }
    for (; size && count_ >= 8; --size) {
      window_[out_++] = uint8_t(Bits(8));
    }
    while (size) {
      if (at_ == end_) {
        end_ = over_ ? 0 : read(input_.data(), input_.size());
        at_ = 0;
        if (!end_) {
          return false;
        }
      }
      const size_t now = std::min<size_t>(size, end_ - at_);
      memcpy(window_.data() + out_, input_.data() + at_, now);
      out_ += now;
      at_ += now;
      size -= unsigned(now);
    }
    return made_up_ <= 8;
  }
  bool Fixed() {
    uint8_t lengths[288];
    std::fill(lengths, lengths + 144, 8);
    std::fill(lengths + 144, lengths + 256, 9);
    std::fill(lengths + 256, lengths + 280, 7);
    std::fill(lengths + 280, lengths + 288, 8);
    uint8_t distances[32];
    std::fill(distances, distances + 32, 5);
    return literals_.Make(lengths, 288) && distances_.Make(distances, 32);
  }
  bool Dynamic() {
    static const uint8_t order[] = {16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15};
    const unsigned literals = Bits(5) + 257, distances = Bits(5) + 1, codes = Bits(4) + 4;
    uint8_t lengths[320] = {}, first[19] = {};
    for (unsigned i = 0; i < codes; ++i) {
      first[order[i]] = uint8_t(Bits(3));
    }
    if (literals > 286 || !distances_.Make(first, 19)) {
      return false;
    }
    for (unsigned i = 0; i < literals + distances;) {
      const int symbol = Symbol(distances_);
      if (symbol < 0 || made_up_ > 8 || (symbol == 16 && i == 0)) {
        return false;
      }
      if (symbol < 16) {
        lengths[i++] = uint8_t(symbol);
        continue;
      }
      const uint8_t value = symbol == 16 ? lengths[i - 1] : 0;
      unsigned n = symbol == 16 ? 3 + Bits(2) : symbol == 17 ? 3 + Bits(3) : 11 + Bits(7);
      if (i + n > literals + distances) {
        return false;
      }
      while (n--) {
        lengths[i++] = value;
      }
    }
    return lengths[256] && literals_.Make(lengths, literals) && distances_.Make(lengths + literals, distances);
  }
  bool Block() {
    static const uint16_t bases[] = {3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 3};
    static const uint8_t extra[] = {0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 16};
    for (;;) {
      if (!Room() || made_up_ > 8) {
        return false;
      }
      const int symbol = Symbol(literals_);
      if (symbol < 256) {
        if (symbol < 0) {
          return false;
        }
        window_[out_++] = uint8_t(symbol);
        continue;
      }
      if (symbol == 256) {
        return true;
      }
      if (symbol > 285) {
        return false;
      }
      const size_t length = bases[symbol - 257] + size_t(Bits(extra[symbol - 257]));
      const int slot = Symbol(distances_);
      if (slot < 0 || slot > 31) {
        return false;
      }
      const unsigned more = slot < 4 ? 0 : unsigned(slot) / 2 - 1;
      const size_t distance = slot < 4 ? size_t(slot) + 1 : ((2u + (unsigned(slot) & 1)) << more) + 1 + Bits(more);
      if (distance > out_) {
        return false;
      }
      uint8_t* to = window_.data() + out_;
      if (distance >= length) {
        memcpy(to, to - distance, length);
      } else {
        const uint8_t* from = to - distance;
        for (size_t i = 0; i < length; ++i) {
          to[i] = from[i];
        }
      }
      out_ += length;
    }
  }

  std::vector<uint8_t> window_, input_;
  size_t out_ = 0, given_ = 0, at_ = 0, end_ = 0;
  uint64_t hold_ = 0;
  unsigned count_ = 0, made_up_ = 0;
  bool over_ = false;
  Code literals_, distances_;
};

struct Member {
  Entry entry;
  uint64_t from = 0, packed = 0;  // its local header, in all parts as one
  uint32_t crc = 0;
  unsigned method = 0;
  bool locked = false;
  bool cut = false;  // `low` has only the last 32 bits of its size
  uint32_t low = 0;
};

class Zip : public Reader {
 public:
  explicit Zip(const ArchiveParts& parts) : parts_(parts) {
    for (const auto& part : parts) {
      begins_.push_back(whole_);
      whole_ += part->Size();
    }
  }

  bool Plain() const { return plain_; }

  UnpackResult Open() override {
    if (whole_ < 22) {
      return Damaged();
    }
    const size_t back = size_t(std::min<uint64_t>(whole_, 65'557 + 20));
    std::vector<uint8_t> tail(back);
    if (!Read(whole_ - back, tail.data(), back)) {
      return SourceGone();
    }
    size_t at = back - 22 + 1;
    while (at-- > 0 && Le(&tail[at], 4) != 0x06054b50) {
    }
    if (at == size_t(-1)) {
      return Damaged("its end is missing");
    }
    uint64_t disk = Le(&tail[at + 4], 2), start = Le(&tail[at + 6], 2), count = Le(&tail[at + 10], 2), size = Le(&tail[at + 12], 4), from = Le(&tail[at + 16], 4);
    uint64_t end = whole_ - back + at;  // of the list
    bool wide = false;
    if (at >= 20 && Le(&tail[at - 20], 4) == 0x07064b50) {
      uint8_t record[56];
      uint64_t where = Place(Le(&tail[at - 16], 4), Le(&tail[at - 12], 8));
      if (where + 56 > whole_ || !Read(where, record, 56) || Le(record, 4) != 0x06064b50) {
        where = end - 20 - 56;  // something was put in front of the archive
        if (end < 76 || !Read(where, record, 56) || Le(record, 4) != 0x06064b50) {
          return Damaged();
        }
      }
      disk = Le(record + 16, 4);
      start = Le(record + 20, 4);
      count = Le(record + 32, 8);
      size = Le(record + 40, 8);
      from = Le(record + 48, 8);
      end = where;
      wide = true;
    }
    if (disk >= parts_.size() && parts_.size() > 1) {
      return MissingPart(parts_.size() + 1);
    }
    if (disk && parts_.size() == 1) {
      return MissingPart(1);
    }
    if (size > end || size > 512u << 20) {
      return Damaged();
    }
    uint64_t list = Place(start, from);
    // Something in front of the archive, or places over 4 GB in one that has no room for them (older Macs).
    if (list + size != end) {
      shift_ = parts_.size() == 1 ? end - size - list : 0;
      list += shift_;
    }
    std::vector<uint8_t> all(static_cast<size_t>(size));
    if (list > whole_ || size > whole_ - list || !Read(list, all.data(), all.size())) {
      return Damaged();
    }
    for (size_t q = 0; q + 46 <= all.size();) {
      const uint8_t* h = &all[q];
      if (Le(h, 4) != 0x02014b50) {
        break;
      }
      const size_t name = size_t(Le(h + 28, 2)), extra = size_t(Le(h + 30, 2)), note = size_t(Le(h + 32, 2));
      if (46 + name + extra + note > all.size() - q) {
        return Damaged();
      }
      Member member;
      const unsigned flags = unsigned(Le(h + 8, 2)), host = h[5];
      const uint32_t mode = uint32_t(Le(h + 38, 4)) >> 16;
      member.method = unsigned(Le(h + 10, 2));
      member.crc = uint32_t(Le(h + 16, 4));
      member.packed = Le(h + 20, 4);
      member.entry.size = Le(h + 24, 4);
      member.locked = flags & 1;
      uint64_t on = Le(h + 34, 2), place = Le(h + 42, 4);
      member.entry.path.assign(reinterpret_cast<const char*>(h) + 46, name);
      const uint8_t* const x = h + 46 + name;
      for (size_t e = 0; e + 4 <= extra;) {
        const unsigned id = unsigned(Le(x + e, 2));
        const size_t length = std::min<size_t>(size_t(Le(x + e + 2, 2)), extra - e - 4);
        const uint8_t* field = x + e + 4;
        if (id == 1) {
          size_t f = 0;
          const auto take = [&](uint64_t& value, uint64_t full, size_t bytes) {
            if (value == full && f + bytes <= length) {
              value = Le(field + f, int(bytes));
              f += bytes;
            }
          };
          take(member.entry.size, 0xffffffff, 8);
          take(member.packed, 0xffffffff, 8);
          take(place, 0xffffffff, 8);
          take(on, 0xffff, 4);
        } else if (id == 0x7075 && length > 5) {  // the name as UTF-8
          member.entry.path.assign(reinterpret_cast<const char*>(field) + 5, length - 5);
        }
        e += 4 + length;
      }
      if (on >= parts_.size()) {
        return MissingPart(size_t(on) + 1);
      }
      member.from = Place(on, place) + (wide || shift_ % (uint64_t(1) << 32) ? shift_ : 0);
      member.entry.folder = member.entry.path.ends_with('/') || member.entry.path.ends_with('\\');
      member.entry.link = (host == 3 || host == 19) && (mode & S_IFMT) && !S_ISREG(mode) && !S_ISDIR(mode);
      plain_ = plain_ && (member.method == 0 || member.method == 8 || member.method == 9 || member.entry.folder);
      members_.push_back(std::move(member));
      q += 46 + name + extra + note;
    }
    if (wide ? members_.size() != count : members_.size() % 65536 != count) {
      return Damaged("its list is not complete");
    }
    if (!wide && whole_ > uint64_t(1) << 32 && parts_.size() == 1) {
      return MendSizes(list);
    }
    return {};
  }

  UnpackResult List(const std::function<bool(const Entry&)>& each) override {
    for (const Member& member : members_) {
      if (member.locked) {
        return Locked();
      }
      if (!each(member.entry)) {
        return {UnpackProblem::Stopped, ""};
      }
    }
    return {};
  }

  UnpackResult Walk(const Taker& taker) override {
    for (const Member& member : members_) {
      if (member.locked) {
        return Locked();
      }
      bool wanted = false;
      if (!taker.begin(member.entry, wanted)) {
        return {UnpackProblem::Stopped, ""};
      }
      if (!wanted) {
        continue;
      }
      if (const UnpackResult result = Take(member, taker.write); !result) {
        return result;
      }
      if (!taker.end()) {
        return {UnpackProblem::Stopped, ""};
      }
    }
    return {};
  }

 private:
  uint64_t Place(uint64_t disk, uint64_t from) const { return (disk < begins_.size() ? begins_[size_t(disk)] : 0) + from; }

  bool Read(uint64_t from, uint8_t* to, size_t size) const {
    if (from > whole_ || size > whole_ - from) {
      return false;
    }
    size_t part = size_t(std::ranges::upper_bound(begins_, from) - begins_.begin()) - 1;
    while (size) {
      const uint64_t inside = from - begins_[part];
      const size_t now = size_t(std::min<uint64_t>(size, parts_[part]->Size() - inside));
      if (now && !parts_[part]->Read(inside, to, now)) {
        return false;
      }
      from += now;
      to += now;
      size -= now;
      ++part;
    }
    return true;
  }

  // An archive over 4 GB without the fields for that has only the low 32 bits of each place and size. The places are found by
  // the mark every member begins with, the packed sizes by where the next one begins.
  UnpackResult MendSizes(uint64_t list) {
    constexpr uint64_t kTurn = uint64_t(1) << 32;
    uint64_t least = 0;
    for (size_t i = 0; i < members_.size(); ++i) {
      Member& member = members_[i];
      uint8_t mark[4];
      while (member.from < least) {
        member.from += kTurn;
      }
      while (member.from + 30 <= list && !(Read(member.from, mark, 4) && Le(mark, 4) == 0x04034b50)) {
        member.from += kTurn;
      }
      if (member.from + 30 > list) {
        return Damaged();
      }
      least = member.from + 30 + member.packed;
    }
    for (size_t i = 0; i < members_.size(); ++i) {
      Member& member = members_[i];
      const uint64_t next = i + 1 < members_.size() ? members_[i + 1].from : list;
      const uint64_t turns = next > member.from + member.packed ? (next - member.from - member.packed) / kTurn : 0;
      member.packed += turns * kTurn;
      if (member.method && member.packed + (member.packed >> 4) + (64 << 20) > kTurn) {
        member.cut = true;  // it may be longer than its size says
        member.low = uint32_t(member.entry.size);
        member.entry.size_known = false;
        member.entry.size = std::max(member.entry.size, member.packed);
      } else if (!member.method) {
        member.entry.size = member.packed;
      }
    }
    return {};
  }

  UnpackResult Take(const Member& member, const std::function<bool(const uint8_t*, size_t)>& write) {
    uint8_t h[30];
    if (member.from + 30 > whole_) {
      return Damaged();
    }
    if (!Read(member.from, h, 30)) {
      return SourceGone();
    }
    if (Le(h, 4) != 0x04034b50) {
      return Damaged();
    }
    uint64_t at = member.from + 30 + Le(h + 26, 2) + Le(h + 28, 2), left = member.packed, made = 0;
    if (at > whole_ || left > whole_ - at) {
      return Damaged("its end is missing");
    }
    uLong sum = crc32(0, nullptr, 0);
    bool stopped = false, gone = false;
    const auto read = [&](uint8_t* to, size_t size) -> size_t {
      const size_t now = size_t(std::min<uint64_t>(size, left));
      if (now && !Read(at, to, now)) {
        gone = true;
        return 0;
      }
      at += now;
      left -= now;
      return now;
    };
    const auto give = [&](const uint8_t* bytes, size_t size) {
      sum = crc32(sum, bytes, uInt(size));
      made += size;
      if (!member.cut && made > member.entry.size) {
        return false;
      }
      stopped = !write(bytes, size);
      return !stopped;
    };
    bool good = true;
    std::vector<uint8_t> in(1 << 20), out;
    if (member.method == 0) {
      for (size_t got; good && (got = read(in.data(), in.size()));) {
        good = give(in.data(), got);
      }
    } else if (member.method == 9) {
      Inflate64 inflate;
      inflate.read = read;
      inflate.write = give;
      good = inflate.Run();
    } else if (member.method == 8) {
      out.resize(1 << 20);
      z_stream stream{};
      if (inflateInit2(&stream, -15) != Z_OK) {
        return {UnpackProblem::Local, "This phone has not enough memory."};
      }
      int state = Z_OK;
      while (good && state != Z_STREAM_END) {
        if (!stream.avail_in) {
          stream.next_in = in.data();
          stream.avail_in = uInt(read(in.data(), in.size()));
        }
        stream.next_out = out.data();
        stream.avail_out = uInt(out.size());
        const uInt had = stream.avail_in;
        state = inflate(&stream, Z_NO_FLUSH);
        const size_t now = out.size() - stream.avail_out;
        good = (state == Z_OK || state == Z_STREAM_END) && (now || had || state == Z_STREAM_END) && (!now || give(out.data(), now));
      }
      inflateEnd(&stream);
    } else {
      return {UnpackProblem::Kind, "It was packed in a way that Xenith cannot unpack. Unpack it on a computer first."};
    }
    if (stopped) {
      return {UnpackProblem::Stopped, ""};
    }
    if (gone) {
      return SourceGone();
    }
    const bool right = member.cut ? uint32_t(made) == member.low : made == member.entry.size;
    return good && right && uint32_t(sum) == member.crc ? UnpackResult{} : Damaged();
  }

  const ArchiveParts parts_;
  std::vector<uint64_t> begins_;
  uint64_t whole_ = 0, shift_ = 0;
  std::vector<Member> members_;
  bool plain_ = true;
};

}  // namespace

std::unique_ptr<Reader> ZipReader(const ArchiveParts& parts, UnpackResult& problem) {
  auto reader = std::make_unique<Zip>(parts);
  problem = reader->Open();
  return problem && !reader->Plain() ? nullptr : std::unique_ptr<Reader>(std::move(reader));
}

}  // namespace xenith::unpack
