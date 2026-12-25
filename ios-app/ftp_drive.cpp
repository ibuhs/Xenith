// FTP, plain and encrypted ("explicit" FTPS). Passive connections only, as a phone cannot be called back.
#include "remote_drive.h"

#include <Security/SecureTransport.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <charconv>
#include <chrono>
#include <cstring>
#include <ctime>
#include <sstream>

// The one way to encrypt a socket that is already talking, and to let the second connection belong to the first, which most
// FTP servers insist on. Network.framework offers neither.
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

namespace xenith {

namespace {

constexpr int kAnswer = 15;  // seconds
const DriveResult kLost{DriveProblem::Unreachable, "The connection to the drive was lost."};

class Line {
 public:
  ~Line() { Close(); }
  void Close() {
    if (tls_) {
      SSLClose(tls_);
      CFRelease(tls_);
      tls_ = nullptr;
    }
    if (fd_ >= 0) {
      close(fd_);
      fd_ = -1;
    }
    waiting_.clear();
  }
  bool open() const { return fd_ >= 0; }

  bool Connect(const std::string& host, const std::string& port) {
    Close();
    addrinfo hints{}, *found = nullptr;
    hints.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(host.c_str(), port.c_str(), &hints, &found) != 0) {
      return false;
    }
    for (addrinfo* one = found; one && fd_ < 0; one = one->ai_next) {
      const int fd = socket(one->ai_family, one->ai_socktype, one->ai_protocol);
      if (fd < 0) {
        continue;
      }
      fcntl(fd, F_SETFL, O_NONBLOCK);
      const int on = 1;
      setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
      setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, sizeof on);
      int error = connect(fd, one->ai_addr, one->ai_addrlen) == 0 ? 0 : errno;
      if (error == EINPROGRESS) {
        pollfd wait{fd, POLLOUT, 0};
        socklen_t size = sizeof error;
        error = poll(&wait, 1, 8000) == 1 && getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0 ? error : ETIMEDOUT;
      }
      if (error) {
        close(fd);
      } else {
        fd_ = fd;
      }
    }
    freeaddrinfo(found);
    return fd_ >= 0;
  }

  // Encrypts what follows. `session` is the same for both connections of a drive, so that the second one continues the first.
  OSStatus Encrypt(const std::string& host, const std::string& session) {
    tls_ = SSLCreateContext(nullptr, kSSLClientSide, kSSLStreamType);
    SSLSetIOFuncs(tls_, Pull, Push);
    SSLSetConnection(tls_, this);
    SSLSetProtocolVersionMin(tls_, kTLSProtocol12);
    SSLSetPeerDomainName(tls_, host.c_str(), host.size());
    SSLSetPeerID(tls_, session.data(), session.size());
#ifdef XENITH_NET_TEST
    if (g_trust_any_certificate) {
      SSLSetSessionOption(tls_, kSSLSessionOptionBreakOnServerAuth, true);
    }
#endif
    const auto until = Now() + kAnswer;
    for (;;) {
      const OSStatus status = SSLHandshake(tls_);
      if (status == errSSLWouldBlock && Now() < until) {
        Ready(want_write_ ? POLLOUT : POLLIN, 500);
        continue;
      }
      if (status == errSSLServerAuthCompleted) {
        continue;  // tests only
      }
      return status;
    }
  }

  // Above 0: bytes. 0: the other side is done. -1: gone. -2: nothing yet.
  ssize_t Read(void* to, size_t size, int ms) {
    for (int turn = 0; turn < 2; ++turn) {
      if (tls_) {
        size_t got = 0;
        const OSStatus status = SSLRead(tls_, to, size, &got);
        if (got) {
          return ssize_t(got);
        }
        if (status == errSSLClosedGraceful || status == errSSLClosedNoNotify) {
          return 0;
        }
        if (status != errSSLWouldBlock) {
          return -1;
        }
      } else {
        const ssize_t got = recv(fd_, to, size, 0);
        if (got >= 0) {
          return got;
        }
        if (errno != EAGAIN && errno != EINTR) {
          return -1;
        }
      }
      if (turn == 0 && !Ready(POLLIN, ms)) {
        return -2;
      }
    }
    return -2;
  }

