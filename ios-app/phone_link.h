// A game and its saves from one iPhone straight to another over Wi-Fi, also without a router: Bonjour finds the phone, a
// code shown on it is the key of the encrypted connection, and a transfer that broke off goes on where it was.
#pragma once

#import <Foundation/Foundation.h>

#include <cstdint>
#include <string>
#include <vector>

#include "importer.h"

namespace xenith {

struct LinkState {
  enum Step { Idle, Looking, Connecting, Asking, Copying, Finishing, Done, Failed } step = Idle;
  std::string text;      // what went wrong, or how it went
  std::string title;     // the game's
  uint64_t size = 0, here = 0;
  double speed = 0;      // bytes a second
  bool save = false;     // its saves come along
  std::string game;      // Done, on the receiving phone: its id in the library
  std::string from;      // the sending phone's name
};

// ---- The phone that gets it. All of this on the main thread ---

// Shows itself to other phones. `decide` is asked when the game's saves would take the place of saves on this phone.
void OpenPhoneDoor(void (^changed)(void), void (^decide)(NSString* title, void (^answer)(bool saves)));
void ClosePhoneDoor();
NSString* PhoneDoorCode();  // "482 913"
const LinkState& PhoneDoorState();

// ---- The phone that sends it ---

struct NearPhone {
  std::string name;
};
void LookForPhones(void (^changed)(void));
void StopLooking();
const std::vector<NearPhone>& NearPhones();

// What of the game can go: `size` of its files, and whether it has saves of its own. `shared` is set to the emulator's name
// when its saves are kept with those of all other games of that emulator, and cannot be told apart.
struct ToSend {
  uint64_t size = 0;
  bool saves = false;
  std::string shared;
};
ToSend WhatToSend(const Game& game);

void SendToPhone(const std::string& phone, const std::string& code, const Game& game, bool saves, void (^changed)(void));
void StopSending();
const LinkState& SendState();

}  // namespace xenith
