#import "backup_core.h"

#import <CommonCrypto/CommonDigest.h>

#include <algorithm>
#include <chrono>
#include <fcntl.h>
#include <format>
#include <map>
#include <mutex>
#include <sys/stat.h>
#include <thread>
#include <unistd.h>

namespace fs = std::filesystem;

namespace xenith {

namespace {

NSString* S(const std::string& text) { return [NSString stringWithUTF8String:text.c_str()] ?: @""; }
std::string T(id value) { return [value isKindOfClass:NSString.class] ? [value UTF8String] : ""; }
uint64_t N(id value) { return [value isKindOfClass:NSNumber.class] ? [value unsignedLongLongValue] : 0; }

constexpr const char* kLists = "Xenith Lists";

std::string Hex(const uint8_t (&digest)[CC_SHA256_DIGEST_LENGTH]) {
  std::string text;
  for (const uint8_t byte : digest) {
    text += std::format("{:02x}", byte);
  }
  return text;
}

std::string PlaceKey(const BackupPlace& place) { return place.drive + "\n" + place.share + "\n" + place.folder; }

std::string Parent(const std::string& path) {
  const size_t at = path.rfind('/');
  return at == std::string::npos ? "" : path.substr(0, at);
}

bool Wait(double seconds, const Going& going) {
  const auto until = std::chrono::steady_clock::now() + std::chrono::duration<double>(seconds);
  while (std::chrono::steady_clock::now() < until) {
    if (!going()) {
      return false;
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(100));
  }
  return going();
}

NSDictionary* ReadJSON(const fs::path& file) {
  NSData* data = [NSData dataWithContentsOfFile:S(file.string())];
  id value = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

const DriveResult kStoppedHere{DriveProblem::Stopped, ""};

}  // namespace

NSArray* FilesToList(const std::vector<KeptFile>& files) {
  NSMutableArray* all = [NSMutableArray array];
  for (const KeptFile& file : files) {
    NSMutableDictionary* one = [@{@"path" : S(file.path)} mutableCopy];
    if (file.size != kAnySize) {
      one[@"size"] = @(file.size);
    }
    if (!file.hash.empty()) {
      one[@"sha256"] = S(file.hash);
    }
    [all addObject:one];
  }
  return all;
}

std::vector<KeptFile> FilesFromList(id list) {
  std::vector<KeptFile> files;
  for (NSDictionary* one in [list isKindOfClass:NSArray.class] ? list : @[]) {
    if ([one isKindOfClass:NSDictionary.class] && T(one[@"path"]).size()) {
      files.push_back({T(one[@"path"]), one[@"size"] ? N(one[@"size"]) : kAnySize, T(one[@"sha256"])});
    }
  }
  return files;
}

static NSArray<NSString*>* const kFound = @[ @"", @"fine", @"missing", @"different", @"unreachable" ];
NSString* FoundName(Found found) { return kFound[NSUInteger(found)]; }
Found FoundNamed(id name) {
  const NSUInteger at = [name isKindOfClass:NSString.class] ? [kFound indexOfObject:name] : NSNotFound;
  return at == NSNotFound ? Found::Unknown : Found(at);
}

namespace {
std::string ReadHash(const fs::path& file, const Going& going, const std::function<void(uint64_t)>& read_on) {
  const int in = open(file.c_str(), O_RDONLY);
  struct stat before {}, after {};
  if (in < 0 || fstat(in, &before) != 0) {
    if (in >= 0) close(in);
    return {};
  }
  CC_SHA256_CTX sum;
  CC_SHA256_Init(&sum);
  std::vector<uint8_t> block(4 << 20);
  uint64_t all = 0;
  bool good = true;
  for (ssize_t n; good && (n = read(in, block.data(), block.size())) != 0;) {
    good = n > 0 && going();
    if (good) {
      CC_SHA256_Update(&sum, block.data(), CC_LONG(n));
      all += uint64_t(n);
      if (read_on) {
        read_on(uint64_t(n));
      }
    }
  }
  good = good && fstat(in, &after) == 0 && all == uint64_t(before.st_size) && after.st_size == before.st_size &&
      after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec && after.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec;
  close(in);
  uint8_t digest[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256_Final(digest, &sum);
  return good ? Hex(digest) : "";
}
}  // namespace

std::string HashOf(const fs::path& file, const Going& going) { return ReadHash(file, going, nullptr); }

std::string KeptHashOf(const fs::path& file, const Going& going, const std::function<void(uint64_t)>& read) {
  static std::mutex lock;
  static std::map<std::string, std::string> kept;
  struct stat info {};
  if (stat(file.c_str(), &info) != 0) {
    return {};
  }
  const std::string key = std::format("{}\n{}\n{}.{}\n{}.{}\n{}", file.string(), info.st_size, info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec,
                                      info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec, info.st_ino);
  {
    const std::lock_guard hold(lock);
    if (const auto at = kept.find(key); at != kept.end()) {
      return at->second;
    }
  }
  const std::string hash = ReadHash(file, going, read);
  if (!hash.empty()) {
    const std::lock_guard hold(lock);
    if (kept.size() > 5000) {
      kept.clear();
    }
    kept[key] = hash;
  }
  return hash;
}

// ---- The connection ---

DriveResult DriveLine::Open() {
  if (drive_) {
    return {};
  }
  drive_ = std::make_unique<NetDrive>();
  DriveResult result = drive_->Open(login_, share_);
  if (result.problem == DriveProblem::Missing) {
    result.problem = DriveProblem::Unreachable;  // a disk that is not plugged in, not files that are gone
  }
  if (!result) {
    drive_.reset();
  }
  return result;
}

DriveResult DriveLine::Run(const std::function<DriveResult(NetDrive&)>& act, int tries) {
  DriveResult result;
  for (int i = 0; i < tries; ++i) {
    if (i && !Wait(i == 1 ? 0.5 : 2, going_)) {
      return kStoppedHere;
    }
    if (!going_()) {
      return kStoppedHere;
    }
    if (result = Open(); result) {
      result = act(*drive_);
    }
    if (result.problem == DriveProblem::Unreachable || result.problem == DriveProblem::Stopped) {
      drive_.reset();  // both leave it closed
    }
    if (result.problem != DriveProblem::Unreachable) {
      return result;
    }
  }
  return result;
}

DriveResult DriveLine::Look(const std::string& path, RemoteFile& file) {
  const std::string folder = Parent(path), name = fs::path(path).filename().string();
  auto at = listed_.find(folder);
  if (at == listed_.end()) {
    std::vector<RemoteFile> files;
    const DriveResult result = Run([&](NetDrive& drive) { return drive.List(folder, files); });
    if (result.problem == DriveProblem::Unreachable || result.problem == DriveProblem::Stopped) {
      return result;
    }
    std::optional<std::map<std::string, RemoteFile>> names;
    if (result) {
      names.emplace();
      for (const RemoteFile& one : files) {
        (*names)[one.name] = one;
      }
    }
    at = listed_.emplace(folder, std::move(names)).first;
  }
  if (at->second) {
    if (const auto one = at->second->find(name); one != at->second->end()) {
      file = one->second;
      return {};
    }
  }
  // Names can be written in two ways (é as one letter or two), and some are left out of a listing.
  return Run([&](NetDrive& drive) { return drive.Look(path, file); });
}

DriveResult DriveLine::HashThere(const std::string& path, const RemoteFile& file, std::string& hash, const std::function<void(uint64_t)>& read) {
  CC_SHA256_CTX sum;
  CC_SHA256_Init(&sum);
  uint64_t at = 0;
  bool from_start = false;  // the server cannot begin in the middle
  DriveResult result;
  for (int idle = 0; idle < 4;) {
    if (idle && !Wait(double(idle), going_)) {
      return kStoppedHere;
    }
    const uint64_t begun = at;
    result = Run([&](NetDrive& drive) {
      return drive.Read(path, at, file, [&](const void* data, size_t size) {
        CC_SHA256_Update(&sum, data, CC_LONG(size));
        at += size;
        if (read) {
          read(size);
        }
        return going_();
      }, going_);
    }, 1);
    if (result) {
      uint8_t digest[CC_SHA256_DIGEST_LENGTH];
      CC_SHA256_Final(digest, &sum);
      hash = Hex(digest);
      return {};
    }
    if (result.problem == DriveProblem::Changed && begun > 0 && at == begun && !from_start) {
      from_start = true;
      CC_SHA256_Init(&sum);
      at = 0;
      drive_.reset();
      continue;
    }
    if (result.problem != DriveProblem::Unreachable) {
      return result;
    }
    if (from_start) {
      CC_SHA256_Init(&sum);
      at = 0;
      ++idle;
    } else {
      idle = at > begun ? 1 : idle + 1;
    }
  }
  return result;
}

DriveResult DriveLine::Free(uint64_t& bytes) {
  bytes = 0;
  return NetDrive::Free(login_, share_, bytes);
}

// ---- The list on the phone ---

SaveBook::SaveBook(fs::path file) : file_(std::move(file)) {
  std::error_code ec;
  fs::create_directories(file_.parent_path(), ec);
  NSDictionary* book = ReadJSON(file_);
  device_ = T(book[@"device"]);
  list_ = int(N(book[@"list"]));
  for (NSDictionary* one in [book[@"saves"] isKindOfClass:NSArray.class] ? book[@"saves"] : @[]) {
    all_.push_back({.place = {T(one[@"drive"]), T(one[@"share"]), T(one[@"folder"])}, .unit = T(one[@"unit"]), .title = T(one[@"title"]),
                    .path = T(one[@"path"]), .part = T(one[@"part"]), .print = T(one[@"print"]), .hash = T(one[@"sha256"]), .size = N(one[@"size"]),
                    .when = [one[@"when"] doubleValue], .there = bool([one[@"there"] boolValue]), .found = FoundNamed(one[@"found"]), .checked = [one[@"checked"] doubleValue]});
  }
  for (NSString* key in [book[@"lists"] isKindOfClass:NSDictionary.class] ? book[@"lists"] : @{}) {
    for (NSString* name in book[@"lists"][key]) {
      lists_[T(key)].push_back(T(name));
    }
  }
  if (device_.empty()) {
    device_ = std::format("{:08x}", arc4random());
    Write();
  }
}

void SaveBook::Write() const {
  NSMutableArray* saves = [NSMutableArray array];
  for (const KeptSave& one : all_) {
    [saves addObject:@{@"drive" : S(one.place.drive), @"share" : S(one.place.share), @"folder" : S(one.place.folder), @"unit" : S(one.unit), @"title" : S(one.title),
                       @"path" : S(one.path), @"part" : S(one.part), @"print" : S(one.print), @"sha256" : S(one.hash), @"size" : @(one.size), @"when" : @(one.when),
                       @"there" : @(one.there), @"found" : FoundName(one.found), @"checked" : @(one.checked)}];
  }
  NSMutableDictionary* lists = [NSMutableDictionary dictionary];
  for (const auto& [key, names] : lists_) {
    NSMutableArray* all = [NSMutableArray array];
    for (const std::string& name : names) {
      [all addObject:S(name)];
    }
    lists[S(key)] = all;
  }
  NSData* data = [NSJSONSerialization dataWithJSONObject:@{@"device" : S(device_), @"list" : @(list_), @"saves" : saves, @"lists" : lists}
                                                 options:NSJSONWritingPrettyPrinted error:nil];
  [data writeToFile:S(file_.string()) atomically:YES];
}

std::vector<KeptSave> SaveBook::All() const {
  const std::lock_guard hold(lock_);
  return all_;
}
void SaveBook::Put(const KeptSave& save) {
  const std::lock_guard hold(lock_);
  const auto at = std::ranges::find_if(all_, [&](const KeptSave& one) { return one.place == save.place && one.path == save.path; });
  at == all_.end() ? all_.push_back(save) : void(*at = save);
  Write();
}
void SaveBook::Drop(const KeptSave& save) {
  const std::lock_guard hold(lock_);
  std::erase_if(all_, [&](const KeptSave& one) { return one.place == save.place && one.path == save.path; });
  Write();
}
void SaveBook::Found(const KeptSave& save, xenith::Found found, double when) {
  const std::lock_guard hold(lock_);
  for (KeptSave& one : all_) {
    if (one.place == save.place && one.path == save.path) {
      one.found = found;
      one.checked = when;
    }
  }
  Write();
}
std::string SaveBook::Device() const { return device_; }
int SaveBook::NextList(const BackupPlace&) {
  const std::lock_guard hold(lock_);
  ++list_;
  Write();
  return list_;
}
std::vector<std::string> SaveBook::ListsOf(const BackupPlace& place) const {
  const std::lock_guard hold(lock_);
  const auto at = lists_.find(PlaceKey(place));
  return at == lists_.end() ? std::vector<std::string>() : at->second;
}
void SaveBook::SetLists(const BackupPlace& place, const std::vector<std::string>& names) {
  const std::lock_guard hold(lock_);
  lists_[PlaceKey(place)] = names;
  Write();
}

// ---- Sending saves ---

std::string FolderName(const std::string& title) {
  std::string name = CleanName(title);  // "Halo: Reach" has become "Halo  Reach"
  for (size_t at; (at = name.find("  ")) != std::string::npos;) {
    name.erase(at, 1);
  }
  return name;
}

std::string DateName(double when) {
  NSDateFormatter* format = [NSDateFormatter new];
  format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  format.dateFormat = @"yyyy-MM-dd HH.mm.ss";
  return T([format stringFromDate:[NSDate dateWithTimeIntervalSince1970:when]]);
}
double DateOfName(const std::string& name) {
  NSDateFormatter* format = [NSDateFormatter new];
  format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  format.dateFormat = @"yyyy-MM-dd HH.mm.ss";
  return [format dateFromString:S(name.substr(0, 19))].timeIntervalSince1970;
}

namespace {

// What this phone has sent of one game to one place, newest first.
std::vector<KeptSave> Sent(const SaveBook& book, const BackupPlace& place, const std::string& unit) {
  std::vector<KeptSave> all = book.All();
  std::erase_if(all, [&](const KeptSave& one) { return one.place != place || one.unit != unit; });
  std::ranges::sort(all, std::greater{}, &KeptSave::when);
  return all;
}

bool Lost(const KeptSave& save) { return save.found == Found::Missing || save.found == Found::Different; }

// Whether the archive on the drive is the one that was sent, byte for byte.
DriveResult IsAsSent(DriveLine& line, const KeptSave& save, Found& found) {
  RemoteFile file;
  found = Found::Unknown;
  DriveResult result = line.Run([&](NetDrive& drive) { return drive.Look(save.path, file); });
  if (result.problem == DriveProblem::Missing) {
    found = Found::Missing;
    return {};
  }
  if (!result) {
    return result;
  }
  if (file.folder || file.size != save.size) {
    found = Found::Different;
    return {};
  }
  std::string hash;
  if (result = line.HashThere(save.path, file, hash); result) {
    found = hash == save.hash ? Found::Fine : Found::Different;
  } else if (result.problem == DriveProblem::Changed) {
    found = Found::Different;
    result = {};
  }
  return result;
}

// Brings an archive to the drive, or finds that it is there, and reads it back.
DriveResult Deliver(SaveBook& book, DriveLine& line, KeptSave save, const fs::path& packed) {
  std::error_code ec;
  if (const uint64_t need = fs::file_size(packed, ec); !ec) {
    RemoteFile there;
    uint64_t free = 0;
    if (!line.Run([&](NetDrive& drive) { return drive.Look(save.path, there); }) && line.going() && line.Free(free) && free > 0 && free < need + 1'000'000) {
      return {DriveProblem::Full, "The drive is full."};
    }
  }
  DriveResult result = line.Run([&](NetDrive& drive) { return drive.MakeFolder(Parent(save.path)); });
  if (result) {
    result = line.Run([&](NetDrive& drive) { return drive.Send(packed, save.path, [&](uint64_t) { return line.going(); }); }, 5);
  }
  if (!result) {
    return result;
  }
  Found found;
  if (result = IsAsSent(line, save, found); !result) {
    return result;
  }
  if (found == Found::Fine) {
    save.there = true;
    save.found = Found::Fine;
    book.Put(save);
    return {};
  }
  // Under that name is something else: not taken for this phone's, and not touched.
  return {DriveProblem::Changed, "The saves did not arrive as they were sent."};
}

}  // namespace

bool SaveIsDue(const SaveBook& book, const BackupPlace& place, const SaveSource& source, const std::string& print, size_t keep) {
  const std::vector<KeptSave> sent = Sent(book, place, source.unit);
  if (std::ranges::any_of(sent, [](const KeptSave& one) { return !one.there; }) || size_t(std::ranges::count_if(sent, [](const KeptSave& one) { return !Lost(one); })) > keep) {
    return true;
  }
  return !print.empty() && (sent.empty() || sent.front().print != print || Lost(sent.front()));
}

SaveOutcome SendSaves(SaveBook& book, DriveLine& line, const BackupPlace& place, const SaveSource& source, size_t keep, const fs::path& staging, double now) {
  SaveOutcome outcome;
  std::error_code ec;
  fs::create_directories(staging, ec);
  const fs::path packed = staging / (CleanName(source.unit) + ".zip");
  const auto give_up = [&](const KeptSave& save) {  // one that never got its name: only its unfinished file can be there
    if (!save.part.empty()) {
      const DriveResult gone = line.Run([&](NetDrive& drive) { return drive.Remove(save.part); });
      if (!gone && gone.problem != DriveProblem::Missing) {
        return gone;
      }
    }
    book.Drop(save);
    return DriveResult{};
  };

  // One that broke off, perhaps with Xenith itself.
  for (const KeptSave& half : Sent(book, place, source.unit)) {
    if (half.there) {
      continue;
    }
    Found found;
    if (outcome.result = IsAsSent(line, half, found); !outcome.result) {
      return outcome;
    }
    if (found == Found::Fine) {
      KeptSave whole = half;
      whole.there = true;
      whole.found = Found::Fine;
      book.Put(whole);
      outcome.sent = true;
    } else if (found == Found::Missing && fs::exists(packed, ec) && HashOf(packed, [&] { return line.going(); }) == half.hash) {
      if (outcome.result = Deliver(book, line, half, packed); outcome.result) {
        outcome.sent = true;
      } else if (outcome.result.problem == DriveProblem::Exists || outcome.result.problem == DriveProblem::Changed) {
        book.Drop(half);  // what is there now is not this phone's
      } else {
        return outcome;
      }
    } else if (!line.going()) {
      outcome.result = kStoppedHere;
      return outcome;
    } else if (outcome.result = give_up(half); !outcome.result) {
      return outcome;
    }
  }

  const std::string print = source.print();
  const std::vector<KeptSave> sent = Sent(book, place, source.unit);
  if (!print.empty() && (sent.empty() || sent.front().print != print || Lost(sent.front()))) {
    fs::remove(packed, ec);
    const fs::path making = packed.string() + ".part";
    fs::remove(making, ec);
    const std::string problem = source.pack(making);
    if (!line.going()) {
      outcome.result = kStoppedHere;
      return outcome;
    }
    if (source.print() != print) {  // it was written to while it was packed: half old, half new
      fs::remove(making, ec);
      outcome.changing = true;
      return outcome;
    }
    if (!problem.empty()) {
      fs::remove(making, ec);
      outcome.result = {DriveProblem::Local, problem};
      return outcome;
    }
    fs::rename(making, packed, ec);
    KeptSave save{.place = place, .unit = source.unit, .title = source.title, .print = print, .hash = HashOf(packed, [&] { return line.going(); }),
                  .size = ec ? 0 : fs::file_size(packed, ec), .when = now};
    if (save.hash.empty()) {
      outcome.result = line.going() ? DriveResult{DriveProblem::Local, "The packed saves could not be read on this phone."} : kStoppedHere;
      return outcome;
    }
    const std::string folder = place.Below(source.top + "/" + FolderName(source.console) + "/" + FolderName(source.title) + "/");
    for (int i = 1;; ++i) {  // never over a file that is there
      save.path = folder + DateName(now) + (i > 1 ? std::format(" {}", i) : "") + ".zip";
      RemoteFile there;
      outcome.result = line.Run([&](NetDrive& drive) { return drive.Look(save.path, there); });
      if (outcome.result.problem == DriveProblem::Missing) {
        break;
      }
      if (!outcome.result || i > 50) {
        return outcome;
      }
    }
    save.part = PartName(packed, save.path);
    book.Put(save);  // before the first byte goes: what is found there later is known to be this phone's
    if (outcome.result = Deliver(book, line, save, packed); !outcome.result) {
      if (outcome.result.problem == DriveProblem::Full) {
        const DriveResult full = outcome.result;
        give_up(save);
        fs::remove(packed, ec);
        outcome.result = full;
      } else if (outcome.result.problem == DriveProblem::Exists || outcome.result.problem == DriveProblem::Changed) {
        book.Drop(save);
      }
      return outcome;
    }
    outcome.sent = true;
  }
  fs::remove(packed, ec);

  // The oldest go, once the newest is known to be there as it was sent.
  std::vector<KeptSave> kept = Sent(book, place, source.unit);
  std::erase_if(kept, [](const KeptSave& one) { return !one.there || Lost(one); });
  if (kept.size() <= std::max<size_t>(keep, 1)) {
    return outcome;
  }
  Found found = outcome.sent ? Found::Fine : Found::Unknown;
  if (!outcome.sent) {
    if (outcome.result = IsAsSent(line, kept.front(), found); !outcome.result) {
      return outcome;
    }
  }
  if (found != Found::Fine) {
    KeptSave lost = kept.front();
    lost.found = found;
    book.Put(lost);  // sent anew the next time, and nothing older goes before that
    return outcome;
  }
  for (size_t i = std::max<size_t>(keep, 1); i < kept.size(); ++i) {
    if (outcome.result = IsAsSent(line, kept[i], found); !outcome.result) {
      return outcome;
    }
    if (found == Found::Fine) {
      if (outcome.result = line.Run([&](NetDrive& drive) { return drive.Remove(kept[i].path); }); !outcome.result && outcome.result.problem != DriveProblem::Missing) {
        return outcome;
      }
      outcome.result = {};
      ++outcome.removed;
    }
    book.Drop(kept[i]);  // one that somebody changed is theirs from now on
  }
  return outcome;
}

// ---- The lists on the drive ---

DriveResult WriteList(SaveBook& book, DriveLine& line, const BackupPlace& place, NSArray* games, const fs::path& staging) {
  NSMutableArray* saves = [NSMutableArray array];
  for (const KeptSave& one : book.All()) {
    if (one.place == place && one.there) {
      [saves addObject:@{@"path" : S(one.path), @"unit" : S(one.unit), @"title" : S(one.title), @"size" : @(one.size), @"sha256" : S(one.hash), @"when" : @(one.when)}];
    }
  }
  NSData* data = [NSJSONSerialization dataWithJSONObject:@{
    @"about" : @"What Xenith has sent to this folder, for a device that has to find it again. Deleting this file does not harm the backups.",
    @"format" : @1, @"device" : S(book.Device()), @"folder" : S(place.folder), @"saves" : saves, @"games" : games ?: @[]
  } options:NSJSONWritingPrettyPrinted | NSJSONWritingWithoutEscapingSlashes error:nil];
  std::error_code ec;
  fs::create_directories(staging, ec);
  const fs::path file = staging / "list.json";
  if (![data writeToFile:S(file.string()) atomically:YES]) {
    return {DriveProblem::Local, "This phone could not write its list."};
  }
  const std::string folder = place.Below(kLists), name = std::format("{} {:05}.json", book.Device(), book.NextList(place));
  const std::vector<std::string> before = book.ListsOf(place);
  std::vector<std::string> all = before;
  all.push_back(name);
  book.SetLists(place, all);
  DriveResult result = line.Run([&](NetDrive& drive) { return drive.MakeFolder(folder); });
  if (result) {
    result = line.Run([&](NetDrive& drive) { return drive.Send(file, folder + "/" + name, [&](uint64_t) { return line.going(); }); });
  }
  if (!result) {
    return result;
  }
  std::vector<std::string> left = {name};
  for (const std::string& old : before) {
    const DriveResult gone = line.Run([&](NetDrive& drive) { return drive.Remove(folder + "/" + old); });
    if (!gone && gone.problem != DriveProblem::Missing) {
      left.push_back(old);
    }
  }
  book.SetLists(place, left);
  fs::remove(file, ec);
  return {};
}

DriveResult ReadLists(DriveLine& line, const BackupPlace& place, const fs::path& staging, NSMutableArray<NSDictionary*>* lists) {
  std::vector<RemoteFile> files;
  const std::string folder = place.Below(kLists);
  DriveResult result = line.Run([&](NetDrive& drive) { return drive.List(folder, files); });
  if (result.problem == DriveProblem::Missing) {
    return {};
  }
  if (!result) {
    return result;
  }
  std::map<std::string, RemoteFile> newest;  // by device; their numbers have as many figures, so the names sort
  for (const RemoteFile& file : files) {
    if (!file.folder && file.name.size() >= 15 && file.name.ends_with(".json") && file.name[8] == ' ' && file.size < 200'000'000) {
      RemoteFile& one = newest[file.name.substr(0, 8)];
      one = one.name.empty() || one.name < file.name ? file : one;
    }
  }
  std::error_code ec;
  fs::create_directories(staging, ec);
  for (const auto& [device, file] : newest) {
    const fs::path here = staging / "read.json";
    fs::remove(here, ec);
    result = line.Run([&](NetDrive& drive) { return drive.Copy(folder + "/" + file.name, file, here, [&](uint64_t) { return line.going(); }); });
    if (!result && result.problem != DriveProblem::Missing && result.problem != DriveProblem::Changed) {
      return result;
    }
    if (NSDictionary* list = result ? ReadJSON(here) : nil; list && N(list[@"format"]) == 1) {
      [lists addObject:list];
    }
  }
  fs::remove(staging / "read.json", ec);
  return {};
}

// ---- Checking ---

Verdict CheckFiles(DriveLine& line, std::vector<KeptFile>& files, bool thorough, const std::function<fs::path(const KeptFile&)>& local,
                   const std::function<void(uint64_t)>& read) {
  if (files.empty()) {
    return {Found::Unknown, "Xenith did not note which files belong to it."};
  }
  size_t missing = 0, different = 0, fresh = 0;
  std::string one_missing, one_different;
  for (KeptFile& file : files) {
    RemoteFile there;
    const std::string name = fs::path(file.path).filename().string();
    DriveResult result = line.Look(file.path, there);
    if (result.problem == DriveProblem::Missing) {
      missing++ ? void() : void(one_missing = name);
      continue;
    }
    if (!result) {
      return {result.problem == DriveProblem::Stopped ? Found::Unknown : Found::Unreachable, result.text};
    }
    std::error_code ec;
    const fs::path here = local(file);
    const uint64_t size_here = here.empty() ? kAnySize : fs::file_size(here, ec);
    if (file.size == kAnySize && size_here != kAnySize && !ec) {
      file.size = size_here;
    }
    if (there.folder || (file.size != kAnySize && there.size != file.size)) {
      different++ ? void() : void(one_different = name);
      continue;
    }
    file.size = there.size;
    if (!thorough) {
      continue;
    }
    if (file.hash.empty() && size_here == there.size && !ec) {
      file.hash = HashOf(here, [&] { return line.going(); });
    }
    std::string hash;
    result = line.HashThere(file.path, there, hash, read);
    if (result.problem == DriveProblem::Changed) {
      different++ ? void() : void(one_different = name);
    } else if (result.problem == DriveProblem::Missing) {
      missing++ ? void() : void(one_missing = name);
    } else if (!result) {
      return {result.problem == DriveProblem::Stopped ? Found::Unknown : Found::Unreachable, result.text};
    } else if (file.hash.empty()) {
      file.hash = hash;
      ++fresh;
    } else if (file.hash != hash) {
      different++ ? void() : void(one_different = name);
    }
  }
  const auto say = [&](size_t count, const std::string& one, const std::string& what) {
    return files.size() == 1 ? "" : count == 1 ? one + " is " + what : std::format("{} of {} files are {}", count, files.size(), what);
  };
  if (missing) {
    return {Found::Missing, say(missing, one_missing, "missing")};
  }
  if (different) {
    return {Found::Different, say(different, one_different, "different")};
  }
  return {Found::Fine, fresh ? "It can be read. Nothing was left on this phone to compare it with; the next check compares it with today." : ""};
}

std::vector<KeptFile> SameFilesThere(DriveLine& line, const std::vector<fs::path>& given, const std::vector<std::vector<KeptFile>>& known,
                                     size_t* which, const std::function<void(uint64_t)>& read) {
  std::vector<fs::path> files;
  std::vector<uint64_t> sizes;
  std::error_code ec;
  const auto add = [&](const fs::path& file) {
    files.push_back(file);
    sizes.push_back(fs::file_size(file, ec));
  };
  for (const fs::path& each : given) {
    if (!fs::is_directory(each, ec)) {
      add(each);
      continue;
    }
    for (auto at = fs::recursive_directory_iterator(each, ec); !ec && at != fs::recursive_directory_iterator(); at.increment(ec)) {
      if (at->is_regular_file(ec) && !at->path().filename().string().starts_with(".")) {
        add(at->path());
      }
    }
  }
  std::ranges::sort(sizes);
  if (files.empty() || ec) {
    return {};
  }
  std::vector<std::string> hashes;
  for (const std::vector<KeptFile>& one : known) {
    std::vector<uint64_t> theirs;
    std::vector<std::string> prints;
    for (const KeptFile& file : one) {
      theirs.push_back(file.size);
      prints.push_back(file.hash);
    }
    std::ranges::sort(theirs);
    std::ranges::sort(prints);
    if (theirs != sizes || prints.front().empty()) {
      continue;
    }
    if (hashes.empty()) {
      for (const fs::path& file : files) {
        hashes.push_back(KeptHashOf(file, [&] { return line.going(); }, read));
        if (hashes.back().empty()) {
          return {};  // stopped, or it changed meanwhile
        }
      }
      std::ranges::sort(hashes);
    }
    if (hashes != prints) {
      continue;
    }
    std::vector<KeptFile> there = one;
    if (CheckFiles(line, there, false, [](const KeptFile&) { return fs::path(); }).found == Found::Fine) {
      if (which) {
        *which = size_t(&one - known.data());
      }
      return there;
    }
  }
  return {};
}

// ---- Putting saves back ---

DriveResult ListSaves(const SaveBook& book, DriveLine& line, const BackupPlace& place, NSArray<NSDictionary*>* lists, std::vector<SavedGame>& games) {
  games.clear();
  struct Note {
    std::string unit, hash;
    double when = 0;
    uint64_t size = 0;
    bool own = false;
  };
  std::map<std::string, Note> notes;  // by the path below the chosen folder: another device may name the drive otherwise
  const std::string front = place.Below("");
  for (NSDictionary* list in lists) {
    const std::string folder = T(list[@"folder"]);
    for (NSDictionary* one in [list[@"saves"] isKindOfClass:NSArray.class] ? list[@"saves"] : @[]) {
      std::string path = T(one[@"path"]);
      if (!folder.empty() && path.starts_with(folder + "/")) {
        path = path.substr(folder.size() + 1);
      }
      notes[path] = {T(one[@"unit"]), T(one[@"sha256"]), [one[@"when"] doubleValue], N(one[@"size"]), T(list[@"device"]) == book.Device()};
    }
  }
  for (const KeptSave& one : book.All()) {
    if (one.place == place && one.there && one.path.starts_with(front)) {
      notes[one.path.substr(front.size())] = {one.unit, one.hash, one.when, one.size, true};
    }
  }
  std::vector<RemoteFile> consoles;
  DriveResult result = line.Run([&](NetDrive& drive) { return drive.List(place.Below("Saves"), consoles); });
  if (!result) {
    return result.problem == DriveProblem::Missing ? DriveResult{} : result;
  }
  for (const RemoteFile& console : consoles) {
    std::vector<RemoteFile> titles;
    if (!console.folder) {
      continue;
    }
    if (result = line.Run([&](NetDrive& drive) { return drive.List(place.Below("Saves/" + console.name), titles); }); !result) {
      return result;
    }
    for (const RemoteFile& title : titles) {
      std::vector<RemoteFile> files;
      if (!title.folder) {
        continue;
      }
      const std::string folder = "Saves/" + console.name + "/" + title.name;
      if (result = line.Run([&](NetDrive& drive) { return drive.List(place.Below(folder), files); }); !result) {
        return result;
      }
      SavedGame game{console.name, title.name, {}};
      for (const RemoteFile& file : files) {
        if (file.folder || !file.name.ends_with(".zip")) {
          continue;
        }
        SavedVersion version{.path = place.Below(folder + "/" + file.name), .size = file.size, .when = DateOfName(file.name)};
        if (const auto note = notes.find(folder + "/" + file.name); note != notes.end() && note->second.size == file.size) {
          version.unit = note->second.unit;
          version.hash = note->second.hash;
          version.when = note->second.when;
          version.own = note->second.own;
        }
        version.when = version.when > 0 ? version.when : double(file.changed);
        game.versions.push_back(std::move(version));
      }
      std::ranges::sort(game.versions, std::greater{}, &SavedVersion::when);
      if (!game.versions.empty()) {
        games.push_back(std::move(game));
      }
    }
  }
  return {};
}

DriveResult ListShaders(const SaveBook& book, DriveLine& line, const std::vector<std::string>& near, const std::string& console, const std::string& title,
                        std::vector<SavedVersion>& versions) {
  versions.clear();
  std::set<std::string> folders;
  for (const std::string& path : near) {
    for (fs::path at = path;; at = at.parent_path()) {
      folders.insert(at.string());
      if (at.empty() || at == at.parent_path()) {
        break;
      }
    }
  }
  for (const std::string& folder : folders) {
    const std::string own = (folder.empty() ? "" : folder + "/") + "Shaders/" + FolderName(console) + "/" + FolderName(title);
    std::vector<RemoteFile> files;
    const DriveResult result = line.Run([&](NetDrive& drive) { return drive.List(own, files); });
    if (!result && (result.problem == DriveProblem::Unreachable || result.problem == DriveProblem::Stopped)) {
      return result;
    }
    for (const RemoteFile& file : files) {
      if (!result || file.folder || !file.name.ends_with(".zip")) {
        continue;
      }
      SavedVersion one{.path = own + "/" + file.name, .size = file.size, .when = DateOfName(file.name)};
      for (const KeptSave& kept : book.All()) {
        if (kept.path == one.path && kept.size == one.size && kept.there) {
          one.hash = kept.hash;
        }
      }
      one.when = one.when > 0 ? one.when : double(file.changed);
      versions.push_back(std::move(one));
    }
  }
  std::ranges::sort(versions, std::greater{}, &SavedVersion::when);
  versions.resize(std::min<size_t>(versions.size(), 3));
  return {};
}

DriveResult FetchSave(DriveLine& line, const SavedVersion& version, const fs::path& target) {
  std::error_code ec;
  fs::remove(target, ec);
  RemoteFile file;
  DriveResult result = line.Run([&](NetDrive& drive) { return drive.Look(version.path, file); });
  if (result) {
    result = line.Run([&](NetDrive& drive) { return drive.Copy(version.path, file, target, [&](uint64_t) { return line.going(); }); }, 5);
  }
  if (result && !version.hash.empty() && HashOf(target, [] { return true; }) != version.hash) {
    result = {DriveProblem::Changed, "This backup was changed on the drive since it was made. It was not used."};
  }
  if (!result) {
    fs::remove(target, ec);
  }
  return result;
}

}  // namespace xenith
