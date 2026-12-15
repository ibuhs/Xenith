#import "xenia/ui/ios/game/ios_performance_hud_view.h"

#import <QuartzCore/QuartzCore.h>

#include "xenia/gpu/metal/metal_compile_activity.h"
#import "xenia/ui/ios/shared/ios_session_stats.h"

namespace {

constexpr NSTimeInterval kSampleInterval = 1.0;

struct Sample {
  CFTimeInterval time;
  uint64_t frames;
  uint64_t gpu_busy_ns;
};

Sample ReadSample() {
  using namespace xe::gpu::metal;
  return {CACurrentMediaTime(), guest_frames_presented.load(std::memory_order_relaxed),
          gpu_timing.busy_ns.load(std::memory_order_relaxed)};
}

NSString* ThermalText(NSProcessInfoThermalState state) {
  switch (state) {
    case NSProcessInfoThermalStateNominal:
      return NSLocalizedString(@"Nominal", @"Performance HUD thermal level");
    case NSProcessInfoThermalStateFair:
      return NSLocalizedString(@"Fair", @"Performance HUD thermal level");
    case NSProcessInfoThermalStateSerious:
      return NSLocalizedString(@"Serious", @"Performance HUD thermal level");
    case NSProcessInfoThermalStateCritical:
      return NSLocalizedString(@"Critical", @"Performance HUD thermal level");
  }
  return @"—";
}

NSString* MemoryText(uint64_t footprint) {
  constexpr double kMiB = 1024.0 * 1024.0;
  if (footprint >= 1024.0 * kMiB) {
    return [NSString localizedStringWithFormat:@"%.2f GiB", footprint / (1024.0 * kMiB)];
  }
  return footprint ? [NSString localizedStringWithFormat:@"%.0f MiB", footprint / kMiB] : @"—";
}

UIColor* ThermalColor(NSProcessInfoThermalState state) {
  switch (state) {
    case NSProcessInfoThermalStateCritical:
      return [UIColor colorWithRed:1.0 green:0.61 blue:0.59 alpha:1.0];
    case NSProcessInfoThermalStateSerious:
      return [UIColor colorWithRed:1.0 green:0.83 blue:0.56 alpha:1.0];
    default:
      return UIColor.whiteColor;
  }
}

}  // namespace

@implementation XeniaIOSPerformanceHUDView {
  UILabel* _readout;
  NSShadow* _textShadow;
  NSTimer* _timer;
  Sample _previous;
  BOOL _hasFrame;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  if (!self) {
    return nil;
  }
  self.hidden = YES;
  self.userInteractionEnabled = NO;
  self.isAccessibilityElement = YES;
  self.accessibilityIdentifier = @"x360ios.performanceHUD";
  self.accessibilityLabel = NSLocalizedString(@"Performance HUD", @"In-game display statistics");
  self.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.28];
  self.layer.cornerRadius = 7.0;
  self.layer.cornerCurve = kCACornerCurveContinuous;

  _textShadow = [[NSShadow alloc] init];
  _textShadow.shadowColor = UIColor.blackColor;
  _textShadow.shadowBlurRadius = 2.0;
  _textShadow.shadowOffset = CGSizeMake(0.0, 1.0);
  _readout = [[[UILabel alloc] init] autorelease];
  _readout.translatesAutoresizingMaskIntoConstraints = NO;
  _readout.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightSemibold];
  _readout.numberOfLines = 1;
  _readout.adjustsFontSizeToFitWidth = YES;
  _readout.minimumScaleFactor = 0.66;
  [self addSubview:_readout];
  [NSLayoutConstraint activateConstraints:@[
    [_readout.topAnchor constraintEqualToAnchor:self.topAnchor constant:2.0],
    [_readout.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:6.0],
    [_readout.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6.0],
    [_readout.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-2.0],
  ]];

  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center addObserver:self
             selector:@selector(didEnterBackground:)
                 name:UIApplicationDidEnterBackgroundNotification
               object:nil];
  [center addObserver:self
             selector:@selector(didBecomeActive:)
                 name:UIApplicationDidBecomeActiveNotification
               object:nil];
  return self;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
  [self stopTimer];
  [_textShadow release];
  [super dealloc];
}