  // The same, for writing. Encrypted, the same bytes have to be offered again after -2.
  ssize_t Write(const void* from, size_t size, int ms) {
    for (int turn = 0; turn < 2; ++turn) {
      if (tls_) {
        size_t gone = 0;
        const OSStatus status = held_ ? SSLWrite(tls_, nullptr, 0, &gone) : SSLWrite(tls_, from, size, &gone);
        if (status == noErr) {
          const size_t all = held_ ? held_ : gone;
          held_ = 0;
          return ssize_t(all);
        }
        if (status != errSSLWouldBlock) {
          return -1;
        }
        held_ = held_ ? held_ : gone;  // taken in, not yet on its way
      } else {
        const ssize_t gone = send(fd_, from, size, 0);
        if (gone >= 0) {
          return gone;
        }
        if (errno != EAGAIN && errno != EINTR) {
          return -1;
        }
      }
      if (turn == 0 && !Ready(POLLOUT, ms)) {
        return -2;
      }
    }
    return -2;
  }

  bool Say(const std::string& text) {
    const auto until = Now() + kAnswer;
    for (size_t at = 0; at < text.size();) {
      const ssize_t n = Write(text.data() + at, text.size() - at, 1000);
      if (n == -1 || Now() > until) {
        return false;
      }
      at += n > 0 ? size_t(n) : 0;
    }
    return true;
  }

  bool Hear(std::string& line, double until) {
    for (;;) {
      if (const size_t end = waiting_.find('\n'); end != std::string::npos) {
        line = waiting_.substr(0, end);
        waiting_.erase(0, end + 1);
        while (!line.empty() && line.back() == '\r') {
          line.pop_back();
        }
        return true;
      }
      char data[2048];
      const ssize_t n = Read(data, sizeof data, 500);
      if (n == 0 || n == -1 || (n == -2 && Now() > until) || waiting_.size() > 1 << 20) {
        return false;
      }
      if (n > 0) {
        waiting_.append(data, size_t(n));
      }
    }
  }

  // Says that no more comes, which ends a file. The answer on the other connection tells whether it arrived.
  void Finish() {
    if (tls_) {
      SSLClose(tls_);
    }
    shutdown(fd_, SHUT_WR);
  }

  static double Now() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

 private:
  bool Ready(short what, int ms) const {
    pollfd wait{fd_, what, 0};
    return poll(&wait, 1, ms) > 0;
  }
  static OSStatus Pull(SSLConnectionRef line, void* data, size_t* size) {
    auto* self = static_cast<Line*>(const_cast<void*>(line));
    self->want_write_ = false;
    size_t got = 0;
    while (got < *size) {
      const ssize_t n = recv(self->fd_, static_cast<char*>(data) + got, *size - got, 0);
      if (n > 0) {
        got += size_t(n);
        continue;
      }
      const OSStatus status = n == 0 ? errSSLClosedNoNotify : errno == EAGAIN || errno == EINTR ? errSSLWouldBlock : errSSLClosedAbort;
      *size = got;
      return status;
    }
    return noErr;
  }
  static OSStatus Push(SSLConnectionRef line, const void* data, size_t* size) {
    auto* self = static_cast<Line*>(const_cast<void*>(line));
    size_t gone = 0;
    while (gone < *size) {
      const ssize_t n = send(self->fd_, static_cast<const char*>(data) + gone, *size - gone, 0);
      if (n > 0) {
        gone += size_t(n);
        continue;
      }
      self->want_write_ = true;
      const OSStatus status = errno == EAGAIN || errno == EINTR ? errSSLWouldBlock : errSSLClosedAbort;
      *size = gone;
      return status;
    }
    return noErr;
  }

  int fd_ = -1;
  SSLContextRef tls_ = nullptr;
  size_t held_ = 0;
  bool want_write_ = false;
  std::string waiting_;
};

uint64_t Number(std::string_view text) {
  uint64_t value = 0;
  std::from_chars(text.data(), text.data() + text.size(), value);
  return value;
}

uint64_t Moment(const std::string& text) {  // "20261224165000", always UTC
  tm parts{};
  if (text.size() < 14 || sscanf(text.c_str(), "%4d%2d%2d%2d%2d%2d", &parts.tm_year, &parts.tm_mon, &parts.tm_mday, &parts.tm_hour, &parts.tm_min, &parts.tm_sec) != 6) {
    return 0;
  }
  parts.tm_year -= 1900;
  parts.tm_mon -= 1;
  return uint64_t(std::max<time_t>(timegm(&parts), 0));
}

