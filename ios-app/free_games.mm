#import "free_games.h"

#import <CommonCrypto/CommonDigest.h>
#import <CoreImage/CoreImage.h>

#include <algorithm>
#include <deque>
#include <map>

#import "arrivals.h"
#import "consoles.h"
#import "cover_search.h"
#import "dialogs.h"
#include "drive_shelf.h"
#import "game_facts.h"
#import "host.h"
#include "net_drive.h"

namespace fs = std::filesystem;

namespace xenith {

NSNotificationName const FreeGamesChanged = @"XenithFreeGamesChanged";

namespace {

NSString* const kNewer = @"https://raw.githubusercontent.com/ibuhs/Xenith/main/ios-app/free_games.json";
NSString* const kGot = @"FreeGames";  // the list's id to the library's
constexpr uint64_t kMost = 64 << 20;

std::string Text(id value) { return [value isKindOfClass:NSString.class] ? [value UTF8String] : ""; }

// The ending a console's games are imported by, whatever the maker's file is called.
const char* EndingFor(const std::string& console) {
  static const std::map<std::string, const char*> kEndings = {{"nes", "nes"}, {"gb", "gb"}, {"gbc", "gbc"}, {"gba", "gba"}, {"snes", "sfc"},
                                                              {"md", "md"}, {"n64", "z64"}, {"nds", "nds"}, {"ws", "wsc"}};
  const auto at = kEndings.find(console);
  return at == kEndings.end() ? nullptr : at->second;
}

bool Secure(const std::string& address) {
  NSURL* url = [NSURL URLWithString:Str(address)];
  return [url.scheme isEqualToString:@"https"] && url.host.length;
}

// Nothing is taken from a list that is not complete and as expected. Empty when it is no list at all.
std::vector<FreeGame> Read(NSData* data) {
  NSDictionary* list = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  std::vector<FreeGame> games;
  if (![list isKindOfClass:NSDictionary.class] || ![list[@"version"] isEqual:@1] || ![list[@"games"] isKindOfClass:NSArray.class]) {
    return games;
  }
  for (NSDictionary* one in list[@"games"]) {
    if (![one isKindOfClass:NSDictionary.class]) {
      continue;
    }
    FreeGame game{.id = Text(one[@"id"]), .title = Text(one[@"title"]), .console = Text(one[@"console"]), .maker = Text(one[@"maker"]),
                  .license = Text(one[@"license"]), .genre = Text(one[@"genre"]), .about = Text(one[@"about"]), .home = Text(one[@"home"]),
                  .file = Text(one[@"file"]), .sha256 = Text(one[@"sha256"])};
    game.size = [one[@"size"] isKindOfClass:NSNumber.class] ? [one[@"size"] unsignedLongLongValue] : 0;
    game.players = [one[@"players"] isKindOfClass:NSNumber.class] ? [one[@"players"] intValue] : 1;
    for (NSString* picture in [one[@"pictures"] isKindOfClass:NSArray.class] ? one[@"pictures"] : @[]) {
      if (Secure(Text(picture))) {
        game.pictures.push_back(Text(picture));
      }
    }
    if (game.id.empty() || game.title.empty() || game.license.empty() || !EndingFor(game.console) || game.sha256.size() != 64 || !game.size ||
        game.size > kMost || !Secure(game.file) || !Secure(game.home) || std::ranges::contains(games, game.id, &FreeGame::id)) {
      Log("store: an entry of the list is left out: " + game.id);
      continue;
    }
    games.push_back(std::move(game));
  }
  return games;
}

NSString* CacheFile(NSString* name) {
  NSString* folder = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Store"];
  [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
  return [folder stringByAppendingPathComponent:name];
}

NSString* Digest(NSData* data) {
  unsigned char sum[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(data.bytes, CC_LONG(data.length), sum);
  NSMutableString* text = [NSMutableString string];
  for (const unsigned char byte : sum) {
    [text appendFormat:@"%02x", byte];
  }
  return text;
}

std::vector<FreeGame> g_games;
bool g_read = false;

void Playable(std::vector<FreeGame> games) {
  std::erase_if(games, [](const FreeGame& game) { return !std::ranges::contains(PlayableConsoles(), game.console, &ConsoleFacts::id); });
  g_games = std::move(games);
}

struct Job {
  FreeGame game;
  FreeState state = FreeState::Waiting;
  double share = 0;
  NSString* problem = nil;
  std::string lot;
};
std::map<std::string, Job> g_jobs;
std::deque<std::string> g_line;
std::string g_now;
NSURLSessionDownloadTask* g_task;

void Tell() { [NSNotificationCenter.defaultCenter postNotificationName:FreeGamesChanged object:nil]; }
void Next();

void End(const std::string id, NSString* problem) {
  if (const auto at = g_jobs.find(id); at != g_jobs.end()) {
    if (problem) {
      Log("store: " + id + ": " + Text(problem));
      at->second.state = FreeState::Failed;
      at->second.problem = problem;
    } else {
      g_jobs.erase(at);
    }
  }
  if (g_now == id) {
    g_now.clear();
    g_task = nil;
  }
  Tell();
  Next();
}

// The game's own picture as its cover: sharp in the middle, and out of focus around it, square like the others.
UIImage* CoverFrom(UIImage* picture) {
  const CGFloat side = 640;
  CIImage* source = [CIImage imageWithCGImage:picture.CGImage];
  if (!source || source.extent.size.width < 1 || source.extent.size.height < 1) {
    return nil;
  }
  const CGFloat fill = side / MIN(source.extent.size.width, source.extent.size.height);
  CIImage* back = [[source imageByApplyingTransform:CGAffineTransformMakeScale(fill, fill)] imageByClampingToExtent];
  back = [back imageByApplyingGaussianBlurWithSigma:26];
  const CGRect middle = CGRectMake((source.extent.size.width * fill - side) / 2, (source.extent.size.height * fill - side) / 2, side, side);
  CGImageRef soft = [[CIContext context] createCGImage:back fromRect:middle];
  UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat preferredFormat];
  format.scale = 1;
  format.opaque = YES;
  format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
  UIImage* made = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:format] imageWithActions:^(UIGraphicsImageRendererContext* to) {
    [[UIImage imageWithCGImage:soft] drawInRect:CGRectMake(0, 0, side, side)];
    [[UIColor colorWithWhite:0 alpha:0.35] setFill];
    UIRectFillUsingBlendMode(CGRectMake(0, 0, side, side), kCGBlendModeNormal);
    const CGSize full = CGSizeMake(CGImageGetWidth(picture.CGImage), CGImageGetHeight(picture.CGImage));
    const CGFloat fit = MIN(560 / full.width, 560 / full.height);
    const CGRect front = CGRectMake((side - full.width * fit) / 2, (side - full.height * fit) / 2, full.width * fit, full.height * fit);
    CGContextSetShadowWithColor(to.CGContext, CGSizeMake(0, 10), 34, [UIColor colorWithWhite:0 alpha:0.8].CGColor);
    CGContextBeginTransparencyLayer(to.CGContext, nullptr);
    [[UIBezierPath bezierPathWithRoundedRect:front cornerRadius:18] addClip];
    CGContextSetInterpolationQuality(to.CGContext, fit > 1.4 ? kCGInterpolationNone : kCGInterpolationHigh);  // pixels stay pixels
    [picture drawInRect:front];
    CGContextEndTransparencyLayer(to.CGContext);
  }];
  CGImageRelease(soft);
  return made;
}

void GiveCover(const FreeGame& game, const std::string& to) {
  NSString* file = CustomCoverFile(to);
  if (game.pictures.empty() || [NSFileManager.defaultManager fileExistsAtPath:file]) {
    return;  // the player chose one
  }
  StorePicture([NSURL URLWithString:Str(game.pictures[0])], 1200, ^(UIImage* picture) {
    if (!picture) {
      return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      NSData* data = UIImageJPEGRepresentation(CoverFrom(picture), 0.9);
      dispatch_async(dispatch_get_main_queue(), ^{
        if (data && ![NSFileManager.defaultManager fileExistsAtPath:file]) {
          [NSFileManager.defaultManager createDirectoryAtPath:file.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
          [data writeToFile:file atomically:YES];
          [NSNotificationCenter.defaultCenter postNotificationName:CoverChanged object:Str(to)];
        }
      });
    });
  });
}

void Add(const std::string id, NSURL* file) {
  Job* job = &g_jobs[id];
  job->state = FreeState::Adding;
  job->lot = NSUUID.UUID.UUIDString.UTF8String;
  Tell();
  const FreeGame game = job->game;
  const fs::path folder = ArrivalFolder(job->lot);
  const std::string lot = job->lot;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSData* data = [NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:nil];
    NSString* problem = nil;
    if (data.length != game.size || ![Digest(data) isEqualToString:Str(game.sha256)]) {
      problem = @"The file at its maker’s is not the one Xenith knows, so it was not added. A newer list may have it.";
    } else {
      std::error_code ec;
      fs::create_directories(folder, ec);
      const fs::path to = folder / (CleanName(game.title) + "." + EndingFor(game.console));
      NSError* error = nil;
      if (![data writeToFile:Str(to.string()) options:NSDataWritingAtomic error:&error]) {
        problem = error.localizedDescription ?: @"The game could not be saved.";
      }
    }
    [NSFileManager.defaultManager removeItemAtURL:file error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (problem || !g_jobs.contains(id)) {
        DropArrival(lot);
        End(id, problem);
        return;
      }
      ImportArrival(lot, ^(std::vector<std::string> games, NSString* text, bool worked) {
        if (!worked || games.empty()) {
          End(id, text.length ? text : @"Xenith could not add this game.");
          return;
        }
        NSMutableDictionary* got = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kGot] mutableCopy] ?: [NSMutableDictionary dictionary];
        got[Str(id)] = Str(games.front());
        [NSUserDefaults.standardUserDefaults setObject:got forKey:kGot];
        GiveCover(game, games.front());
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        End(id, nil);
      });
    });
  });
}

}  // namespace
}  // namespace xenith

