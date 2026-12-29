// Games played in the cloud gaming pages (Xbox Game Pass, GeForce NOW, Luna), for Continue. The page says which game it
// streams (apps/cloud/CloudGame.swift); Xenith keeps its name, its address and a picture.
#pragma once

#include <vector>

#include "importer.h"

namespace xenith {

// `app` is the service's page, `file` the game's address there, `console_name` the service. The addresses stay valid.
std::vector<const Game*> CloudGames();
bool IsCloudGame(const Game& game);
// The service's own tile; null when this copy of Xenith does not have it.
const Game* ServiceOf(const Game& game);

}  // namespace xenith
