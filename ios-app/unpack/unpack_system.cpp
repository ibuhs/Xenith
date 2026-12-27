// .7z, and the rarer kinds of .zip, with the system's libarchive. The iOS SDK has the library but no header for it.

#include <locale.h>
#include <sys/stat.h>
#include <xlocale.h>

#include <algorithm>
#include <cstdio>

#include "parts.h"

extern "C" {
struct archive;
struct archive_entry;
struct archive* archive_read_new(void);
int archive_read_free(struct archive*);
int archive_read_support_format_7zip(struct archive*);
int archive_read_support_format_zip(struct archive*);
int archive_read_set_callback_data(struct archive*, void*);
int archive_read_set_read_callback(struct archive*, ssize_t (*)(struct archive*, void*, const void**));
int archive_read_set_skip_callback(struct archive*, int64_t (*)(struct archive*, void*, int64_t));
int archive_read_set_seek_callback(struct archive*, int64_t (*)(struct archive*, void*, int64_t, int));
int archive_read_open1(struct archive*);
int archive_read_next_header(struct archive*, struct archive_entry**);
ssize_t archive_read_data(struct archive*, void*, size_t);
int archive_read_has_encrypted_entries(struct archive*);
const char* archive_error_string(struct archive*);
const char* archive_entry_pathname(struct archive_entry*);
const char* archive_entry_pathname_utf8(struct archive_entry*);
const char* archive_entry_hardlink(struct archive_entry*);
const char* archive_entry_symlink(struct archive_entry*);
mode_t archive_entry_filetype(struct archive_entry*);
int64_t archive_entry_size(struct archive_entry*);
int archive_entry_size_is_set(struct archive_entry*);
int archive_entry_is_encrypted(struct archive_entry*);
}

namespace xenith::unpack {

namespace {

constexpr int kEnd = 1, kOkay = 0, kWarning = -20;

// libarchive turns names into the thread's character set, which is plain ASCII in an app that never set one.
class Utf8Names {
 public:
  Utf8Names() {
    for (const char* name : {"UTF-8", "en_US.UTF-8", "C.UTF-8"}) {
      if ((locale_ = newlocale(LC_CTYPE_MASK, name, nullptr))) {
        before_ = uselocale(locale_);
        return;
      }
    }
  }
  ~Utf8Names() {
    if (locale_) {
      uselocale(before_);
      freelocale(locale_);
    }
  }
  Utf8Names(const Utf8Names&) = delete;
  Utf8Names& operator=(const Utf8Names&) = delete;

 private:
  locale_t locale_ = nullptr, before_ = nullptr;
};

class System : public Reader {
 public:
  explicit System(const ArchiveParts& parts) : parts_(parts) {
    for (const auto& part : parts) {
      begins_.push_back(whole_);
      whole_ += part->Size();
    }
  }

  UnpackResult Open() override { return {}; }
  UnpackResult List(const std::function<bool(const Entry&)>& each) override {
    return Go({.begin = [&](const Entry& entry, bool& wanted) { wanted = false; return each(entry); }, .write = {}, .end = {}});
  }
  UnpackResult Walk(const Taker& taker) override { return Go(taker); }

