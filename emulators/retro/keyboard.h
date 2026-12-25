#pragma once
#import <UIKit/UIKit.h>

// The keyboard of a computer: the system's on the screen with a row of the keys it lacks, and one that is connected.
@interface RetroKeyboard : UIView <UIKeyInput>
@property(nonatomic, readonly) BOOL shown;  // on the screen
- (void)toggle;
- (void)letGo;
@end
