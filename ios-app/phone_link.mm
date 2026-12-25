#import "phone_link.h"

#import <CommonCrypto/CommonKeyDerivation.h>
#import <Network/Network.h>
#import <UIKit/UIKit.h>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <format>
#include <memory>

#import "arrivals.h"
#import "cloud_sync.h"
#import "dialogs.h"
#include "door_rules.h"
#import "downloads.h"
#import "emulators.h"
#import "game_facts.h"
#import "host.h"
#import "save_backup.h"
#import "save_history.h"
#import "switch_games.h"

namespace fs = std::filesystem;

namespace xenith {

namespace {

constexpr const char* kService = "_xenith-game._tcp";
constexpr uint32_t kPiece = 1 << 20, kLongestNote = 1 << 20;
constexpr int64_t kSpare = 300'000'000;

nw_parameters_t Way(const std::string& code) {
  // The code is short, so it is made dear to try all of them.
  uint8_t key[32];
  static const char salt[] = "org.xenith.phone-link.1";
  CCKeyDerivationPBKDF(kCCPBKDF2, code.data(), code.size(), reinterpret_cast<const uint8_t*>(salt), sizeof(salt) - 1, kCCPRFHmacAlgSHA256,
                       200'000, key, sizeof(key));
  dispatch_data_t secret = dispatch_data_create(key, sizeof(key), nil, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
  dispatch_data_t name = dispatch_data_create("xenith", 6, nil, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
  nw_parameters_t way = nw_parameters_create_secure_tcp(^(nw_protocol_options_t options) {
    sec_protocol_options_t tls = nw_tls_copy_sec_protocol_options(options);
    sec_protocol_options_add_pre_shared_key(tls, secret, name);
    sec_protocol_options_append_tls_ciphersuite(tls, tls_ciphersuite_t(0x00A8));  // TLS_PSK_WITH_AES_128_GCM_SHA256
  }, ^(nw_protocol_options_t options) {
    nw_tcp_options_set_enable_keepalive(options, true);
    nw_tcp_options_set_keepalive_idle_time(options, 5);
    nw_tcp_options_set_keepalive_interval(options, 3);
    nw_tcp_options_set_keepalive_count(options, 4);
  });
  nw_parameters_set_include_peer_to_peer(way, true);
  nw_parameters_prohibit_interface_type(way, nw_interface_type_cellular);
  return way;
}

double Now() { return CACurrentMediaTime(); }

// ---- What both ends share: notes (four bytes of length, then JSON) and plain bytes between them ---

struct Line {
  nw_connection_t to = nil;
  std::string got;
  bool closed = false;
};
using LineRef = std::shared_ptr<Line>;  // handed on as a copy: a block keeps only the address of a reference

void Close(const LineRef line) {
  if (line && !line->closed) {
    line->closed = true;
    nw_connection_cancel(line->to);
  }
}

dispatch_data_t Note(NSDictionary* json) {
  NSData* data = [NSJSONSerialization dataWithJSONObject:json options:0 error:nil];
  const uint32_t size = htonl(uint32_t(data.length));
  std::string all(reinterpret_cast<const char*>(&size), 4);
  all.append(static_cast<const char*>(data.bytes), data.length);
  return dispatch_data_create(all.data(), all.size(), nil, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
}

void Say(const LineRef line, NSDictionary* json, void (^then)(bool sent) = nil) {
  nw_connection_send(line->to, Note(json), NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t error) {
    if (then && !line->closed) {
      then(error == nil);
    }
  });
}

// The next note, or nil when the connection has gone.
void Hear(const LineRef line, void (^then)(NSDictionary* json)) {
  if (line->got.size() >= 4) {
    uint32_t size;
    memcpy(&size, line->got.data(), 4);
    size = ntohl(size);
    if (size > kLongestNote) {
      then(nil);
      return;
    }
    if (line->got.size() >= 4 + size_t(size)) {
      NSData* data = [NSData dataWithBytes:line->got.data() + 4 length:size];
      line->got.erase(0, 4 + size_t(size));
      id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
      then([json isKindOfClass:NSDictionary.class] ? json : nil);
      return;
    }
  }
  nw_connection_receive(line->to, 1, kPiece, ^(dispatch_data_t data, nw_content_context_t, bool, nw_error_t) {
    if (line->closed) {
      return;
    }
    if (!data) {
      then(nil);
      return;
    }
    dispatch_data_apply(data, ^bool(dispatch_data_t, size_t, const void* bytes, size_t size) {
      line->got.append(static_cast<const char*>(bytes), size);
      return true;
    });
    Hear(line, then);
  });
}

NSString* TextIn(NSDictionary* json, NSString* key) {
  id value = json[key];
  return [value isKindOfClass:NSString.class] ? value : @"";
}
uint64_t NumberIn(NSDictionary* json, NSString* key) {
  id value = json[key];
  return [value isKindOfClass:NSNumber.class] && [value doubleValue] >= 0 && [value doubleValue] < 1e15 ? [value unsignedLongLongValue] : 0;
}

struct Speed {
  double since = 0, rate = 0;
  uint64_t at = 0;
  double Of(uint64_t here) {
    const double now = Now();
    if (since == 0 || here < at) {
      since = now;
      at = here;
    } else if (now - since >= 1) {
      const double fresh = double(here - at) / (now - since);
      rate = rate > 0 ? rate * 0.6 + fresh * 0.4 : fresh;
      since = now;
      at = here;
    }
    return rate;
  }
};

// ---- The saves of one game, found again on the other phone ---

struct SavesOf {
  std::optional<SaveUnit> unit;
  std::string classic;  // "snes/Super Mario World (USA)"
  std::string shared;   // the emulator that keeps them together with others
};

SavesOf FindSaves(const Game& game) {
  SavesOf found;
  auto unit = SaveUnitOf(game);
  if (!unit) {
    return found;
  }
  if (unit->id != kClassics) {
    if (IsEmulated(game)) {
      found.shared = EmulatorName(game).UTF8String ?: "";
    }
    found.unit = std::move(unit);
    return found;
  }
  const std::string stem = fs::path(game.file).stem().string();
  for (const SaveUnit& one : ClassicUnits(*unit)) {
    const std::string& name = one.set->game;
    if (name == game.console + "/" + stem || (game.console == "3ds" && name.starts_with("3ds/") && one.title == game.title)) {
      found.unit = one;
      found.classic = name;
      break;
    }
  }
  return found;
}

std::optional<SaveUnit> UnitHere(const std::string& id, const std::string& classic, const std::string& title) {
  for (const SaveUnit& unit : SaveUnits()) {
    if (classic.empty() ? unit.id == id : unit.id == kClassics) {
      return classic.empty() ? unit : ClassicUnit(unit, classic, title);
    }
  }
  return std::nullopt;
}

// ---- The receiving phone ---

nw_listener_t g_door = nil;
std::string g_code;
int g_wrong = 0, g_opening = 0;
LinkState g_state;
Speed g_speed;
double g_told = 0;
void (^g_changed)(void) = nil;
void (^g_decide)(NSString*, void (^)(bool)) = nil;
LineRef g_line;
UIBackgroundTaskIdentifier g_task = UIBackgroundTaskInvalid;

struct Coming {
  std::string lot, title, game, kind, unit, classic;
  struct File {
    std::string path;
    uint64_t size = 0, here = 0;
  };
  std::vector<File> files;
  uint64_t save = 0;
  bool take_files = true, take_save = false, decided = false;
  size_t at = 0;
  int file = -1;
  std::string finished;  // the answer once all of it was imported, for a sender whose connection broke before it heard
  bool importing = false;
  ~Coming() {
    if (file >= 0) {
      close(file);
    }
  }
};
std::shared_ptr<Coming> g_coming;

void Tell(bool now) {
  if (g_changed && (now || Now() - g_told > 0.25)) {
    g_told = Now();
    g_changed();
  }
}

// iOS gives a little time when the player leaves Xenith for a moment.
void Hold(bool on) {
  UIApplication* app = UIApplication.sharedApplication;
  if (on && g_task == UIBackgroundTaskInvalid) {
    g_task = [app beginBackgroundTaskWithName:@"From phone to phone" expirationHandler:^{ Hold(false); }];
  } else if (!on && g_task != UIBackgroundTaskInvalid) {
    [app endBackgroundTask:g_task];
    g_task = UIBackgroundTaskInvalid;
  }
}

fs::path PartOf(const std::string& path) { return ArrivalFolder(g_coming->lot) / (path + ".arriving"); }
fs::path SaveFile() { return fs::path(NSTemporaryDirectory().UTF8String) / ("arriving-save-" + g_coming->lot + ".zip"); }
uint64_t SizeOf(const fs::path& file) {
  struct stat facts;
  return stat(file.c_str(), &facts) == 0 && S_ISREG(facts.st_mode) ? uint64_t(facts.st_size) : 0;
}

void Refuse(const LineRef line, NSString* why) {
  Log(std::string("from another phone, refused: ") + why.UTF8String);
  g_state.step = LinkState::Failed;
  g_state.text = why.UTF8String;
  Tell(true);
  Hold(false);
  Say(line, @{@"problem" : why});
}

void Finished(NSString* text, bool worked) {
  NSDictionary* answer = @{@"done" : @(worked), @"text" : text};
  NSData* data = [NSJSONSerialization dataWithJSONObject:answer options:0 error:nil];
  g_coming->finished.assign(static_cast<const char*>(data.bytes), data.length);
  g_coming->importing = false;
  g_state.step = worked ? LinkState::Done : LinkState::Failed;
  g_state.text = text.UTF8String;
  std::error_code ec;
  fs::remove(SaveFile(), ec);
  Log("from another phone, " + g_coming->title + ": " + text.UTF8String);
  Tell(true);
  Hold(false);
  if (g_line) {
    Say(g_line, answer);
  }
}

void PutSaves(NSString* before) {
  const std::string game = g_coming->game;
  if (!g_coming->take_save) {
    Finished(before, true);
    return;
  }
  const auto unit = UnitHere(g_coming->unit, g_coming->classic, g_coming->title);
  if (!unit) {
    Finished([before stringByAppendingString:@" Its saves could not be placed on this phone."], true);
    return;
  }
  RestoreKept(*unit, SaveFile(), ^(NSString* problem) {
    Finished(problem ? [NSString stringWithFormat:@"%@ Its saves were not taken: %@", before, problem]
                     : [before stringByAppendingString:@" Its saves are here too."], true);
  });
}

void ImportAll() {
  g_state.step = LinkState::Finishing;
  g_coming->importing = true;
  Tell(true);
  if (!g_coming->take_files) {
    PutSaves(@"The game was here already.");
    return;
  }
  ImportArrival(g_coming->lot, ^(std::vector<std::string> games, NSString* text, bool worked) {
    if (!worked) {
      Finished(text, false);
      return;
    }
    if (!games.empty() && !LibraryGame(g_state.game)) {
      g_state.game = games.front();
    }
    PutSaves([NSString stringWithFormat:@"%@ is ready to play.", Str(g_coming->title)]);
  });
}

void TakeNext(const LineRef line);

void Broke(const LineRef line) {
  if (line != g_line) {
    return;
  }
  Close(line);
  g_line = nullptr;
  if (g_coming && g_coming->file >= 0) {
    close(g_coming->file);
    g_coming->file = -1;
  }
  if (g_state.step == LinkState::Copying || g_state.step == LinkState::Asking) {
    g_state.step = LinkState::Connecting;  // the other phone comes back by itself
    g_state.speed = 0;
    Tell(true);
  }
}

void TakeBytes(const LineRef line, const std::string name, uint64_t left, void (^then)(void)) {
  if (left == 0) {
    then();
    return;
  }
  const auto write = ^bool(const char* bytes, size_t size) {
    while (size) {
      const ssize_t wrote = ::write(g_coming->file, bytes, size);
      if (wrote <= 0) {
        return false;
      }
      bytes += wrote;
      size -= size_t(wrote);
      g_state.here += uint64_t(wrote);
    }
    return true;
  };
  if (!line->got.empty()) {
    const size_t take = size_t(std::min<uint64_t>(left, line->got.size()));
    if (!write(line->got.data(), take)) {
      Refuse(line, @"The phone could not write the file. Is it full?");
      return;
    }
    line->got.erase(0, take);
    TakeBytes(line, name, left - take, then);
    return;
  }
  nw_connection_receive(line->to, 1, uint32_t(std::min<uint64_t>(left, kPiece)), ^(dispatch_data_t data, nw_content_context_t, bool, nw_error_t) {
    if (line->closed || line != g_line) {
      return;
    }
    if (!data) {
      Broke(line);
      return;
    }
    __block bool good = true;
    dispatch_data_apply(data, ^bool(dispatch_data_t, size_t, const void* bytes, size_t size) {
      return good = write(static_cast<const char*>(bytes), size);
    });
    if (!good) {
      Refuse(line, @"The phone could not write the file. Is it full?");
      return;
    }
    g_state.speed = g_speed.Of(g_state.here);
    Tell(false);
    TakeBytes(line, name, left - dispatch_data_get_size(data), then);
  });
}

bool OpenPart(const fs::path& part, uint64_t from) {
  std::error_code ec;
  fs::create_directories(part.parent_path(), ec);
  g_coming->file = open(part.c_str(), O_WRONLY | O_CREAT | O_CLOEXEC, 0644);
  return g_coming->file >= 0 && ftruncate(g_coming->file, off_t(from)) == 0 && lseek(g_coming->file, off_t(from), SEEK_SET) == off_t(from);
}

void TakeSave(const LineRef line) {
  if (!g_coming->take_save) {
    ImportAll();
    return;
  }
  if (!OpenPart(SaveFile(), 0)) {
    Refuse(line, @"The phone could not open the file.");
    return;
  }
  TakeBytes(line, "", g_coming->save, ^{
    close(g_coming->file);
    g_coming->file = -1;
    ImportAll();
  });
}

void TakeNext(const LineRef line) {
  auto& files = g_coming->files;
  while (g_coming->take_files && g_coming->at < files.size() && files[g_coming->at].here == files[g_coming->at].size) {
    ++g_coming->at;
  }
  if (!g_coming->take_files || g_coming->at >= files.size()) {
    TakeSave(line);
    return;
  }
  auto& file = files[g_coming->at];
  if (!OpenPart(PartOf(file.path), file.here)) {
    Refuse(line, @"The phone could not open the file.");
    return;
  }
  TakeBytes(line, file.path, file.size - file.here, ^{
    auto& whole = g_coming->files[g_coming->at];
    close(g_coming->file);
    g_coming->file = -1;
    std::error_code ec;
    fs::rename(PartOf(whole.path), ArrivalFolder(g_coming->lot) / whole.path, ec);
    whole.here = whole.size;
    TakeNext(line);
  });
}

// Says which files it needs and from where, and takes them.
void Begin(const LineRef line) {
  g_coming->at = 0;
  g_state.here = 0;
  uint64_t missing = 0;
  NSMutableArray* need = [NSMutableArray array];
  for (size_t i = 0; g_coming->take_files && i < g_coming->files.size(); ++i) {
    auto& file = g_coming->files[i];
    file.here = SizeOf(ArrivalFolder(g_coming->lot) / file.path) == file.size ? file.size : std::min(file.size, SizeOf(PartOf(file.path)));
    if (file.here == file.size && SizeOf(ArrivalFolder(g_coming->lot) / file.path) != file.size) {
      file.here = 0;  // all of it, but not closed: a little work, and no doubt
    }
    g_state.here += file.here;
    missing += file.size - file.here;
    if (file.here < file.size || file.size == 0) {
      [need addObject:@[ @(i), @(file.here) ]];
    }
  }
  if (int64_t(missing) + kSpare > RoomOnPhone()) {
    Refuse(line, [NSString stringWithFormat:@"There is not enough room on this phone: %@ more is needed.", ByteText(uint64_t(int64_t(missing) + kSpare - RoomOnPhone()))]);
    return;
  }
  g_state.size = g_coming->take_save ? g_coming->save : 0;
  for (const auto& file : g_coming->files) {
    g_state.size += g_coming->take_files ? file.size : 0;
  }
  g_state.step = LinkState::Copying;
  g_state.save = g_coming->take_save;
  g_speed = {};
  Tell(true);
  Hold(true);
  Say(line, @{@"need" : need, @"save" : @(g_coming->take_save)});
  TakeNext(line);
}

void Offered(const LineRef line, NSDictionary* offer) {
  const std::string lot = TextIn(offer, @"lot").UTF8String;
  if (!offer || ![[NSUUID alloc] initWithUUIDString:Str(lot)]) {
    Broke(line);
    return;
  }
  if (g_coming && g_coming->lot == lot && !g_coming->finished.empty()) {  // it did not hear the answer
    NSData* data = [NSData dataWithBytes:g_coming->finished.data() length:g_coming->finished.size()];
    Say(line, [NSJSONSerialization JSONObjectWithData:data options:0 error:nil]);
    return;
  }
  if (g_coming && g_coming->lot == lot && g_coming->importing) {
    return;  // Finished answers on this line
  }
  if (g_coming && g_coming->lot == lot && g_coming->decided) {
    Begin(line);
    return;
  }
  if (g_coming && g_coming->importing) {
    Say(line, @{@"problem" : @"That phone is still importing the game before. Try again in a moment."});
    return;
  }
  if (g_coming) {
    DropArrival(g_coming->finished.empty() ? g_coming->lot : "");
  }
  g_coming = std::make_shared<Coming>();
  Coming& coming = *g_coming;
  coming.lot = lot;
  coming.title = TextIn(offer, @"title").UTF8String;
  coming.game = TextIn(offer, @"game").UTF8String;
  coming.kind = TextIn(offer, @"kind").UTF8String;
  coming.unit = TextIn(offer, @"unit").UTF8String;
  coming.classic = SafePath(TextIn(offer, @"classic").UTF8String);
  coming.save = NumberIn(offer, @"save");
  g_state = {};
  g_state.title = coming.title;
  g_state.from = TextIn(offer, @"from").UTF8String;
  g_state.game = coming.game;
  g_state.step = LinkState::Asking;
  for (NSDictionary* file in [offer[@"files"] isKindOfClass:NSArray.class] ? offer[@"files"] : @[]) {
    if (![file isKindOfClass:NSDictionary.class]) {
      continue;
    }
    const std::string path = SafePath(TextIn(file, @"path").UTF8String);
    if (path.empty() || path.ends_with(".arriving")) {
      Refuse(line, @"A file of this game has a name that cannot be used.");
      return;
    }
    coming.files.push_back({path, NumberIn(file, @"size")});
  }
  const Game* here = LibraryGame(coming.game);
  if (coming.kind != "emulated" && !here) {
    Refuse(line, [NSString stringWithFormat:@"The Xenith on this phone does not have %@ built in.", Str(coming.title)]);
    return;
  }
  coming.take_files = !here || !GameIsReady(*here);
  if (!coming.take_files && !coming.save) {
    coming.decided = true;
    Finished(@"The game is on this phone already.", true);
    return;
  }
  Tell(true);
  const auto decided = ^(bool saves) {
    if (!g_coming || g_coming->lot != lot) {
      return;
    }
    g_coming->take_save = saves;
    g_coming->decided = true;
    if (!saves && !g_coming->take_files) {
      Finished(@"The game is on this phone already, and its saves were left as they are.", true);
    } else if (g_line) {
      Begin(g_line);
    } else {
      g_state.step = LinkState::Connecting;
      Tell(true);
    }
  };
  const auto unit = coming.save ? UnitHere(coming.unit, coming.classic, coming.title) : std::nullopt;
  if (!coming.save || !unit) {
    decided(coming.save > 0 && unit.has_value());
    return;
  }
  const SaveUnit own = *unit;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    const bool any = !UnitEntries(own, true).empty();
    dispatch_async(dispatch_get_main_queue(), ^{
      if (any && g_decide) {
        g_decide(Str(own.title), decided);
      } else {
        decided(!any);
      }
    });
  });
}

void NewCode() {
  g_code = std::format("{:06}", arc4random_uniform(1'000'000));
#if XENITH_PREVIEW
  g_code = g_wrong ? "654321" : "123456";  // for tests
#endif
  g_wrong = 0;
}

void StartDoor() {
  nw_listener_t mine = nw_listener_create(Way(g_code));
  g_door = mine;
  if (!mine) {
    g_state.step = LinkState::Failed;
    g_state.text = "Xenith could not open itself to other phones.";
    Tell(true);
    return;
  }
  const int opening = ++g_opening;
  nw_listener_set_advertise_descriptor(mine, nw_advertise_descriptor_create_bonjour_service(DeviceName().UTF8String, kService, nullptr));
  nw_listener_set_queue(mine, dispatch_get_main_queue());
  nw_listener_set_state_changed_handler(mine, ^(nw_listener_state_t state, nw_error_t error) {
    if (opening != g_opening) {
      return;
    }
    if (state == nw_listener_state_failed || (state == nw_listener_state_waiting && error)) {
      g_state.step = LinkState::Failed;
      g_state.text = "iOS does not let Xenith be seen by other phones. Look in Settings, Apps, Xenith whether Local Network is on.";
      Tell(true);
    }
  });
  nw_listener_set_new_connection_handler(mine, ^(nw_connection_t to) {
    const auto line = std::make_shared<Line>();
    line->to = to;
    __block bool ready = false;
    nw_connection_set_queue(to, dispatch_get_main_queue());
    nw_connection_set_state_changed_handler(to, ^(nw_connection_state_t state, nw_error_t error) {
      if (opening != g_opening) {
        Close(line);
      } else if (state == nw_connection_state_ready) {
        ready = true;
        Close(g_line);  // the same phone again, before the old connection was missed
        g_line = line;
        g_wrong = 0;
        Hear(line, ^(NSDictionary* offer) { offer ? Offered(line, offer) : Broke(line); });
      } else if (state == nw_connection_state_failed || (state == nw_connection_state_waiting && error)) {
        if (!ready && ++g_wrong >= 5) {  // the handshake fails with another code
          Log("the phone page has another code after five wrong ones");
          nw_listener_cancel(mine);
          NewCode();
          StartDoor();
          Tell(true);
        }
        Close(line);
        Broke(line);
      }
    });
    nw_connection_start(to);
  });
  nw_listener_start(mine);
}

// ---- The sending phone ---

nw_browser_t g_browser = nil;
std::vector<NearPhone> g_near;
std::vector<nw_endpoint_t> g_near_at;
void (^g_near_changed)(void) = nil;

struct Parcel {
  std::string lot, code, phone, game, kind, title, unit, classic, shared;
  nw_endpoint_t to = nil;
  std::vector<FileToSend> files;
  fs::path save;
  uint64_t save_size = 0;
  std::vector<std::pair<size_t, uint64_t>> need;
  bool send_save = false, was_ready = false;
  int tries = 0;
};
std::shared_ptr<Parcel> g_going;
LinkState g_send;
Speed g_send_speed;
double g_send_told = 0;
LineRef g_send_line;
void (^g_send_changed)(void) = nil;

void TellSend(bool now) {
  if (g_send_changed && (now || Now() - g_send_told > 0.25)) {
    g_send_told = Now();
    g_send_changed();
  }
}

void EndSend(LinkState::Step step, NSString* text) {
  Log(std::string("to another phone, ") + g_send.title + ": " + text.UTF8String);
  if (g_going && !g_going->save.empty()) {
    std::error_code ec;
    fs::remove(g_going->save, ec);
  }
  g_send.step = step;
  g_send.text = text.UTF8String;
  g_send.speed = 0;
  g_going = nullptr;
  Close(g_send_line);
  g_send_line = nullptr;
  Hold(false);
  TellSend(true);
}

void Connect();

void SendBroke(const LineRef line) {
  if (line != g_send_line || !g_going) {
    return;
  }
  Close(line);
  g_send_line = nullptr;
  if (!g_going->was_ready) {
    EndSend(LinkState::Failed, @"The other phone did not take the code. Look at it again: it changes after a few wrong ones.");
    return;
  }
  if (++g_going->tries > 15) {
    EndSend(LinkState::Failed, @"The connection to the other phone broke. Send the game again: what has arrived is not sent twice while its page is open.");
    return;
  }
  g_send.step = LinkState::Connecting;
  g_send.speed = 0;
  TellSend(true);
  const auto going = g_going;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    if (g_going == going && !g_send_line) {
      Connect();
    }
  });
}

void SendBytes(const LineRef line, NSFileHandle* file, uint64_t left, void (^then)(void)) {
  if (left == 0) {
    then();
    return;
  }
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSData* data = [file readDataUpToLength:size_t(std::min<uint64_t>(left, kPiece)) error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (line != g_send_line || line->closed) {
        return;
      }
      if (!data.length) {
        EndSend(LinkState::Failed, @"A file of the game could not be read on this phone.");
        return;
      }
      dispatch_data_t piece = dispatch_data_create(data.bytes, data.length, nil, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
      nw_connection_send(line->to, piece, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, false, ^(nw_error_t error) {
        if (line != g_send_line || line->closed) {
          return;
        }
        if (error) {
          SendBroke(line);
          return;
        }
        g_going->tries = 0;
        g_send.here += data.length;
        g_send.speed = g_send_speed.Of(g_send.here);
        TellSend(false);
#if XENITH_PREVIEW
        static bool broken = ![NSProcessInfo.processInfo.arguments containsObject:@"--breakonce"];
        if (!broken && g_send.here > 100'000'000) {
          broken = true;
          Log("test: the connection breaks");
          nw_connection_force_cancel(line->to);
          SendBroke(line);
          return;
        }
#endif
        SendBytes(line, file, left - data.length, then);
      });
    });
  });
}

