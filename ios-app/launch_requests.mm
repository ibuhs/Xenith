#import "launch_requests.h"
#import "edition.h"

#import <CoreSpotlight/CoreSpotlight.h>
#import <Intents/Intents.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

#include <algorithm>

#import "dialogs.h"
#import "host.h"

namespace xenith {

NSNotificationName const LaunchRequested = @"XenithLaunchRequested";

namespace {

NSString* const kActivity = @"org.xenith.play";
NSMutableArray<NSURL*>* g_files = nil;
std::string g_game;

void Arrived() {
  dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:LaunchRequested object:nil]; });
}

void Request(NSString* game);
std::string g_page;

void OpenFiles(NSSet<UIOpenURLContext*>* contexts) {
  g_files = g_files ?: [NSMutableArray array];
  for (UIOpenURLContext* context in contexts) {
    if (context.URL.fileURL) {
      [g_files addObject:context.URL];
    } else if ([context.URL.scheme isEqualToString:@"xenith"] && [context.URL.host isEqualToString:@"play"]) {  // from the widget
      for (NSURLQueryItem* item in [NSURLComponents componentsWithURL:context.URL resolvingAgainstBaseURL:NO].queryItems) {
        if ([item.name isEqualToString:@"id"]) {
          Request(item.value);
        }
      }
    } else if ([context.URL.host isEqualToString:@"downloads"]) {
      g_page = "downloads";
      Arrived();
    }
  }
  if (g_files.count) {
    Log("opened with Xenith: " + std::to_string(g_files.count) + " files");
    Arrived();
  }
}

void Request(NSString* game) {
  if (game.length) {
    g_game = game.UTF8String;
    Log("asked to play " + g_game);
    Arrived();
  }
}

void Continue(NSUserActivity* activity) {
  Request([activity.activityType isEqual:CSSearchableItemActionType] ? activity.userInfo[CSSearchableItemActivityIdentifier]
          : [activity.activityType isEqual:kActivity]                ? activity.userInfo[@"game"]
                                                                     : nil);
}

using Connect = void (*)(id, SEL, UIScene*, UISceneSession*, UISceneConnectionOptions*);
Connect g_connect = nullptr;

// SDL's scene delegate, which the app has, hands opened files to a running game and knows nothing of the rest. The
// methods are put in place before the app starts, as the system asks a delegate only once what it answers.
__attribute__((constructor)) void Listen() {
  Class delegate = NSClassFromString(@"SDLUIKitSceneDelegate");
#if !XENITH_NATIVE
  delegate = NSClassFromString(@"XenithScene");
#endif
  if (!delegate) {
    return;
  }
  const SEL connect = @selector(scene:willConnectToSession:options:);
  if (Method method = class_getInstanceMethod(delegate, connect)) {
    g_connect = reinterpret_cast<Connect>(method_getImplementation(method));
    class_replaceMethod(delegate, connect, imp_implementationWithBlock(^(id self, UIScene* scene, UISceneSession* session, UISceneConnectionOptions* options) {
      g_connect(self, connect, scene, session, options);
      OpenFiles(options.URLContexts);
      if (options.shortcutItem) {
        Request(options.shortcutItem.type);
      }
      for (NSUserActivity* activity in options.userActivities) {
        Continue(activity);
      }
    }), method_getTypeEncoding(method));
  }
  class_replaceMethod(delegate, @selector(scene:openURLContexts:),
                      imp_implementationWithBlock(^(id, UIScene*, NSSet<UIOpenURLContext*>* contexts) { OpenFiles(contexts); }), "v@:@@");
  class_replaceMethod(delegate, @selector(scene:continueUserActivity:),
                      imp_implementationWithBlock(^(id, UIScene*, NSUserActivity* activity) { Continue(activity); }), "v@:@@");
  class_replaceMethod(delegate, @selector(windowScene:performActionForShortcutItem:completionHandler:),
                      imp_implementationWithBlock(^(id, UIWindowScene*, UIApplicationShortcutItem* item, void (^done)(BOOL)) {
                        Request(item.type);
                        done(YES);
                      }), "v@:@@@?");
}

}  // namespace

NSArray<NSURL*>* TakeOpenedFiles() {
  NSArray<NSURL*>* files = g_files ?: @[];
  g_files = nil;
  return files;
}

std::string TakeRequestedPage() { return std::exchange(g_page, {}); }

std::string TakeRequestedGame() { return std::exchange(g_game, {}); }

void OfferGames(const std::vector<const Game*>& ready) {
  std::vector<const Game*> recent = ready;
  std::erase_if(recent, [](const Game* game) { return !LastPlayed(*game); });
  std::ranges::stable_sort(recent, std::greater{}, [](const Game* game) { return LastPlayed(*game).timeIntervalSince1970; });
  NSMutableArray<UIApplicationShortcutItem*>* shortcuts = [NSMutableArray array];
  for (const Game* game : recent) {
    if (shortcuts.count == 4) {
      break;
    }
    [shortcuts addObject:[[UIApplicationShortcutItem alloc] initWithType:Str(game->id) localizedTitle:Str(game->title) localizedSubtitle:nil
                                                                   icon:[UIApplicationShortcutIcon iconWithSystemImageName:@"play.fill"] userInfo:nil]];
  }
  if (![UIApplication.sharedApplication.shortcutItems isEqualToArray:shortcuts]) {
    UIApplication.sharedApplication.shortcutItems = shortcuts;
  }

  static NSSet<NSString*>* offered = nil;
  NSMutableSet<NSString*>* now = [NSMutableSet set];
  NSMutableArray<CSSearchableItem*>* items = [NSMutableArray array];
  for (const Game* game : ready) {
    [now addObject:Str(game->id)];
    CSSearchableItemAttributeSet* about = [[CSSearchableItemAttributeSet alloc] initWithContentType:UTTypeItem];
    about.title = Str(game->title);
    about.contentDescription = @"Play in Xenith";
    NSString* cover = [NSBundle.mainBundle.resourcePath stringByAppendingFormat:@"/covers/%s.jpg", game->id.c_str()];
    if ([NSFileManager.defaultManager fileExistsAtPath:cover]) {
      about.thumbnailURL = [NSURL fileURLWithPath:cover];
    }
    [items addObject:[[CSSearchableItem alloc] initWithUniqueIdentifier:Str(game->id) domainIdentifier:@"games" attributeSet:about]];
  }
  if ([offered isEqual:now] || !CSSearchableIndex.isIndexingAvailable) {
    return;
  }
  offered = now;
  CSSearchableIndex* index = CSSearchableIndex.defaultSearchableIndex;
  [index deleteSearchableItemsWithDomainIdentifiers:@[ @"games" ] completionHandler:^(NSError*) {
    [index indexSearchableItems:items completionHandler:^(NSError* error) {
      if (error) {
        Log(std::string("Spotlight: ") + error.localizedDescription.UTF8String);
      }
    }];
  }];
}

void DonateGame(UIViewController* page, const Game& game) {
  NSUserActivity* activity = [[NSUserActivity alloc] initWithActivityType:kActivity];
  activity.title = [@"Play " stringByAppendingString:Str(game.title)];
  activity.userInfo = @{@"game" : Str(game.id)};
  activity.requiredUserInfoKeys = [NSSet setWithObject:@"game"];
  activity.persistentIdentifier = Str(game.id);
  activity.eligibleForPrediction = YES;
  activity.suggestedInvocationPhrase = activity.title;
  page.userActivity = activity;
  [activity becomeCurrent];
}

}  // namespace xenith
