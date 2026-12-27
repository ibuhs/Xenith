// The framework's umbrella header: what its Swift code sees of the Objective-C code.
#import <UIKit/UIKit.h>

#import <XenithSwitch/ShellEngine.h>
#import <XenithSwitch/XenithSwitchPart.h>

// In ShellMain.m, at its end (Window.m).
UIInterfaceOrientationMask XenithSwitchOrientations(void);
void XenithSwitchOpenWindow(void);
void XenithSwitchCloseWindow(void);
BOOL XenithSwitchNeedsNewerChip(NSString *framework);  // a game built with NX 18, on a phone without its chip
void XenithSwitchFollowApp(void);
void XenithSwitchSetRoot(NSString* _Nonnull root);
