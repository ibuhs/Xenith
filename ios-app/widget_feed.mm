#import "widget_feed.h"

#import <UIKit/UIKit.h>
#include <dlfcn.h>

#include <algorithm>
#include <cmath>

#import "backup.h"
#import "cloud_games.h"
#import "continue_row.h"
#import "dialogs.h"
#import "downloads.h"
#import "host.h"
#import "library.h"
#import "room.h"

@protocol XenithWidgetsApp <NSObject>
+ (int)offer:(NSArray<NSDictionary*>*)games pictures:(NSDictionary<NSString*, NSData*>*)pictures;
+ (BOOL)show:(NSString*)title line:(NSString*)line share:(double)share paused:(BOOL)paused backup:(BOOL)backup;
+ (void)end:(NSString*)title line:(NSString*)line;
+ (void)clear;
@end

namespace xenith {
namespace {

constexpr size_t kGames = 5;

Class<XenithWidgetsApp> Side() {
  static Class<XenithWidgetsApp> side = [] {
    NSString* library = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"libxenith_widgets.dylib"];
    dlopen(library.fileSystemRepresentation, RTLD_NOW);
    return (Class<XenithWidgetsApp>)NSClassFromString(@"XenithWidgets");
  }();
  return side;
}

dispatch_queue_t Queue() {
  static dispatch_queue_t queue = dispatch_queue_create("org.xenith.widgets", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
  return queue;
}

// Small enough for the keychain and for the little memory a widget has.
NSData* Small(UIImage* picture) {
  const CGFloat by = std::min(1.0, 480 / std::max(1.0, std::max(picture.size.width, picture.size.height)));
  const CGSize size = CGSizeMake(std::max(1.0, std::round(picture.size.width * by)), std::max(1.0, std::round(picture.size.height * by)));
  UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat defaultFormat];
  format.scale = 1;
  format.opaque = YES;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] JPEGDataWithCompressionQuality:0.72 actions:^(UIGraphicsImageRendererContext*) {
    [picture drawInRect:CGRectMake(0, 0, size.width, size.height)];
  }];
}

NSArray<NSDictionary*>* g_offered = nil;
std::vector<const Game*> g_games;
bool g_due = false;

void Offer() {
  g_due = false;
  NSArray<NSDictionary*>* list = g_offered;
  NSMutableDictionary<NSString*, UIImage*>* pictures = [NSMutableDictionary dictionary];
  dispatch_group_t all = dispatch_group_create();
  for (const Game* game : g_games) {
    NSString* name = Str(game->id);
    const auto keep = ^(UIImage* picture) { pictures[name] = picture ?: Cover(*game); };
    dispatch_group_enter(all);
    if (UIImage* now = LastPictureOf(game->id, ^(UIImage* later) {
          keep(later);
          dispatch_group_leave(all);
        })) {
      keep(now);
      dispatch_group_leave(all);
    }
  }
  dispatch_group_notify(all, dispatch_get_main_queue(), ^{
    dispatch_async(Queue(), ^{
      NSMutableDictionary<NSString*, NSData*>* small = [NSMutableDictionary dictionary];
      [pictures enumerateKeysAndObjectsUsingBlock:^(NSString* name, UIImage* picture, BOOL*) { small[name] = Small(picture); }];
      static int before = -1;
      if (const int status = [Side() offer:list pictures:small]; status != before) {
        before = status;
        Log(status ? "widgets: signed without a shared keychain, they only open Xenith (" + std::to_string(status) + ")" : std::string("widgets: fed"));
      }
    });
  });
}

void OfferSoon() {
  if (!std::exchange(g_due, true)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ Offer(); });
  }
}

// ---- Copies ----

bool g_showing = false;