class FtpDrive final : public RemoteDrive {
 public:
  ~FtpDrive() override {
    if (line_.open()) {
      line_.Say("QUIT\r\n");
    }
  }

  DriveResult Open(const DriveLogin& login) override {
    secure_ = login.host.starts_with("ftps://");
    std::string address = login.host.substr(secure_ ? 7 : 6);
    root_.clear();
    if (const size_t slash = address.find('/'); slash != std::string::npos) {
      root_ = address.substr(slash);
      while (!root_.empty() && root_.back() == '/') {
        root_.pop_back();
      }
      address.resize(slash);
    }
    std::string port = "21";
    if (address.starts_with("[")) {  // [fe80::1]:21
      const size_t end = address.find(']');
      if (end != std::string::npos) {
        if (address.substr(end + 1).starts_with(":")) port = address.substr(end + 2);
        address = address.substr(1, end - 1);
      }
    } else if (const size_t colon = address.rfind(':'); colon != std::string::npos && address.find(':') == colon) {
      port = address.substr(colon + 1);
      address.resize(colon);
    }
    host_ = address;
    session_ = host_ + ":" + port + "/" + std::to_string(uint64_t(this));
    if (!line_.Connect(host_, port)) {
      return {DriveProblem::Unreachable, "The drive at " + host_ + " does not answer."};
    }
    std::string text;
    if (Answer(text) != 220) {
      return Lost("The server at " + host_ + " does not speak FTP.");
    }
    if (secure_) {
      if (Ask("AUTH TLS", text) != 234) {
        line_.Close();
        return {DriveProblem::Other, "This server has no encrypted FTP."};
      }
      if (const OSStatus status = line_.Encrypt(host_, session_); status != noErr) {
        line_.Close();
        const bool trust = status == errSSLXCertChainInvalid || status == errSSLBadCert || status == errSSLUnknownRootCert || status == errSSLNoRootCert ||
                           status == errSSLCertExpired || status == errSSLCertNotYetValid;
        return trust || status == errSSLHostNameMismatch
                   ? DriveResult{DriveProblem::Other, "This phone does not trust the server's certificate. Install it on the phone, or use FTP without encryption at home."}
                   : DriveResult{DriveProblem::Unreachable, "No encrypted connection to the server came about."};
      }
    }
    int code = Ask("USER " + (login.user.empty() ? "anonymous" : login.user), text);
    if (code == 331) {
      code = Ask("PASS " + (login.user.empty() ? "guest" : login.password), text);
    }
    if (code != 230 && code != 232) {
      const bool refused = code == 530 || code == 430 || code == 332;
      line_.Close();
      return refused ? DriveResult{DriveProblem::Refused, login.user.empty() ? "The drive asks for a user name and password." : "The drive did not accept the user name or password."}
                     : DriveResult{DriveProblem::Unreachable, "The drive at " + host_ + " does not answer."};
    }
    if (secure_ && (Ask("PBSZ 0", text) / 100 != 2 || Ask("PROT P", text) / 100 != 2)) {
      line_.Close();
      return {DriveProblem::Other, "This server does not encrypt the files."};
    }
    Ask("OPTS UTF8 ON", text);
    lists_ = false;
    if (Ask("FEAT", text) == 211) {
      std::ranges::transform(text, text.begin(), [](unsigned char c) { return char(std::toupper(c)); });
      lists_ = text.find("MLST") != std::string::npos;
    }
    if (Ask("TYPE I", text) != 200) {
      return Lost("The drive does not answer.");
    }
    if (root_.empty() && Ask("PWD", text) == 257) {  // where this user begins, which need not be "/"
      const size_t first = text.find('"'), last = text.rfind('"');
      if (first != std::string::npos && last > first + 1) {
        root_ = text.substr(first + 1, last - first - 1);
        while (!root_.empty() && root_.back() == '/') {
          root_.pop_back();
        }
      }
    }
    if (Ask("CWD " + Full(""), text) / 100 != 2) {
      line_.Close();
      return {DriveProblem::Missing, "The folder in the address is not on the drive."};
    }
    return {};
  }

