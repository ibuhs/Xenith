// The shaders a game has recorded on this phone, as they go to a drive with it and come back. Only what was recorded:
// what the phone itself compiles from that is made anew, and would not fit another iPhone or iOS.
//
//   port       <caches of the game>/<renderer>/shaders/shareable/*
//   switch     <the game's folder>/pso_user.tsv (its shader folder, msl, is part of its data)
//   emulators  the files that carry the game's number; see kPlaces
#pragma once

#include <filesystem>
#include <functional>
#include <string>
#include <vector>

#include "save_archive.h"

namespace xenith {

struct ShaderPlaces {
  std::string kind;  // "port", "switch", or the emulator's console
  std::string id;    // the game's number, as its emulator names it; not needed for the first two
  std::filesystem::path documents, library;  // the game's own folder in `documents`, or the emulator's two
};

// The number inside a Nintendo 3DS game's file, sixteen digits, or empty.
std::string Number3DS(const std::filesystem::path& game);

std::vector<ArchiveEntry> ShaderEntries(const ShaderPlaces& places);
// "<bytes> <print>", the same for the same shaders in any order; empty when there are none. What was read once is not
// read again until the file changes.
std::string ShaderPrint(const std::vector<ArchiveEntry>& entries);
uint64_t ShaderBytes(const std::string& print);

// Puts an archive's shaders beside those that are here: what both have stays as it is here. Nothing is ever removed.
// `idle` runs its argument only while no game does, and says whether it did.
struct ShadersPut {
  std::string problem;
  int files = 0;       // that were new or grew
  bool later = false;  // a game was running
};
ShadersPut PutShaders(const std::filesystem::path& archive, const ShaderPlaces& places, const std::filesystem::path& staging,
                      const std::function<bool(const std::function<void()>&)>& idle);

}  // namespace xenith
