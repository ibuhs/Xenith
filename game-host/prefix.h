// Included before every source of a game's library. The ports were written as apps of their own:
// they keep settings in the app's defaults, recorded shaders in its resources and the shader cache
// in its caches folder. Here each game gets its own of all three, without changes to its sources.
#pragma once

#ifdef __cplusplus
#include <sched.h>
#include <time.h>
// The ports' hooks pause the game's waiting loops with these two. The runtime stops a thread at the end of a game only
// in translated code or at a stop check, and a thread in such a loop is nearly always asleep in here: when what it
// waited for was stopped before it, Quit to Library never ended. So both ask first. The check ends the thread with the
// runtime's own exception, as its kernel calls do, and does nothing on a thread that is not the game's.
void XenithCheckStop() __asm__("__ZN3rex6kernel12KernelThread9CheckStopEv");  // rex::kernel::KernelThread::CheckStop()
inline int XenithPause(const timespec* time, timespec* left) {
  XenithCheckStop();
  return nanosleep(time, left);
}
inline int XenithYield() {
  XenithCheckStop();
  return sched_yield();
}
#define nanosleep XenithPause
#define sched_yield XenithYield
#endif

#ifdef __OBJC__
#import <UIKit/UIKit.h>

// Implemented by the Xenith app, which knows the running game. Looked up by name because a game's
// library does not link against the app.
@protocol XenithHost
+ (NSUserDefaults*)gameDefaults;
+ (NSString*)gameResources;
+ (NSString*)gameCaches;
+ (NSInteger)launchNumber;
+ (void)openMenu;  // Xenith's menu over the game
+ (void)quitGame;
+ (BOOL)uprightGames;
+ (NSInteger)uprightPicture;  // 0 Fit, 1 Fill, 2 Zoom
+ (void)setUprightPicture:(NSInteger)shape;
+ (CGRect)televisionPicture;  // where the picture is on a television; CGRectNull while it is on the phone
@end

static inline Class<XenithHost> XenithApp(void) {
  return (Class<XenithHost>)NSClassFromString(@"XenithHost");
}

// The skins of an upright screen's gamepad (ios-app/pad_skins.h).
@protocol XenithPads
+ (BOOL)dress:(UIView*)deck console:(NSString*)console controls:(NSArray<NSDictionary*>*)controls;
+ (void)undress:(UIView*)deck;
@end
static inline Class<XenithPads> XenithPadSkins(void) {
  return (Class<XenithPads>)NSClassFromString(@"XenithPads");
}

@interface NSUserDefaults (XenithGame)
@property(class, readonly) NSUserDefaults* xenithGameDefaults;
@end
@interface NSBundle (XenithGame)
@property(readonly) NSString* xenithGameResources;
@end

static inline NSArray<NSString*>* XenithSearchPaths(NSSearchPathDirectory directory,
                                                    NSSearchPathDomainMask domain, BOOL expand) {
  if (directory == NSCachesDirectory) {
    return @[ [XenithApp() gameCaches] ];
  }
  return NSSearchPathForDirectoriesInDomains(directory, domain, expand);
}

// Xenith's menu and the way back to its library.
UIView* XenithQuitRow(void);
// The shape of the picture on an upright screen. Hidden elsewhere.
UIView* XenithPictureRow(void);

#define standardUserDefaults xenithGameDefaults
#define resourcePath xenithGameResources
#define NSSearchPathForDirectoriesInDomains XenithSearchPaths
#endif
