#pragma once

#import <UIKit/UIKit.h>

#include <vector>

#include "importer.h"

namespace xenith {

// Packs the saves and settings of the games into one .zip and asks where to keep it.
void BackUpSaves(UIViewController* from, const std::vector<const Game*>& games);

// Asks for a backup, says what is in it and puts it back. `done` runs after a restore.
void RestoreSaves(UIViewController* from, void (^done)(void));

}  // namespace xenith
