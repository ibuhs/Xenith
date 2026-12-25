// WebDAV: Nextcloud, ownCloud, most NAS boxes and many web hosts. The system's own HTTP does the encryption, the sign-in and
// proxies. A copy to the phone goes on where it stopped. One to the drive begins again: WebDAV has no common way to add to a file.
#include "remote_drive.h"

#import <Foundation/Foundation.h>

#include <algorithm>
#include <ctime>
#include <functional>
#include <mutex>

#include <xlocale.h>

namespace xenith {
namespace {

NSString* Text(const std::string& text) { return [NSString stringWithUTF8String:text.c_str()] ?: @""; }

}  // namespace
}  // namespace xenith

// One request at a time. The worker waits; the session's queue tells it what comes.
@interface XenithWebLine : NSObject <NSURLSessionDataDelegate>
@property(nonatomic, copy) NSString *user, *password;
@property(nonatomic, copy) bool (^received)(NSData* data);  // for a file: false stops
@property(nonatomic, readonly) NSMutableData* body;
@property(nonatomic, readonly) NSHTTPURLResponse* response;
@property(nonatomic, readonly) NSError* error;
@property(atomic, readonly) int64_t sent;
@property(nonatomic) NSInteger wanted;  // the status `received` is for
- (BOOL)run:(NSURLSessionTask*)task tick:(std::function<bool()>)tick;
@end

@implementation XenithWebLine {
  dispatch_semaphore_t _done;
}

- (BOOL)run:(NSURLSessionTask*)task tick:(std::function<bool()>)tick {
  _done = dispatch_semaphore_create(0);
  _body = [NSMutableData data];
  _response = nil;
  _error = nil;
  _sent = 0;
  [task resume];
  BOOL stopped = NO;
  while (dispatch_semaphore_wait(_done, dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC)) != 0) {
    if (!stopped && tick && !tick()) {
      stopped = YES;
      [task cancel];
    }
  }
  return !stopped;
}

- (void)URLSession:(NSURLSession*)session task:(NSURLSessionTask*)task didSendBodyData:(int64_t)now totalBytesSent:(int64_t)sent totalBytesExpectedToSend:(int64_t)all {
  _sent = sent;
}

- (void)URLSession:(NSURLSession*)session dataTask:(NSURLSessionDataTask*)task didReceiveResponse:(NSURLResponse*)response
    completionHandler:(void (^)(NSURLSessionResponseDisposition))answer {
  _response = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse*)response : nil;
  // The whole file instead of the rest of it, or a page that says why not: not into the game's file.
  answer(_received && _response.statusCode != _wanted ? NSURLSessionResponseCancel : NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession*)session dataTask:(NSURLSessionDataTask*)task didReceiveData:(NSData*)data {
  if (_received) {
    if (!_received(data)) {
      [task cancel];
    }
  } else if (_body.length < 64 << 20) {
    [_body appendData:data];
  }
}

- (void)URLSession:(NSURLSession*)session task:(NSURLSessionTask*)task didReceiveChallenge:(NSURLAuthenticationChallenge*)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential*))answer {
  NSString* kind = challenge.protectionSpace.authenticationMethod;
#ifdef XENITH_NET_TEST
  if (xenith::g_trust_any_certificate && [kind isEqualToString:NSURLAuthenticationMethodServerTrust]) {
    answer(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:challenge.protectionSpace.serverTrust]);
    return;
  }
#endif
  const BOOL password = [kind isEqualToString:NSURLAuthenticationMethodHTTPDigest] || [kind isEqualToString:NSURLAuthenticationMethodHTTPBasic];
  if (password && _user.length && challenge.previousFailureCount == 0 && [challenge.protectionSpace.host isEqualToString:task.originalRequest.URL.host]) {
    answer(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialWithUser:_user password:_password persistence:NSURLCredentialPersistenceNone]);
  } else {
    answer(NSURLSessionAuthChallengePerformDefaultHandling, nil);  // a refused password: the 401 comes through
  }
}