void ShowCopies() {
  static CFTimeInterval last = 0;
  static NSString* title_before = nil;
  static bool paused_before = false;
  const bool front = UIApplication.sharedApplication.applicationState != UIApplicationStateBackground;
  const auto& all = Downloads();
  auto item = std::ranges::find(all, DownloadState::Copying, &Download::state);
  if (item == all.end()) {
    item = std::ranges::find(all, DownloadState::Importing, &Download::state);
  }
  // iOS shows a copy it lets go on in the background by itself.
  if (CopyIsShownByTheSystem()) {
    if (std::exchange(g_showing, false)) {
      [Side() end:nil line:nil];
    }
    return;
  }
  if (item == all.end()) {
    // Between two games of a backup it stays; when all is done it says so.
    const bool more = std::ranges::any_of(all, [](const Download& one) { return one.state == DownloadState::Waiting; });
    if (g_showing && !more) {
      const BackupState backup = StateOfBackup();
      if (backup.kind == BackupState::Working) {
        return;
      }
      g_showing = false;
      const bool failed = std::ranges::any_of(all, [](const Download& one) { return one.state == DownloadState::Failed; });
      const bool paused = std::ranges::any_of(all, [](const Download& one) { return one.state == DownloadState::Paused; });
      failed || paused || backup.kind == BackupState::Problem || backup.kind == BackupState::Waiting
          ? [Side() end:nil line:nil] : [Side() end:@"All copied" line:@"Nothing is left to do."];
    }
    return;
  }
  NSString* title = [item->up() ? (item->by_itself ? @"Backing up " : @"Sending ") : @"Getting " stringByAppendingString:Str(item->name)];
  const bool paused = !front;
  const CFTimeInterval now = CACurrentMediaTime();
  if (g_showing && paused == paused_before && [title isEqualToString:title_before] && now - last < 2) {
    return;
  }
  last = now;
  title_before = title;
  paused_before = paused;
  const double share = item->state == DownloadState::Importing ? 1 : item->size ? std::min(0.999, double(item->here) / double(item->size)) : -1;
  NSString* line = item->state == DownloadState::Importing ? @"Putting it into the library"
                 : item->size ? [NSString stringWithFormat:@"%@ of %@", ByteText(item->here), ByteText(item->size)] : @"";
  g_showing = [Side() show:title line:line share:std::min(share, 0.999) paused:paused backup:item->by_itself];
}

}  // namespace

void FeedWidgets(const std::vector<const Game*>& games) {
  if (!Side()) {
    return;
  }
  static id watching = [NSNotificationCenter.defaultCenter addObserverForName:LastPictureChanged object:nil queue:nil usingBlock:^(NSNotification* note) {
    if (std::ranges::any_of(g_games, [&](const Game* game) { return [note.object isEqual:Str(game->id)]; })) {
      OfferSoon();
    }
  }];
  (void)watching;
  std::vector<const Game*> first(games.begin(), games.begin() + long(std::min(games.size(), kGames)));
  NSMutableArray<NSDictionary*>* list = [NSMutableArray array];
  for (const Game* game : first) {
    [list addObject:@{@"id" : Str(game->id), @"title" : Str(game->title), @"console" : IsCloudGame(*game) ? Str(game->console_name) : ConsoleTitle(game->console) ?: @"",
                      @"when" : @(LastPlayed(*game).timeIntervalSince1970)}];
  }
  if ([list isEqualToArray:g_offered]) {
    return;
  }
  g_offered = list;
  g_games = std::move(first);
  OfferSoon();
}

void ShowCopiesOutside() {
  static bool started = false;
  if (std::exchange(started, true) || !Side()) {
    return;
  }
  [Side() clear];
#if XENITH_PREVIEW
  if ([NSProcessInfo.processInfo.arguments containsObject:@"--activity"]) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      Log([Side() show:@"Backing up Grand Theft Auto V" line:@"4.6 GB of 11.2 GB" share:0.41 paused:NO backup:YES] ? "activity: shown" : "activity: refused");
    });
    return;
  }
#endif
  for (NSNotificationName name in @[ DownloadsChanged, BackupsChanged, UIApplicationDidEnterBackgroundNotification, UIApplicationDidBecomeActiveNotification ]) {
    [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification*) { ShowCopies(); }];
  }
}

}  // namespace xenith
