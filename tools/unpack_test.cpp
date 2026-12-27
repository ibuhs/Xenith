// Runs ios-app/unpack on a Mac; tools/unpack_test.py builds this and gives it archives.
//   unpack_test list <file...>
//   unpack_test unpack <folder> <keep free, bytes> <stop after, bytes, 0 for never> <file...>
//   unpack_test parts <name> <sibling...>
//   unpack_test find <folder>      every .iso, .bin, .chd, .nes and small .zip is a game, and a folder with default.xex
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mach/mach.h>

#include "../ios-app/unpack/unpack.h"

using namespace xenith;

static int Say(const UnpackResult& result) {
  static const char* const kNames[] = {"none", "stopped", "password", "parts", "kind", "damaged", "unsafe", "room", "local", "source"};
  task_vm_info_data_t info{};
  mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
  task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&info), &count);
  std::printf("result %s\nmemory %lld\n%s\n", kNames[int(result.problem)], info.ledger_phys_footprint_peak >> 20, result.text.c_str());
  return result ? 0 : 1;
}

int main(int argc, char** argv) {
  const std::string what = argc > 2 ? argv[1] : "";
  const auto rest = [&](int from) { return std::vector<std::filesystem::path>(argv + from, argv + argc); };
  if (what == "list") {
    PackedList list;
    const UnpackResult result = ListArchive(OpenParts(rest(2)), list);
    for (const PackedFile& file : list.files) {
      std::printf("file %llu %s\n", file.size, file.path.c_str());
    }
    std::printf("bytes %llu%s\n", list.bytes, list.exact ? "" : " or more");
    return Say(result);
  }
  if (what == "unpack" && argc > 5) {
    const uint64_t stop = std::strtoull(argv[4], nullptr, 10);
    return Say(Unpack(OpenParts(rest(5)), argv[2], [&](uint64_t done, uint64_t) { return !stop || done < stop; }, {.keep_free = std::strtoull(argv[3], nullptr, 10)}));
  }
  if (what == "parts") {
    const ArchiveSet set = PartsOf(argv[2], {argv + 3, argv + argc});
    for (const std::string& part : set.parts) {
      std::printf("%s|", part.c_str());
    }
    std::printf(" face %s title %s missing %s\n", FaceOf(set).c_str(), ArchiveTitle(argv[2]).c_str(), set.missing.c_str());
    return 0;
  }
  if (what == "find") {
    const auto is = [](const std::filesystem::path& file, std::initializer_list<const char*> endings) {
      return std::ranges::any_of(endings, [&](const char* one) { return file.extension() == one; });
    };
    const FoundGames found = FindGames(argv[2], {.file = [&](const auto& file) { return is(file, {".iso", ".bin", ".chd", ".nes"}) || (is(file, {".zip"}) && file.filename().string().starts_with("small")); },
                                                 .folder = [](const auto& folder) { return std::filesystem::exists(folder / "default.xex"); }});
    for (const auto& one : found.import) {
      std::printf("game %s\n", one.lexically_relative(argv[2]).c_str());
    }
    for (const auto& one : found.archives) {
      std::printf("archive %s\n", one.lexically_relative(argv[2]).c_str());
    }
    return 0;
  }
  return 2;
}
