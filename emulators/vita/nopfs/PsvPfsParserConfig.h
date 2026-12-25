// Xenith's own stand-in for psvpfstools, which has no licence and so cannot go into an app given to others: the same
// calls, all of which say that nothing was decrypted. Games that are not encrypted (.vpk, .zip) do not need them.
#pragma once
#include <cstdint>
#include <functional>
#include <string>

enum class F00DEncryptorTypes { file, native };
using PfsProgressCallback = std::function<void(std::uint64_t processed, std::uint64_t total, const std::string &path)>;
int execute(std::string &zrif, std::string &title_src, std::string &title_dst, F00DEncryptorTypes type, std::string &f00d_arg,
            PfsProgressCallback progress = nullptr);