  DriveResult List(const std::string& folder, std::vector<RemoteFile>& files) override {
    files.clear();
    if (DriveResult result = Everything(folder, files); !result) {
      return result;
    }
    std::erase_if(files, [](const RemoteFile& file) { return HiddenOnDrive(file.name); });
    SortFiles(files);
    return {};
  }

  DriveResult Look(const std::string& path, RemoteFile& file) override {
    if (!line_.open()) {
      return {DriveProblem::Unreachable, "The drive is not connected."};
    }
    const std::string name = std::filesystem::path(path).filename().string();
    std::string text;
    if (lists_) {
      const int code = Ask("MLST " + Full(path), text);
      if (code == 250) {
        std::istringstream lines(text);
        for (std::string line; std::getline(lines, line);) {
          if (line.starts_with(" ") && Facts(line.substr(1), file)) {
            file.name = name;
            return {};
          }
        }
      }
      return code / 100 == 5 ? DriveResult{DriveProblem::Missing, name + " is not on the drive."} : Lost("The drive does not answer.");
    }
    int code = Ask("SIZE " + Full(path), text);
    if (code == 213) {
      file = {name, false, Number(text), 0};
      if (Ask("MDTM " + Full(path), text) == 213) {
        file.changed = Moment(text);
      }
      return {};
    }
    if (code / 100 == 5) {
      code = Ask("CWD " + Full(path), text);
      if (code / 100 == 2) {
        file = {name, true, 0, 0};
        return {};
      }
    }
    return code / 100 == 5 ? DriveResult{DriveProblem::Missing, name + " is not on the drive."} : Lost("The drive does not answer.");
  }

  DriveResult MakeOne(const std::string& folder) override {
    std::string text;
    const int code = Ask("MKD " + Full(folder), text);
    return code == 257 || code == 250 ? DriveResult{} : NotAllowed(code);
  }
  DriveResult Remove(const std::string& path) override {
    std::string text;
    const int code = Ask("DELE " + Full(path), text);
    return code / 100 == 2 ? DriveResult{} : NotAllowed(code);
  }
  DriveResult Free(uint64_t&) override { return {DriveProblem::Other, "FTP does not tell the free space."}; }

 protected:
  bool GoesOn() const override { return true; }

  DriveResult Rename(const std::string& from, const std::string& to) override {
    std::string text;
    int code = Ask("RNFR " + Full(from), text);
    if (code == 350) {
      code = Ask("RNTO " + Full(to), text);
    }
    return code / 100 == 2 ? DriveResult{} : NotAllowed(code);
  }

  DriveResult Read(const std::string& path, uint64_t from, uint64_t, const Sink& sink, const std::function<bool()>& tick) override {
    Line data;
    std::string text;
    if (DriveResult result = Second(data); !result) {
      return result;
    }
    if (from && Ask("REST " + std::to_string(from), text) != 350) {
      line_.Close();
      return {DriveProblem::Changed, "This server cannot go on in the middle of a file."};
    }
    if (DriveResult result = Start("RETR " + Full(path), data); !result) {
      return result;
    }
    std::vector<char> block(256 * 1024);
    double heard = Line::Now();
    for (;;) {
      const ssize_t n = data.Read(block.data(), block.size(), 500);
      if (n > 0) {
        heard = Line::Now();
        if (!sink(block.data(), size_t(n))) {
          line_.Close();
          return {DriveProblem::Stopped, ""};
        }
      } else if (n == -2) {
        if (!tick()) {
          line_.Close();
          return {DriveProblem::Stopped, ""};
        }
        if (Line::Now() - heard > kAnswer) {
          line_.Close();
          return kLost;
        }
      } else {
        break;
      }
    }
    data.Close();
    if (Answer(text) / 100 != 2) {
      line_.Close();
      return kLost;
    }
    return {};
  }