void HearEnd(const LineRef line) {
  Hear(line, ^(NSDictionary* json) {
    if (line != g_send_line) {
      return;
    }
    if (!json) {
      SendBroke(line);
    } else if ([json[@"done"] isKindOfClass:NSNumber.class]) {
      EndSend([json[@"done"] boolValue] ? LinkState::Done : LinkState::Failed, TextIn(json, @"text"));
    } else {
      EndSend(LinkState::Failed, TextIn(json, @"problem").length ? TextIn(json, @"problem") : @"The other phone did not take the game.");
    }
  });
}

void SendNext(const LineRef line, size_t at) {
  if (at < g_going->need.size()) {
    const auto [index, from] = g_going->need[at];
    const FileToSend& file = g_going->files[index];
    NSFileHandle* handle = [NSFileHandle fileHandleForReadingAtPath:Str(file.file.string())];
    if (!handle || ![handle seekToOffset:from error:nil]) {
      EndSend(LinkState::Failed, @"A file of the game could not be read on this phone.");
      return;
    }
    SendBytes(line, handle, file.size - from, ^{ SendNext(line, at + 1); });
    return;
  }
  if (g_going->send_save && at == g_going->need.size()) {
    NSFileHandle* handle = [NSFileHandle fileHandleForReadingAtPath:Str(g_going->save.string())];
    SendBytes(line, handle, g_going->save_size, ^{ SendNext(line, at + 1); });
    return;
  }
  g_send.step = LinkState::Finishing;
  TellSend(true);
}

