// The containers of RAR 1.5 to 4 and RAR 5: which members there are, and where their packed bytes lie in which part.

#include <sys/stat.h>
#include <zlib.h>

#include <algorithm>
#include <cstring>

#include "parts.h"
#include "rar_decoder.h"

namespace xenith::unpack {

namespace {

struct Piece {
  size_t part = 0;
  uint64_t from = 0, size = 0;
};
struct Member {
  Entry entry;
  std::vector<Piece> pieces;
  uint64_t packed = 0, window = 0;
  uint32_t crc = 0;
  bool has_crc = false, stored = false, locked = false, solid = false, known = true, rar5 = false, goes_on = false;
};

class Rar : public Reader {
 public:
  explicit Rar(const ArchiveParts& parts) : parts_(parts) {}

  UnpackResult Open() override {
    for (size_t part = 0; part < parts_.size(); ++part) {
      uint8_t mark[8] = {};
      if (parts_[part]->Size() < 20) {
        return Damaged();
      }
      if (!parts_[part]->Read(0, mark, 8)) {
        return SourceGone();
      }
      if (memcmp(mark, "Rar!\x1a\x07", 6) != 0 || mark[6] > 1) {
        return part ? Damaged("one of its parts is not a RAR file") : UnpackResult{UnpackProblem::Kind, "It is not a RAR file Xenith can read."};
      }
      volume_ = more_ = false;
      if (const UnpackResult result = mark[6] ? Read5(part) : Read4(part); !result) {
        return result;
      }
      if (volume_ && !part && first_ > 0) {
        return MissingPart(1);
      }
    }
    if (!members_.empty() && members_.back().goes_on) {
      return MissingPart(parts_.size() + 1);
    }
    if (more_) {
      return MissingPart(parts_.size() + 1);
    }
    return {};
  }

  UnpackResult List(const std::function<bool(const Entry&)>& each) override {
    for (const Member& member : members_) {
      if (const UnpackResult result = Refuse(member); !result) {
        return result;
      }
      if (!each(member.entry)) {
        return {UnpackProblem::Stopped, ""};
      }
    }
    return {};
  }

  UnpackResult Walk(const Taker& taker) override {
    rar::Decoder decoder;
    size_t last_solid = 0;
    for (size_t i = 0; i < members_.size(); ++i) {
      last_solid = members_[i].solid ? i : last_solid;
    }
    for (size_t i = 0; i < members_.size(); ++i) {
      const Member& member = members_[i];
      if (const UnpackResult result = Refuse(member); !result) {
        return result;
      }
      bool wanted = false;
      if (!taker.begin(member.entry, wanted)) {
        return {UnpackProblem::Stopped, ""};
      }
      // One that is not wanted has to be unpacked all the same when the next goes on from it.
      const bool needed = !member.stored && i < last_solid;
      if (!member.entry.folder && ((member.entry.size && wanted) || (member.packed && needed))) {
        if (const UnpackResult result = Take(decoder, member, wanted ? taker.write : [](const uint8_t*, size_t) { return true; }); !result) {
          return result;
        }
      }
      if (wanted && !taker.end()) {
        return {UnpackProblem::Stopped, ""};
      }
    }
    return {};
  }

 private:
  static UnpackResult Refuse(const Member& member) {
    if (member.locked) {
      return Locked();
    }
    if (!member.known && !member.entry.link) {
      return {UnpackProblem::Kind, "It was made with a kind of RAR that Xenith cannot unpack. Unpack it on a computer first."};
    }
    return {};
  }

