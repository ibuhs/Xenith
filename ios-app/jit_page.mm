#import "jit_page.h"

#include <sys/sysctl.h>

#import "dialogs.h"
#import "emulators.h"
#import "host.h"
#import "outside_jit.h"
#import "style.h"

using namespace room;

namespace {

NSString* const kWorked = @"JITTestWorked";  // seconds since 1970

NSString* Text(id value) { return [value isKindOfClass:NSString.class] ? value : @""; }

UIColor* Green() { return Hex(0x8CFA1A); }

// The app cannot be opened without it when it was signed for development, so this is only asked where iOS says.
bool DeveloperModeIsOff() {
  int on = 1;
  size_t size = sizeof(on);
  return sysctlbyname("security.mac.amfi.developer_mode_status", &on, &size, nullptr, 0) == 0 && on == 0;
}

// Some ways to sign an app leave its extensions out.
bool HasVPN() {
  NSURL* extension = [NSBundle.mainBundle.builtInPlugInsURL URLByAppendingPathComponent:@"X360iOSTunnel.appex"];
#if TARGET_OS_SIMULATOR
  return true;
#endif
  return [extension checkResourceIsReachableAndReturnError:nil];
}
bool HasHelper() {
#if TARGET_OS_SIMULATOR
  return true;
#endif
  return [NSFileManager.defaultManager fileExistsAtPath:[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Extensions/X360iOSJITHelper.appex"]];
}

// What to do about a problem, in the words of the step it belongs to.
NSString* AdviceFor(NSString* problem) {
  NSString* low = problem.lowercaseString;
  const auto has = [&](NSString* word) { return [low containsString:word]; };
  if (has(@"stikdebug")) return nil;  // says it itself
  if (has(@"pair this") || has(@"pairing record")) return @"Do step 2 again.";
  if (has(@"vpn")) return @"Allow the VPN when iOS asks, and turn any other VPN off first: iOS runs one at a time.";
  if (has(@"original bundle") || has(@"helper")) return @"This copy of Xenith was signed without its extensions. Sign it again with them, or use StikDebug.";
  if (has(@"timed out") || has(@"10.7.0.1") || has(@"connect") || has(@"closed"))
    return @"Lock and unlock the phone, stay on Wi-Fi, and test again. If it stays, restart the phone; after an iOS update, pair again.";
  if (has(@"developer")) return @"Check step 1, then restart the phone.";
  return @"Test again. If it stays, pair again in step 2.";
}

}  // namespace

namespace xenith {

bool JITNeedsSetup() {
  if (JITFromStikDebug()) {
    return false;
  }
  NSDictionary* state = JITSetup(nil, nil);
  return state && ![state[@"paired"] boolValue];
}

}  // namespace xenith

@implementation JITPage {
  NSDictionary* _state;  // of the part that turns it on; nil without one
  NSTimer* _timer;
  BOOL _testing, _worked;
  NSString* _problem;
}

- (instancetype)init {
  self = [super initWithTitle:@"JIT Setup" color:Green()];
  _state = xenith::JITSetup(@"look", nil);
  return self;
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  __weak JITPage* weakSelf = self;
  [_timer invalidate];
  _timer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer*) { [weakSelf look]; }];
}

- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  [_timer invalidate];
  _timer = nil;
}

- (void)reload { [self look]; }

- (void)look {
  NSDictionary* now = xenith::JITSetup(nil, nil);
  if (now != _state && ![now isEqual:_state]) {
    _state = now;
    [self rebuild];
  }
}

- (void)step:(NSString*)step file:(NSURL*)file {
  _problem = nil;
  _worked = NO;
  _state = xenith::JITSetup(step, file);
  [self rebuild];
}