void Offer(const LineRef line) {
  NSMutableArray* files = [NSMutableArray array];
  for (const FileToSend& file : g_going->files) {
    [files addObject:@{@"path" : Str(file.path), @"size" : @(file.size)}];
  }
  Say(line, @{@"lot" : Str(g_going->lot), @"from" : DeviceName(), @"game" : Str(g_going->game), @"kind" : Str(g_going->kind), @"title" : Str(g_going->title),
              @"files" : files, @"save" : @(g_going->save_size), @"unit" : Str(g_going->unit), @"classic" : Str(g_going->classic)});
  Hear(line, ^(NSDictionary* json) {
    if (line != g_send_line) {
      return;
    }
    NSArray* need = json[@"need"];
    if (!json) {
      SendBroke(line);
      return;
    }
    if (![need isKindOfClass:NSArray.class]) {
      if (json[@"done"]) {
        EndSend([json[@"done"] boolValue] ? LinkState::Done : LinkState::Failed, TextIn(json, @"text"));
      } else {
        EndSend(LinkState::Failed, TextIn(json, @"problem").length ? TextIn(json, @"problem") : @"The other phone did not take the game.");
      }
      return;
    }
    g_going->need.clear();
    g_going->send_save = [json[@"save"] isKindOfClass:NSNumber.class] && [json[@"save"] boolValue] && g_going->save_size;
    uint64_t left = 0, all = g_going->send_save ? g_going->save_size : 0;
    for (const FileToSend& file : g_going->files) {
      all += file.size;
    }
    for (NSArray* one in need) {
      const uint64_t index = [one isKindOfClass:NSArray.class] && one.count == 2 ? [one[0] unsignedLongLongValue] : UINT64_MAX;
      if (index >= g_going->files.size() || [one[1] unsignedLongLongValue] > g_going->files[index].size) {
        EndSend(LinkState::Failed, @"The other phone asked for something else.");
        return;
      }
      g_going->need.push_back({size_t(index), [one[1] unsignedLongLongValue]});
      left += g_going->files[index].size - [one[1] unsignedLongLongValue];
    }
    left += g_going->send_save ? g_going->save_size : 0;
    g_send.size = need.count ? all : left;
    g_send.here = g_send.size - left;
    g_send.save = g_going->send_save;
    g_send.step = LinkState::Copying;
    g_send_speed = {};
    TellSend(true);
    HearEnd(line);  // it may also say in the middle that it cannot go on
    SendNext(line, 0);
  });
}

