#import "web_door.h"

#import <Network/Network.h>
#import <UIKit/UIKit.h>

#include <arpa/inet.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <format>
#include <memory>
#include <set>

#import "arrivals.h"
#import "dialogs.h"
#include "door_rules.h"
#import "host.h"

namespace fs = std::filesystem;

namespace xenith {

namespace {

constexpr uint16_t kPort = 8080;
constexpr uint32_t kPiece = 1 << 20;
constexpr int64_t kSpare = 300'000'000;  // left free on the phone

nw_listener_t g_listener = nil;
void (^g_changed)(void) = nil;
std::vector<WebArrival> g_arrivals;
std::string g_code;
int g_wrong = 0;
uint16_t g_port = 0;
NSString* g_problem = nil;
double g_told = 0;
int g_opening = 0;  // counts, so that answers of a door that was closed say nothing

struct Guest {
  nw_connection_t line;
  std::string got;  // read, not yet used
  int file = -1;
  std::string lot;
  fs::path part, whole;
  uint64_t left = 0, at = 0;
  int opening = 0;
  ~Guest() {
    if (file >= 0) {
      close(file);
    }
  }
};
using GuestRef = std::shared_ptr<Guest>;  // handed on as a copy: a block keeps only the address of a reference
std::set<GuestRef> g_guests;

void Tell(bool now) {
  const double time = CACurrentMediaTime();
  if (g_changed && (now || time - g_told > 0.25)) {
    g_told = time;
    g_changed();
  }
}

WebArrival* Find(const std::string& lot) {
  const auto found = std::ranges::find(g_arrivals, lot, &WebArrival::lot);
  return found == g_arrivals.end() ? nullptr : &*found;
}

void NewCode() {
  g_code = std::format("{:06}", arc4random_uniform(1'000'000));
#if XENITH_PREVIEW
  g_code = g_wrong ? "654321" : "123456";  // for tests
#endif
  g_wrong = 0;
}

void Leave(const GuestRef guest) {
  if (guest->file >= 0) {
    close(guest->file);
    guest->file = -1;
  }
  nw_connection_cancel(guest->line);
  g_guests.erase(guest);
}

void Listen(const GuestRef guest);

void Answer(const GuestRef guest, const char* status, const std::string& body, const char* type, bool stay) {
  const std::string head = std::format(
      "HTTP/1.1 {}\r\nContent-Type: {}\r\nContent-Length: {}\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n"
      "X-Frame-Options: DENY\r\nReferrer-Policy: no-referrer\r\nConnection: {}\r\n\r\n",
      status, type, body.size(), stay ? "keep-alive" : "close");
  const std::string all = head + body;
  dispatch_data_t data = dispatch_data_create(all.data(), all.size(), nil, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
  nw_connection_send(guest->line, data, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t error) {
    if (error || !stay) {
      Leave(guest);
    } else {
      Listen(guest);
    }
  });
}
void AnswerJson(const GuestRef guest, const char* status, NSDictionary* json, bool stay = true) {
  NSData* data = [NSJSONSerialization dataWithJSONObject:json options:0 error:nil];
  Answer(guest, status, std::string(static_cast<const char*>(data.bytes), data.length), "application/json", stay);
}

NSString* StateName(WebArrival::State state) {
  return state == WebArrival::Coming ? @"coming" : state == WebArrival::Importing ? @"importing" : state == WebArrival::Done ? @"done" : @"failed";
}

extern const char* const kPage;

void WriteBody(const GuestRef guest) {
  WebArrival* arrival = Find(guest->lot);
  if (!arrival || arrival->state != WebArrival::Coming) {
    Leave(guest);
    return;
  }
  const size_t take = size_t(std::min<uint64_t>(guest->left, guest->got.size()));
  for (size_t done = 0; done < take;) {
    const ssize_t wrote = pwrite(guest->file, guest->got.data() + done, take - done, off_t(guest->at));
    if (wrote <= 0) {
      AnswerJson(guest, "507 Insufficient Storage", @{@"error" : @"The phone could not write the file. Is it full?"}, false);
      return;
    }
    done += size_t(wrote);
    guest->at += uint64_t(wrote);
  }
  guest->got.erase(0, take);
  guest->left -= take;
  arrival->here += take;
  arrival->touched = NSDate.date.timeIntervalSince1970;
  if (guest->left) {
    Tell(false);
    Listen(guest);
    return;
  }
  close(guest->file);
  guest->file = -1;
  std::error_code ec;
  fs::rename(guest->part, guest->whole, ec);
  if (ec) {
    AnswerJson(guest, "500 Internal Server Error", @{@"error" : @"The file could not be kept."}, false);
    return;
  }
  ++arrival->files;
  Tell(true);
  AnswerJson(guest, "200 OK", @{@"ok" : @YES});
}

uint64_t SizeOf(const fs::path& file) {
  struct stat facts;
  return stat(file.c_str(), &facts) == 0 && S_ISREG(facts.st_mode) ? uint64_t(facts.st_size) : 0;
}

// PUT /file?lot=…&path=…&from=…&all=…: a file, or the rest of one that broke off. `all` is the size of the whole lot.
void TakeFile(const GuestRef guest, const WebRequest& request) {
  const std::string lot = request.Query("lot"), path = SafePath(request.Query("path"));
  if (![[NSUUID alloc] initWithUUIDString:Str(lot)] || path.empty() || path.ends_with(".arriving")) {
    AnswerJson(guest, "400 Bad Request", @{@"error" : @"This name cannot be used on the phone."}, false);
    return;
  }
  WebArrival* arrival = Find(lot);
  if (arrival && arrival->state != WebArrival::Coming) {
    AnswerJson(guest, "409 Conflict", @{@"error" : @"This was sent already."}, false);
    return;
  }
  if (int64_t(std::min<uint64_t>(request.length, INT64_MAX / 2)) + kSpare > RoomOnPhone()) {
    AnswerJson(guest, "507 Insufficient Storage", @{@"error" : @"There is not enough room on the phone."}, false);
    return;
  }
  if (!arrival) {
    if (std::ranges::count(g_arrivals, WebArrival::Coming, &WebArrival::state) >= 200) {
      AnswerJson(guest, "429 Too Many Requests", @{@"error" : @"Too much at once."}, false);
      return;
    }
    WebArrival made;
    made.lot = lot;
    made.name = path.substr(0, path.find('/'));
    g_arrivals.insert(g_arrivals.begin(), made);
    arrival = &g_arrivals.front();
  }
  arrival->size = std::max(arrival->size, WholeNumber(request.Query("all")).value_or(0));
  guest->whole = ArrivalFolder(lot) / path;
  guest->part = guest->whole.string() + ".arriving";
  std::error_code ec;
  fs::create_directories(guest->whole.parent_path(), ec);
  const uint64_t from = WholeNumber(request.Query("from")).value_or(0);
  const uint64_t there = SizeOf(guest->part);
  if (from > there) {
    AnswerJson(guest, "409 Conflict", @{@"error" : @"A piece is missing.", @"have" : @(there)}, false);
    return;
  }
  guest->file = open(guest->part.c_str(), O_WRONLY | O_CREAT | O_CLOEXEC, 0644);
  if (guest->file < 0 || ftruncate(guest->file, off_t(from)) != 0) {
    AnswerJson(guest, "500 Internal Server Error", @{@"error" : @"The phone could not open the file."}, false);
    return;
  }
  arrival->here -= std::min(arrival->here, there - from);
  guest->lot = lot;
  guest->at = from;
  guest->left = request.length;
  arrival->touched = NSDate.date.timeIntervalSince1970;
  Tell(true);
  if (LowerText(request.Header("expect")) == "100-continue") {
    static const char go[] = "HTTP/1.1 100 Continue\r\n\r\n";
    nw_connection_send(guest->line, dispatch_data_create(go, sizeof(go) - 1, nil, DISPATCH_DATA_DESTRUCTOR_DEFAULT),
                       NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, false, ^(nw_error_t) {});
  }
  WriteBody(guest);
}

void Import(const std::string lot) {
  WebArrival* arrival = Find(lot);
  arrival->state = WebArrival::Importing;
  arrival->here = arrival->size = std::max(arrival->size, arrival->here);
  Tell(true);
  ImportArrival(lot, ^(std::vector<std::string> games, NSString* text, bool worked) {
    if (WebArrival* now = Find(lot)) {
      now->state = worked ? WebArrival::Done : WebArrival::Failed;
      now->text = text.UTF8String ?: "";
      now->games = std::move(games);
      Tell(true);
    }
  });
}

void Take(const GuestRef guest, const WebRequest& request) {
  if (request.method == "GET" && request.path == "/") {
    Answer(guest, "200 OK", kPage, "text/html; charset=utf-8", true);
    return;
  }
  if (request.method == "GET" && request.path == "/favicon.ico") {
    Answer(guest, "404 Not Found", "", "text/plain", true);
    return;
  }
  // A page of another site cannot send this header without asking first, and that is never answered.
  if (!SameCode(CodeDigits(request.Header("x-xenith-code")), g_code)) {
    if (request.headers.contains("x-xenith-code")) {
      if (++g_wrong >= 5) {
        NewCode();
        Log("the browser page has another code after five wrong ones");
        Tell(true);
      }
    }
    AnswerJson(guest, "403 Forbidden", @{@"error" : @"That is not the code Xenith shows."}, false);
    return;
  }
  g_wrong = 0;
  if (request.method == "PUT" && request.path == "/file") {
    TakeFile(guest, request);
    return;
  }
  if (request.length) {
    AnswerJson(guest, "400 Bad Request", @{@"error" : @"Nothing expected."}, false);
    return;
  }
  const std::string lot = request.Query("lot");
  if (request.method == "GET" && request.path == "/state") {
    NSMutableArray* lots = [NSMutableArray array];
    for (const WebArrival& one : g_arrivals) {
      [lots addObject:@{@"lot" : Str(one.lot), @"state" : StateName(one.state), @"text" : Str(one.text)}];
    }
    AnswerJson(guest, "200 OK", @{@"phone" : UIDevice.currentDevice.name, @"room" : @(std::max<int64_t>(0, RoomOnPhone() - kSpare)), @"lots" : lots});
  } else if (request.method == "GET" && request.path == "/have") {  // how much of a file is here, to go on after a break
    const std::string path = SafePath(request.Query("path"));
    const bool known = Find(lot) && !path.empty();
    const fs::path file = known ? ArrivalFolder(lot) / path : fs::path();
    AnswerJson(guest, "200 OK", @{@"have" : @(known ? SizeOf(file.string() + ".arriving") : 0), @"whole" : @(known && SizeOf(file) > 0)});
  } else if (request.method == "POST" && (request.path == "/done" || request.path == "/drop")) {
    WebArrival* arrival = Find(lot);
    if (!arrival || arrival->state != WebArrival::Coming) {
      AnswerJson(guest, "404 Not Found", @{@"error" : @"Xenith does not know this."});
      return;
    }
    if (request.path == "/drop") {
      g_arrivals.erase(g_arrivals.begin() + (arrival - g_arrivals.data()));
      DropArrival(lot);
      Tell(true);
    } else {
      Import(lot);
    }
    AnswerJson(guest, "200 OK", @{@"ok" : @YES});
  } else {
    AnswerJson(guest, "404 Not Found", @{@"error" : @"There is nothing here."}, false);
  }
}

void Read(const GuestRef guest) {
  if (guest->file >= 0) {
    WriteBody(guest);
    return;
  }
  const size_t end = guest->got.find("\r\n\r\n");
  if (end == std::string::npos) {
    if (guest->got.size() > kLongestHead) {
      Answer(guest, "431 Request Header Fields Too Large", "", "text/plain", false);
    } else {
      Listen(guest);
    }
    return;
  }
  const auto request = ReadHead(std::string_view(guest->got).substr(0, end));
  guest->got.erase(0, end + 4);
  if (!request) {
    Answer(guest, "400 Bad Request", "", "text/plain", false);
    return;
  }
  Take(guest, *request);
}

void Listen(const GuestRef guest) {
  if (!guest->got.empty() && (guest->file >= 0 || guest->got.find("\r\n\r\n") != std::string::npos)) {
    dispatch_async(dispatch_get_main_queue(), ^{ Read(guest); });
    return;
  }
  nw_connection_receive(guest->line, 1, kPiece, ^(dispatch_data_t data, nw_content_context_t, bool complete, nw_error_t error) {
    if (!g_guests.contains(guest)) {
      return;
    }
    if (data) {
      dispatch_data_apply(data, ^bool(dispatch_data_t, size_t, const void* bytes, size_t size) {
        guest->got.append(static_cast<const char*>(bytes), size);
        return true;
      });
      Read(guest);
    } else if (complete || error) {
      Leave(guest);
    }
  });
}

void Start(uint16_t port) {
  g_problem = nil;
  g_port = 0;
  nw_parameters_t how = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
  nw_parameters_prohibit_interface_type(how, nw_interface_type_cellular);
  nw_parameters_set_reuse_local_address(how, true);
  g_listener = nw_listener_create_with_port(std::to_string(port).c_str(), how);
  if (!g_listener) {
    g_problem = @"The page could not be opened.";
    Tell(true);
    return;
  }
  const int opening = g_opening;
  nw_listener_t mine = g_listener;
  nw_listener_set_queue(mine, dispatch_get_main_queue());
  nw_listener_set_state_changed_handler(mine, ^(nw_listener_state_t state, nw_error_t error) {
    if (opening != g_opening || mine != g_listener) {
      return;
    }
    if (state == nw_listener_state_ready) {
      g_port = nw_listener_get_port(mine);
      Log(std::format("browser page open on port {}", g_port));
      Tell(true);
    } else if (state == nw_listener_state_failed || (state == nw_listener_state_waiting && error)) {
      nw_listener_cancel(mine);
      g_listener = nil;
      if (port) {
        Start(0);  // another program of the phone's has that number
      } else {
        g_problem = @"iOS does not let Xenith open the page. Look in Settings, Apps, Xenith whether Local Network is on.";
        Tell(true);
      }
    }
  });
  nw_listener_set_new_connection_handler(mine, ^(nw_connection_t line) {
    if (opening != g_opening || g_guests.size() >= 24) {
      nw_connection_cancel(line);
      return;
    }
    const auto guest = std::make_shared<Guest>();
    guest->line = line;
    g_guests.insert(guest);
    nw_connection_set_queue(line, dispatch_get_main_queue());
    nw_connection_set_state_changed_handler(line, ^(nw_connection_state_t state, nw_error_t) {
      if (state == nw_connection_state_failed && g_guests.contains(guest)) {
        Leave(guest);
      }
    });
    nw_connection_start(line);
    Listen(guest);
  });
  nw_listener_start(mine);
}

}  // namespace

void OpenWebDoor(void (^changed)(void)) {
  g_changed = [changed copy];
  if (g_listener) {
    return;
  }
  ++g_opening;
  NewCode();
  std::erase_if(g_arrivals, [](const WebArrival& one) { return one.state == WebArrival::Done || one.state == WebArrival::Failed; });
  Start(kPort);
}

void CloseWebDoor() {
  g_changed = nil;
  ++g_opening;
  if (g_listener) {
    nw_listener_cancel(g_listener);
    g_listener = nil;
    Log("browser page closed");
  }
  for (const GuestRef guest : std::vector<GuestRef>(g_guests.begin(), g_guests.end())) {
    Leave(guest);
  }
  std::erase_if(g_arrivals, [](const WebArrival& one) {
    if (one.state == WebArrival::Coming) {
      DropArrival(one.lot);
    }
    return one.state == WebArrival::Coming;
  });
}

NSString* WebDoorAddress() {
  if (!g_port) {
    return nil;
  }
  // The phone's own address in the Wi-Fi, a cable, or the network it makes itself (Personal Hotspot).
  std::string best;
  int rank = 0;
  ifaddrs* all = nullptr;
  if (getifaddrs(&all) == 0) {
    for (const ifaddrs* one = all; one; one = one->ifa_next) {
      if (!one->ifa_addr || one->ifa_addr->sa_family != AF_INET || !(one->ifa_flags & IFF_UP) || (one->ifa_flags & IFF_LOOPBACK)) {
        continue;
      }
      const std::string name = one->ifa_name;
      const int worth = name == "en0" ? 3 : name.starts_with("en") ? 2 : name.starts_with("bridge") ? 1 : 0;
      char text[INET_ADDRSTRLEN] = "";
      inet_ntop(AF_INET, &reinterpret_cast<const sockaddr_in*>(one->ifa_addr)->sin_addr, text, sizeof(text));
      if (worth > rank && !std::string_view(text).starts_with("169.254.")) {
        rank = worth;
        best = text;
      }
    }
    freeifaddrs(all);
  }
  return best.empty() ? nil : [NSString stringWithFormat:@"http://%s:%d", best.c_str(), g_port];
}

NSString* WebDoorProblem() { return g_problem; }
NSString* WebDoorCode() { return Str(g_code.substr(0, 3) + " " + g_code.substr(3)); }
const std::vector<WebArrival>& WebArrivals() { return g_arrivals; }
bool WebDoorBusy() { return std::ranges::any_of(g_arrivals, [](const WebArrival& one) { return one.state == WebArrival::Coming; }); }

namespace {
const char* const kPage = R"PAGE(<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Xenith</title><style>
:root{color-scheme:dark}*{box-sizing:border-box;margin:0}
body{font:16px/1.5 -apple-system,"Segoe UI",Roboto,sans-serif;color:#fff;background:#070a08;min-height:100vh;
background-image:radial-gradient(circle at 12% -10%,rgba(140,250,26,.22),transparent 45%),radial-gradient(circle at 95% 105%,rgba(62,107,255,.2),transparent 45%);background-attachment:fixed}
main{max-width:760px;margin:0 auto;padding:48px 22px 60px}
h1{font-size:40px;font-weight:850;letter-spacing:-.02em;line-height:1.1}h1+p{color:#a8b5a8;margin:8px 0 30px}
.card{background:rgba(255,255,255,.055);border:1px solid rgba(255,255,255,.1);border-radius:22px;padding:24px}
#code input{font:700 32px/1 ui-monospace,Menlo,Consolas,monospace;letter-spacing:.24em;width:100%;padding:16px 18px;border-radius:14px;border:1px solid rgba(255,255,255,.18);background:rgba(0,0,0,.35);color:#fff;text-align:center}
#code input:focus{outline:2px solid #8cfa1a}#code p{color:#a8b5a8;margin-bottom:14px}
.bad{color:#ff8d7d;min-height:24px;margin-top:10px}
#drop{border:2px dashed rgba(140,250,26,.45);text-align:center;padding:54px 20px;transition:.15s}
#drop.over{background:rgba(140,250,26,.12);border-color:#8cfa1a;transform:scale(1.01)}
#drop b{font-size:22px;display:block}#drop span{color:#a8b5a8}
button{font:600 16px/1 inherit;font-family:inherit;color:#06100a;background:#8cfa1a;border:0;border-radius:99px;padding:13px 22px;margin:20px 5px 0;cursor:pointer}
button.quiet{background:rgba(255,255,255,.12);color:#fff}button:focus-visible{outline:3px solid #fff}
ul{list-style:none;padding:0;margin-top:20px}li{margin-top:12px;padding:16px 18px;position:relative}
li b{display:block;overflow-wrap:anywhere;padding-right:60px}li small{color:#a8b5a8;font-size:14px;overflow-wrap:anywhere}
.bar{height:6px;border-radius:3px;background:rgba(255,255,255,.12);margin-top:10px;overflow:hidden}.bar i{display:block;height:100%;width:0;background:#8cfa1a;border-radius:3px;transition:width .3s}
li.done small{color:#8cfa1a}li.failed small{color:#ff8d7d}li button{position:absolute;right:12px;top:10px;margin:0;padding:9px 14px;font-size:14px}
[hidden]{display:none!important}footer{color:#7d897d;font-size:14px;margin-top:26px}
</style></head><body><main>
<h1>Xenith</h1><p id="where">Send games to your phone from this computer.</p>
<form class="card" id="code"><p>Type the six numbers Xenith shows on the phone.</p>
<input inputmode="numeric" autocomplete="off" maxlength="7" aria-label="Code" autofocus><div class="bad" role="alert"></div></form>
<section id="send" hidden><div class="card" id="drop"><b>Drop games here</b><span>Disc images, ROMs, BIOS files, keys, folders and saves backups</span><br>
<button id="files">Choose Files</button><button id="folder" class="quiet">Choose a Folder</button>
<input type="file" multiple hidden id="pick"><input type="file" webkitdirectory hidden id="pickfolder"></div>
<ul id="list"></ul><footer>Keep this page and Xenith open until everything has arrived. Files that belong together, such as .cue and .bin, are best dropped together.</footer></section>
</main><script>
const $=s=>document.querySelector(s),box=$('#code input'),bad=$('.bad');let code='',lots=[],working=false;
const size=n=>n>=1e9?(n/1e9).toFixed(n<1e10?2:1)+' GB':n>=1e6?(n/1e6).toFixed(0)+' MB':Math.ceil(n/1e3)+' KB';
const id=()=>{const b=crypto.getRandomValues(new Uint8Array(16));b[6]=b[6]&15|64;b[8]=b[8]&63|128;const h=[...b].map(x=>x.toString(16).padStart(2,'0')).join('');
return (h.slice(0,8)+'-'+h.slice(8,12)+'-'+h.slice(12,16)+'-'+h.slice(16,20)+'-'+h.slice(20)).toUpperCase()};
const ask=(method,path)=>fetch(path,{method,headers:{'X-Xenith-Code':code},cache:'no-store'}).then(async r=>{const j=await r.json().catch(()=>({}));if(!r.ok)throw Object.assign(Error(j.error||'Xenith did not answer.'),{status:r.status});return j});
async function enter(){code=box.value.replace(/\D/g,'');if(code.length!=6)return;bad.textContent='';
try{const s=await ask('GET','/state');$('#where').textContent='Connected to '+s.phone+'. '+size(s.room)+' free.';$('#code').hidden=true;$('#send').hidden=false}
catch(e){bad.textContent=e.status?e.message:'Xenith does not answer. Is its page still open on the phone?';box.select()}}
box.addEventListener('input',enter);$('#code').addEventListener('submit',e=>{e.preventDefault();enter()});
function row(name){const li=document.createElement('li');li.className='card';const b=document.createElement('b'),s=document.createElement('small'),bar=document.createElement('div'),i=document.createElement('i'),x=document.createElement('button');
b.textContent=name;bar.className='bar';bar.append(i);x.textContent='Stop';x.className='quiet';li.append(b,s,bar,x);$('#list').prepend(li);return{li,s,i,bar,x}}
function add(files){files=files.filter(f=>f.file.size&&!f.path.split('/').some(p=>p.startsWith('.')));if(!files.length)return;
const stem=p=>p.replace(/\.[^.\/]+$/,'').replace(/ *\((track|disc|disk|side) *\d+\)/ig,'').toLowerCase(),sheets=files.some(f=>/\.(cue|m3u|ccd|gdi)$/i.test(f.path));
const groups=new Map;for(const f of files){const top=f.path.includes('/')?f.path.split('/')[0]+'/':sheets?'':stem(f.path)+'|'+f.path.split('.').pop();groups.set(top,[...(groups.get(top)||[]),f])}
for(const g of groups.values()){const first=g[0].path.split('/')[0],lot={id:id(),files:g,all:g.reduce((n,f)=>n+f.file.size,0),sent:0,ui:row(g.length>1&&!g[0].path.includes('/')?first+' and '+(g.length-1)+' more':first)};
lot.ui.s.textContent='Waiting, '+size(lot.all);lot.ui.x.onclick=()=>{lot.stopped=true;if(lot.xhr)lot.xhr.abort();ask('POST','/drop?lot='+lot.id).catch(()=>{});lot.ui.li.remove();lots=lots.filter(l=>l!=lot)};lots.push(lot)}
work()}
const put=(lot,f,from,before)=>new Promise((ok,no)=>{const x=lot.xhr=new XMLHttpRequest;let last=Date.now(),at=0,rate=0;
x.open('PUT','/file?lot='+lot.id+'&path='+encodeURIComponent(f.path)+'&from='+from+'&all='+lot.all);x.setRequestHeader('X-Xenith-Code',code);
x.upload.onprogress=e=>{const now=Date.now();if(now-last>700){rate=(e.loaded-at)/(now-last)*1000;last=now;at=e.loaded}const n=before+from+e.loaded;
lot.ui.i.style.width=100*n/lot.all+'%';lot.ui.s.textContent=size(n)+' of '+size(lot.all)+(rate?', '+size(rate)+' a second':'')};
x.onload=()=>{let j={};try{j=JSON.parse(x.responseText)}catch(e){}x.status==200?ok():no(Object.assign(Error(j.error||'Xenith did not take it.'),{final:x.status!=409}))};
x.onerror=()=>no(Error('The connection broke.'));x.onabort=()=>no(Object.assign(Error('Stopped'),{final:true}));x.send(from?f.file.slice(from):f.file)});
async function sendLot(lot){let before=0;for(const f of lot.files){for(let tries=0;;tries++){if(lot.stopped)return;
try{let from=0;if(tries){const h=await ask('GET','/have?lot='+lot.id+'&path='+encodeURIComponent(f.path));if(h.whole)break;from=Math.min(h.have,f.file.size)}
await put(lot,f,from,before);break}catch(e){if(lot.stopped)return;if(e.final||e.status||tries>=20){lot.ui.li.classList.add('failed');lot.ui.s.textContent=e.message;return}
lot.ui.s.textContent='The connection broke. Trying again…';await new Promise(r=>setTimeout(r,2000))}}before+=f.file.size}
lot.ui.i.style.width='100%';lot.ui.s.textContent='Importing…';lot.ui.x.hidden=true;lot.importing=true;await ask('POST','/done?lot='+lot.id).catch(e=>{lot.ui.s.textContent=e.message;lot.ui.li.classList.add('failed')})}
async function work(){if(working)return;working=true;for(let lot;lot=lots.find(l=>!l.begun);){lot.begun=true;await sendLot(lot)}working=false}
setInterval(async()=>{if(!lots.some(l=>l.importing))return;try{const s=await ask('GET','/state');for(const o of s.lots){const l=lots.find(l=>l.id==o.lot);
if(l&&l.importing&&(o.state=='done'||o.state=='failed')){l.importing=false;l.ui.li.classList.add(o.state);l.ui.s.textContent=o.text;l.ui.bar.hidden=true}}}catch(e){}},1500);
addEventListener('beforeunload',e=>{if(working)e.preventDefault()});
$('#files').onclick=()=>$('#pick').click();$('#folder').onclick=()=>$('#pickfolder').click();
$('#pick').onchange=e=>{add([...e.target.files].map(f=>({file:f,path:f.name})));e.target.value=''};
$('#pickfolder').onchange=e=>{add([...e.target.files].map(f=>({file:f,path:f.webkitRelativePath||f.name})));e.target.value=''};
const over=on=>e=>{e.preventDefault();$('#drop').classList.toggle('over',on)};
for(const n of['dragenter','dragover'])addEventListener(n,over(true));addEventListener('dragleave',over(false));
async function walk(entry,path,out){if(entry.isFile){out.push({file:await new Promise((a,b)=>entry.file(a,b)),path:path+entry.name})}
else{const reader=entry.createReader();for(;;){const some=await new Promise((a,b)=>reader.readEntries(a,b));if(!some.length)break;for(const s of some)await walk(s,path+entry.name+'/',out)}}}
addEventListener('drop',async e=>{over(false)(e);if($('#send').hidden)return;const entries=[...e.dataTransfer.items].map(i=>i.webkitGetAsEntry&&i.webkitGetAsEntry()).filter(Boolean),plain=[...e.dataTransfer.files],out=[];
if(entries.length){for(const n of entries)await walk(n,'',out)}else plain.forEach(f=>out.push({file:f,path:f.name}));add(out)});
</script></body></html>)PAGE";
}  // namespace

}  // namespace xenith