- (void)test {
  if (_testing) {
    return;
  }
  _testing = YES;
  _worked = NO;
  _problem = nil;
  [self rebuild];
  __weak JITPage* weakSelf = self;
  xenith::AskForJIT(^(BOOL attached, NSString* problem) {
    if (attached) {
      xenith::LetDebuggerGo();  // the next game asks for it again
      [NSUserDefaults.standardUserDefaults setDouble:NSDate.date.timeIntervalSince1970 forKey:kWorked];
    }
    if (JITPage* page = weakSelf) {
      page->_testing = NO;
      page->_worked = attached;
      page->_problem = attached ? nil : problem ?: @"The debugger did not attach.";
      [[UINotificationFeedbackGenerator new] notificationOccurred:attached ? UINotificationFeedbackTypeSuccess : UINotificationFeedbackTypeError];
      [page look];
      [page rebuild];
    }
  });
}

// A step: its number or a tick, what it is and how it stands.
- (RoomCard*)number:(int)number title:(NSString*)title line:(NSString*)line done:(BOOL)done {
  RoomCard* card = [[RoomCard alloc] initWithSymbol:done ? @"checkmark" : [NSString stringWithFormat:@"%d.circle.fill", number]
                                              color:done ? Green() : Hex(0x5AB6FF) title:title line:line value:nil action:nil];
  card.line.numberOfLines = 0;
  card.plain = YES;
  return card;
}

- (void)build {
  __weak JITPage* weakSelf = self;
  const bool stik = xenith::JITFromStikDebug();
  [self text:@"Many emulators run many times faster with JIT. iOS allows it only through its developer tools, which Xenith can use by itself once this is set up. It counts for all emulators."];
  if (!xenith::InsideAnotherApp()) {
    [self choices:@[ @"By Xenith", @"By StikDebug" ] symbols:@[ @"bolt.fill", @"ant.fill" ] chosen:stik action:^(NSInteger index) {
      xenith::SetJITFromStikDebug(index == 1);
      if (JITPage* page = weakSelf) {
        page->_problem = nil;
        page->_worked = NO;
        [page rebuild];
      }
    }];
  }
  stik ? [self buildStikDebug] : [self buildOwn];
}

- (void)buildTest:(int)number ready:(BOOL)ready {
  __weak JITPage* weakSelf = self;
  const double worked = [NSUserDefaults.standardUserDefaults doubleForKey:kWorked];
  NSString* status = Text(_state[@"status"]);
  [self cards:@[ [self number:number title:@"Test" line:_testing ? (status.length && !xenith::JITFromStikDebug() ? status : @"Testing…")
      : _worked ? @"JIT works. The emulators turn it on by themselves from now on."
      : _problem ? _problem
      : worked > 0 ? [NSString stringWithFormat:@"Worked %@.", Ago(worked)]
      : @"Turns JIT on once, without a game." done:_worked || (worked > 0 && !_problem && !_testing)] ]];
  if (_problem) {
    if (NSString* advice = AdviceFor(_problem)) {
      [self text:advice].textColor = Hex(0xFFC857);
    }
  }
  UIButton* test = style::Button(_testing ? @"Testing…" : @"Test JIT", _testing ? @"hourglass" : @"bolt.fill", ready && !_testing, ^{ [weakSelf test]; });
  test.enabled = ready && !_testing;
  [self buttons:@[ test ]];
}

