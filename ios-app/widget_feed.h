// The widgets on the Home and Lock Screen, and the copy under way on the Lock Screen and in the Dynamic Island. The Swift
// side is in widget/; an app packed without it has none of this.
#pragma once

#include <vector>

#include "importer.h"

namespace xenith {

// The games to go on with, newest first. Main thread; cheap when nothing changed.
void FeedWidgets(const std::vector<const Game*>& games);
// Once, with the queue of downloads.h: shows copies and backups while iOS does not show them itself.
void ShowCopiesOutside();

}  // namespace xenith
