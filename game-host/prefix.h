// Included before every source of a game's library. The ports were written as apps of their own:
// they keep settings in the app's defaults, recorded shaders in its resources and the shader cache
// in its caches folder. Here each game gets its own of all three, without changes to its sources.
#pragma once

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
+ (BOOL)uprightGames;  // on an iPhone Duo
+ (NSInteger)uprightPicture;  // 0 Fit, 1 Fill, 2 Zoom
+ (void)setUprightPicture:(NSInteger)shape;
@end

static inline Class<XenithHost> XenithApp(void) {
  return (Class<XenithHost>)NSClassFromString(@"XenithHost");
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
// The shape of the picture on an upright Duo. Hidden elsewhere.
UIView* XenithPictureRow(void);

#define standardUserDefaults xenithGameDefaults
#define resourcePath xenithGameResources
#define NSSearchPathForDirectoriesInDomains XenithSearchPaths
#endif