  UnpackResult Take(rar::Decoder& decoder, const Member& member, const std::function<bool(const uint8_t*, size_t)>& write) {
    size_t piece = 0;
    uint64_t at = 0;
    bool stopped = false, failed = false;
    uLong sum = crc32(0, nullptr, 0);
    const auto read = [&](uint8_t* to, size_t size) -> size_t {
      while (piece < member.pieces.size() && at == member.pieces[piece].size) {
        ++piece;
        at = 0;
      }
      if (piece == member.pieces.size()) {
        return 0;
      }
      const Piece& from = member.pieces[piece];
      const size_t now = size_t(std::min<uint64_t>(size, from.size - at));
      if (!parts_[from.part]->Read(from.from + at, to, now)) {
        failed = true;
        return size_t(-1);
      }
      at += now;
      return now;
    };
    const auto give = [&](const uint8_t* bytes, size_t size) {
      for (size_t done = 0; done < size;) {
        const size_t now = std::min<size_t>(size - done, 1 << 30);
        sum = crc32(sum, bytes + done, uInt(now));
        done += now;
      }
      stopped = !write(bytes, size);
      return !stopped;
    };
    if (member.stored) {
      std::vector<uint8_t> block(1 << 20);
      uint64_t left = member.entry.size;
      while (left) {
        const size_t got = read(block.data(), size_t(std::min<uint64_t>(left, block.size())));
        if (failed) {
          return SourceGone();
        }
        if (!got) {
          return Damaged();
        }
        if (!give(block.data(), got)) {
          return {UnpackProblem::Stopped, ""};
        }
        left -= got;
      }
    } else {
      switch (decoder.Decode({.rar5 = member.rar5, .solid = member.solid, .window = member.window, .size = member.entry.size, .read = read, .write = give})) {
        case rar::Fault::None: break;
        case rar::Fault::Stopped: return {UnpackProblem::Stopped, ""};
        case rar::Fault::Read: return SourceGone();
        case rar::Fault::Memory: return {UnpackProblem::Local, "This phone has not enough memory for how it was packed. Unpack it on a computer first."};
        case rar::Fault::Unsupported: return {UnpackProblem::Kind, "It was packed in a way that Xenith cannot unpack. Unpack it on a computer first."};
        case rar::Fault::Data: return Damaged();
      }
    }
    return member.has_crc && uint32_t(sum) != member.crc ? Damaged() : UnpackResult{};
  }

  // A member's next piece, or a new member.
  UnpackResult Add(Member&& member, const Piece& piece, bool from_before, bool goes_on) {
    if (from_before) {
      if (members_.empty()) {
        return MissingPart(1);
      }
      Member& old = members_.back();
      if (!old.goes_on || old.entry.path != member.entry.path) {
        return MissingPart(piece.part + 1);
      }
      old.pieces.push_back(piece);
      old.packed += piece.size;
      old.goes_on = goes_on;
      old.crc = member.crc;  // the last piece has the whole member's
      old.has_crc = member.has_crc;
      return Fits(old);
    }
    if (!members_.empty() && members_.back().goes_on) {
      return MissingPart(piece.part + 1);
    }
    member.pieces.push_back(piece);
    member.packed = piece.size;
    member.goes_on = goes_on;
    members_.push_back(std::move(member));
    return Fits(members_.back());
  }
  static UnpackResult Fits(const Member& member) {
    return member.stored && !member.goes_on && !member.entry.folder && !member.entry.link && !member.locked && member.packed != member.entry.size ? Damaged() : UnpackResult{};
  }

