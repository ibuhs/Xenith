// Files on their way in from a computer's browser (web_door.h) or another phone (phone_link.h): a folder for each lot, and
// the import of a whole lot, one after the other.
#pragma once

#import <Foundation/Foundation.h>

#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

namespace xenith {

// <Documents>/Downloads/<lot>, where `lot` is a UUID. What is left there is cleared the next time Xenith opens. Any thread.
std::filesystem::path ArrivalFolder(const std::string& lot);
void DropArrival(const std::string& lot);
int64_t RoomOnPhone();

// Imports everything in the lot's folder and empties it. `done` on the main thread, once it had its turn: the games that
// came of it, a text for the player, and whether it worked. Main thread.
void ImportArrival(const std::string& lot, void (^done)(std::vector<std::string> games, NSString* text, bool worked));
bool ArrivalsWaiting();

}  // namespace xenith
