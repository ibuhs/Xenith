// Two players on two devices in one network. Both run the same game from the same state and send each other only their
// buttons, for a few frames ahead; a frame is run once both players' are there. Now and then the states are compared, and
// the guest's is replaced when they differ.

#import "discs.h"
#import "menu.h"

#include <arpa/inet.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <netdb.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>
#include <zlib.h>

using namespace xr;

#pragma clang diagnostic ignored "-Wdeprecated-declarations"  // NSNetService: a few lines instead of a hundred

@interface RetroFinder : NSObject <NSNetServiceBrowserDelegate, NSNetServiceDelegate>
@property(nonatomic) NSMutableArray<NSNetService*>* found;
@end

namespace xr {
namespace {

constexpr uint32_t kDelay = 3, kCompare = 120, kProtocol = 1;
constexpr uint16_t kPort = 55441;
NSString* const kService = @"_xenith-retro._tcp";

std::atomic<bool> g_net{false};
std::atomic<int> g_listener{-1};
NSNetService* g_told;
RetroFinder* g_finder;
NSNetServiceBrowser* g_browser;

struct Link {  // the game's thread, once g_net is set
  int fd = -1;
  bool host = false;
  uint32_t frame = 0;
  bool sent = false;  // this frame's buttons are on their way
  std::map<uint32_t, uint16_t> mine, theirs;
  std::map<uint32_t, uint32_t> sums, their_sums;
  std::vector<uint8_t> in;
  uint32_t state_frame = 0;
  std::vector<uint8_t> state;  // from the host, for state_frame
  int replaced = 0;
};
Link g_link;

struct Head {
  uint32_t kind, length;
};
enum : uint32_t { kHello = 1, kStart, kNo, kButtons, kSum, kState };

bool SendAll(int fd, const void* data, size_t size) {
  const auto* at = static_cast<const uint8_t*>(data);
  while (size) {
    const ssize_t sent = send(fd, at, size, 0);
    if (sent > 0) {
      at += sent;
      size -= size_t(sent);
    } else if (sent < 0 && (errno == EAGAIN || errno == EINTR)) {
      pollfd ready{fd, POLLOUT, 0};
      if (poll(&ready, 1, 5000) <= 0) {
        return false;
      }
    } else {
      return false;
    }
  }
  return true;
}
bool SendTo(int fd, uint32_t kind, const std::vector<uint8_t>& body) {
  std::vector<uint8_t> all(sizeof(Head) + body.size());
  const Head head{kind, uint32_t(body.size())};
  memcpy(all.data(), &head, sizeof(head));
  if (!body.empty()) {
    memcpy(all.data() + sizeof(head), body.data(), body.size());
  }
  return SendAll(fd, all.data(), all.size());
}
bool SendTwo(uint32_t kind, uint32_t a, uint32_t b) {
  const uint32_t both[2] = {a, b};
  const auto* bytes = reinterpret_cast<const uint8_t*>(both);
  return SendTo(g_link.fd, kind, {bytes, bytes + sizeof(both)});
}

// While two devices get to know each other, on a thread of its own: waits.
bool Receive(int fd, uint32_t& kind, std::vector<uint8_t>& body) {
  const auto all = [fd](void* to, size_t size) {
    auto* at = static_cast<uint8_t*>(to);
    while (size) {
      pollfd ready{fd, POLLIN, 0};
      if (poll(&ready, 1, 15000) <= 0) {
        return false;
      }
      const ssize_t got = recv(fd, at, size, 0);
      if (got <= 0) {
        return false;
      }
      at += got;
      size -= size_t(got);
    }
    return true;
  };
  Head head;
  if (!all(&head, sizeof(head)) || head.length > (32u << 20)) {
    return false;
  }
  kind = head.kind;
  body.resize(head.length);
  return body.empty() || all(body.data(), body.size());
}

void Ready(int fd) {
  const int on = 1;
  setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, sizeof(on));
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
}

std::vector<uint8_t> Hello() {  // what has to be the same on both
  const uint32_t rom = !g_run->rom ? Fingerprint(g_run->path) : uint32_t(crc32(0, static_cast<const Bytef*>(g_run->rom.bytes), uInt(g_run->rom.length)));
  NSString* text = [NSString stringWithFormat:@"%u %08x %s", kProtocol, rom, g_run->kind->id];
  return {text.UTF8String, text.UTF8String + strlen(text.UTF8String)};
}

void Begin(int fd, bool host) {  // the game's thread
  fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
  g_link = Link{};
  g_link.fd = fd;
  g_link.host = host;
  g_run->core->retro_cheat_reset();
  g_net = true;
  Trace(host ? @"netplay: somebody joined" : @"netplay: joined");
  dispatch_async(dispatch_get_main_queue(), ^{
    g_run->speed = 1;
    g_run->slow = 1;
    ApplySpeed();
    [RetroMenu.current close];
    [g_screen say:host ? @"Somebody joined: you are player 1" : @"Joined: you are player 2" picture:nil];
  });
}

void End(NSString* why) {  // the game's thread
  if (!g_net.exchange(false)) {
    return;
  }
  close(g_link.fd);
  Trace([NSString stringWithFormat:@"netplay ended at frame %u, the state replaced %d times: %@", g_link.frame, g_link.replaced, why]);
  g_link = Link{};
  dispatch_async(dispatch_get_main_queue(), ^{
    if (g_run) {
      ApplyOptions();
      ApplyCheats();
      [g_screen say:why picture:nil];
    }
  });
}

// Reads what has come. False: the other is gone.
bool Pump(int wait) {
  pollfd ready{g_link.fd, POLLIN, 0};
  if (poll(&ready, 1, wait) > 0) {
    uint8_t buffer[65536];
    for (;;) {
      const ssize_t got = recv(g_link.fd, buffer, sizeof(buffer), 0);
      if (got > 0) {
        g_link.in.insert(g_link.in.end(), buffer, buffer + got);
        if (size_t(got) == sizeof(buffer)) {
          continue;
        }
      } else if (got == 0 || (errno != EAGAIN && errno != EINTR)) {
        return false;
      }
      break;
    }
  }
  size_t at = 0;
  auto& in = g_link.in;
  while (in.size() - at >= sizeof(Head)) {
    Head head;
    memcpy(&head, in.data() + at, sizeof(head));
    if (head.length > (32u << 20)) {
      return false;
    }
    if (in.size() - at - sizeof(head) < head.length) {
      break;
    }
    const uint8_t* body = in.data() + at + sizeof(head);
    uint32_t two[2] = {};
    memcpy(two, body, std::min<size_t>(sizeof(two), head.length));
    if (head.kind == kButtons) {
      g_link.theirs[two[0]] = uint16_t(two[1]);
    } else if (head.kind == kSum) {
      g_link.their_sums[two[0]] = two[1];
    } else if (head.kind == kState && head.length > 4) {
      g_link.state_frame = two[0];
      g_link.state.assign(body + 4, body + head.length);
    }
    at += sizeof(head) + head.length;
  }
  in.erase(in.begin(), in.begin() + long(at));
  return true;
}

void RunWith(uint32_t frame) {
  const auto of = [frame](const std::map<uint32_t, uint16_t>& from) {
    const auto found = from.find(frame);
    return found == from.end() ? uint16_t(0) : found->second;
  };
  g_run->polled = {of(g_link.host ? g_link.mine : g_link.theirs), of(g_link.host ? g_link.theirs : g_link.mine), 0, 0};
  g_run->core->retro_run();
}

void Compare() {
  Link& link = g_link;
  if (link.frame % kCompare == 0) {
    // The console's memory, not a state: Nestopia's holds a counter that loading does not set, and saving one changes bsnes a little.
    const Core& core = *g_run->core;
    const auto* memory = static_cast<const uint8_t*>(core.retro_get_memory_data(RETRO_MEMORY_SYSTEM_RAM));
    const size_t size = memory ? core.retro_get_memory_size(RETRO_MEMORY_SYSTEM_RAM) : 0;
    const auto state = size ? std::vector<uint8_t>(memory, memory + size) : State();
    const auto sum = uint32_t(crc32(0, state.data(), uInt(state.size())));
    if (link.host) {
      link.sums[link.frame] = sum;
    } else {
      SendTwo(kSum, link.frame, sum);
    }
  }
  for (auto each = link.their_sums.begin(); link.host && each != link.their_sums.end();) {
    const auto own = link.sums.find(each->first);
    if (own == link.sums.end()) {
      ++each;
      continue;
    }
    if (own->second != each->second && link.replaced < 20) {  // more often: they never agree, and it would only stutter
      ++link.replaced;
      Trace([NSString stringWithFormat:@"netplay: different at frame %u", each->first]);
      const auto state = State();
      std::vector<uint8_t> body(4 + state.size());
      memcpy(body.data(), &link.frame, 4);
      memcpy(body.data() + 4, state.data(), state.size());
      SendTo(link.fd, kState, body);
      g_run->core->retro_unserialize(state.data(), state.size());  // as the other does: loading a state can itself change small things
      link.their_sums.clear();
      link.sums.clear();
      return;
    }
    link.sums.erase(own);
    each = link.their_sums.erase(each);
  }
}

NSString* Address() {
  NSString* found = nil;
  ifaddrs* all = nullptr;
  getifaddrs(&all);
  for (ifaddrs* each = all; each; each = each->ifa_next) {
    if (each->ifa_addr && each->ifa_addr->sa_family == AF_INET && strncmp(each->ifa_name, "en", 2) == 0) {
      char text[INET_ADDRSTRLEN];
      inet_ntop(AF_INET, &reinterpret_cast<sockaddr_in*>(each->ifa_addr)->sin_addr, text, sizeof(text));
      found = found ?: @(text);
    }
  }
  freeifaddrs(all);
  return found;
}

void StopHosting() {
  const int listener = g_listener.exchange(-1);
  if (listener >= 0) {
    shutdown(listener, SHUT_RDWR);
    close(listener);
  }
  [g_told stop];
  g_told = nil;
}

void Host() {
  const int listener = socket(AF_INET, SOCK_STREAM, 0), on = 1;
  setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &on, sizeof(on));
  sockaddr_in at{};
  at.sin_family = AF_INET;
  at.sin_port = htons(kPort);
  if (bind(listener, reinterpret_cast<sockaddr*>(&at), sizeof(at)) || listen(listener, 1)) {
    close(listener);
    Tell(@"No game can be offered: the network is not free");
    return;
  }
  g_listener = listener;
  g_told = [[NSNetService alloc] initWithDomain:@"" type:kService name:TitleOf(g_run->path) port:kPort];
  [g_told publish];
  const auto hello = Hello();
  std::thread([listener, hello] {
    while (g_listener == listener) {
      const int fd = accept(listener, nullptr, nullptr);
      if (fd < 0) {
        return;
      }
      Ready(fd);
      uint32_t kind = 0;
      std::vector<uint8_t> body;
      if (!Receive(fd, kind, body) || kind != kHello || body != hello) {
        const char no[] = "The other device has another game file or core.";
        SendTo(fd, kNo, {no, no + strlen(no)});
        close(fd);
        continue;
      }
      dispatch_async(dispatch_get_main_queue(), ^{
        if (!g_run || g_listener != listener) {
          close(fd);
          return;
        }
        StopHosting();
        NSDictionary* options = Setting([@"Core " stringByAppendingString:@(ChosenCore().id)]) ?: @{};
        NSData* text = [NSJSONSerialization dataWithJSONObject:options options:0 error:nil];
        const auto* bytes = static_cast<const uint8_t*>(text.bytes);
        const std::vector<uint8_t> words(bytes, bytes + text.length);
        Later([fd, words] {
          g_run->core->retro_cheat_reset();
          const auto state = State();
          std::vector<uint8_t> all(4 + words.size() + state.size());
          const auto length = uint32_t(words.size());
          memcpy(all.data(), &length, 4);
          std::copy(words.begin(), words.end(), all.begin() + 4);
          std::copy(state.begin(), state.end(), all.begin() + 4 + long(words.size()));
          if (state.empty() || !SendTo(fd, kStart, all)) {
            close(fd);
            return;
          }
          g_run->core->retro_unserialize(state.data(), state.size());  // both go on from a loaded state
          Begin(fd, true);
        });
      });
      return;
    }
  }).detach();
}

