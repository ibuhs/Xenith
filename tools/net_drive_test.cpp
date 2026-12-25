// Copies files from a test server, also through a line that keeps breaking, and compares every byte.
//   clang++ -std=c++23 -O1 -Iios-app -Ilocal/network/macosx/include tools/net_drive_test.cpp ios-app/net_drive.cpp
//     local/network/macosx/libsmb2.dylib -Wl,-rpath,$PWD/local/network/macosx -o /tmp/t
//   /tmp/t <good port> <breaking port> <the shared folder> <empty folder>     (tools/net_drive_test.py starts all of it)
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <fstream>
#include <random>

#include "net_drive.h"
#include "remote_drive.h"

using namespace xenith;
namespace fs = std::filesystem;

static int g_failed = 0;
static void Check(bool good, const std::string& what) {
  if (!good) ++g_failed, std::printf("FAILED  %s\n", what.c_str());
}
static std::string All(const fs::path& file) {
  std::ifstream in(file, std::ios::binary);
  return {std::istreambuf_iterator<char>(in), {}};
}

int main(int, char** arguments) {
  const std::string kind = arguments[5], end = kind.starts_with("http") ? "/dav" : "";
  const std::string good = kind + "127.0.0.1:" + arguments[1] + end, breaking = kind + "127.0.0.1:" + arguments[2] + end;
  const std::string whole = kind.empty() ? "GAMES" : "Files";
  const bool web = kind.starts_with("http");  // sending begins again there
#ifdef XENITH_NET_TEST
  if (kind.starts_with("ftps") || kind.starts_with("https")) {
    std::vector<std::string> none;
    Check(NetDrive().Shares({good, "player", "secret", ""}, none).problem == DriveProblem::Other, "a certificate nobody vouches for is refused");
    g_trust_any_certificate = true;
  }
#endif
  const fs::path shared = arguments[3], to = arguments[4];
  const DriveLogin login{good, "player", "secret", ""};
  NetDrive drive;
  std::vector<std::string> shares;
  DriveResult result = drive.Shares(login, shares);
  Check(bool(result), "shares: " + result.text);
  Check(std::ranges::find(shares, whole) != shares.end(), "the share is listed");
  for (const std::string& name : shares) Check(!name.ends_with("$"), "no hidden shares");
  Check(drive.Shares({good, "player", "wrong", ""}, shares).problem == DriveProblem::Refused, "a wrong password");
  Check(drive.Open({good, "player", "wrong", ""}, whole).problem == DriveProblem::Refused, "a wrong password for a share");
  Check(drive.Open(login, "NOTHING").problem == DriveProblem::Missing, "a share that is not there");
  Check(drive.Open({kind + "127.0.0.1:1", "a", "b", ""}, whole).problem == DriveProblem::Unreachable, "nothing listens");
  std::vector<RemoteFile> files;
  Check(drive.List("", files).problem == DriveProblem::Unreachable, "not connected");
  Check(bool(drive.Open(login, whole)), "open");
  result = drive.List("", files);
  Check(bool(result) && files.size() == 4, "four things in the folder: " + result.text + std::to_string(files.size()));
  Check(files.size() == 4 && files[0].folder && files[0].name == "Sub Folder", "folders first");
  Check(bool(drive.List("Sub Folder/Déjà", files)) && files.size() == 1, "a folder with accents");
  Check(drive.List("none", files).problem == DriveProblem::Missing, "a folder that is not there");
  RemoteFile file;
  Check(drive.Look("none.iso", file).problem == DriveProblem::Missing, "a file that is not there");

  // Whole, empty, and stopped by the player and gone on with.
  for (const char* name : {"big.iso", "empty.bin", "small.nes", "Sub Folder/Déjà/a.gba"}) {
    Check(bool(drive.Look(name, file)), "look");
    const fs::path part = to / fs::path(name).filename();
    const auto begin = std::chrono::steady_clock::now();
    result = drive.Copy(name, file, part, [](uint64_t) { return true; });
    Check(bool(result), std::string("copy ") + name + ": " + result.text);
    Check(All(part) == All(shared / name), std::string("the same bytes: ") + name);
    std::printf("%-24s %6.2f s\n", name, std::chrono::duration<double>(std::chrono::steady_clock::now() - begin).count());
    fs::remove(part);
  }
  drive.Look("big.iso", file);
  const fs::path part = to / "big.iso";
  int stops = 0;
  for (uint64_t limit = 5'000'000; limit < 200'000'000; limit += 9'000'000) {
    if (!drive.Open(login, whole)) break;
    result = drive.Copy("big.iso", file, part, [&](uint64_t here) { return here < limit; });
    if (result) break;
    Check(result.problem == DriveProblem::Stopped, "stopped: " + result.text);
    ++stops;
  }
  Check(stops > 3 && All(part) == All(shared / "big.iso"), "the same bytes after stops");
  // Another file under the same name must not be put together with the old beginning.
  RemoteFile other = file;
  other.changed -= 5;
  drive.Open(login, whole);
  Check(drive.Copy("big.iso", other, part, [](uint64_t) { return true; }).problem == DriveProblem::Changed, "changed on the drive");

  // The breaking line.
  fs::remove(part);
  int tries = 0;
  uint64_t before = 0;
  for (; tries < 400; ++tries) {
    if (!drive.Open({breaking, "player", "secret", ""}, whole)) continue;
    uint64_t least = UINT64_MAX;
    result = drive.Copy("big.iso", file, part, [&](uint64_t here) { least = std::min(least, here); before = std::max(before, here); return true; });
    if (result) break;
    Check(result.problem == DriveProblem::Unreachable, "a broken line is one to try again: " + result.text);
  }
  std::printf("breaking line: %d tries\n", tries + 1);
  Check(tries > 2 && tries < 400 && All(part) == All(shared / "big.iso"), "the same bytes over a breaking line");

  // The other way: whole, empty, stopped and gone on with, never over another file, and over the breaking line.
  const fs::path sent = shared / "Sent";
  fs::remove_all(sent);
  Check(bool(drive.Open(login, whole)) && bool(drive.MakeFolder("Sent/Déjà")) && bool(drive.MakeFolder("Sent/Déjà")), "make folders");
  Check(fs::is_directory(sent / "Déjà"), "the folder is there");
  uint64_t space = 0;
  result = NetDrive::Free(login, whole, space);
  std::printf("free: %.1f GB %s\n", double(space) / 1e9, result.text.c_str());
  for (const char* name : {"big.iso", "empty.bin", "small.nes"}) {
    result = drive.Send(shared / name, std::string("Sent/Déjà/") + name, [](uint64_t) { return true; });
    Check(bool(result) && All(sent / "Déjà" / name) == All(shared / name), std::string("sent the same bytes: ") + name + " " + result.text);
  }
  Check(bool(drive.Send(shared / "small.nes", "Sent/Déjà/small.nes", [](uint64_t) { return true; })), "sent again: there already");
  Check(drive.Send(shared / "big.iso", "Sent/Déjà/small.nes", [](uint64_t) { return true; }).problem == DriveProblem::Exists, "never over another file");
  Check(All(sent / "Déjà/small.nes") == All(shared / "small.nes"), "the other file is untouched");
  Check(drive.Send(to / "gone.iso", "Sent/gone.iso", [](uint64_t) { return true; }).problem == DriveProblem::Local, "gone from the phone");
  stops = 0;
  // Web servers are asked over a slow line: here a file is there before anybody could stop it.
  const DriveLogin unhurried{web ? kind + "127.0.0.1:" + std::to_string(std::stoi(arguments[1]) + 2) + end : good, "player", "secret", ""};
  for (uint64_t limit = 9'000'000; limit < 400'000'000; limit += 9'000'000) {
    if (result = drive.Open(unhurried, whole); !result) {
      Check(false, "open again after a stop: " + result.text);
      break;
    }
    result = drive.Send(shared / "big.iso", "Sent/stopped.iso", [&](uint64_t here) { return here < limit; });
    if (result) break;
    Check(result.problem == DriveProblem::Stopped && !fs::exists(sent / "stopped.iso"), "sending stopped, no half file under its name: " + result.text);
    ++stops;
  }
  std::printf("sending stopped %d times\n", stops);
  Check(stops > 2 && All(sent / "stopped.iso") == All(shared / "big.iso"), "sent the same bytes after stops");
  for (tries = 0; !web && tries < 400; ++tries) {
    if (!drive.Open({breaking, "player", "secret", ""}, whole)) continue;
    result = drive.Send(shared / "big.iso", "Sent/broken.iso", [](uint64_t) { return true; });
    if (result) break;
    Check(result.problem == DriveProblem::Unreachable, "a broken line is one to try again: " + result.text);
  }
  std::printf("sending over the breaking line: %d tries\n", tries + 1);
  Check(web || (tries > 0 && tries < 400 && All(sent / "broken.iso") == All(shared / "big.iso")), "sent the same bytes over a breaking line");
  size_t left = 0;
  for (const auto& each : fs::recursive_directory_iterator(sent)) left += each.path().extension() == ".xenith";
  Check(left == 0, "no unfinished files left");
  fs::remove_all(sent);
  Check(CleanName("A: B/C? ") == "A  B C", "clean name");

  Check(FilesNamedIn("FILE \"a b.bin\" BINARY\r\n TITLE \"x\"\r\nFILE \"../c\" WAVE\n", ".cue") == std::vector<std::string>{"a b.bin"}, "cue");
  Check(FilesNamedIn("#EXTM3U\r\none.cue\r\n\r\ntwo.cue", ".m3u") == std::vector<std::string>({"one.cue", "two.cue"}), "m3u");
  Check(FilesNamedIn("2\n1 0 4 2352 track01.bin 0\n2 756 0 2352 \"track 02.raw\" 0\n", ".gdi") == std::vector<std::string>({"track01.bin", "track 02.raw"}), "gdi");
  std::printf(g_failed ? "%d failed\n" : "ALL GOOD\n", g_failed);
  return g_failed != 0;
}
