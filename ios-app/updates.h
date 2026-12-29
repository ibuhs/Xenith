// New versions of the IPAs from Xenith's releases. Once a day Xenith reads the same small file that AltStore and SideStore
// read (altstore.json in the repository); nothing about the phone is sent with it. An app built from source has no such page.
#pragma once

#import "page.h"

namespace xenith {

struct Update { NSString* version; NSString* notes; NSInteger build = 0; };

bool HasUpdates();             // whether this is one of the released IPAs
const Update* NewVersion();    // or null
void LookForUpdate(bool now);  // `now`: not only once a day
// Posted on the main thread when an answer has come.
extern NSNotificationName const UpdateLookedFor;
bool TakeUpdateNews();  // true once for each new version, if the player wants to be told

}  // namespace xenith

@interface UpdatePage : RowsPage
@end
