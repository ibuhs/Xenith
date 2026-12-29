#import "outside_jit.h"

#import <UIKit/UIKit.h>

#include <csignal>
#include <mach/arm/thread_status.h>
#include <sys/sysctl.h>
#include <sys/ucontext.h>
#include <unistd.h>

#include <cstdlib>
#include <string>
#include <utility>

#import "dialogs.h"
#import "host.h"

@interface QuestionPage : UIViewController
@end
@implementation QuestionPage
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
  return UIInterfaceOrientationMaskAllButUpsideDown;
}
@end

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

// Who waits for the answer, one at a time, and which asking it was.
Done g_waiting;
int g_asked = 0;
UIWindow* g_question;  // holds the question, over everything

void Answer(BOOL attached, NSString* problem) {
  ++g_asked;
  g_question.hidden = YES;
  g_question = nil;
  if (Done done = std::exchange(g_waiting, nil)) {
    done(attached, problem);
  }
}

// Looks every quarter second while Xenith is in front.
void WaitForDebugger(double left, int asked) {
  if (asked != g_asked) {
    return;  // answered already
  }
  if (DebuggerAttached()) {
    Log("JIT: StikDebug attached");
    Answer(YES, nil);
    return;
  }
  if (left <= 0) {
    Log("JIT: StikDebug did not attach");
    Answer(NO, @"StikDebug did not attach. Open StikDebug, check that it is connected to this device, and try again.");
    return;
  }
  const bool front = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{
    WaitForDebugger(front ? left - 0.25 : left, asked);
  });
}

void OpenStikDebug() {
  NSURL* link = Link();
  if (!link) {
    Answer(NO, @"This build of Xenith has no JIT script.");
    return;
  }
  const int asked = g_asked;
  Log("JIT: asks StikDebug");
#if XENITH_PREVIEW
  if ([NSUserDefaults.standardUserDefaults boolForKey:@"JITPreviewStikDebug"]) {  // as if it had opened
    WaitForDebugger(kWait, asked);
    return;
  }
#endif
  [UIApplication.sharedApplication openURL:link options:@{} completionHandler:^(BOOL opened) {
    if (asked != g_asked) {
      return;
    }
    if (!opened) {
      Log("JIT: StikDebug did not open");
      Answer(NO, InsideAnotherApp()
                     ? @"StikDebug is not installed beside LiveContainer. Install it, or turn on Launch with JIT for Xenith in LiveContainer."
                     : @"StikDebug is not installed on this device.");
      return;
    }
    WaitForDebugger(kWait, asked);
  }];
}

}  // namespace

bool InsideAnotherApp() {
  static const bool inside = std::getenv("LC_HOME_PATH") != nullptr;
  return inside;
}

bool OwnJITIsPossible() {
  if (InsideAnotherApp()) {
    return false;
  }
#if TARGET_OS_SIMULATOR
  return ![NSUserDefaults.standardUserDefaults boolForKey:@"JITPreviewNoHelper"];
#else
  static const bool possible = [] {
    NSBundle* app = NSBundle.mainBundle;
    NSString* id = app.bundleIdentifier;
    NSString* point = [id stringByAppendingString:@".X360iOSJIT"];
    NSURL* extensions = [app.bundleURL URLByAppendingPathComponent:@"Extensions"];
    NSDictionary* points = [NSDictionary dictionaryWithContentsOfURL:[extensions URLByAppendingPathComponent:@"X360iOS.appexpt"] error:nil];
    NSDictionary* helper = [NSDictionary dictionaryWithContentsOfURL:[extensions URLByAppendingPathComponent:@"X360iOSJITHelper.appex/Info.plist"] error:nil];
    const bool vpn = [[app.builtInPlugInsURL URLByAppendingPathComponent:@"X360iOSTunnel.appex"] checkResourceIsReachableAndReturnError:nil];
    const bool works = vpn && points[point] && [helper[@"EXAppExtensionAttributes"][@"EXExtensionPointIdentifier"] isEqual:point];
    if (!works) {
      Log("JIT: not by Xenith itself in this copy (its VPN, its helper or its bundle ID is another), so by StikDebug");
    }
    return works;
  }();
  return possible;
#endif
}

bool JITFromStikDebug() {
  return !OwnJITIsPossible() || [NSUserDefaults.standardUserDefaults boolForKey:kFromStikDebug];
}

void SetJITFromStikDebug(bool on) { [NSUserDefaults.standardUserDefaults setBool:on forKey:kFromStikDebug]; }

bool DebuggerAttached() {
#if XENITH_PREVIEW
  if ([NSUserDefaults.standardUserDefaults boolForKey:@"JITPreviewDebugger"]) {
    return true;
  }
#endif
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
  StopWaitingForStikDebug();
  g_waiting = [done copy];
  static bool told = false;  // once each time Xenith runs
  UIWindowScene* scene = nil;
  for (UIScene* each in UIApplication.sharedApplication.connectedScenes) {
    if ([each isKindOfClass:UIWindowScene.class] && [each.session.role isEqual:UIWindowSceneSessionRoleApplication] &&
        (!scene || each.activationState == UISceneActivationStateForegroundActive)) {
      scene = (UIWindowScene*)each;
    }
  }
  if (told || !scene) {
    OpenStikDebug();
    return;
  }
  UIAlertController* alert = [UIAlertController
      alertControllerWithTitle:@"Turn On JIT"
                       message:@"This emulator needs JIT. StikDebug opens now and turns it on. If it does not bring you back by itself, come back to Xenith."
                preferredStyle:UIAlertControllerStyleAlert];
  [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction*) {
           Answer(NO, @"JIT was not turned on.");
         }]];
  UIAlertAction* open = [UIAlertAction actionWithTitle:@"Open StikDebug" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
    told = true;
    g_question.hidden = YES;
    g_question = nil;
    OpenStikDebug();
  }];
  [alert addAction:open];
  alert.preferredAction = open;
  // In a window of its own: an alert is only as high as the window it is presented in, and while a game starts Xenith's
  // cover lies over the emulator's window. Never key, so the emulator's window stays what it was.
  g_question = [[UIWindow alloc] initWithWindowScene:scene];
  g_question.windowLevel = UIWindowLevelAlert;
  g_question.rootViewController = [QuestionPage new];
  g_question.hidden = NO;
  [g_question.rootViewController presentViewController:alert animated:YES completion:nil];
}

void StopWaitingForStikDebug() {
  if (g_waiting) {
    Answer(NO, @"The game was closed.");
  }
}

}  // namespace xenith
