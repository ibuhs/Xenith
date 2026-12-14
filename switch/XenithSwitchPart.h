// What Xenith and the Nintendo Switch part (XenithSwitch.framework) know of each other. Xenith loads the
// framework when it runs, so both sides include this file.
#pragma once

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Implemented by Xenith. Main thread.
@protocol XenithSwitchHost <NSObject>
- (void)switchGamesChanged;
- (void)switchGameStarts:(NSString*)titleID;
- (void)switchGameEnded:(NSString*)titleID;
// A game could not start, or something has to be decided first. `text` is nil when the page says it.
- (void)switchGame:(NSString*)titleID needsAttention:(nullable NSString*)text;
- (void)switchLog:(NSString*)line;
@end

// Which of NX2Apple's menus a page opens with.
typedef NS_ENUM(NSInteger, XenithSwitchMenu) { XenithSwitchMenuGame, XenithSwitchMenuCheats, XenithSwitchMenuApp, XenithSwitchMenuControllers };

@protocol XenithSwitchPart <NSObject>
// `root` holds everything of the Switch games: games/<title ID>, Frameworks, Banners, env.txt and the logs.
+ (void)openWithRoot:(NSURL*)root host:(id<XenithSwitchHost>)host;
// Each game: id, title, console ("switch" or "switch2"), ready (NSNumber), state, and icon and banner (paths) where known.
+ (NSArray<NSDictionary<NSString*, id>*>*)games;
// Reads the folders again.
+ (void)reload;
+ (void)play:(NSString*)titleID;
+ (void)quit;
+ (UIViewController*)pageFor:(nullable NSString*)titleID menu:(XenithSwitchMenu)menu closed:(void (^)(void))closed;
// 0 while no game runs.
+ (UIInterfaceOrientationMask)orientations;
// Whether any game has Metal's own figures switched on; they have to be asked for before Metal starts.
+ (BOOL)wantsMetalFigures;
@end

NS_ASSUME_NONNULL_END
