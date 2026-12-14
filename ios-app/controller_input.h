#pragma once

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, PadButton) { PadLeft, PadRight, PadUp, PadDown, PadA, PadB, PadX, PadY, PadMenu, PadPrevious, PadNext, PadTabPrevious, PadTabNext,
  PadLeave,  // both shoulder buttons and Menu, held: the way out of a streaming app
  PadButtonCount };

// Turns a game controller into presses for the library's screens. It reads the controller's state
// instead of installing handlers, which belong to the game while one runs.
@interface ControllerInput : NSObject
@property(nonatomic, copy) void (^pressed)(PadButton button);
@property(nonatomic, copy) void (^connectionChanged)(void);
@property(nonatomic) BOOL paused;  // while a game runs
@property(class, readonly) BOOL connected;
// The symbol of a button as printed on the connected controller, nil without one.
+ (NSString*)symbolFor:(PadButton)button;
@end