void Connect() {
  const auto line = std::make_shared<Line>();
  line->to = nw_connection_create(g_going->to, Way(g_going->code));
  g_send_line = line;
  const auto going = g_going;
  nw_connection_set_queue(line->to, dispatch_get_main_queue());
  nw_connection_set_state_changed_handler(line->to, ^(nw_connection_state_t state, nw_error_t error) {
    if (line != g_send_line) {
      return;
    }
    if (state == nw_connection_state_ready) {
      g_going->was_ready = true;
      g_send.step = LinkState::Asking;
      TellSend(true);
      Offer(line);
    } else if (state == nw_connection_state_failed || (state == nw_connection_state_waiting && error)) {
      SendBroke(line);
    }
  });
  nw_connection_start(line->to);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    if (line == g_send_line && g_going == going && g_send.step == LinkState::Connecting) {
      SendBroke(line);
    }
  });
}

}  // namespace

void OpenPhoneDoor(void (^changed)(void), void (^decide)(NSString*, void (^)(bool))) {
  g_changed = [changed copy];
  g_decide = [decide copy];
  if (g_door) {
    return;
  }
  g_state = {};
  NewCode();
  StartDoor();
}

void ClosePhoneDoor() {
  g_changed = nil;
  g_decide = nil;
  ++g_opening;
  if (g_door) {
    nw_listener_cancel(g_door);
    g_door = nil;
  }
  Close(g_line);
  g_line = nullptr;
  if (g_coming && !g_coming->importing) {
    DropArrival(g_coming->lot);
    g_coming = nullptr;
    Hold(false);
  }
}

