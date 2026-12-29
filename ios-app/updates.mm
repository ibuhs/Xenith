#import "updates.h"

#include <cstdlib>
#include <string>

#import "dialogs.h"
#import "edition.h"
#import "host.h"
#import "style.h"

namespace xenith {

NSNotificationName const UpdateLookedFor = @"XenithUpdateLookedFor";

namespace {
NSString* const kSource = @"https://raw.githubusercontent.com/ibuhs/Xenith/main/altstore.json";
NSString* const kOff = @"UpdateNewsOff";
NSString* const kLooked = @"UpdateLooked";
NSString* const kTold = @"UpdateTold";  // the build the player was told of
Update g_new;
bool g_failed = false;

#if XENITH_PREVIEW
NSString* Edition() { const char* id = std::getenv("XENITH_TEST_EDITION"); return id ? @(id) : nil; }
NSURL* Source() { const char* file = std::getenv("XENITH_TEST_SOURCE"); return [NSURL URLWithString:file ? @(file) : kSource]; }
#elif XENITH_EMULATORS_ONLY
NSString* Edition() { return @XENITH_EDITION; }  // a sideloading tool may have changed the app's own
NSURL* Source() { return [NSURL URLWithString:kSource]; }
#else
NSString* Edition() { return nil; }
NSURL* Source() { return [NSURL URLWithString:kSource]; }
#endif

NSInteger OwnBuild() { return [NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] integerValue]; }

// The newest version of this edition, or none when the answer is not what it should be.
Update Newest(NSData* data) {
  NSDictionary* source = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  NSArray* apps = [source isKindOfClass:NSDictionary.class] ? source[@"apps"] : nil;
  for (NSDictionary* app in [apps isKindOfClass:NSArray.class] ? apps : @[]) {
    if (![app isKindOfClass:NSDictionary.class] || ![app[@"bundleIdentifier"] isEqual:Edition()]) {
      continue;
    }
    NSArray* versions = app[@"versions"];
    NSDictionary* first = [versions isKindOfClass:NSArray.class] ? versions.firstObject : nil;
    if ([first isKindOfClass:NSDictionary.class] && [first[@"version"] isKindOfClass:NSString.class] &&
        [first[@"buildVersion"] isKindOfClass:NSString.class]) {
      NSString* notes = first[@"localizedDescription"];
      return {first[@"version"], [notes isKindOfClass:NSString.class] ? notes : @"", [first[@"buildVersion"] integerValue]};
    }
  }
  return {};
}
}  // namespace

bool HasUpdates() { return Edition() != nil; }
const Update* NewVersion() { return g_new.build > OwnBuild() ? &g_new : nullptr; }

void LookForUpdate(bool now) {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  if (!HasUpdates() || (!now && ([defaults boolForKey:kOff] || (g_new.build && -[[defaults objectForKey:kLooked] timeIntervalSinceNow] < 86400)))) {
    return;
  }
  NSURLSessionConfiguration* plain = NSURLSessionConfiguration.ephemeralSessionConfiguration;
  plain.timeoutIntervalForRequest = 20;
  NSURLSession* session = [NSURLSession sessionWithConfiguration:plain];
  [[session dataTaskWithURL:Source() completionHandler:^(NSData* data, NSURLResponse* response, NSError*) {
    const bool good = ![response isKindOfClass:NSHTTPURLResponse.class] || ((NSHTTPURLResponse*)response).statusCode == 200;
    const Update found = good ? Newest(data) : Update{};
    dispatch_async(dispatch_get_main_queue(), ^{
      g_failed = !found.build;
      if (found.build) {
        g_new = found;
        [NSUserDefaults.standardUserDefaults setObject:NSDate.date forKey:kLooked];
      }
      Log(std::string("updates: ") + (found.build ? std::string("newest is ") + found.version.UTF8String : "no answer"));
      [NSNotificationCenter.defaultCenter postNotificationName:UpdateLookedFor object:nil];
    });
  }] resume];
  [session finishTasksAndInvalidate];
}

bool TakeUpdateNews() {
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  if (!NewVersion() || [defaults boolForKey:kOff] || [defaults integerForKey:kTold] >= g_new.build) {
    return false;
  }
  [defaults setInteger:g_new.build forKey:kTold];
  return true;
}

}  // namespace xenith

@implementation UpdatePage

- (instancetype)init {
  self = [super initWithTitle:@"Updates"];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reload) name:xenith::UpdateLookedFor object:nil];
  xenith::LookForUpdate(true);
  return self;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)open:(NSString*)address otherwise:(NSString*)app {
  __weak UpdatePage* weakSelf = self;
  [UIApplication.sharedApplication openURL:[NSURL URLWithString:address] options:@{} completionHandler:^(BOOL opened) {
    if (!opened && weakSelf) {
      ShowText(weakSelf, [app stringByAppendingString:@" Did Not Open"], @"Copy the address instead, and add it to the sources there.");
    }
  }];
}

- (void)build {
  __weak UpdatePage* weakSelf = self;
  NSString* own = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"];
  if (const xenith::Update* update = xenith::NewVersion()) {
    [self section:[NSString stringWithFormat:@"Xenith %@", update->version] note:[NSString stringWithFormat:@"You have %@.", own]];
    if (update->notes.length) {
      [self text:update->notes];
    }
    [self buttons:@[ style::Button(@"Download", @"arrow.down.circle", true, ^{
      [weakSelf open:@"https://github.com/ibuhs/Xenith/releases/latest" otherwise:@"The Page"];
    }) ]];
    [self text:@"Install it over this one with the same tool and Apple ID, and your games and saves stay."];
  } else {
    [self section:[NSString stringWithFormat:@"Xenith %@", own] note:nil];
    [self text:xenith::g_failed ? @"The list of versions could not be read. Check the connection and open this page again."
               : xenith::g_new.build ? @"This is the newest version." : @"Looking for a newer one…"];
  }
  [self section:@"AltStore and SideStore" note:@"Add Xenith’s source once, and new versions show up there to install."];
  NSString* source = xenith::kSource;
  [self buttons:@[
    style::Button(@"AltStore", nil, false, ^{ [weakSelf open:[@"altstore://source?url=" stringByAppendingString:source] otherwise:@"AltStore"]; }),
    style::Button(@"SideStore", nil, false, ^{ [weakSelf open:[@"sidestore://source?url=" stringByAppendingString:source] otherwise:@"SideStore"]; }),
    style::Button(@"Copy Address", @"doc.on.doc", false, ^{ UIPasteboard.generalPasteboard.string = source; }) ]];
  [self section:@"News" note:nil];
  [self row:@"Tell Me About New Versions" help:@"Looks on GitHub once a day. Nothing about you or your games is sent."
      choices:@[ @"Off", @"On" ] chosen:![NSUserDefaults.standardUserDefaults boolForKey:xenith::kOff] action:^(NSInteger index) {
        [NSUserDefaults.standardUserDefaults setBool:index == 0 forKey:xenith::kOff];
      }];
}
@end
