#import <UIKit/UIKit.h>

@interface X360DeviceSetup : NSObject
+ (UIViewController*)makeControllerWithCompletion:(void (^ _Nullable)(void))completion;
+ (void)registerPairing;
+ (BOOL)isEnablingJIT;
+ (BOOL)startAutomaticJITForGameLaunch:(BOOL)gameLaunch
                            completion:(void (^ _Nonnull)(BOOL enabled))completion;
@end
