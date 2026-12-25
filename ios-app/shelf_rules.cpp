#include "shelf_rules.h"

#include <algorithm>
#include <cmath>
#include <format>

namespace xenith {

namespace {

constexpr double kMinute = 60, kHour = 3600, kDay = 86400;

double Share(const Facts& game) { return game.all ? double(game.got) / game.all : 0; }
double Usual(const Facts& game) { return game.sessions > 0 ? game.played / double(game.sessions) : 0; }
bool Over(const Facts& game) { return game.status == Status::Finished || game.status == Status::Dropped; }

bool Contains(std::string text, std::initializer_list<const char*> words) {
  std::ranges::transform(text, text.begin(), [](unsigned char c) { return char(std::tolower(c)); });
  return std::ranges::any_of(words, [&](const char* word) { return text.find(word) != std::string::npos; });
}
// Kinds of games made of short rounds, and kinds that want an evening.
bool Rounds(const Facts& game) {
  return Contains(game.genre, {"sport", "racing", "fight", "puzzle", "platform", "arcade", "party", "music", "football", "skate", "wrestl"}) ||
         Contains(game.console, {"nes", "gb", "gba", "genesis", "megadrive", "arcade", "gamegear", "mastersystem", "pcengine", "ngp", "lynx", "a26", "a78"});
}
bool Evenings(const Facts& game) { return Contains(game.genre, {"role", "rpg", "open world", "adventure", "strategy", "survival"}); }

}  // namespace

std::string LengthText(double seconds) {
  const auto text = [](double amount, const char* unit) {
    const long n = std::max(1L, std::lround(amount));
    return std::format("{} {}{}", n, unit, n == 1 ? "" : "s");
  };
  return seconds < 90 * kMinute ? text(seconds / kMinute, "minute")
      : seconds < 36 * kHour    ? text(seconds / kHour, "hour")
      : seconds < 14 * kDay     ? text(seconds / kDay, "day")
      : seconds < 60 * kDay     ? text(seconds / kDay / 7, "week")
                                : text(seconds / kDay / 30.4, "month");
}

const std::vector<SmartShelf>& SmartShelves() {
  static const std::vector<SmartShelf> all{
      {"never", "Never Played", "Ready to play, and never opened for more than a minute.", "sparkles", 0xC07BFF},
      {"almost", "Almost Finished", "At least 70% of the achievements earned, but not all of them.", "flag.checkered", 0xFFB937},
      {"again", "Pick Up Again", "Played for an hour or more, then left alone for three weeks.", "arrow.uturn.backward", 0xFF8A5B},
      {"quick", "Quick Sessions", "You usually play these for less than half an hour at a time.", "timer", 0x5AB6FF},
      {"two", "Two Players", "For two or more at one screen, with a controller each.", "person.2.fill", 0xFF6B9A},
      {"cool", "Runs Cool", "The phone stayed cool while you played.", "snowflake", 0x62E6E8},
      {"small", "Under 2 GB", "On this phone and smaller than 2 GB.", "shippingbox.fill", 0x8CFA1A},
      {"long", "Long Hauls", "Five hours or more in all.", "hourglass", 0xF2D06B},
      {"upnext", "Up Next", "Games you want to play next.", "bookmark.fill", 0x5AB6FF, true},
      {"playing", "Playing", "Games you are in the middle of.", "play.fill", 0x8CFA1A, true},
      {"finished", "Finished", "Games you have finished.", "checkmark.seal.fill", 0xFFB937, true},
      {"dropped", "Dropped", "Games you are done with. Xenith no longer suggests them.", "moon.zzz.fill", 0x9AA59C, true},
  };
  return all;
}

const SmartShelf* SmartShelfNamed(const std::string& id) {
  const auto& all = SmartShelves();
  const auto at = std::ranges::find(all, id, &SmartShelf::id);
  return at == all.end() ? nullptr : &*at;
}

bool OnShelf(const std::string& shelf, const Facts& game, double now) {
  if (shelf == "upnext") return game.status == Status::UpNext;
  if (shelf == "playing") return game.status == Status::Playing;
  if (shelf == "finished") return game.status == Status::Finished;
  if (shelf == "dropped") return game.status == Status::Dropped;
  if (shelf == "never") return game.ready && game.played < kMinute && !Over(game);
  if (shelf == "almost") return Share(game) >= 0.7 && game.got < game.all && game.status != Status::Dropped;
  if (shelf == "again") return game.played >= kHour && game.last > 0 && now - game.last >= 21 * kDay && !Over(game);
  if (shelf == "quick") return game.sessions >= 2 && game.played >= 2 * kMinute && Usual(game) < 30 * kMinute && game.status != Status::Dropped;
  if (shelf == "two") return game.players >= 2 && game.ready;
  if (shelf == "cool") return game.cool == 1;
  if (shelf == "small") return game.ready && game.size > 0 && game.size < 2'000'000'000;
  if (shelf == "long") return game.played >= 5 * kHour;
  return false;
}

std::vector<const Facts*> ShelfGames(const std::string& shelf, const std::vector<Facts>& games, double now) {
  std::vector<const Facts*> found;
  for (const Facts& game : games) {
    if (OnShelf(shelf, game, now)) {
      found.push_back(&game);
    }
  }
  const auto by = [&](auto value) {
    std::ranges::stable_sort(found, [&](const Facts* a, const Facts* b) { return value(*a) > value(*b); });
  };
  if (shelf == "almost") {
    by([](const Facts& game) { return Share(game); });
  } else if (shelf == "small") {
    by([](const Facts& game) { return -double(game.size); });
  } else if (shelf == "long" || shelf == "again") {
    by([](const Facts& game) { return game.played; });
  } else if (shelf == "finished") {
    by([](const Facts& game) { return double(game.stars) * 1e12 + game.last; });
  } else if (shelf != "never" && shelf != "upnext") {
    by([](const Facts& game) { return game.last; });
  }
  return found;
}

Pick PickGame(const std::vector<Facts>& games, int minutes, Mood mood, const std::set<std::string>& seen, bool phone_is_hot,
              double now, const std::function<double()>& chance) {
  struct Choice {
    const Facts* game;
    double weight;
    std::string reason;
  };
  std::vector<Choice> choices;
  const double time = minutes * kMinute;
  for (const Facts& game : games) {
    if (!game.ready || Over(game) || seen.contains(game.id)) {
      continue;
    }
    const bool known = game.played >= 10 * kMinute;
    if ((mood == Mood::New && known) || (mood == Mood::Continue && !known)) {
      continue;
    }
    double weight = 1, strongest = 1;
    std::string reason = game.played < kMinute ? "You have never opened it." : "You have played it for " + LengthText(game.played) + " so far.";
    // The reason told is the one that counted most.
    const auto because = [&](double factor, std::string why) {
      weight *= factor;
      if (factor > strongest && !why.empty()) {
        strongest = factor;
        reason = std::move(why);
      }
    };
    const double away = game.last > 0 ? now - game.last : 0;
    if (game.status == Status::UpNext) because(2.6, "It is on your Up Next list.");
    if (game.status == Status::Playing) because(2.2, away > 2 * kDay ? "You are in the middle of it, and last played " + LengthText(away) + " ago." : "You are in the middle of it.");
    if (const int left = game.all - game.got; Share(game) >= 0.7 && left > 0) {
      because(minutes >= 60 ? 2.4 : 1.6, std::format("Only {} achievement{} left to earn.", left, left == 1 ? "" : "s"));
    }
    if (game.sessions >= 2 && known) {
      const double usual = Usual(game);
      const std::string habit = "You usually play it for " + LengthText(usual) + " at a time.";
      if (usual <= time * 1.25 && usual >= time * 0.35) {
        because(2, habit);
      } else if (usual > time * 2) {
        because(0.35, "");
      }
    } else if (minutes <= 20) {
      because(Rounds(game) ? 2 : Evenings(game) ? 0.4 : 1, "Short rounds, right for a quick break.");
    } else if (minutes >= 120) {
      because(Evenings(game) ? 1.8 : Rounds(game) ? 0.7 : 1, "A big one, for an evening like this.");
    }
    if (known && away >= 21 * kDay) because(1.7, "You have not touched it for " + LengthText(away) + ".");
    if (game.last > 0 && away < 12 * kHour && mood == Mood::Surprise) because(0.4, "");
    if (game.favourite) because(1.4, "It is one of your favorites.");
    if (game.stars >= 4) because(1.5, std::format("You gave it {} stars.", game.stars));
    if (game.stars == 1 || game.stars == 2) because(0.3, "");
    if (phone_is_hot && game.cool >= 0) because(game.cool ? 1.9 : 0.4, "The phone is warm, and this one keeps it cool.");
    choices.push_back({&game, weight * weight, reason});
  }
  double all = 0;
  for (const Choice& choice : choices) {
    all += choice.weight;
  }
  double at = std::clamp(chance(), 0.0, 1.0) * all;
  for (const Choice& choice : choices) {
    at -= choice.weight;
    if (at <= 0) {
      return {choice.game, choice.reason};
    }
  }
  return choices.empty() ? Pick{} : Pick{choices.back().game, choices.back().reason};
}

std::vector<const Facts*> IdleGames(const std::vector<Facts>& games, double now) {
  std::vector<const Facts*> found;
  for (const Facts& game : games) {
    if (!game.removable || game.size < 100'000'000 || game.favourite || game.status == Status::Playing || game.status == Status::UpNext) {
      continue;
    }
    // Over with: two weeks are enough. Never played: only once it has been here for a while.
    const double last = std::max(game.last, game.since);
    if (last > 0 && now - last >= (Over(game) ? 14 : 90) * kDay) {
      found.push_back(&game);
    }
  }
  std::ranges::stable_sort(found, std::greater{}, [](const Facts* game) { return game->size; });
  return found;
}

}  // namespace xenith
