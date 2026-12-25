// The player's own groups of games. Each is a tab of the library.
#pragma once

#import <UIKit/UIKit.h>

#include <set>
#include <string>

#include "importer.h"

namespace xenith {

NSArray<NSString*>* Collections();  // names, in the order they were made
std::set<std::string> GamesIn(NSString* name);  // their ids
bool InCollection(NSString* name, const Game& game);
void SetInCollection(NSString* name, const Game& game, bool in);  // makes the collection when it is new
void DeleteCollection(NSString* name);
bool RenameCollection(NSString* name, NSString* now);  // false when another one has that name

// Asks for a name; `done` gets it without spaces around it, and is not called for an empty one.
void AskForCollectionName(UIViewController* from, NSString* title, NSString* message, NSString* name, NSString* action,
                          void (^done)(NSString* name));

// A menu that puts the game into collections and takes it out, or into a new one.
UIMenu* CollectionsMenu(UIViewController* from, const Game& game, void (^changed)(void));

}  // namespace xenith
