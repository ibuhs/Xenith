// What the player says about a game: whether it is next, being played, finished or dropped, how good it is, and a note
// for the next time ("stuck at the bridge, need the red key"). Kept in Xenith's settings, so it syncs with them.
#pragma once

#import <UIKit/UIKit.h>

#import "importer.h"
#import "room.h"
#include "shelf_rules.h"

namespace xenith {

struct Journal {
  Status status = Status::None;
  int stars = 0;
  NSString* note = nil;
  double noted = 0;  // when the note was written
  int players = 0;   // 2: the player says two can play it at one screen, 1: they cannot, 0: as the catalog has it
};
Journal JournalOf(const Game& game);
void SetJournal(const Game& game, const Journal& journal);

NSString* StatusName(Status status);
NSString* StatusSymbol(Status status);
UIColor* StatusColor(Status status);
UIImage* StatusBadge(Status status, CGFloat side);  // nil for none
NSString* Stars(int stars);                         // "★★★★☆"

// The statuses, for a game's menu.
UIMenu* StatusMenu(const Game& game, void (^changed)(void));

}  // namespace xenith

// The game's own page of it: status, stars and note.
@interface JournalPage : RoomPage
- (instancetype)initWithGame:(const xenith::Game&)game changed:(void (^)(void))changed;
@end
