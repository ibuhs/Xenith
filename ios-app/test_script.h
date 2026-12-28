// See test_script.mm.
#pragma once

#include <filesystem>
#include <string>
#include <vector>

namespace xenith {

// Before a game starts. Nothing unless the app was started for a test.
void PrepareTest(const std::filesystem::path& game_folder, std::vector<std::string>& arguments);

}  // namespace xenith