@interface FreeGameDownload : NSObject <NSURLSessionDownloadDelegate>
@end
@implementation FreeGameDownload
- (void)URLSession:(NSURLSession*)session downloadTask:(NSURLSessionDownloadTask*)task didWriteData:(int64_t)now totalBytesWritten:(int64_t)here
    totalBytesExpectedToWrite:(int64_t)all {
  const auto at = xenith::g_jobs.find(xenith::g_now);
  if (task != xenith::g_task || at == xenith::g_jobs.end()) {
    return;
  }
  if (uint64_t(here) > at->second.game.size) {
    [task cancel];
    xenith::End(at->first, @"The file at its maker’s is not the one Xenith knows, so it was not added. A newer list may have it.");
    return;
  }
  const double share = double(here) / double(at->second.game.size);
  if (share - at->second.share > 0.02 || share >= 1) {
    at->second.share = share;
    xenith::Tell();
  }
}
- (void)URLSession:(NSURLSession*)session downloadTask:(NSURLSessionDownloadTask*)task didFinishDownloadingToURL:(NSURL*)file {
  if (task != xenith::g_task) {
    return;
  }
  const NSInteger answer = [task.response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse*)task.response).statusCode : 0;
  if (answer != 200) {
    xenith::End(xenith::g_now, [NSString stringWithFormat:@"Its maker’s page did not have the game (answer %ld). Try again later.", long(answer)]);
    return;
  }
  // The file is gone when this returns.
  NSURL* kept = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
  if (![NSFileManager.defaultManager moveItemAtURL:file toURL:kept error:nil]) {
    xenith::End(xenith::g_now, @"The game could not be saved. Is there room on this device?");
    return;
  }
  xenith::Add(xenith::g_now, kept);
}
- (void)URLSession:(NSURLSession*)session task:(NSURLSessionTask*)task didCompleteWithError:(NSError*)error {
  if (error && task == xenith::g_task && !xenith::g_now.empty()) {
    xenith::End(xenith::g_now, error.localizedDescription ?: @"The connection broke off.");
  }
}
// Only over a secure connection, also after a redirection.
- (void)URLSession:(NSURLSession*)session task:(NSURLSessionTask*)task willPerformHTTPRedirection:(NSHTTPURLResponse*)response
        newRequest:(NSURLRequest*)request completionHandler:(void (^)(NSURLRequest*))go {
  go([request.URL.scheme isEqualToString:@"https"] ? request : nil);
}
@end