- (void)URLSession:(NSURLSession*)session task:(NSURLSessionTask*)task willPerformHTTPRedirection:(NSHTTPURLResponse*)response newRequest:(NSURLRequest*)next
    completionHandler:(void (^)(NSURLRequest*))answer {
  // Only within the same server and never out of the encryption, with the request as it was.
  NSURL *from = task.originalRequest.URL, *to = next.URL;
  if (![from.host isEqualToString:to.host] || ([from.scheme isEqualToString:@"https"] && ![to.scheme isEqualToString:@"https"]) || task.originalRequest.HTTPBodyStream) {
    answer(nil);
    return;
  }
  NSMutableURLRequest* same = [task.originalRequest mutableCopy];
  same.URL = to;
  answer(same);
}

- (void)URLSession:(NSURLSession*)session task:(NSURLSessionTask*)task didCompleteWithError:(NSError*)error {
  _error = error;
  if (!_response && [task.response isKindOfClass:NSHTTPURLResponse.class]) {
    _response = (NSHTTPURLResponse*)task.response;
  }
  dispatch_semaphore_signal(_done);
}
@end

// The answer to PROPFIND: one entry for each thing.
@interface XenithDavList : NSObject <NSXMLParserDelegate>
@property(nonatomic, readonly) NSMutableArray<NSMutableDictionary<NSString*, NSString*>*>* entries;
@end
@implementation XenithDavList {
  NSMutableString* _text;
}
- (instancetype)initWithData:(NSData*)data {
  self = [super init];
  _entries = [NSMutableArray array];
  NSXMLParser* parser = [[NSXMLParser alloc] initWithData:data];
  parser.shouldProcessNamespaces = YES;
  parser.shouldResolveExternalEntities = NO;
  parser.delegate = self;
  return [parser parse] ? self : nil;
}
- (void)parser:(NSXMLParser*)parser didStartElement:(NSString*)name namespaceURI:(NSString*)space qualifiedName:(NSString*)full attributes:(NSDictionary*)attributes {
  if ([name isEqualToString:@"response"]) {
    [_entries addObject:[NSMutableDictionary dictionary]];
  } else if ([name isEqualToString:@"collection"]) {
    _entries.lastObject[@"folder"] = @"yes";
  }
  _text = [NSMutableString string];
}
- (void)parser:(NSXMLParser*)parser foundCharacters:(NSString*)text { [_text appendString:text]; }
- (void)parser:(NSXMLParser*)parser didEndElement:(NSString*)name namespaceURI:(NSString*)space qualifiedName:(NSString*)full {
  NSString* text = [_text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (text.length && [@[ @"href", @"getcontentlength", @"getlastmodified", @"quota-available-bytes" ] containsObject:name] && !_entries.lastObject[name]) {
    _entries.lastObject[name] = text;
  }
  _text = [NSMutableString string];
}
@end

namespace xenith {
namespace {

class WebDrive final : public RemoteDrive {
 public:
  ~WebDrive() override { [session_ invalidateAndCancel]; }

  DriveResult Open(const DriveLogin& login) override {
    @autoreleasepool {
      NSURLComponents* parts = [NSURLComponents componentsWithString:Text(login.host)]
                                   ?: [NSURLComponents componentsWithString:[Text(login.host) stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLFragmentAllowedCharacterSet]];
      if (!parts.host.length) {
        return {DriveProblem::Unreachable, "This is not a web address."};
      }
      parts.user = parts.password = parts.query = parts.fragment = nil;
      while ([parts.percentEncodedPath hasSuffix:@"/"]) {
        parts.percentEncodedPath = [parts.percentEncodedPath substringToIndex:parts.percentEncodedPath.length - 1];
      }
      root_ = parts;
      line_ = [XenithWebLine new];
      line_.user = Text(login.user);
      line_.password = Text(login.password);
      NSURLSessionConfiguration* how = NSURLSessionConfiguration.ephemeralSessionConfiguration;
      how.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
      how.URLCredentialStorage = nil;
      how.timeoutIntervalForRequest = 25;  // without a byte
      how.timeoutIntervalForResource = 7 * 24 * 3600;
      how.HTTPAdditionalHeaders = @{@"Accept-Encoding" : @"identity"};  // the sizes are the files'
      NSOperationQueue* queue = [NSOperationQueue new];
      queue.maxConcurrentOperationCount = 1;
      session_ = [NSURLSession sessionWithConfiguration:how delegate:line_ delegateQueue:queue];
      if (login.user.size()) {
        NSData* both = [Text(login.user + ":" + login.password) dataUsingEncoding:NSUTF8StringEncoding];
        basic_ = [parts.scheme isEqualToString:@"https"] ? [@"Basic " stringByAppendingString:[both base64EncodedStringWithOptions:0]] : nil;
      }
      RemoteFile top;
      DriveResult result = Ask("", true, 0, nullptr, &top);
      if (!result) {
        [session_ invalidateAndCancel];
        session_ = nil;
      }
      return result.problem == DriveProblem::Missing ? DriveResult{DriveProblem::Missing, "The folder in the address is not on the server."} : result;
    }
  }

  DriveResult List(const std::string& folder, std::vector<RemoteFile>& files) override {
    files.clear();
    if (DriveResult result = Ask(folder, true, 1, &files, nullptr); !result) {
      return result;
    }
    std::erase_if(files, [](const RemoteFile& file) { return HiddenOnDrive(file.name); });
    SortFiles(files);
    return {};
  }

  DriveResult Look(const std::string& path, RemoteFile& file) override {
    if (DriveResult result = Ask(path, false, 0, nullptr, &file); !result) {
      return result;
    }
    file.name = NameOf(path);
    return {};
  }

  DriveResult MakeOne(const std::string& folder) override { return Simple(@"MKCOL", folder, true, nil); }
  DriveResult Remove(const std::string& path) override { return Simple(@"DELETE", path, false, nil); }

  DriveResult Free(uint64_t& bytes) override {
    return Ask("", true, 0, nullptr, nullptr, &bytes);
  }

 protected:
  bool GoesOn() const override { return false; }

  DriveResult Rename(const std::string& from, const std::string& to) override {
    return Simple(@"MOVE", from, false, @{@"Destination" : Address(to, false).absoluteString, @"Overwrite" : @"F"});
  }

  DriveResult Read(const std::string& path, uint64_t from, uint64_t, const Sink& sink, const std::function<bool()>& tick) override {
    @autoreleasepool {
      if (!session_) {
        return {DriveProblem::Unreachable, "The drive is not connected."};
      }
      NSMutableURLRequest* request = Request(@"GET", path, false);
      if (from) {
        [request setValue:[NSString stringWithFormat:@"bytes=%llu-", from] forHTTPHeaderField:@"Range"];
      }
      // The bytes come on the session's thread, and this one asks whether to go on: never both at once.
      struct Shared {
        std::mutex lock;
        bool stopped = false;
      };
      const auto shared = std::make_shared<Shared>();
      const Sink* to = &sink;  // outlives the request: run: returns after its last call
      line_.wanted = from ? 206 : 200;
      line_.received = ^bool(NSData* data) {
        const std::lock_guard hold(shared->lock);
        [data enumerateByteRangesUsingBlock:^(const void* bytes, NSRange range, BOOL* stop) {
          shared->stopped = shared->stopped || !(*to)(bytes, range.length);
          *stop = shared->stopped;
        }];
        return !shared->stopped;
      };
      const BOOL ran = [line_ run:[session_ dataTaskWithRequest:request] tick:[&] {
        const std::lock_guard hold(shared->lock);
        return shared->stopped || tick();
      }];
      line_.received = nil;
      if (shared->stopped || !ran) {
        return {DriveProblem::Stopped, ""};
      }
      const NSInteger status = line_.response.statusCode;
      if (from && status == 200) {
        return {DriveProblem::Changed, "This server cannot go on in the middle of a file."};
      }
      return status == (from ? 206 : 200) && !line_.error ? DriveResult{} : Verdict("It");
    }
  }

  DriveResult Write(const std::filesystem::path& file, uint64_t, uint64_t, const std::string& path, const std::function<bool(uint64_t)>& progress) override {
    @autoreleasepool {
      if (!session_) {
        return {DriveProblem::Unreachable, "The drive is not connected."};
      }
      NSMutableURLRequest* request = Request(@"PUT", path, false);
      request.timeoutInterval = 300;  // some servers put the file together before they answer
      [request setValue:@"application/octet-stream" forHTTPHeaderField:@"Content-Type"];
      NSURLSessionTask* task = [session_ uploadTaskWithRequest:request fromFile:[NSURL fileURLWithPath:Text(file.string())]];
      XenithWebLine* line = line_;
      if (![line_ run:task tick:[&] { return progress(uint64_t(line.sent)); }]) {
        return {DriveProblem::Stopped, ""};
      }
      return line_.response.statusCode / 100 == 2 && !line_.error ? DriveResult{} : Verdict("The file");
    }
  }

 private:
  static std::string NameOf(const std::string& path) { return std::filesystem::path(path).filename().string(); }

  NSURL* Address(const std::string& path, bool folder) const {
    NSMutableCharacterSet* plain = [NSMutableCharacterSet alphanumericCharacterSet];  // of ASCII only, below
    [plain formIntersectionWithCharacterSet:[NSCharacterSet characterSetWithRange:NSMakeRange(0, 128)]];
    [plain addCharactersInString:@"-._~/()!'"];
    NSURLComponents* parts = [root_ copy];
    NSString* own = [Text(path) stringByAddingPercentEncodingWithAllowedCharacters:plain];
    parts.percentEncodedPath = [NSString stringWithFormat:@"%@%@%@%@", parts.percentEncodedPath, own.length ? @"/" : @"", own, folder ? @"/" : @""];
    return parts.URL;
  }

  NSMutableURLRequest* Request(NSString* method, const std::string& path, bool folder) const {
    NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:Address(path, folder)];
    request.HTTPMethod = method;
    if (basic_) {
      [request setValue:basic_ forHTTPHeaderField:@"Authorization"];  // encrypted, so said at once; else only when asked
    }
    return request;
  }

  // Why it did not work, from the last answer.
  DriveResult Verdict(const std::string& what) const {
    const NSInteger status = line_.response.statusCode;
    if (NSError* error = line_.error; error && status == 0) {
      switch (error.code) {
        case NSURLErrorServerCertificateUntrusted:
        case NSURLErrorServerCertificateHasUnknownRoot:
        case NSURLErrorServerCertificateHasBadDate:
        case NSURLErrorServerCertificateNotYetValid:
          return {DriveProblem::Other, "This phone does not trust the server's certificate. Install it on the phone, or use the address the certificate is for."};
        case NSURLErrorAppTransportSecurityRequiresSecureConnection:
          return {DriveProblem::Other, "Outside your own network the address has to begin with https."};
        default:
          return {DriveProblem::Unreachable, "The drive does not answer."};
      }
    }
    switch (status) {
      case 401: return {DriveProblem::Refused, line_.user.length ? "The drive did not accept the user name or password." : "The drive asks for a user name and password."};
      case 403: return {DriveProblem::Refused, "The drive does not allow this user to do that."};
      case 404:
      case 409:
      case 410: return {DriveProblem::Missing, what + " is not on the drive."};
      case 412: return {DriveProblem::Exists, "The drive already has another file of that name in this folder."};
      case 413: return {DriveProblem::Other, "The server does not take files this large."};
      case 507: return {DriveProblem::Full, "The drive is full."};
      case 405:
      case 501: return {DriveProblem::Other, "This address does not offer WebDAV."};
      default:
        return status / 100 == 5 || status == 429 || status / 100 == 2
                   ? DriveResult{DriveProblem::Unreachable, "The connection to the drive was lost."}
                   : DriveResult{DriveProblem::Other, "The server answered with error " + std::to_string(status) + "."};
    }
  }

  DriveResult Simple(NSString* method, const std::string& path, bool folder, NSDictionary<NSString*, NSString*>* fields) {
    @autoreleasepool {
      if (!session_) {
        return {DriveProblem::Unreachable, "The drive is not connected."};
      }
      NSMutableURLRequest* request = Request(method, path, folder);
      for (NSString* field in fields) {
        [request setValue:fields[field] forHTTPHeaderField:field];
      }
      [line_ run:[session_ dataTaskWithRequest:request] tick:nullptr];
      return line_.response.statusCode / 100 == 2 && !line_.error ? DriveResult{} : Verdict(NameOf(path));
    }
  }

  // PROPFIND. Depth 1 fills `files` with what is in the folder, 0 `one` with the thing itself.
  DriveResult Ask(const std::string& path, bool folder, int depth, std::vector<RemoteFile>* files, RemoteFile* one, uint64_t* space = nullptr) {
    @autoreleasepool {
      if (!session_) {
        return {DriveProblem::Unreachable, "The drive is not connected."};
      }
      NSMutableURLRequest* request = Request(@"PROPFIND", path, folder);
      [request setValue:[@(depth) stringValue] forHTTPHeaderField:@"Depth"];
      [request setValue:@"application/xml; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
      request.HTTPBody = [[NSString stringWithFormat:@"<?xml version=\"1.0\" encoding=\"utf-8\"?><d:propfind xmlns:d=\"DAV:\"><d:prop><d:resourcetype/>"
                                                     @"<d:getcontentlength/><d:getlastmodified/>%@</d:prop></d:propfind>", space ? @"<d:quota-available-bytes/>" : @""]
          dataUsingEncoding:NSUTF8StringEncoding];
      [line_ run:[session_ dataTaskWithRequest:request] tick:nullptr];
      if (line_.response.statusCode != 207 || line_.error) {
        return line_.response.statusCode == 200 ? DriveResult{DriveProblem::Other, "This address does not offer WebDAV."} : Verdict(path.empty() ? "The folder" : NameOf(path));
      }
      XenithDavList* list = [[XenithDavList alloc] initWithData:line_.body];
      if (!list || !list.entries.count) {
        return {DriveProblem::Other, "The server's answer could not be read."};
      }
      NSString* own = Address(path, false).path;
      for (NSDictionary<NSString*, NSString*>* entry in list.entries) {
        NSString* at = [NSURLComponents componentsWithString:entry[@"href"] ?: @""].path;
        while (at.length > 1 && [at hasSuffix:@"/"]) {
          at = [at substringToIndex:at.length - 1];
        }
        RemoteFile file{at.lastPathComponent.UTF8String ?: "", entry[@"folder"] != nil, uint64_t(MAX(0, entry[@"getcontentlength"].longLongValue)), Moment(entry[@"getlastmodified"])};
        if (space && entry[@"quota-available-bytes"].longLongValue > 0) {
          *space = uint64_t(entry[@"quota-available-bytes"].longLongValue);
        }
        const BOOL self = [at isEqualToString:own.length ? own : @"/"];
        if (one && (self || list.entries.count == 1)) {
          *one = file;
        }
        if (files && !self && at.length) {
          files->push_back(file);
        }
      }
      return {};
    }
  }

  static uint64_t Moment(NSString* text) {  // "Thu, 24 Dec 2026 16:50:00 GMT"
    tm parts{};
    return text && strptime_l(text.UTF8String, "%a, %d %b %Y %H:%M:%S", &parts, nullptr) ? uint64_t(std::max<time_t>(timegm(&parts), 0)) : 0;
  }

  NSURLComponents* root_ = nil;
  NSURLSession* session_ = nil;
  XenithWebLine* line_ = nil;
  NSString* basic_ = nil;
};

}  // namespace

std::unique_ptr<RemoteDrive> MakeWebDrive() { return std::make_unique<WebDrive>(); }

}  // namespace xenith
