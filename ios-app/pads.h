// Stands between SDL's game controllers and a native game while it runs: changes what the pads send by the player's
// rules, decides which pad is which player and notices the way to Xenith's menu. SDL offers every event to a filter
// before the runtime sees it, so neither the games nor the runtime know about this.
#pragma once

#include <functional>
#include <string>
#include <vector>

#include "pad_rules.h"

namespace xenith {

struct PadsSetup {
  PadRules rules;
  bool own_players = false;        // each controller is a player of its own, instead of all of them player 1
  std::function<void()> touched;   // a button of the touch controls was pressed; any thread
  std::function<void()> menu;      // both shoulder buttons and Menu were held; from PadsTick
};

// Around a game, main thread.
void StartPads(PadsSetup setup);
void StopPads();

void SetPadRules(const PadRules& rules);
// While Xenith's own menu is open the game sees pads nobody touches.
void BlockPads(bool blocked);
// How fast the phone turns, for aiming with it.
void TurnPads(Turn turn);
// A few times a second, main thread.
void PadsTick();

// The connected controllers in the order of their players, without the touch controls.
struct PadName {
  unsigned id = 0;
  std::string name;
};
std::vector<PadName> ConnectedPads();
bool OwnPlayers();
void SetOwnPlayers(bool own);
// Makes a controller this player (from 0); the one that was it takes the other's place.
void MakePlayer(unsigned id, size_t player);

}  // namespace xenith
