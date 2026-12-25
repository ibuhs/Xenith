// Makes a new clip from one in the gallery: a part of it, with the game's title, upright or square for other apps.
#pragma once

#include <filesystem>
#include <string>

#import "room.h"

@interface ClipEditor : RoomPage
// `id` and `title` are the game's.
- (instancetype)initWithClip:(const std::filesystem::path&)file game:(const std::string&)id title:(const std::string&)title;
@end
