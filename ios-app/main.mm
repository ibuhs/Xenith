#import <UIKit/UIKit.h>

#import "edition.h"
#import "host.h"
#import "library.h"
#import "tv_mode.h"

#if !XENITH_NATIVE

// Without native games there is no SDL to own the app.
@interface XenithScene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic) UIWindow* window;
@end
@implementation XenithScene
- (void)scene:(UIScene*)scene willConnectToSession:(UISceneSession*)session options:(UISceneConnectionOptions*)options {
  if (![session.role isEqual:UIWindowSceneSessionRoleApplication]) {
    return;  // a television is not a second library
  }
  ShowLibrary((UIWindowScene*)scene);
  xenith::OpenTvMode((UIWindowScene*)scene);
}
@end

@interface XenithApp : UIResponder <UIApplicationDelegate>
@end
@implementation XenithApp
- (UISceneConfiguration*)application:(UIApplication*)application
    configurationForConnectingSceneSession:(UISceneSession*)session
                                   options:(UISceneConnectionOptions*)options {
  UISceneConfiguration* configuration = [[UISceneConfiguration alloc] initWithName:nil
                                                                       sessionRole:session.role];
  configuration.delegateClass = XenithScene.class;
  return configuration;
}
@end

int main(int argc, char** argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, @"XenithApp");
  }
}

#else

#include <SDL3/SDL_main.h>

// SDL owns the app and calls this once it has launched. Returning leaves the app running as any
// other: the library is shown, and a game takes over the main thread for as long as it is played.
int main(int argc, char** argv) {
  for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
    if ([scene isKindOfClass:UIWindowScene.class] && [scene.session.role isEqual:UIWindowSceneSessionRoleApplication]) {
      ShowLibrary((UIWindowScene*)scene);
      xenith::OpenTvMode((UIWindowScene*)scene);
      break;
    }
  }
  return 0;
}

#endif