 private:
  UnpackResult Go(const Taker& taker) {
    const Utf8Names names;
    at_ = 0;
    gone_ = false;
    const std::unique_ptr<archive, int (*)(archive*)> in(archive_read_new(), archive_read_free);
    if (!in) {
      return {UnpackProblem::Local, "This phone has not enough memory."};
    }
    archive_read_support_format_7zip(in.get());
    archive_read_support_format_zip(in.get());
    archive_read_set_callback_data(in.get(), this);
    archive_read_set_read_callback(in.get(), [](archive*, void* self, const void** to) { return static_cast<System*>(self)->Next(to); });
    archive_read_set_skip_callback(in.get(), [](archive*, void* self, int64_t by) { return static_cast<System*>(self)->Skip(by); });
    archive_read_set_seek_callback(in.get(), [](archive*, void* self, int64_t by, int from) { return static_cast<System*>(self)->Seek(by, from); });
    if (archive_read_open1(in.get()) != kOkay) {
      return Problem(in.get());
    }
    std::vector<uint8_t> block(1 << 20);
    archive_entry* found = nullptr;
    for (int state; (state = archive_read_next_header(in.get(), &found)) != kEnd;) {
      if (state < kWarning) {
        return Problem(in.get());
      }
      if (archive_entry_is_encrypted(found)) {
        return Locked();
      }
      Entry entry;
      const char* name = archive_entry_pathname_utf8(found);
      name = name ? name : archive_entry_pathname(found);
      entry.path = name ? name : "";
      const mode_t type = archive_entry_filetype(found);
      entry.folder = S_ISDIR(type);
      entry.link = archive_entry_hardlink(found) || archive_entry_symlink(found) || (type && !S_ISREG(type) && !S_ISDIR(type));
      entry.size_known = archive_entry_size_is_set(found);
      entry.size = entry.size_known ? uint64_t(std::max<int64_t>(0, archive_entry_size(found))) : 0;
      bool wanted = false;
      if (!taker.begin(entry, wanted)) {
        return {UnpackProblem::Stopped, ""};
      }
      if (!wanted) {
        continue;
      }
      uint64_t made = 0;
      for (ssize_t got; !entry.folder && (got = archive_read_data(in.get(), block.data(), block.size())) != 0;) {
        if (got < 0) {
          return Problem(in.get());
        }
        made += uint64_t(got);
        if (!taker.write(block.data(), size_t(got))) {
          return {UnpackProblem::Stopped, ""};
        }
      }
      if (entry.size_known && !entry.folder && made != entry.size) {
        return Damaged();
      }
      if (!taker.end()) {
        return {UnpackProblem::Stopped, ""};
      }
    }
    return gone_ ? SourceGone() : UnpackResult{};
  }

  UnpackResult Problem(archive* in) const {
    if (gone_) {
      return SourceGone();
    }
    const char* said = archive_error_string(in);
    std::string text = said ? said : "";
    std::ranges::transform(text, text.begin(), [](unsigned char c) { return char(std::tolower(c)); });
    const auto says = [&](const char* what) { return text.find(what) != std::string::npos; };
    if (archive_read_has_encrypted_entries(in) > 0 || says("encrypt") || says("passphrase") || says("password") || says("crypto")) {
      return Locked();
    }
    if (says("unsupported") || says("not supported") || says("unavailable") || says("unknown codec") || says("unexpected codec")) {
      return {UnpackProblem::Kind, "It was packed in a way that Xenith cannot unpack. Unpack it on a computer first."};
    }
    return says("unrecognized") ? UnpackResult{UnpackProblem::Kind, "It is not an archive Xenith can read."} : Damaged();
  }

  ssize_t Next(const void** to) {
    if (at_ >= whole_) {
      return 0;
    }
    const size_t part = size_t(std::ranges::upper_bound(begins_, at_) - begins_.begin()) - 1;
    const uint64_t inside = at_ - begins_[part];
    const size_t now = size_t(std::min<uint64_t>(buffer_.size(), parts_[part]->Size() - inside));
    if (!parts_[part]->Read(inside, buffer_.data(), now)) {
      gone_ = true;
      return -30;
    }
    at_ += now;
    *to = buffer_.data();
    return ssize_t(now);
  }
  int64_t Skip(int64_t by) {
    by = std::clamp<int64_t>(by, 0, int64_t(whole_ - at_));
    at_ += uint64_t(by);
    return by;
  }
  int64_t Seek(int64_t by, int from) {
    const int64_t to = (from == SEEK_SET ? 0 : from == SEEK_CUR ? int64_t(at_) : int64_t(whole_)) + by;
    if (to < 0 || to > int64_t(whole_)) {
      return -30;
    }
    at_ = uint64_t(to);
    return to;
  }

  const ArchiveParts parts_;
  std::vector<uint64_t> begins_;
  uint64_t whole_ = 0, at_ = 0;
  bool gone_ = false;
  std::vector<uint8_t> buffer_ = std::vector<uint8_t>(256 << 10);
};

}  // namespace

std::unique_ptr<Reader> SystemReader(const ArchiveParts& parts) { return std::make_unique<System>(parts); }

}  // namespace xenith::unpack