  UnpackResult Read4(size_t part) {
    ArchiveSource& in = *parts_[part];
    const uint64_t whole = in.Size();
    bool main = false;
    for (uint64_t at = 7; at + 7 <= whole;) {
      uint8_t start[7];
      if (!in.Read(at, start, 7)) {
        return SourceGone();
      }
      const unsigned sum = unsigned(Le(start, 2)), type = start[2], flags = unsigned(Le(start + 3, 2));
      const size_t size = size_t(Le(start + 5, 2));
      if (size < 7 || size > whole - at || type < 0x72 || type > 0x7b) {
        return main ? Damaged() : Damaged("its beginning is not right");
      }
      std::vector<uint8_t> h(size);
      if (!in.Read(at, h.data(), size)) {
        return SourceGone();
      }
      uint64_t data = 0;
      if (type == 0x73) {
        if (size < 13 || (crc32(0, h.data() + 2, 11) & 0xffff) != sum) {
          return Damaged();
        }
        volume_ = flags & 1;
        if (volume_ && !(flags & 0x100)) {
          first_ = part ? first_ : 1;
        }
        if (flags & 0x80) {
          return Locked();
        }
        main = true;
      } else if (type == 0x74 || type == 0x7a) {
        if (size < 32) {
          return Damaged();
        }
        Member member;
        data = Le(&h[7], 4);
        uint64_t unpacked = Le(&h[11], 4);
        size_t fixed = 32;
        const size_t name = size_t(Le(&h[26], 2));
        if (flags & 0x100) {
          if (size < 40) {
            return Damaged();
          }
          data |= Le(&h[32], 4) << 32;
          unpacked |= Le(&h[36], 4) << 32;
          fixed = 40;
        }
        if (name > size - fixed || (type == 0x74 && (crc32(0, h.data() + 2, uInt(size - 2)) & 0xffff) != sum)) {
          return Damaged();
        }
        if (type == 0x74) {
          if (data > whole - at - size) {
            return Short();
          }
          member.entry.path = flags & 0x200 ? rar::UnicodeName(&h[fixed], name) : "";
          if (member.entry.path.empty()) {
            member.entry.path.assign(h.begin() + long(fixed), std::find(h.begin() + long(fixed), h.begin() + long(fixed + name), 0));
          }
          const unsigned host = h[15], version = h[24], method = h[25];
          const uint32_t attributes = uint32_t(Le(&h[28], 4));
          member.entry.folder = (flags & 0xe0) == 0xe0;
          member.entry.link = host == 3 && !S_ISREG(attributes) && !S_ISDIR(attributes) && (attributes & S_IFMT);
          member.entry.size = unpacked;
          member.crc = uint32_t(Le(&h[16], 4));
          member.has_crc = true;
          member.stored = method == 0x30;
          member.locked = flags & 4;
          member.solid = (flags & 0x10) && !member.stored;
          member.window = 0x400000;
          member.known = unpacked < uint64_t(1) << 62 && (member.stored || member.entry.folder || (method <= 0x35 && (version == 29 || version == 36)));
          if (const UnpackResult result = Add(std::move(member), {part, at + size, data}, flags & 1, flags & 2); !result) {
            return result;
          }
        }
      } else if (type == 0x7b) {
        more_ = flags & 1;
        const size_t number = flags & 2 ? 11 : 7;
        return volume_ && (flags & 8) && size >= number + 2 && Le(&h[number], 2) != part ? MissingPart(part + 1) : UnpackResult{};
      } else if (flags & 0x8000) {
        data = size >= 11 ? Le(&h[7], 4) : 0;
      }
      if (data > whole - at - size) {
        return Short();
      }
      at += size + data;
    }
    return main ? UnpackResult{} : Damaged();
  }