namespace xenith {
namespace {

void Next() {
  if (!g_now.empty() || g_line.empty()) {
    return;
  }
  g_now = g_line.front();
  g_line.pop_front();
  const auto at = g_jobs.find(g_now);
  if (at == g_jobs.end()) {
    g_now.clear();
    Next();
    return;
  }
  static NSURLSession* const session = [] {
    NSURLSessionConfiguration* plain = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    plain.timeoutIntervalForRequest = 30;
    return [NSURLSession sessionWithConfiguration:plain delegate:[FreeGameDownload new] delegateQueue:NSOperationQueue.mainQueue];
  }();
  at->second.state = FreeState::Getting;
  g_task = [session downloadTaskWithURL:[NSURL URLWithString:Str(at->second.game.file)]];
  [g_task resume];
  Tell();
}

}  // namespace

const std::vector<FreeGame>& FreeGames() {
  if (!g_read) {
    g_read = true;
    std::vector<FreeGame> own = Read([NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"free_games" ofType:@"json"]]);
    std::vector<FreeGame> newer = Read([NSData dataWithContentsOfFile:CacheFile(@"free_games.json")]);
    // An update of Xenith brings a list that is newer than one fetched before it.
    NSString* build = NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"];
    const bool same = [[NSUserDefaults.standardUserDefaults stringForKey:@"FreeGamesListBuild"] isEqualToString:build];
    Playable(same && !newer.empty() ? std::move(newer) : std::move(own));
  }
  return g_games;
}