- (void)buildOwn {
  __weak JITPage* weakSelf = self;
  if (!_state) {
    [self text:@"This build of Xenith has no JIT helper."];
    return;
  }
  if (!HasVPN() || !HasHelper()) {
    [self text:@"This copy of Xenith was signed without its VPN or its helper, as with a free Apple ID. Choose By StikDebug above."].textColor = Hex(0xFFC857);
  }
  const bool paired = [_state[@"paired"] boolValue], pairing = [_state[@"pairing"] boolValue], own = [_state[@"canPair"] boolValue],
             vpn = [_state[@"vpn"] boolValue], connecting = [_state[@"connecting"] boolValue];
  NSString* status = Text(_state[@"status"]);

  const bool off = DeveloperModeIsOff();
  [self cards:@[ [self number:1 title:@"Developer Mode" line:off ? @"Settings, Privacy & Security, Developer Mode: turn it on, and restart the phone." : @"It is on." done:!off] ]];

  NSString* how = own ? @"Your phone has to know Xenith once. Be on Wi-Fi, tap Pair, then open Settings, Privacy & Security, Developer Mode and tap Pair with Xenith."
                      : @"Pairing on the phone itself needs iOS 27. Before that, make a pairing record on a computer (for example with idevice_pair), put it in Files, and choose it here.";
  NSString* code = Text(_state[@"code"]);
  [self cards:@[ [self number:2 title:@"Pair This Phone"
      line:pairing ? (code.length ? @"Type this code in Settings, where you tapped Pair with Xenith:" : @"Now open Settings, Privacy & Security, Developer Mode, and tap Pair with Xenith. A code appears here and as a notification.")
          : paired ? @"Paired." : how done:paired && !pairing] ]];
  if (pairing) {
    if (code.length) {
      UILabel* large = Words(44, UIFontWeightHeavy, UIColor.whiteColor);
      large.font = [UIFont monospacedDigitSystemFontOfSize:44 weight:UIFontWeightHeavy];
      large.text = code;
      large.textAlignment = NSTextAlignmentCenter;
      large.accessibilityLabel = [@"Pairing code " stringByAppendingString:code];
      [self put:large height:58 gap:10];
    }
    [self buttons:@[ style::Button(@"Cancel Pairing", @"xmark", false, ^{ [weakSelf step:@"cancel" file:nil]; }) ]];
  } else {
    if (NSString* said = Text(_state[@"pairStatus"]); said.length && !paired) {
      [self text:said].textColor = Hex(0xFFC857);
    }
    NSMutableArray<UIButton*>* keys = [NSMutableArray array];
    if (own) {
      [keys addObject:style::Button(paired ? @"Pair Again" : @"Pair", @"iphone.gen3", !paired, ^{ [weakSelf step:@"pair" file:nil]; })];
    }
    [keys addObject:style::Button(@"Choose a Pairing Record", @"doc", !paired && !own, ^{
      PickFiles(weakSelf, @[ UTTypeData ], false, ^(NSArray<NSURL*>* files) { [weakSelf step:@"record" file:files.firstObject]; });
    })];
    [self buttons:keys];
  }

  [self cards:@[ [self number:3 title:@"Local VPN" line:connecting ? @"Connecting…" : vpn ? @"Connected. It only reaches this phone itself; nothing goes through it to the internet."
      : @"iOS asks once whether Xenith may add it. It only reaches this phone itself. Turn other VPNs off while you play." done:vpn] ]];
  if (!vpn) {
    UIButton* connect = style::Button(connecting ? @"Connecting…" : @"Connect", @"network", paired && !pairing, ^{ [weakSelf step:@"vpn" file:nil]; });
    connect.enabled = !connecting && !pairing;
    [self buttons:@[ connect ]];
    if (!connecting && !_testing && [status.lowercaseString containsString:@"vpn"] && ![status hasSuffix:@"connected."]) {
      [self text:status].textColor = Hex(0xFFC857);
    }
  }
  [self buildTest:4 ready:paired && !pairing && !connecting];
}

- (void)buildStikDebug {
  if (xenith::InsideAnotherApp()) {
    [self text:@"Xenith runs inside LiveContainer, so StikDebug turns JIT on. With Launch with JIT on for Xenith in LiveContainer, the first game needs no detour."];
  }
  const bool here = [UIApplication.sharedApplication canOpenURL:[NSURL URLWithString:@"stikjit://enable-jit"]];
  [self cards:@[
    [self number:1 title:@"Install StikDebug" line:here ? @"It is installed." : @"An app of its own, by its own makers. Install it as you installed Xenith." done:here],
    [self number:2 title:@"Set StikDebug Up" line:@"Open it once and follow its steps until it says it is connected to this phone." done:NO],
  ]];
  [self buildTest:3 ready:YES];
}
@end
