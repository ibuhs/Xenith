// The consoles Xenith plays, whether or not a game for them is here yet: for the rows of the home screen and the welcome.
#pragma once

#import <UIKit/UIKit.h>

#include <string>
#include <vector>

namespace xenith {

struct ConsoleFacts {
  std::string id;  // as Game::console
  NSString* name;
  NSString* maker;
  int year;          // it was first sold, anywhere
  std::string part;  // the emulator that plays it
};

// The ones this build can play, in the order of the home screen.
const std::vector<ConsoleFacts>& PlayableConsoles();
// Its photo without a background (consoles/credits.json says whose), or nil. Read once.
UIImage* ConsolePhoto(const std::string& console);

}  // namespace xenith
