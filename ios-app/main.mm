#import <UIKit/UIKit.h>

#import "host.h"
#import "library.h"

#if XENITH_PREVIEW

// The simulator has no games, only the library.
@interface PreviewScene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic) UIWindow* window;
@end
@implementation PreviewScene
- (void)scene:(UIScene*)scene willConnectToSession:(UISceneSession*)session options:(UISceneConnectionOptions*)options {
  ShowLibrary((UIWindowScene*)scene);
}
@end

@interface PreviewApp : UIResponder <UIApplicationDelegate>
@end
@implementation PreviewApp
- (UISceneConfiguration*)application:(UIApplication*)application
    configurationForConnectingSceneSession:(UISceneSession*)session
                                   options:(UISceneConnectionOptions*)options {
  UISceneConfiguration* configuration = [[UISceneConfiguration alloc] initWithName:nil
                                                                       sessionRole:session.role];
  configuration.delegateClass = PreviewScene.class;
  return configuration;
}
@end

int main(int argc, char** argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, @"PreviewApp");
  }
}

#else

#include <SDL3/SDL_main.h>

// SDL owns the app and calls this once it has launched. Returning leaves the app running as any
// other: the library is shown, and a game takes over the main thread for as long as it is played.
int main(int argc, char** argv) {
  for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
    if ([scene isKindOfClass:UIWindowScene.class]) {
      ShowLibrary((UIWindowScene*)scene);
      break;
    }
  }
  return 0;
}

#endif