  DriveResult Write(const std::filesystem::path& file, uint64_t from, uint64_t whole, const std::string& path,
                    const std::function<bool(uint64_t)>& progress) override {
    struct Descriptor {
      int value;
      ~Descriptor() { if (value >= 0) close(value); }
    } in{open(file.c_str(), O_RDONLY)};
    if (in.value < 0) {
      return {DriveProblem::Local, "The game's file is no longer on this phone."};
    }
    Line data;
    std::string text;
    if (DriveResult result = Second(data); !result) {
      return result;
    }
    if (DriveResult result = Start((from ? "APPE " : "STOR ") + Full(path), data, true); !result) {
      return result;
    }
    std::vector<char> block(256 * 1024);
    uint64_t here = from;
    double heard = Line::Now();
    while (here < whole) {
      const ssize_t got = pread(in.value, block.data(), size_t(std::min<uint64_t>(block.size(), whole - here)), off_t(here));
      if (got <= 0) {
        line_.Close();
        return {DriveProblem::Local, "The game's file could not be read on this phone."};
      }
      for (size_t at = 0; at < size_t(got);) {
        const ssize_t n = data.Write(block.data() + at, size_t(got) - at, 500);
        if (n > 0) {
          at += size_t(n);
          heard = Line::Now();
        } else if (n == -1 || Line::Now() - heard > kAnswer * 2) {
          return Ended();
        }
        if (!progress(here + at)) {
          line_.Close();
          return {DriveProblem::Stopped, ""};
        }
      }
      here += uint64_t(got);
    }
    data.Finish();
    // The server may still be writing: it answers when it is done.
    const int code = Answer(text, 120);
    return code / 100 == 2 ? DriveResult{} : code == 452 || code == 552 ? DriveResult{DriveProblem::Full, "The drive is full."} : code ? NotAllowed(code) : Lost(kLost.text);
  }

 private:
  std::string Full(const std::string& path) const { return path.empty() ? root_.empty() ? "/" : root_ : root_ + "/" + path; }

  DriveResult Lost(const std::string& text) {
    line_.Close();
    return {DriveProblem::Unreachable, text};
  }
  DriveResult NotAllowed(int code) {
    if (code == 0 || code == 421) {
      return Lost("The drive does not answer.");
    }
    return code == 452 || code == 552 ? DriveResult{DriveProblem::Full, "The drive is full."} : DriveResult{DriveProblem::Refused, "The drive does not let this user write here."};
  }
  // The connection for the file broke. The other one may say why.
  DriveResult Ended() {
    std::string text;
    const int code = Answer(text, 3);
    line_.Close();
    return code == 452 || code == 552 ? DriveResult{DriveProblem::Full, "The drive is full."} : kLost;
  }

  // 0 when nothing came. `text` gets all lines of the answer.
  int Answer(std::string& text, int seconds = kAnswer) {
    text.clear();
    const double until = Line::Now() + seconds;
    int code = 0;
    for (std::string line; line_.Hear(line, until);) {
      const bool numbered = line.size() >= 3 && std::ranges::all_of(line.substr(0, 3), [](unsigned char c) { return std::isdigit(c); });
      if (code == 0) {
        if (!numbered) {
          return 0;
        }
        code = int(Number(line.substr(0, 3)));
        text = line.size() > 4 ? line.substr(4) : "";
        if (line.size() < 4 || line[3] != '-') {
          return code;
        }
      } else if (numbered && int(Number(line.substr(0, 3))) == code && (line.size() < 4 || line[3] == ' ')) {
        return code;
      } else {
        text += "\n" + line;
      }
    }
    return 0;
  }
  int Ask(const std::string& what, std::string& text) {
    if (what.find_first_of("\r\n") != std::string::npos) {
      return 553;  // a name that would be a second command
    }
    return line_.open() && line_.Say(what + "\r\n") ? Answer(text) : 0;
  }

  // The connection a file or a list comes through. Always to the server itself, whatever address it names.
  DriveResult Second(Line& data) {
    if (!line_.open()) {
      return {DriveProblem::Unreachable, "The drive is not connected."};
    }
    std::string text, port;
    int code = Ask("EPSV", text);
    if (code == 229) {
      const size_t at = text.find("|||");
      port = at == std::string::npos ? "" : std::to_string(Number(std::string_view(text).substr(at + 3)));
    } else if (code != 0 && (code = Ask("PASV", text)) == 227) {
      int a, b, c, d, high, low;
      const size_t at = text.find_first_of("0123456789");
      if (at != std::string::npos && sscanf(text.c_str() + at, "%d,%d,%d,%d,%d,%d", &a, &b, &c, &d, &high, &low) == 6) {
        port = std::to_string(high * 256 + low);
      }
    }
    if (code == 0) {
      return Lost("The drive does not answer.");
    }
    if (port.empty() || !data.Connect(host_, port)) {
      return Lost("The server's second connection, for the files, could not be opened.");
    }
    return {};
  }
  DriveResult Start(const std::string& what, Line& data, bool writes = false) {
    std::string text;
    if (const int code = Ask(what, text); code / 100 != 1) {
      if (writes) {
        return NotAllowed(code);
      }
      return code / 100 == 5 ? DriveResult{DriveProblem::Missing, "It is not on the drive."} : Lost("The drive does not answer.");
    }
    if (secure_ && data.Encrypt(host_, session_) != noErr) {
      return Lost("No encrypted connection for the file came about.");
    }
    return {};
  }