void Join(NSString* address, int port) {
  Tell(@"Joining…");
  const auto hello = Hello();
  std::thread([address, port, hello] {
    const auto fail = [](NSString* why) { dispatch_async(dispatch_get_main_queue(), ^{ Tell(why); }); };
    addrinfo like{}, *found = nullptr;
    like.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(address.UTF8String, @(port).stringValue.UTF8String, &like, &found) || !found) {
      fail(@"There is no such device");
      return;
    }
    const int fd = socket(found->ai_family, SOCK_STREAM, 0);
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
    connect(fd, found->ai_addr, found->ai_addrlen);
    freeaddrinfo(found);
    pollfd ready{fd, POLLOUT, 0};
    int error = 0;
    socklen_t size = sizeof(error);
    if (poll(&ready, 1, 6000) <= 0 || getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) || error) {
      close(fd);
      fail(@"The other device did not answer");
      return;
    }
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK);
    Ready(fd);
    uint32_t kind = 0;
    std::vector<uint8_t> body;
    if (!SendTo(fd, kHello, hello) || !Receive(fd, kind, body)) {
      close(fd);
      fail(@"The other device did not answer");
      return;
    }
    uint32_t length = 0;
    if (kind == kStart && body.size() > 4) {
      memcpy(&length, body.data(), 4);
    }
    if (kind != kStart || length > body.size() - 4) {
      close(fd);
      fail(kind == kNo ? [[NSString alloc] initWithBytes:body.data() length:body.size() encoding:NSUTF8StringEncoding] : @"The other device did not answer");
      return;
    }
    NSDictionary* options = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:body.data() + 4 length:length] options:0 error:nil];
    const std::vector<uint8_t> state(body.begin() + 4 + long(length), body.end());
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!g_run) {
        close(fd);
        return;
      }
      BorrowOptions([options isKindOfClass:NSDictionary.class] ? options : @{});
      Later([fd, state] {
        g_run->undo = State();
        g_run->can_undo = !g_run->undo.empty();
        g_run->core->retro_cheat_reset();
        g_run->core->retro_run();  // which is where the core takes the host's options
        if (!g_run->core->retro_unserialize(state.data(), state.size())) {
          close(fd);
          return;
        }
        Begin(fd, false);
      });
    });
  }).detach();
}

