#pragma once

#import <Foundation/Foundation.h>

#include <vector>

#include "importer.h"

namespace xenith {

// The games built into the app (games.json, written by tools/prepare.py).
std::vector<Game> LoadCatalog(NSString* path);

}  // namespace xenith