  // "type=file;size=12;modify=20261224165000; name"
  static bool Facts(const std::string& line, RemoteFile& file) {
    const size_t space = line.find(' ');
    if (space == std::string::npos) {
      return false;
    }
    file = {line.substr(space + 1), false, 0, 0};
    std::istringstream facts(line.substr(0, space));
    bool known = false;
    for (std::string fact; std::getline(facts, fact, ';');) {
      const size_t is = fact.find('=');
      if (is == std::string::npos) {
        continue;
      }
      std::string key = fact.substr(0, is), value = fact.substr(is + 1);
      std::ranges::transform(key, key.begin(), [](unsigned char c) { return char(std::tolower(c)); });
      if (key == "type") {
        std::ranges::transform(value, value.begin(), [](unsigned char c) { return char(std::tolower(c)); });
        known = value == "file" || value == "dir" || value == "cdir";
        file.folder = value != "file";
      } else if (key == "size") {
        file.size = Number(value);
      } else if (key == "modify") {
        file.changed = Moment(value);
      }
    }
    return known;
  }

  // "-rw-r--r-- 1 user group 1234 Dec 24 16:50 name", or Windows' "12-24-26 04:50PM <DIR> name"
  static bool Classic(const std::string& line, RemoteFile& file) {
    std::istringstream words(line);
    std::string first;
    words >> first;
    int skip;
    if (first.size() >= 10 && (first[0] == '-' || first[0] == 'd')) {
      std::string links, user, group, size;
      words >> links >> user >> group >> size;
      file = {"", first[0] == 'd', Number(size), 0};
      skip = 3;
    } else if (first.size() >= 8 && std::isdigit(static_cast<unsigned char>(first[0])) && first.find('-') != std::string::npos) {
      std::string time, size;
      words >> time >> size;
      file = {"", size == "<DIR>", Number(size), 0};
      skip = 0;
    } else {
      return false;
    }
    for (std::string word; skip > 0; --skip) {
      words >> word;
    }
    words.get();
    if (skip == 0 && first[0] != '-' && first[0] != 'd') {
      words >> std::ws;
    }
    std::getline(words, file.name);
    return !file.name.empty();
  }

  DriveResult Everything(const std::string& folder, std::vector<RemoteFile>& files) {
    std::string text;
    Line data;
    if (!line_.open()) {
      return {DriveProblem::Unreachable, "The drive is not connected."};
    }
    if (const int code = Ask("CWD " + Full(folder), text); code / 100 != 2) {
      return code / 100 == 5 ? DriveResult{DriveProblem::Missing, "This folder is not on the drive."} : Lost("The drive does not answer.");
    }
    if (DriveResult result = Second(data); !result) {
      return result;
    }
    if (DriveResult result = Start(lists_ ? "MLSD" : "LIST", data); !result) {
      return result;
    }
    const double until = Line::Now() + 60;
    for (std::string line; data.Hear(line, until);) {
      RemoteFile file;
      if ((lists_ ? Facts(line, file) : Classic(line, file)) && file.name != "." && file.name != "..") {
        files.push_back(file);
      }
    }
    data.Close();
    return Answer(text) / 100 == 2 ? DriveResult{} : Lost("The connection to the drive was lost.");
  }

  Line line_;
  std::string host_, root_, session_;
  bool secure_ = false;
  bool lists_ = false;  // MLSD: exact sizes and times
};

}  // namespace

std::unique_ptr<RemoteDrive> MakeFtpDrive() { return std::make_unique<FtpDrive>(); }

}  // namespace xenith
