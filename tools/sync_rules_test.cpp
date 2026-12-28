// Plays two devices against each other through a cloud, with every order of playing, syncing, late files and putting older
// saves back, and checks that both end with the one save that was played last and that nothing anybody saved is lost.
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

// The cloud's two files of one device. A reader may still get the archive from before.
struct Folder { SaveStamp note; std::string archive, before; };
struct Device {
  std::string here;
  SaveStamp stamp;
  bool touched = false;
  double written = 0, known = kNeverSaved;
  Folder folder;
  std::set<std::string> kept;  // its history
};

// When a game has ended, a backup was put back, and before each sync.
static void Stamp(Device& me) {
  me.stamp = StampNow(me.stamp, me.here, me.touched, me.written);
  me.touched = false;
}
// One sync, as save_history.mm does it.
static void Sync(Device& me, const std::vector<Device*>& all, bool late) {
  Stamp(me);
  const Folder* best = nullptr;
  for (const Device* other : all) {
    if (other != &me && Newer(other->folder.note, best ? best->note : me.stamp)) best = &other->folder;
  }
  if (best) {
    const std::string got = late ? best->before : best->archive;
    if (got != best->note.print) return;  // not all here yet: nothing is replaced, and nothing sent
    if (!me.here.empty()) me.kept.insert(me.here);
    me.here = got;
    me.stamp = best->note;
    me.known = me.stamp.when;
  }
  if (!me.here.empty() && me.stamp.when > me.known) {
    me.folder.before = me.folder.archive;
    me.folder.archive = me.here;
    me.folder.note = me.stamp;
    me.known = me.stamp.when;
  }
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
  constexpr int kActs = 10, kLength = 6;
  std::atomic<long> runs = 0, takes = 0;
  long all = 1; for (int i = 0; i < kLength; ++i) all *= kActs;
  const auto histories = [&](int start, int clock) {
    for (long code = 0; code < all; ++code, ++runs) {
      Device duo, other;
      const std::vector<Device*> both = {&duo, &other};
      std::set<std::string> made;
      double now = 1000;
      int number = 0;
      const auto play = [&](Device& on, bool playing) {
        const std::string saves = on.here.substr(0, on.here.find('~'));
        if (!on.here.empty()) on.kept.insert(on.here);  // after each game
        on.here = playing ? "save" + std::to_string(number++) : saves + "~" + std::to_string(number++);
        on.written = now + (&on == &other ? clock : 0);
        on.touched |= playing;
        if (playing) made.insert(on.here), Stamp(on);
      };
      if (start & 1) play(duo, true), now += 10;
      if (start & 2) play(other, true), now += 10;
      // Up to date with each other, so that what is played last goes on from the newest: then it has to win.
      const auto together = [&] { return duo.here == other.here && duo.stamp.when == other.stamp.when; };
      std::string last; bool certain = true;
      long rest = code;
      for (int i = 0; i < kLength; ++i, rest /= kActs, now += 10) {
        const std::string before_duo = duo.here, before_other = other.here;
        switch (rest % kActs) {
          case 0: certain = clock == 0 || together(); play(duo, true); last = duo.here; break;
          case 1: certain = clock == 0 || together(); play(other, true); last = other.here; break;
          case 2: Sync(duo, both, false); break;
          case 3: Sync(other, both, false); break;
          case 4: Sync(duo, both, true); break;
          case 5: Sync(other, both, true); break;
          case 6: if (!duo.here.empty()) play(duo, false); break;     // written to without being played
          case 7: if (!other.here.empty()) play(other, false); break;
          case 8:  // the player puts an older version back: it counts from now on
            if (!duo.kept.empty()) {
              const bool counts = clock == 0 || together();
              if (!duo.here.empty()) duo.kept.insert(duo.here);
              if (*duo.kept.begin() != duo.here) { certain = counts; duo.here = *duo.kept.begin(); duo.written = now; duo.touched = true; duo.stamp.print.clear(); Stamp(duo); last = duo.here; }
            } break;
          case 9: Sync(other, both, false); Sync(duo, both, false); Sync(other, both, false); break;
        }
        takes += (rest % kActs >= 2 && rest % kActs <= 5) && (before_duo != duo.here || before_other != other.here);
        for (const std::string& one : made) {
          Check(duo.here == one || other.here == one || duo.kept.count(one) || other.kept.count(one), "saves were lost");
        }
      }
      for (int i = 0; i < 2; ++i) Sync(duo, both, false), Sync(other, both, false);
      const auto save = [](const std::string& one) { return one.substr(0, one.find('~')); };
      Check(save(duo.here) == save(other.here), "two different saves are left");
      Check(!certain || last.empty() || save(duo.here) == save(last), "not the save that was played last");
      const std::string settled = duo.here;
      Device third; std::vector<Device*> three = {&duo, &other, &third};
      Sync(third, three, false);
      Check(save(third.here) == save(settled), "a new device did not get the save");
      for (int i = 0; i < 2; ++i) Sync(duo, three, false), Sync(other, three, false), Sync(third, three, false);
      Check(duo.here == settled, "a new device changed the saves");
    }
  };
  std::vector<std::thread> threads;
  for (int start = 0; start < 4; ++start) for (int clock : {0, -300}) threads.emplace_back(histories, start, clock);
  for (std::thread& one : threads) one.join();
  Check(takes > 0, "nothing was ever taken");
  // One phone after the other, day after day, with the second one's clock five minutes behind.
  {
    Device duo, other; const std::vector<Device*> both = {&duo, &other};
    for (int day = 1; day < 20; ++day) {
      Device& on = day % 3 ? duo : other;
      on.here = "day" + std::to_string(day); on.touched = true; on.written = day * 100 - (&on == &other ? 300 : 0);
      Sync(on, both, false); Sync(duo, both, false); Sync(other, both, false);
      Check(duo.here == on.here && other.here == on.here, "the save did not reach the other device");
    }
  }
  // The rules themselves
  Check(StampNow({"a", 5}, "a", true, 9).when == 5, "playing without saving is no newer save");
  Check(StampNow({"a", 5}, "b", false, 9).when == 5, "written to without being played");
  Check(StampNow({"a", 50}, "b", true, 9).when == 51, "older than what it goes on from");
  Check(StampNow({}, "b", false, 9).when == 9, "the first saves");
  Check(!Newer({"", 9}, {"a", 1}) && !Newer({"a", 9}, {"a", 1}), "nothing to take");
  Check(!Newer({"a", 5}, StampNow({"a", 5}, "", false, 0)), "a deletion undone");
  Check(Newer({"a", 5}, {"b", 0}) && !Newer({"b", 0}, {"a", 5}), "saves from before there were stamps");
  Check(Newer({"b", 0}, {}), "only the other device has any");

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
  std::printf("%ld histories, %ld times taken, %d failed\n", runs.load(), takes.load(), g_failed.load());
  return g_failed != 0;
}
