#ifndef XENIA_UI_IOS_GAME_IOS_PERFORMANCE_HUD_VIEW_H_
#define XENIA_UI_IOS_GAME_IOS_PERFORMANCE_HUD_VIEW_H_

#import <UIKit/UIKit.h>

@interface XeniaIOSPerformanceHUDView : UIView

// The game is running and the player has asked to see the HUD.
@property(nonatomic, assign, getter=isActive) BOOL active;
@property(nonatomic, assign, getter=isPaused) BOOL paused;

@end

#endif  // XENIA_UI_IOS_GAME_IOS_PERFORMANCE_HUD_VIEW_H_