NSString* PhoneDoorCode() { return Str(g_code.substr(0, 3) + " " + g_code.substr(3)); }
const LinkState& PhoneDoorState() { return g_state; }

void LookForPhones(void (^changed)(void)) {
  g_near_changed = [changed copy];
  if (g_browser) {
    return;
  }
  nw_parameters_t way = nw_parameters_create();
  nw_parameters_set_include_peer_to_peer(way, true);
  g_browser = nw_browser_create(nw_browse_descriptor_create_bonjour_service(kService, nullptr), way);
  nw_browser_t mine = g_browser;
  nw_browser_set_queue(mine, dispatch_get_main_queue());
  nw_browser_set_browse_results_changed_handler(mine, ^(nw_browse_result_t before, nw_browse_result_t now, bool) {
    if (mine != g_browser) {
      return;
    }
    const auto name = [](nw_browse_result_t result) -> std::string {
      nw_endpoint_t end = result ? nw_browse_result_copy_endpoint(result) : nil;  // holds the text
      const char* text = end ? nw_endpoint_get_bonjour_service_name(end) : nullptr;
      return text ? text : "";
    };
    const auto forget = [](const std::string& gone) {
      for (size_t i = 0; i < g_near.size(); ++i) {
        if (g_near[i].name == gone) {
          g_near.erase(g_near.begin() + long(i));
          g_near_at.erase(g_near_at.begin() + long(i));
          return;
        }
      }
    };
    forget(name(before));
    if (now) {
      forget(name(now));
      g_near.push_back({name(now)});
      g_near_at.push_back(nw_browse_result_copy_endpoint(now));
    }
    if (g_near_changed) {
      g_near_changed();
    }
  });
  nw_browser_start(mine);
}

