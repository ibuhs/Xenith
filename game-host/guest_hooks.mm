// Host-side state the runtime looks up by name, and the place for replacements of guest functions.

#import <UIKit/UIKit.h>
#include <dlfcn.h>

#include <atomic>

// iOS rejects GPU work from an app that is not in the foreground, so the renderer stops while the
// app is not active. The runtime's Vulkan code looks this flag up by name and stops submitting
// while it is set.
extern "C" __attribute__((used, visibility("default"))) std::atomic<int> rex_host_gpu_paused{0};

// The direct Metal driver has a function for it, which returns once the GPU work is finished.
static void SetGpuPaused(bool paused) {
  rex_host_gpu_paused.store(paused ? 1 : 0);
  NSString* path = [NSBundle.mainBundle.privateFrameworksPath
      stringByAppendingPathComponent:@"librexgpu-xenos-metal.dylib"];
  // Only a handle to the copy the runtime already loaded; none before that or on Vulkan.
  void* driver = dlopen(path.fileSystemRepresentation, RTLD_NOLOAD | RTLD_LAZY);
  if (!driver) {
    return;
  }
  if (auto set = reinterpret_cast<void (*)(bool)>(dlsym(driver, "RexMetalSetPaused"))) {
    set(paused);
  }
  dlclose(driver);
}

__attribute__((constructor)) static void ObserveAppActivity() {
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil
                  usingBlock:^(NSNotification*) { SetGpuPaused(true); }];
  [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                  usingBlock:^(NSNotification*) { SetGpuPaused(false); }];
}
