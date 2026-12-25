// Moments: while a clip is recorded, the state of the game about once a second, so that playing can begin anywhere in the
// clip. Xenith keeps them beside the clip (ios-app/capture.mm). A game begun from one is a visit: what the player had saved
// and where they had stopped stay as they are.
#import "retro.h"

namespace xr {

namespace {

constexpr size_t kMost = size_t(64) << 20;  // packed

struct Moment {
  double at = 0;  // CACurrentMediaTime
  NSData* state;
};

std::mutex g_lock;  // for the two below
std::vector<Moment> g_moments;
std::atomic<double> g_every{1};  // seconds between two; longer once a clip has become long
NSDictionary* g_head;             // main thread: what they are of; they outlive the game, as its clip is saved after it
std::atomic<double> g_seconds{0};  // how many of the last ones are kept; 0: none
double g_last = 0;  // the game's thread

struct Visit {
  NSString* game;
  const CoreKind* core = nullptr;
  std::vector<uint8_t> state;
};
Visit g_visit;
int g_tries = 0;  // the game's thread

dispatch_queue_t Packer() {
  static dispatch_queue_t const queue =
      dispatch_queue_create("org.xenith.moments", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
  return queue;
}

bool Allowed() {
  const Machine& machine = *g_run->machine;
  return !machine.heavy && !machine.large_states && strcmp(machine.id, "scummvm") != 0;
}

}  // namespace

bool Visiting() { return g_visit.game != nil; }
const CoreKind* VisitCore() { return g_visit.core; }
void EndVisit() { g_visit = {}; }

// The game's thread, after each picture.
void MomentsFrame() {
  if (g_visit.game && !g_visit.state.empty() && g_run->width && g_run->frames >= 8 && g_run->frames % 20 == 0) {  // some cores take none before
    if (LoadState(g_visit.state) || ++g_tries > 20) {
      const bool worked = g_tries <= 20;
      g_visit.state = {};
      g_run->can_undo = false;  // that would be the game's start
      dispatch_async(dispatch_get_main_queue(), ^{
        [g_screen say:worked ? @"Playing from the clip. Your own save stays as it is; to go on from here another time, save a state."
                             : @"This moment could not be loaded, so the game starts from its beginning. Your own save stays as it is."
              picture:nil];
      });
    }
    return;
  }
  const double keep = g_seconds;
  const double now = CACurrentMediaTime();
  if (keep <= 0 || now - g_last < g_every || !Allowed() || NetOn() || Hardcore()) {
    return;
  }
  g_last = now;
  auto state = std::make_shared<std::vector<uint8_t>>(State());
  if (state->empty()) {
    g_last = now + 10;
    return;
  }
  const double least = state->size() > (size_t(4) << 20) ? 4 : state->size() > (size_t(1) << 20) ? 2 : 1;
  dispatch_async(Packer(), ^{
    @autoreleasepool {
      NSData* packed = [[NSData dataWithBytesNoCopy:state->data() length:state->size() freeWhenDone:NO]
          compressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZFSE error:nil];
      std::lock_guard guard(g_lock);
      if (!packed || g_seconds <= 0) {
        return;
      }
      g_moments.push_back({now, packed});
      std::erase_if(g_moments, [&](const Moment& one) { return one.at < now - keep; });
      size_t all = 0;
      for (const Moment& one : g_moments) {
        all += one.state.length;
      }
      if (all > kMost) {  // every other one, and fewer from now on
        std::vector<Moment> fewer;
        for (size_t i = 0; i < g_moments.size(); i += 2) {
          fewer.push_back(g_moments[i]);
        }
        g_moments = std::move(fewer);
        g_every = std::min(g_every.load() * 2, 30.0);
      }
      g_every = std::max(g_every.load(), least);
    }
  });
}

void KeepMoments(double seconds) {
  if (seconds > 0 && !g_run) {
    return;
  }
  g_head = seconds > 0 ? @{@"version" : @1, @"machine" : @(g_run->machine->id), @"core" : @(g_run->kind->id), @"game" : g_run->path.lastPathComponent} : nil;
  if (g_seconds <= 0 || seconds <= 0) {
    dispatch_async(Packer(), ^{  // after a clip that is being written from them
      std::lock_guard guard(g_lock);
      g_moments.clear();
      g_every = 1;
    });
  }
  g_seconds = seconds;
}

void WriteMoments(double from, double to, NSString* file, void (^done)(bool)) {
  NSDictionary* head = g_head;
  if (!head) {
    done(false);
    return;
  }
  dispatch_async(Packer(), ^{  // after the ones that are still being packed
    std::vector<Moment> moments;  // the pictures' data is shared, not copied
    {
      std::lock_guard guard(g_lock);
      moments = g_moments;
    }
    NSMutableArray* states = [NSMutableArray array];
    const Moment* before = nullptr;  // the one the clip begins with
    for (const Moment& one : moments) {
      if (one.at <= from) {
        before = &one;
      } else if (one.at <= to) {
        [states addObject:@{@"at" : @(one.at - from), @"state" : one.state}];
      }
    }
    if (before && from - before->at < 6) {
      [states insertObject:@{@"at" : @0, @"state" : before->state} atIndex:0];
    }
    bool worked = false;
    if (states.count) {
      NSMutableDictionary* all = [head mutableCopy];
      all[@"states"] = states;
      worked = [[NSPropertyListSerialization dataWithPropertyList:all format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil] writeToFile:file atomically:YES];
    }
    dispatch_async(dispatch_get_main_queue(), ^{ done(worked); });
  });
}

// Whether the game can begin there; `problem` says why not. The state is read here, so nothing has to be waited for later.
bool BeginVisit(NSString* game, NSString* file, double at, NSString** problem) {
  *problem = @"The moments of this clip cannot be read.";
  NSData* data = [NSData dataWithContentsOfFile:file options:NSDataReadingMappedIfSafe error:nil];
  NSDictionary* all = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil] : nil;
  if (![all isKindOfClass:NSDictionary.class] || ![all[@"states"] isKindOfClass:NSArray.class] || ![all[@"core"] isKindOfClass:NSString.class]) {
    return false;
  }
  const Machine* machine = MachineFor(game);
  const CoreKind* core = nullptr;
  for (const CoreKind* one : machine ? machine->cores : std::array<const CoreKind*, 4>{}) {
    core = one && [all[@"core"] isEqualToString:@(one->id)] ? one : core;
  }
  if (!core) {
    *problem = @"This clip was recorded with another emulator core, which is not in this Xenith.";
    return false;
  }
  NSData* packed = nil;
  for (NSDictionary* one in all[@"states"]) {
    if ([one isKindOfClass:NSDictionary.class] && [one[@"at"] isKindOfClass:NSNumber.class] && [one[@"state"] isKindOfClass:NSData.class] &&
        (!packed || [one[@"at"] doubleValue] <= at + 0.05)) {
      packed = one[@"state"];
    }
  }
  NSData* state = [packed decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZFSE error:nil];
  if (!state.length) {
    return false;
  }
  const auto* bytes = static_cast<const uint8_t*>(state.bytes);
  g_visit = {[game copy], core, std::vector<uint8_t>(bytes, bytes + state.length)};
  g_tries = 0;
  *problem = nil;
  return true;
}

}  // namespace xr
