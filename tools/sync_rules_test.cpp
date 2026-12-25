// Plays two devices against each other through a cloud, with every order of playing, syncing and deciding, and checks
// that the main one's saves only change when its player says so or when the other device went on from them, and that
// nothing anybody saved is lost.
//   clang++ -std=c++23 -O1 -Iios-app tools/sync_rules_test.cpp ios-app/sync_rules.cpp -o /tmp/t && /tmp/t [store file ...]
#include <atomic>
#include <cstdio>
#include <cstring>
#include <map>
#include <set>
#include <thread>

#include "sync_rules.h"

using namespace xenith;

static std::atomic<int> g_failed = 0;
static void Check(bool good, const char* what) {
  if (!good && ++g_failed < 20) std::printf("FAILED  %s\n", what);
}

struct Device {
  std::string here, agreed, declined;
  std::string published;
  std::optional<std::string> base, note;  // as known here, and as it went out with `published`
  std::string sent, took, took_note;
  std::vector<std::string> used;
  bool withdrawn = false;
  std::set<std::string> kept;  // its history
};

// What each device does in one sync, as save_history.mm does it.
static void SyncMain(Device& main) { if (!main.here.empty() && main.published != main.here) { main.published = main.here; main.took_note = main.took; } }
static bool SyncFollower(Device& me, const Device& main) {
  if (SentWasTaken(me.here, main.published, me.agreed, me.sent)) me.base = main.published;
  me.agreed = AgreedNow(me.here, main.published, me.agreed, me.sent, main.took_note);
  const SyncStep step = FollowStep(me.here, main.published, me.agreed);
  if (step == SyncStep::Take) {
    if (!me.here.empty()) me.kept.insert(me.here);
    me.here = me.agreed = main.published;
  }
  if (main.published.empty() && !me.base) me.base = "";
  if (!me.here.empty() && me.here == main.published) { me.base = me.agreed = me.here; me.withdrawn = true; me.sent.clear(); }
  if (!me.here.empty() && me.here != main.published && me.here != me.agreed && me.sent != me.here) { me.sent = me.published = me.here; me.note = me.base; me.withdrawn = false; }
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
  constexpr int kActs = 9, kLength = 7;
  std::atomic<long> runs = 0, by_itself = 0;
  long all = 1; for (int i = 0; i < kLength; ++i) all *= kActs;
  const auto histories = [&](int start, long from, long to) {
    for (long code = from; code < to; ++code, ++runs) {
      Device duo, other;
      std::map<std::string, std::string> made;  // and what each was played on from
      std::set<std::string> left;               // what the main device's player refused or put an older version in place of
      int number = 0;
      if (start & 1) made[duo.here = "duo-old"];
      if (start & 2) made[other.here = "other-old"];
      long rest = code;
      const auto offer = [&] { return OfferStep(duo.here, other.published, duo.declined, other.withdrawn, other.note, duo.used); };
      const auto play = [&](Device& on, const char* name) {
        const std::string now = name + std::to_string(number++);
        made[now] = on.here;
        if (!on.here.empty()) on.kept.insert(on.here);
        on.here = now;
      };
      for (int i = 0; i < kLength; ++i, rest /= kActs) {
        const std::string before = duo.here;
        bool allowed = false;
        switch (rest % kActs) {
          case 0: allowed = true; play(duo, "duo"); break;
          case 1: play(other, "other"); break;
          case 2:
            SyncMain(duo);
            if (offer() == SyncStep::Take) {
              // Only what goes on from the saves here, with nothing between that this player had left.
              bool goes_on = false;
              for (std::string one = other.published; ; one = made[one]) {
                if (one == duo.here) { goes_on = true; break; }
                if (one.empty() || left.count(one)) break;
              }
              Check(goes_on, "taken unasked, but not played on from the main device's saves");
              allowed = true; ++by_itself;
              if (!duo.here.empty()) duo.kept.insert(duo.here);
              duo.used.push_back(*other.note);
              duo.declined = duo.took = duo.here = other.published; SyncMain(duo);
              Check(offer() != SyncStep::Take, "taken twice");
            } break;
          case 3: SyncFollower(other, duo); break;
          case 4:  // the player takes the other's on the main device
            if (offer() == SyncStep::Choose) {
              allowed = true; if (!duo.here.empty()) duo.kept.insert(duo.here); duo.declined = duo.took = duo.here = other.published;
              left.erase(duo.here);
              if (other.note) duo.used.push_back(*other.note);
            } break;
          case 5:  // or refuses it
            if (offer() == SyncStep::Choose) {
              left.insert(duo.declined = other.published);
              if (other.note) duo.used.push_back(*other.note);
              Check(offer() == SyncStep::Nothing, "asked again about the same saves");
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
          case 8:  // the player puts an older version back on the main device
            if (!duo.kept.empty()) {
              allowed = true;
              const std::string older = *duo.kept.begin();
              if (!duo.here.empty() && duo.here != older) { left.insert(duo.here); duo.kept.insert(duo.here); }
              left.erase(duo.here = older);
            } break;
        }
        Check(duo.took.empty() || duo.took != other.published || offer() == SyncStep::Nothing, "asked about saves it has taken");
        Check(allowed || duo.here == before, "the main device's saves changed by themselves");
        for (const auto& [one, from_what] : made) {
          Check(duo.here == one || other.here == one || duo.kept.count(one) || other.kept.count(one), "saves were lost");
        }
      }
      // A main device that has saved reaches a new one without a question.
      Device fresh; SyncMain(duo);
      Check(!SyncFollower(fresh, duo) && fresh.here == duo.here, "a new device did not get everything");
    }
  };
  std::vector<std::thread> threads;
  for (int start = 0; start < 4; ++start) {
    for (int half = 0; half < 2; ++half) threads.emplace_back(histories, start, all * half / 2, all * (half + 1) / 2);
  }
  for (std::thread& one : threads) one.join();
  Check(by_itself > 0, "nothing was ever taken by itself");
  // One phone after the other, day after day: no questions on either.
  {
    Device duo, other; duo.here = "0";
    SyncMain(duo); SyncFollower(other, duo);
    for (int day = 1; day < 9; ++day) {
      Check(other.here == duo.here, "the other device is not up to date");
      other.here = std::to_string(day);
      Check(!SyncFollower(other, duo), "asked on the other device");
      Check(OfferStep(duo.here, other.published, "", other.withdrawn, other.note, duo.used) == SyncStep::Take, "asked on the main device");
      duo.used.push_back(*other.note); duo.declined = duo.took = duo.here = other.published; SyncMain(duo);
      if (day % 2) {  // two sessions there before it saw that the first one arrived
        other.here += "b";
        Check(!SyncFollower(other, duo), "asked after a second session");
        Check(OfferStep(duo.here, other.published, "", other.withdrawn, other.note, duo.used) == SyncStep::Take, "second session asked about");
        duo.used.push_back(*other.note); duo.declined = duo.took = duo.here = other.published; SyncMain(duo);
      }
      duo.here += "c"; SyncMain(duo);
      Check(!SyncFollower(other, duo), "asked when following");
    }
  }
  Check(OfferStep("a", "b", "", false, std::nullopt, {}) == SyncStep::Choose, "an older version's saves taken unasked");
  Check(OfferStep("", "b", "", false, "", {}) == SyncStep::Take, "the first saves of a game");
  Check(OfferStep("a", "b", "", false, "", {}) == SyncStep::Choose, "saves here passed over");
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
  std::printf("%ld histories, %ld times taken by itself, %d failed\n", runs.load(), by_itself.load(), g_failed.load());
  return g_failed != 0;
}
