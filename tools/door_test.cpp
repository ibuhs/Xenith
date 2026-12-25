// Tests of what Xenith lets in from a browser or another phone.
//   clang++ -std=c++23 -fsanitize=address,undefined -Iios-app tools/door_test.cpp -o /tmp/door_test && /tmp/door_test
#include <cstdio>
#include <random>

#include "door_rules.h"

using namespace xenith;
static int g_failed = 0;
static void Check(bool ok, const char* what) { if (!ok) { ++g_failed; std::printf("FAILED  %s\n", what); } }

int main() {
  const auto put = ReadHead("PUT /file?path=Super%20Mario/a%2Bb.sfc&from=12 HTTP/1.1\r\nHost: 10.0.0.2:8080\r\nX-Xenith-Code:  123 456 \r\nContent-Length: 77");
  Check(put && put->method == "PUT" && put->path == "/file" && put->Query("path") == "Super Mario/a+b.sfc" && put->Query("from") == "12" &&
            put->length == 77 && put->Header("x-xenith-code") == "123 456", "a request is read");
  Check(ReadHead("GET / HTTP/1.1").has_value(), "the shortest one");
  Check(!ReadHead("GET /%2 HTTP/1.1") && !ReadHead("GET /%zz HTTP/1.1"), "broken letters");
  Check(ReadHead("GET /%41 HTTP/1.1")->path == "/A", "a letter at the end");
  Check(!ReadHead("") && !ReadHead("GET") && !ReadHead("GET  HTTP/1.1") && !ReadHead("GET x HTTP/1.1") && !ReadHead("GET / FTP/1"), "no request");
  Check(!ReadHead("PUT / HTTP/1.1\r\nContent-Length: -1") && !ReadHead("PUT / HTTP/1.1\r\nContent-Length: 5x") &&
            !ReadHead("PUT / HTTP/1.1\r\nContent-Length: 99999999999999999999999"), "wrong lengths");
  Check(!ReadHead("PUT / HTTP/1.1\r\nContent-Length: 5\r\ncontent-length: 6") && !ReadHead("PUT / HTTP/1.1\r\nTransfer-Encoding: chunked"), "no telling the length");
  Check(!ReadHead("GET / HTTP/1.1\r\nnonsense"), "a header without a name");

  Check(SafePath("Halo.iso") == "Halo.iso" && SafePath("a/b/c.bin") == "a/b/c.bin", "names are kept");
  for (const char* bad : {"", "/etc/passwd", "..", "../x", "a/../../x", "a//b", "a/", ".hidden", "a/.b", "a\\b", "a\nb"}) {
    Check(SafePath(bad).empty(), bad);
  }
  Check(SafePath(std::string(300, 'a')).empty(), "too long a name");
  std::string deep = "a";
  for (int i = 0; i < 30; ++i) deep += "/a";
  Check(SafePath(deep).empty(), "too deep");
  Check(SafePath("Pok\xC3\xA9mon (Europe).gba") == "Pok\xC3\xA9mon (Europe).gba", "other letters");

  Check(IsBatchName("0F3A-22bc-9") && !IsBatchName("../../..") && !IsBatchName("short") && !IsBatchName("abcdefgh/"), "folders");
  Check(CodeDigits(" 123-456 ") == "123456" && SameCode("123456", "123456") && !SameCode("123456", "123457") && !SameCode("", "1") &&
            !SameCode("123456", "12345"), "codes");

  // Whatever arrives: no crash, and no path that leaves the folder.
  std::mt19937 dice(7);
  const std::string letters = "GET /?&=%.:\r\n HTTP/1.1abAB09\\\x01\xff-";
  for (int i = 0; i < 400000; ++i) {
    std::string text = i % 2 ? "PUT /" : "";
    for (int n = int(dice() % 40); n; --n) text += letters[dice() % letters.size()];
    if (i % 4 == 1) text += " HTTP/1.1";
    if (const auto request = ReadHead(text)) {
      const std::string path = SafePath(request->path.substr(1));
      Check(path.find("..") != 0 && path.find("/..") == std::string::npos && (path.empty() || path[0] != '/'), "stays inside");
    }
    SafePath(text);
  }
  std::printf("%d failed\n", g_failed);
  return g_failed != 0;
}