void StopLooking() {
  g_near_changed = nil;
  if (g_browser) {
    nw_browser_cancel(g_browser);
    g_browser = nil;
  }
  g_near.clear();
  g_near_at.clear();
}

const std::vector<NearPhone>& NearPhones() { return g_near; }

ToSend WhatToSend(const Game& game) {
  ToSend all;
  for (const FileToSend& file : FilesToSend(GameFiles(game), "", IsSwitch(game) ? game.title_id : "game")) {
    all.size += file.size;
  }
  const SavesOf saves = FindSaves(game);
  all.saves = saves.unit && !UnitEntries(*saves.unit, true).empty();
  all.shared = saves.shared;
  return all;
}

void SendToPhone(const std::string& phone, const std::string& code, const Game& game, bool saves, void (^changed)(void)) {
  StopSending();
  g_send_changed = [changed copy];
  g_send = {};
  g_send.title = game.title;
  g_send.step = LinkState::Connecting;
  const auto near = std::ranges::find(g_near, phone, &NearPhone::name);
  if (near == g_near.end()) {
    EndSend(LinkState::Failed, @"That phone is no longer in reach.");
    return;
  }
  const auto going = std::make_shared<Parcel>();
  g_going = going;
  going->lot = NSUUID.UUID.UUIDString.UTF8String;
  going->phone = phone;
  going->code = CodeDigits(code);
  going->to = g_near_at[size_t(near - g_near.begin())];
  going->game = game.id;
  going->title = game.title;
  going->kind = IsEmulated(game) ? "emulated" : IsSwitch(game) ? "switch" : "port";
  going->files = FilesToSend(GameFiles(game), "", IsSwitch(game) ? game.title_id : "game");
  Hold(true);
  TellSend(true);
  const SavesOf found = saves ? FindSaves(game) : SavesOf{};
  if (!found.unit) {
    Connect();
    return;
  }
  going->unit = found.unit->id;
  going->classic = found.classic;
  going->save = fs::path(NSTemporaryDirectory().UTF8String) / ("going-save-" + going->lot + ".zip");
  const SaveUnit unit = *found.unit;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    int count = 0;
    const std::string problem = WriteBackup(going->save, {unit}, true, count);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g_going != going) {
        std::error_code ec;
        fs::remove(going->save, ec);
      } else if (!problem.empty()) {
        EndSend(LinkState::Failed, [@"Its saves could not be packed: " stringByAppendingString:Str(problem)]);
      } else {
        going->save_size = count ? SizeOf(going->save) : 0;
        Connect();
      }
    });
  });
}

void StopSending() {
  g_send_changed = nil;
  if (g_going) {
    EndSend(LinkState::Idle, @"stopped");
  }
}

const LinkState& SendState() { return g_send; }

}  // namespace xenith
