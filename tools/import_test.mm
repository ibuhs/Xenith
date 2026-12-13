// Runs the app's import code on the Mac: import_test <games.json> <Documents folder> <file or folder> ...
#import <Foundation/Foundation.h>

#include <chrono>
#include <cstdio>

#include "../ios-app/catalog.h"
#include "../ios-app/importer.h"

int main(int argc, char** argv) {
  const auto games = xenith::LoadCatalog(@(argv[1]));
  const std::filesystem::path own = argv[2], folder = own / "Games";
  for (int i = 3; i < argc; ++i) {
    std::printf("== %s\n", std::filesystem::path(argv[i]).filename().c_str());
    const auto plan = xenith::PlanImport(games, folder, argv[i], own);
    for (const auto& note : plan.notes) std::printf("  note: %s\n", note.c_str());
    for (const auto& step : plan.steps) {
      const auto start = std::chrono::steady_clock::now();
      const std::string error = xenith::RunStep(step, [](uint64_t) { return true; });
      std::printf("  %s: %s -> %s, %.2f GB, %s %s %s, %.1f s: %s\n", step.game->title.c_str(),
                  step.label.c_str(), step.target.filename().c_str(), double(step.size) / 1e9,
                  step.whole ? "whole" : "part", step.move ? "move" : "", step.folder ? "folder" : "",
                  std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count(),
                  error.empty() ? "ok" : error.c_str());
    }
  }
  for (const auto& game : games) {
    const auto missing = xenith::MissingParts(folder, game);
    std::printf("%s: %s\n", game.title.c_str(), missing.empty() ? "ready" : "");
    for (const auto& part : missing) std::printf("   missing %s\n", part.what.c_str());
  }
}