const FreeGame* FreeGameNamed(const std::string& id) {
  const auto at = std::ranges::find(FreeGames(), id, &FreeGame::id);
  return at == FreeGames().end() ? nullptr : &*at;
}

void LookForMoreFreeGames() {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  const double now = NSDate.date.timeIntervalSince1970;
  if (now - [defaults doubleForKey:@"FreeGamesLooked"] < 86400) {
    return;
  }
  [defaults setDouble:now forKey:@"FreeGamesLooked"];
  [[NSURLSession.sharedSession dataTaskWithURL:[NSURL URLWithString:kNewer] completionHandler:^(NSData* data, NSURLResponse* response, NSError*) {
    if (![response isKindOfClass:NSHTTPURLResponse.class] || ((NSHTTPURLResponse*)response).statusCode != 200 || data.length > 4'000'000) {
      return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      std::vector<FreeGame> games = Read(data);
      if (games.empty()) {
        return;
      }
      [data writeToFile:CacheFile(@"free_games.json") atomically:YES];
      [defaults setObject:NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] forKey:@"FreeGamesListBuild"];
      FreeGames();
      Playable(std::move(games));
      Tell();
    });
  }] resume];
}

FreeProgress StateOfFreeGame(const FreeGame& game) {
  if (const auto at = g_jobs.find(game.id); at != g_jobs.end()) {
    return {at->second.state, at->second.share, at->second.problem, nullptr};
  }
  const std::string known = Text([NSUserDefaults.standardUserDefaults dictionaryForKey:kGot][Str(game.id)]);
  if (const Game* here = known.empty() ? nullptr : LibraryGame(known)) {
    return {.state = FreeState::Here, .share = 1, .game = here};
  }
  // It came another way before.
  const std::string title = PlainTitle(game.title);
  for (const Game* here : LibraryGames()) {
    if (here->console == game.console && PlainTitle(here->title) == title) {
      return {.state = FreeState::Here, .share = 1, .game = here};
    }
  }
  return {};
}

void GetFreeGame(const FreeGame& game) {
  if (const auto at = g_jobs.find(game.id); at != g_jobs.end() && at->second.state != FreeState::Failed) {
    return;
  }
  const std::string id = game.id;
  g_jobs[id] = {.game = game};
  g_line.push_back(id);
  Tell();
  Next();
}

void StopFreeGame(const std::string& id) {
  const std::string one = id;
  const auto at = g_jobs.find(one);
  if (at == g_jobs.end() || at->second.state == FreeState::Adding) {
    return;
  }
  std::erase(g_line, one);
  if (g_now == one) {
    NSURLSessionDownloadTask* task = g_task;
    g_task = nil;
    [task cancel];
  }
  End(one, nil);
}

void StorePicture(NSURL* url, CGFloat most, void (^done)(UIImage*)) {
  static NSCache<NSString*, UIImage*>* const kept = [] {
    NSCache* made = [NSCache new];
    made.countLimit = 120;
    return made;
  }();
  if (!url) {
    done(nil);
    return;
  }
  NSString* key = [NSString stringWithFormat:@"%@ %.0f", url.absoluteString, most];
  if (UIImage* picture = [kept objectForKey:key]) {
    done(picture);
    return;
  }
  NSString* file = CacheFile([Digest([url.absoluteString dataUsingEncoding:NSUTF8StringEncoding]) stringByAppendingString:@".picture"]);
  void (^use)(NSData*) = ^(NSData* data) {  // away from the main thread
    CGImageSourceRef source = data ? CGImageSourceCreateWithData((CFDataRef)data, nullptr) : nullptr;
    UIImage* picture = nil;
    if (source) {
      NSDictionary* how = @{(id)kCGImageSourceCreateThumbnailFromImageAlways : @YES, (id)kCGImageSourceThumbnailMaxPixelSize : @(most),
                            (id)kCGImageSourceShouldCacheImmediately : @YES};
      if (CGImageRef made = CGImageSourceCreateThumbnailAtIndex(source, 0, (CFDictionaryRef)how)) {
        picture = [UIImage imageWithCGImage:made];
        CGImageRelease(made);
      }
      CFRelease(source);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (picture) {
        [kept setObject:picture forKey:key];
      }
      done(picture);
    });
  };
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    if (NSData* data = [NSData dataWithContentsOfFile:file]) {
      use(data);
      return;
    }
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData* data, NSURLResponse* response, NSError*) {
      const bool good = [response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse*)response).statusCode == 200 && data.length < 20'000'000;
      if (good) {
        [data writeToFile:file atomically:YES];
      }
      use(good ? data : nil);
    }] resume];
  });
}

}  // namespace xenith
