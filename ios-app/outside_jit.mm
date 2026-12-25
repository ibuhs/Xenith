#import "outside_jit.h"

#import <UIKit/UIKit.h>

#include <csignal>
#include <mach/arm/thread_status.h>
#include <sys/sysctl.h>
#include <sys/ucontext.h>
#include <unistd.h>

#include <cstdlib>
#include <string>

#import "dialogs.h"
#import "host.h"

namespace xenith {

namespace {

NSString* const kFromStikDebug = @"JITFromStikDebug";
constexpr double kWait = 25;  // seconds after the player is back

// The app iOS started, which is not Xenith inside another app. StikDebug brings it to the front again.
NSString* RunningBundle() {
  if (const char* service = std::getenv("XPC_SERVICE_NAME")) {  // UIKitApplication:com.example.app[1234][rb-legacy]
    const std::string name = service;
    const size_t from = name.find(':'), to = name.find('[');
    if (from != std::string::npos && to != std::string::npos && to > from + 1) {
      return Str(name.substr(from + 1, to - from - 1));
    }
  }
  return InsideAnotherApp() ? nil : NSBundle.mainBundle.bundleIdentifier;
}

NSURL* Link() {
  NSData* script = [NSData dataWithContentsOfFile:[NSBundle.mainBundle.privateFrameworksPath
                                                      stringByAppendingPathComponent:@"StikJIT.framework/universal.js"]];
  if (!script) {
    return nil;
  }
  NSString* data = [[[script base64EncodedStringWithOptions:0] stringByReplacingOccurrencesOfString:@"+" withString:@"-"]
      stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
  data = [data stringByReplacingOccurrencesOfString:@"=" withString:@""];
  NSURLComponents* link = [NSURLComponents componentsWithString:@"stikjit://enable-jit"];
  NSMutableArray<NSURLQueryItem*>* items = [NSMutableArray arrayWithObject:
      [NSURLQueryItem queryItemWithName:@"pid" value:[NSString stringWithFormat:@"%d", getpid()]]];
  if (NSString* bundle = RunningBundle()) {
    [items addObject:[NSURLQueryItem queryItemWithName:@"bundle-id" value:bundle]];
  }
  [items addObject:[NSURLQueryItem queryItemWithName:@"script-data" value:data]];
  link.queryItems = items;
  return link.URL;
}

using Done = void (^)(BOOL, NSString*);

// Looks every quarter second while Xenith is in front.
void WaitForDebugger(double left, Done done) {
  if (DebuggerAttached()) {
    Log("JIT: StikDebug attached");
    done(YES, nil);
    return;
  }
  if (left <= 0) {
    Log("JIT: StikDebug did not attach");
    done(NO, @"StikDebug did not attach. Open StikDebug, check that it is connected to this device, and try again.");
    return;
  }
  const bool front = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{
    WaitForDebugger(front ? left - 0.25 : left, done);
  });
}

void OpenStikDebug(Done done) {
  NSURL* link = Link();
  if (!link) {
    done(NO, @"This build of Xenith has no JIT script.");
    return;
  }
  Log("JIT: asks StikDebug");
  [UIApplication.sharedApplication openURL:link options:@{} completionHandler:^(BOOL opened) {
    if (!opened) {
      Log("JIT: StikDebug did not open");
      done(NO, InsideAnotherApp()
                   ? @"StikDebug is not installed beside LiveContainer. Install it, or turn on Launch with JIT for Xenith in LiveContainer."
                   : @"StikDebug is not installed on this device.");
      return;
    }
    WaitForDebugger(kWait, done);
  }];
}

}  // namespace

bool InsideAnotherApp() {
  static const bool inside = std::getenv("LC_HOME_PATH") != nullptr;
  return inside;
}

bool JITFromStikDebug() {
  return InsideAnotherApp() || [NSUserDefaults.standardUserDefaults boolForKey:kFromStikDebug];
}

void SetJITFromStikDebug(bool on) { [NSUserDefaults.standardUserDefaults setBool:on forKey:kFromStikDebug]; }

bool DebuggerAttached() {
  kinfo_proc info{};
  size_t size = sizeof(info);
  int name[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()};
  return sysctl(name, 4, &info, &size, nullptr, 0) == 0 && (info.kp_proc.p_flag & P_TRACED) != 0;
}

#if !TARGET_OS_SIMULATOR
// StikJIT's universal script: x16 = 0 lets the debugger go.
__attribute__((noinline, optnone, naked)) static void Detach(void) {
  asm("mov x16, #0\n"
      "brk #0xf00d\n"
      "ret");
}
#endif

void LetDebuggerGo() {
#if !TARGET_OS_SIMULATOR
  if (!DebuggerAttached()) {
    return;
  }
  // If the debugger goes in between, the brk raises SIGTRAP: step over it.
  struct sigaction trap = {}, before = {};
  trap.sa_flags = SA_SIGINFO;
  trap.sa_sigaction = [](int, siginfo_t*, void* context) {
    auto* uc = static_cast<ucontext_t*>(context);
    const uint64_t pc = __darwin_arm_thread_state64_get_pc(uc->uc_mcontext->__ss);
    __darwin_arm_thread_state64_set_pc_fptr(uc->uc_mcontext->__ss, reinterpret_cast<void*>(pc + 4));
  };
  sigaction(SIGTRAP, &trap, &before);
  Detach();
  sigaction(SIGTRAP, &before, nullptr);
  Log("JIT: debugger let go");
#endif
}

void AskStikDebug(void (^done)(BOOL attached, NSString* problem)) {
  if (DebuggerAttached()) {
    Log("JIT: a debugger is attached already");
    done(YES, nil);
    return;
  }
  static bool told = false;  // once each time Xenith runs
  if (told) {
    OpenStikDebug(done);
    return;
  }
  UIWindow* window = nil;
  for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
    if ([scene isKindOfClass:UIWindowScene.class] && [scene.session.role isEqual:UIWindowSceneSessionRoleApplication]) {
      window = ((UIWindowScene*)scene).keyWindow ?: window;
    }
  }
  UIViewController* page = window.rootViewController ? TopPage(window.rootViewController) : nil;
  if (!page) {
    OpenStikDebug(done);
    return;
  }
  UIAlertController* alert = [UIAlertController
      alertControllerWithTitle:@"Turn On JIT"
                       message:@"This emulator needs JIT. StikDebug opens now and turns it on. If it does not bring you back by itself, come back to Xenith."
                preferredStyle:UIAlertControllerStyleAlert];
  [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction*) {
           done(NO, @"JIT was not turned on.");
         }]];
  UIAlertAction* open = [UIAlertAction actionWithTitle:@"Open StikDebug" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
    told = true;
    OpenStikDebug(done);
  }];
  [alert addAction:open];
  alert.preferredAction = open;
  [page presentViewController:alert animated:YES completion:nil];
}

}  // namespace xenith
