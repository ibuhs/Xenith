// Put in place of the app delegate, scene delegate and main at the end of NX2Apple's ShellMain.m by stage.py:
// in Xenith a Switch game runs in a window of its own over the library.

void XenithSwitchSetRoot(NSString *root) { g_root_folder = [root copy]; }

UIInterfaceOrientationMask XenithSwitchOrientations(void) {
    return g_boot_ok ? (UIInterfaceOrientationMask)dm_shell_orientation_mask(true, getenv("DM_ROTATION"),
                           UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone) : 0;
}

void XenithSwitchOpenWindow(void) {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:UIWindowScene.class] && (!scene || s.activationState == UISceneActivationStateForegroundActive)) scene = (UIWindowScene *)s;
    }
    if (!scene) return;
    g_game_window = [[UIWindow alloc] initWithWindowScene:scene];
    g_game_window.backgroundColor = UIColor.blackColor;
    g_game_window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIViewController *waiting = [UIViewController new];
    waiting.view.backgroundColor = UIColor.blackColor;
    g_game_window.rootViewController = waiting;
    [g_game_window makeKeyAndVisible];
}

void XenithSwitchCloseWindow(void) {
    g_game_window.hidden = YES;
    g_game_window.rootViewController = nil;
    g_game_window = nil;
}

// The scene delegate is SDL's, so the game follows the app's notifications.
void XenithSwitchFollowApp(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        void (^follow)(NSNotificationName, void (^)(void)) = ^(NSNotificationName name, void (^change)(void)) {
            [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) { (void)n; change(); shell_sync_focus(); }];
        };
        follow(UIApplicationWillResignActiveNotification, ^{ g_app_resigned = 1; if (g_boot_ok) [ShellLibrary gameWillPause]; });
        follow(UIApplicationDidEnterBackgroundNotification, ^{ g_app_bg = 1; if (g_boot_ok) [ShellLibrary gameDidCheckpoint]; });
        follow(UIApplicationWillEnterForegroundNotification, ^{ g_app_bg = 0; });
        follow(UIApplicationDidBecomeActiveNotification, ^{ g_app_resigned = 0; if (g_boot_ok) [ShellLibrary gameDidResume]; });
    });
}