  UnpackResult Read5(size_t part) {
    ArchiveSource& in = *parts_[part];
    const uint64_t whole = in.Size();
    bool main = false;
    for (uint64_t at = 8; at + 7 <= whole;) {
      uint8_t start[16] = {};
      const size_t some = size_t(std::min<uint64_t>(16, whole - at));
      if (!in.Read(at, start, some)) {
        return SourceGone();
      }
      size_t used = 4;
      uint64_t size = 0;
      if (!Number(start, some, used, size) || size > 0x200000) {
        return Damaged();
      }
      if (size > whole - at - used) {
        return Short();
      }
      std::vector<uint8_t> h(used + size_t(size));
      if (!in.Read(at, h.data(), h.size())) {
        return SourceGone();
      }
      if (uint32_t(crc32(0, h.data() + 4, uInt(h.size() - 4))) != Le(h.data(), 4)) {
        return Damaged();
      }
      size_t q = used;
      uint64_t type = 0, flags = 0, extra = 0, data = 0;
      const auto next = [&](uint64_t& value, size_t end) { return Number(h.data(), end, q, value); };
      if (!next(type, h.size()) || !next(flags, h.size()) || ((flags & 1) && !next(extra, h.size())) || ((flags & 2) && !next(data, h.size())) || extra > h.size() - q) {
        return Damaged();
      }
      if (data > whole - at - h.size()) {
        return Short();
      }
      const size_t records = h.size() - size_t(extra);
      if (type == 4) {
        return Locked();
      }
      if (type == 1) {
        uint64_t what = 0, number = 0;
        if (!next(what, records) || ((what & 2) && !next(number, records))) {
          return Damaged();
        }
        volume_ = what & 1;
        if (part == 0) {
          first_ = number;
        } else if (volume_ && number != part) {
          return MissingPart(part + 1);
        }
        main = true;
      } else if (type == 5) {
        uint64_t what = 0;
        more_ = next(what, records) && (what & 1);
        return main ? UnpackResult{} : Damaged();
      } else if (type == 2) {
        uint64_t what = 0, unpacked = 0, attributes = 0, packing = 0, host = 0, name = 0;
        Member member;
        member.rar5 = true;
        if (!next(what, records) || !next(unpacked, records) || !next(attributes, records)) {
          return Damaged();
        }
        q += what & 2 ? 4 : 0;
        if (what & 4) {
          if (q + 4 > records) {
            return Damaged();
          }
          member.crc = uint32_t(Le(&h[q], 4));
          member.has_crc = true;
          q += 4;
        }
        if (q > records || !next(packing, records) || !next(host, records) || !next(name, records) || name > records - q) {
          return Damaged();
        }
        member.entry.path.assign(h.begin() + long(q), h.begin() + long(q + name));
        const unsigned version = unsigned(packing & 0x3f), method = unsigned(packing >> 7) & 7;
        member.entry.folder = what & 1;
        member.entry.size = member.entry.folder ? 0 : unpacked;
        member.stored = method == 0;
        member.solid = (packing & 0x40) && !member.stored;
        member.window = uint64_t(0x20000) << (packing >> 10 & 15);
        member.known = member.entry.folder || (!(what & 8) && version == 0 && method <= 5 && unpacked < uint64_t(1) << 62);
        for (size_t x = records; x < h.size();) {  // what else is said of it
          uint64_t length = 0, kind = 0;
          if (!Number(h.data(), h.size(), x, length) || length > h.size() - x) {
            break;
          }
          size_t y = x;
          if (Number(h.data(), x + size_t(length), y, kind)) {
            member.locked = member.locked || kind == 1;
            if (kind == 5) {  // a link, or the same file as another one
              uint64_t link = 0;
              const bool copy = Number(h.data(), x + size_t(length), y, link) && link >= 4;
              member.entry.link = true;
              if (copy) {
                member.entry.link = false;
                member.known = false;
              }
            }
          }
          x += size_t(length);
        }
        if (member.entry.link) {
          member.entry.size = 0;
        }
        if (const UnpackResult result = Add(std::move(member), {part, at + h.size(), data}, flags & 8, flags & 0x10); !result) {
          return result;
        }
      }
      at += h.size() + data;
    }
    return main ? UnpackResult{} : Damaged();
  }

  // Seven bits to a byte, the low ones first, the top bit saying there is more.
  static bool Number(const uint8_t* bytes, size_t end, size_t& at, uint64_t& value) {
    value = 0;
    for (unsigned shift = 0; shift < 64 && at < end; shift += 7) {
      const uint8_t byte = bytes[at++];
      value |= uint64_t(byte & 0x7f) << shift;
      if (!(byte & 0x80)) {
        return true;
      }
    }
    return false;
  }
  static UnpackResult Short() { return Damaged("its end is missing"); }

  const ArchiveParts parts_;
  std::vector<Member> members_;
  bool volume_ = false, more_ = false;
  uint64_t first_ = 0;  // of the parts, the number of the one given as the first
};

}  // namespace

std::unique_ptr<Reader> RarReader(const ArchiveParts& parts) { return std::make_unique<Rar>(parts); }

}  // namespace xenith::unpack
