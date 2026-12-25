// Xenith: whether a file the player picked is one for the PS Vita part (see XenithVitaGlue.h). Xenith asks every
// emulator in turn, so a file with a common name (.zip, .pkg, .bin) is only taken for what is in it.

#include "XenithVitaGlue.h"
#include "XenithVitaPackages.h"

#include <miniz.h>

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <string>

bool XenithVitaTakesPackages(void) { return XENITH_VITA_PACKAGES; }

namespace {

std::string Lower(std::string text) {
  std::transform(text.begin(), text.end(), text.begin(), [](unsigned char c) { return std::tolower(c); });
  return text;
}

// A dumped game, homebrew (eboot.bin and sce_sys/param.sfo in one folder), or a .zip around a Vita package.
bool IsGameZip(const char* path) {
  mz_zip_archive zip{};
  if (!mz_zip_reader_init_file(&zip, path, 0)) {
    return false;
  }
  bool program = false, about = false;
  const mz_uint count = mz_zip_reader_get_num_files(&zip);
  for (mz_uint i = 0; i < count && !(program && about); i++) {
    char name[1024];
    if (!mz_zip_reader_get_filename(&zip, i, name, sizeof name)) {
      continue;
    }
    const std::string lower = Lower(name);
    program |= lower == "eboot.bin" || lower.ends_with("/eboot.bin");
    about |= lower.ends_with("sce_sys/param.sfo");
  }
  mz_zip_reader_end(&zip);
  return program && about;
}

}  // namespace

int XenithVitaKind(const char* path) {
  std::error_code error;
  const std::filesystem::path file(path);
  if (!std::filesystem::is_regular_file(file, error)) {
    return 0;
  }
  unsigned char head[0x40] = {};
  if (FILE* in = std::fopen(path, "rb")) {
    const size_t got = std::fread(head, 1, sizeof head, in);
    std::fclose(in);
    if (got < 16) {
      return 0;
    }
  } else {
    return 0;
  }
  const std::string ext = Lower(file.extension().string());
  if (std::memcmp(head, "SCEUF", 5) == 0) {
    return 1;
  }
  if (std::memcmp(head, "\x7FPKG", 4) == 0) {
    // The content ID ("EP9000-PCSF00001_00-…"): every PS Vita title ID starts with PCS; other consoles' packages are
    // left to others.
    return std::memcmp(head + 0x37, "PCS", 3) == 0 ? 3 : 0;
  }
  if (std::memcmp(head, "PK\x03\x04", 4) == 0) {
    return IsGameZip(path) ? 2 : 0;
  }
  if (ext == ".zrif") {
    return 5;
  }
  if (ext == ".rif" || Lower(file.filename().string()) == "work.bin") {
    const auto size = std::filesystem::file_size(file, error);
    return !error && (size == 512 || size == 1024) ? 5 : 0;
  }
  return 0;
}