void Find() {
  if (g_browser) {
    return;
  }
  g_finder = [RetroFinder new];
  g_finder.found = [NSMutableArray array];
  g_browser = [NSNetServiceBrowser new];
  g_browser.delegate = g_finder;
  [g_browser searchForServicesOfType:kService inDomain:@""];
}
void StopFinding() {
  [g_browser stop];
  g_browser = nil;
  g_finder = nil;
}

}  // namespace

bool NetOn() { return g_net; }

bool NetFrame() {
  Link& link = g_link;
  if (!link.sent) {
    const uint16_t mask = g_run->pads[0];
    link.mine[link.frame + kDelay] = mask;
    if (!SendTwo(kButtons, link.frame + kDelay, mask)) {
      End(@"The other player is gone");
      return false;
    }
    link.sent = true;
  }
  if (!Pump(0)) {
    End(@"The other player is gone");
    return false;
  }
  for (int waited = 0; link.frame >= kDelay && !link.theirs.contains(link.frame); waited += 10) {
    if (g_run->quit || g_run->paused || !g_net) {
      return false;  // this frame is tried again
    }
    if (waited == 1500) {
      dispatch_async(dispatch_get_main_queue(), ^{ [g_screen say:@"Waiting for the other player" picture:nil]; });
    }
    if (!Pump(10)) {
      End(@"The other player is gone");
      return false;
    }
  }
  if (!link.state.empty() && link.state_frame <= link.frame) {
    g_run->core->retro_unserialize(link.state.data(), link.state.size());
    const bool muted = g_run->sound->muted.exchange(true);
    for (uint32_t frame = link.state_frame; frame < link.frame; ++frame) {
      RunWith(frame);
    }
    g_run->sound->muted = muted;
    link.state.clear();
    ++link.replaced;
  }
  RunWith(link.frame);
  link.sent = false;
  ++link.frame;
  if (link.frame > 600) {
    link.mine.erase(link.mine.begin(), link.mine.lower_bound(link.frame - 600));
    link.theirs.erase(link.theirs.begin(), link.theirs.lower_bound(link.frame - 600));
  }
  Compare();
  return true;
}

