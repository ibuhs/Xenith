// A small web page that Xenith shows to the browsers of the same Wi-Fi: games are dropped on it and imported here. Open only
// while its page is on the screen, and only to who types the code shown there.
#pragma once

#import <Foundation/Foundation.h>

#include <cstdint>
#include <string>
#include <vector>

namespace xenith {

struct WebArrival {
  std::string lot;
  std::string name;    // of its first file, or the folder
  int files = 0;       // whole ones here
  uint64_t size = 0, here = 0;
  enum State { Coming, Importing, Done, Failed } state = Coming;
  std::string text;    // how it went
  std::vector<std::string> games;
  double touched = 0;  // when something of it last came
};

// All on the main thread.
void OpenWebDoor(void (^changed)(void));  // `changed` a few times a second while something comes in
void CloseWebDoor();                      // what is not whole yet is thrown away; imports go on
NSString* WebDoorAddress();  // "http://192.168.1.20:8080", nil while there is no Wi-Fi
NSString* WebDoorProblem();  // why it does not open, or nil
NSString* WebDoorCode();     // "482 913"; another one after five wrong tries
const std::vector<WebArrival>& WebArrivals();  // the newest first
bool WebDoorBusy();          // something is coming in

}  // namespace xenith