- (void)setActive:(BOOL)active {
  if (_active == active) {
    return;
  }
  _active = active;
  self.hidden = !active;
  [self updateTimer];
}

- (void)setPaused:(BOOL)paused {
  if (_paused == paused) {
    return;
  }
  _paused = paused;
  if (_timer) {
    _previous = ReadSample();
    [self refresh];
  }
}

- (void)didMoveToWindow {
  [super didMoveToWindow];
  [self updateTimer];
}

- (void)didEnterBackground:(NSNotification*)__unused notification {
  [self stopTimer];
}

- (void)didBecomeActive:(NSNotification*)__unused notification {
  [self updateTimer];
}

- (void)stopTimer {
  [_timer invalidate];
  [_timer release];
  _timer = nil;
}

- (void)updateTimer {
  if (!_active || !self.window ||
      UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) {
    [self stopTimer];
    return;
  }
  if (_timer) {
    return;
  }
  _previous = ReadSample();
  _hasFrame = NO;
  [self refresh];
  __unsafe_unretained XeniaIOSPerformanceHUDView* hud = self;
  _timer = [[NSTimer timerWithTimeInterval:kSampleInterval
                                   repeats:YES
                                     block:^(__unused NSTimer* timer) {
                                       [hud refresh];
                                     }] retain];
  _timer.tolerance = 0.1;
  [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)refresh {
  const Sample sample = ReadSample();
  const uint64_t frames = sample.frames - _previous.frames;
  const uint64_t gpu_busy_ns = sample.gpu_busy_ns - _previous.gpu_busy_ns;
  const CFTimeInterval elapsed = sample.time - _previous.time;
  _previous = sample;
  _hasFrame |= frames > 0;

  NSString* fps = @"—";
  NSString* frame_time = @"—";
  NSString* gpu_time = @"—";
  if (!_paused && _hasFrame && elapsed >= 0.25) {
    fps = [NSString localizedStringWithFormat:@"%.1f", frames / elapsed];
    if (frames) {
      frame_time = [NSString localizedStringWithFormat:@"%.1f ms", 1000.0 * elapsed / frames];
      if (gpu_busy_ns) {
        gpu_time = [NSString localizedStringWithFormat:@"%.1f ms", gpu_busy_ns / (1.0e6 * frames)];
      }
    }
  }

  NSString* fps_readout = _paused
      ? NSLocalizedString(@"Paused", @"Performance HUD while the emulator is paused")
      : [NSString localizedStringWithFormat:NSLocalizedString(@"%@ FPS", @"Performance HUD FPS"),
                                                   fps];
  NSString* memory = MemoryText(xe_ios_process_memory_footprint());
  const NSProcessInfoThermalState thermal = NSProcessInfo.processInfo.thermalState;
  NSString* thermal_text = ThermalText(thermal);
  NSString* line = [NSString localizedStringWithFormat:
      NSLocalizedString(@"%@ · Frame %@ · GPU %@ · RAM %@ · %@",
                        @"Compact performance HUD row"),
      fps_readout, frame_time, gpu_time, memory, thermal_text];
  NSMutableAttributedString* readout = [[[NSMutableAttributedString alloc]
      initWithString:line attributes:@{
        NSForegroundColorAttributeName : UIColor.whiteColor,
        NSFontAttributeName : _readout.font,
        NSShadowAttributeName : _textShadow,
      }] autorelease];
  NSRange thermal_range = [line rangeOfString:thermal_text options:NSBackwardsSearch];
  if (thermal >= NSProcessInfoThermalStateSerious && thermal_range.location != NSNotFound) {
    [readout addAttribute:NSForegroundColorAttributeName
                   value:ThermalColor(thermal)
                   range:thermal_range];
  }
  _readout.attributedText = readout;
  self.accessibilityValue = [NSString localizedStringWithFormat:
      NSLocalizedString(@"%@, frame time %@, GPU time %@, app RAM %@, thermal %@",
                        @"Performance HUD statistics read by VoiceOver"),
      fps_readout, frame_time, gpu_time, memory, thermal_text];
}

@end
