// Tests of what a problem report may hold.
//   clang++ -std=c++23 -Iios-app tools/report_rules_test.cpp -o /tmp/report_rules_test && /tmp/report_rules_test
#include <cstdio>

#include "report_rules.h"

using namespace xenith;
static int g_failed = 0;
static void Check(bool ok, const char* what) { if (!ok) { ++g_failed; std::printf("FAILED  %s\n", what); } }
static bool Has(const std::string& text, const char* part) { return text.find(part) != std::string::npos; }

int main() {
  const std::string log =
      "1 open halo-4 [1 MB]\n1 old session [1 MB]\n1 closed halo-4 [1 MB]\n"
      "2 ps2 part loaded in 3 ms [1 MB]\n2 switch game 0100 Secret Game [1 MB]\n"
      "2 open halo-4 [1 MB]\n2 frame rate 30 [1 MB]\n2 kept Secret Game waiting [1 MB]\n2 file /var/mobile/x [1 MB]\n"
      "2 reached 192.168.1.20 [1 MB]\n2 smb://home [1 MB]\n2 Halo 4 paused [1 MB]\n2 no cover found for Tarzan [1 MB]\n"
      "2 firmware 23.5.0 [1 MB]\n3 xbox part loaded in 3 ms [1 MB]\n3 later line [1 MB]\n";
  const std::vector<std::string> own{"halo-4", "Halo 4"}, others{"Secret Game", "Halo", "0100"};
  const std::string text = ReportLog(log, "halo-4", own, others, 5000);
  Check(Has(text, "2 open halo-4") && Has(text, "frame rate 30") && Has(text, "Halo 4 paused"), "the game's own lines, also beside a game with a shorter name");
  Check(Has(text, "firmware 23.5.0"), "a version is not an address");
  Check(!Has(text, "old session") && !Has(text, "later line"), "the last session only");
  Check(!Has(text, "Secret") && !Has(text, "Tarzan"), "no other game");
  Check(!Has(text, "/var/") && !Has(text, "192.168") && !Has(text, "smb:"), "no folder, address or drive");
  Check(ReportLog(log, "other", {"other"}, {}, 5000).empty(), "a game that was not played has no log");
  Check(!ReportLog(log, "", {}, others, 5000).empty() && !Has(ReportLog(log, "", {}, others, 5000), "Secret"), "a report about Xenith itself");
  const std::string streamed = "1 ready [1 MB]\n1 open cloud-luna-first-light [1 MB]\n1 last picture of cloud-luna-first-light: kept [1 MB]\n1 closed gone-game [1 MB]\n";
  Check(ReportLog(streamed, "", {}, {}, 5000) == "1 ready [1 MB]\n", "a streamed game, or one taken off, is not named either");
  const std::string small = ReportLog(log, "halo-4", own, others, 120);
  Check(LengthInAddress(small) <= 120 && Has(small, "firmware"), "cut to fit, the end stays");
  Check(LengthInAddress("a b\n") == Encoded(Encoded("a b\n")).size(), "the length in GitHub's sign-in address");
  Check(HoldsNetworkAddress("at 10.0.0.4") && !HoldsNetworkAddress("0.3.6 (141)") && !HoldsNetworkAddress("2026.12.28"), "network addresses");
  std::printf(g_failed ? "%d FAILED\n" : "all good\n", g_failed);
  return g_failed;
}