void NetStop() {
  StopHosting();
  StopFinding();
  if (g_net) {
    if (g_run && !g_run->quit) {
      Later([] { End(@"Netplay ended"); });
    } else {
      g_net = false;
      close(g_link.fd);
      Trace([NSString stringWithFormat:@"netplay ended at frame %u, the state replaced %d times", g_link.frame, g_link.replaced]);
      g_link = Link{};
    }
  }
}

RetroPage* NetPage() {
  if (!g_net) {
    Find();
  }
  return [RetroPage title:@"Netplay" rows:^NSArray* {
    NSMutableArray* rows = [NSMutableArray array];
    if (g_net) {
      return @[ [RetroMenuRow heading:@"You are playing with somebody. While this menu is open the other waits."],
                [RetroMenuRow title:@"End Netplay" symbol:@"xmark" value:nil action:^{
                  NetStop();
                  [RetroMenu.current close];
                }] ];
    }
    [rows addObject:[RetroMenuRow heading:@"Two players on two devices with Xenith, in the same Wi-Fi network. Both start the same game file with the same core; "
                                          @"one offers the game, the other joins and goes on where the first is. States, rewind, cheats and speed are off meanwhile."]];
    if (g_listener >= 0) {
      [rows addObject:[RetroMenuRow title:@"Waiting for the Other Player…" symbol:@"antenna.radiowaves.left.and.right" value:Address() action:^{
        StopHosting();
        [RetroMenu.current reload];
      }]];
      [rows addObject:[RetroMenuRow heading:@"Choose it again to stop. The game goes on when the other has joined."]];
      return rows;
    }
    [rows addObject:[RetroMenuRow title:@"Offer This Game" symbol:@"antenna.radiowaves.left.and.right" value:nil action:^{
      Host();
      [RetroMenu.current reload];
    }]];
    [rows addObject:[RetroMenuRow heading:@"Join"]];
    for (NSNetService* each in g_finder.found) {
      [rows addObject:[RetroMenuRow title:each.name symbol:@"person.2.fill" value:each.hostName action:^{
        if (each.hostName) {
          Join(each.hostName, int(each.port));
        }
      }]];
    }
    [rows addObject:[RetroMenuRow title:@"Join by Address…" symbol:@"network" value:nil action:^{
      Ask(@"Join", @"The address the other device shows while it waits.", @[ @"Address" ], @[ [Kept() stringForKey:@"Net address"] ?: @"" ], ^(NSArray<NSString*>* said) {
        if (said[0].length) {
          [Kept() setObject:said[0] forKey:@"Net address"];
          Join(said[0], kPort);
        }
      });
    }]];
    return rows;
  }];
}

}  // namespace xr

@implementation RetroFinder
- (void)netServiceBrowser:(NSNetServiceBrowser*)browser didFindService:(NSNetService*)service moreComing:(BOOL)more {
  service.delegate = self;
  [self.found addObject:service];
  [service resolveWithTimeout:5];
  [RetroMenu.current reload];
}
- (void)netServiceBrowser:(NSNetServiceBrowser*)browser didRemoveService:(NSNetService*)service moreComing:(BOOL)more {
  [self.found removeObject:service];
  [RetroMenu.current reload];
}
- (void)netServiceDidResolveAddress:(NSNetService*)service {
  [RetroMenu.current reload];
}
@end
