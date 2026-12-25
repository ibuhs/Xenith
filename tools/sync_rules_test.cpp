// Plays two devices against each other through a cloud, with every order of playing, syncing and deciding, and checks
// that the main one's saves only change when its player says so, and that nothing anybody saved is lost.
//   clang++ -std=c++23 -O1 -Iios-app tools/sync_rules_test.cpp ios-app/sync_rules.cpp -o /tmp/t && /tmp/t [store file ...]
#include <cstdio>
#include <cstring>
#include <set>

#include "sync_rules.h"

using namespace xenith;

static int g_failed = 0;
static void Check(bool good, const char* what) {
  if (!good && ++g_failed < 20) std::printf("FAILED  %s\n", what);
}

struct Device {
  std::string here, agreed, declined;
  std::string published;
  bool withdrawn = false;
  std::set<std::string> kept;  // its history
};

// What each device does in one sync, as save_history.mm does it.
static void SyncMain(Device& main) { if (!main.here.empty()) main.published = main.here; }
static bool SyncFollower(Device& me, const Device& main) {
  const SyncStep step = FollowStep(me.here, main.published, me.agreed);
  if (step == SyncStep::Take) {
    if (!me.here.empty()) me.kept.insert(me.here);
    me.here = me.agreed = main.published;
  }
  if (!me.here.empty() && me.here != main.published && me.here != me.agreed) { me.published = me.here; me.withdrawn = false; }
  if (me.here == main.published) { me.agreed = me.here; me.withdrawn = true; }
  return step == SyncStep::Choose;
}

static std::vector<uint8_t> Store(std::initializer_list<uint64_t> keys, uint8_t version = 1, size_t tail = 0) {
  std::vector<uint8_t> out = {'X', 'E', 'S', 'H', version, 0, 0, 0};
  for (uint64_t key : keys) {
    const uint32_t words = 1 + key % 3;
    const size_t at = out.size();
    out.resize(at + 12 + words * 4, uint8_t(key));
    std::memcpy(&out[at], &key, 8); std::memcpy(&out[at + 8], &words, 4);
  }
  out.resize(out.size() + tail, 7);
  return out;
}

int main(int count, char** files) {
  constexpr int kActs = 8, kLength = 7;
  long runs = 0;
  long all = 1; for (int i = 0; i < kLength; ++i) all *= kActs;
  for (int start = 0; start < 4; ++start) {
    for (long code = 0; code < all; ++code, ++runs) {
      Device duo, other;
      std::set<std::string> made;
      int number = 0;
      if (start & 1) made.insert(duo.here = "duo-old");
      if (start & 2) made.insert(other.here = "other-old");
      long rest = code;
      for (int i = 0; i < kLength; ++i, rest /= kActs) {
        const std::string before = duo.here;
        bool allowed = false;
        switch (rest % kActs) {
          case 0: allowed = true; if (!duo.here.empty()) duo.kept.insert(duo.here); made.insert(duo.here = "duo" + std::to_string(number++)); break;
          case 1: if (!other.here.empty()) other.kept.insert(other.here); made.insert(other.here = "other" + std::to_string(number++)); break;
          case 2: SyncMain(duo); break;
          case 3: SyncFollower(other, duo); break;
          case 4:  // the player takes the other's on the main device
            if (OfferStep(duo.here, other.published, duo.declined, other.withdrawn) == SyncStep::Choose) {
              allowed = true; if (!duo.here.empty()) duo.kept.insert(duo.here); duo.here = other.published;
            } break;
          case 5:  // or refuses it
            if (OfferStep(duo.here, other.published, duo.declined, other.withdrawn) == SyncStep::Choose) {
              duo.declined = other.published;
              Check(OfferStep(duo.here, other.published, duo.declined, false) == SyncStep::Nothing, "asked again about the same saves");
            } break;
          case 6:  // the player of the other device takes the main one's
            if (FollowStep(other.here, duo.published, other.agreed) == SyncStep::Choose) {
              other.kept.insert(other.here); other.here = other.agreed = duo.published;
            } break;
          case 7:  // or keeps their own
            if (FollowStep(other.here, duo.published, other.agreed) == SyncStep::Choose) {
              other.agreed = duo.published;
              Check(FollowStep(other.here, duo.published, other.agreed) == SyncStep::Nothing, "asked again on the other device");
            } break;
        }
        Check(allowed || duo.here == before, "the main device's saves changed by themselves");
        for (const std::string& one : made) {
          Check(duo.here == one || other.here == one || duo.kept.count(one) || other.kept.count(one), "saves were lost");
        }
      }
      // A main device that has saved reaches a new one without a question.
      Device fresh; SyncMain(duo);
      Check(!SyncFollower(fresh, duo) && fresh.here == duo.here, "a new device did not get everything");
    }
  }
  // The rules themselves
  Check(FollowStep("", "", "") == SyncStep::Nothing, "nothing anywhere");
  Check(FollowStep("mine", "", "") == SyncStep::Nothing, "an empty cloud empties a device");
  Check(FollowStep("mine", "", "mine") == SyncStep::Nothing, "a cloud that lost its files empties a device");
  Check(FollowStep("mine", "main", "") == SyncStep::Choose, "own saves replaced without asking");
  Check(FollowStep("", "main", "main") == SyncStep::Nothing, "a deletion undone");

  // Shader stores
  const auto a = Store({1, 2, 3}), b = Store({3, 4, 5}), cut = Store({6}, 1, 9);
  const StoreMerge ab = MergeStore(a, b), ba = MergeStore(b, a);
  Check(ab.added == 2 && ab.merged == Store({1, 2, 3, 4, 5}), "merge");
  Check(StorePrint(ab.merged) == StorePrint(ba.merged) && StorePrint(ab.merged) != StorePrint(a), "print by contents");
  Check(MergeStore(ab.merged, a).added == 0 && MergeStore(ab.merged, a).usable, "merge again adds nothing");
  Check(!MergeStore(a, Store({9}, 2)).usable, "another version");
  Check(!MergeStore(a, {'h', 'e', 'l', 'l', 'o', 0, 0, 0, 0, 0, 0, 0}).usable && StorePrint({}) == 0, "no store");
  Check(MergeStore({}, a).merged == a, "into nothing");
  Check(MergeStore(cut, a).merged == Store({6, 1, 2, 3}), "a cut tail goes");
  for (int i = 1; i + 1 < count; i += 2) {  // real ones, in pairs
    const auto x = ReadWhole(files[i]), y = ReadWhole(files[i + 1]);
    const StoreMerge xy = MergeStore(x, y), yx = MergeStore(y, x);
    Check(xy.usable && yx.usable, "real stores");
    const auto& xm = xy.added ? xy.merged : x; const auto& ym = yx.added ? yx.merged : y;
    Check(StorePrint(xm) == StorePrint(ym), "real stores merge the same both ways");
    std::printf("real stores: %zu and %zu bytes, %zu added, %zu the other way\n", x.size(), y.size(), xy.added, yx.added);
  }
  std::printf("%ld histories, %d failed\n", runs, g_failed);
  return g_failed != 0;
}
