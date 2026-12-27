#import "capture.h"

#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import <GameController/GameController.h>
#import <ReplayKit/ReplayKit.h>

#include <atomic>
#include <format>

#import "../emulators/XenithEmulatorPart.h"
#import "dialogs.h"
#import "emulators.h"
#import "gallery.h"
#include "gallery_store.h"
#import "play_menu.h"
#import "play_overlay.h"
#import "room.h"
#import "style.h"
#import "tv_mode.h"

// ScreenCaptureKit, which iOS 27 puts in its place, asks for the whole screen in a picker of the system's; ReplayKit
// records Xenith alone.
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

namespace fs = std::filesystem;
using xenith::Clip;

namespace {

NSString* const kKeys = @"CaptureKeys";
NSString* const kButton = @"CaptureButton";
NSString* const kLast = @"CaptureLastSeconds";
NSString* const kPhotos = @"CaptureToPhotos";
constexpr NSTimeInterval kSeconds = 15;
constexpr int64_t kRoom = 1'000'000'000, kLeast = 400'000'000;  // to begin a clip, and to go on with it

std::string g_id, g_title;  // of the running game
Class g_part = nil;  // what plays it, nil for a native Xbox 360 game
bool g_playing = false;
bool g_shooting = false;
bool g_away = false;  // the picture is on a television

Clip g_clip = Clip::None;
bool g_stop_soon = false;   // the game ended while iOS was still asking
CFTimeInterval g_since = 0;
enum class Buffer { Off, Starting, On, Stopping };
Buffer g_buffer = Buffer::Off;
bool g_buffer_refused = false;  // the player said no, so not again during this game

bool g_testing = false;  // a clip that is not recorded

NSTimer* g_tick = nil;
CADisplayLink* g_link = nil;
UIView* g_sign = nil;
UILabel* g_time = nil;
UIButton* g_button = nil;
UIStackView* g_choices = nil;  // beside the button while it is open
void (^g_changed)(void) = nil;

RPScreenRecorder* Recorder() { return RPScreenRecorder.sharedRecorder; }

void Changed();

fs::path Gallery() { return xenith::DocumentsFolder() / "Gallery"; }

std::string Stamp() {
  NSDateFormatter* format = [NSDateFormatter new];
  format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  format.dateFormat = @"yyyy-MM-dd HH.mm.ss";
  return [format stringFromDate:NSDate.date].UTF8String;
}

int64_t FreeRoom() {
  NSNumber* room = nil;
  [[NSURL fileURLWithPath:NSHomeDirectory()] getResourceValue:&room forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:nil];
  return room ? room.longLongValue : INT64_MAX;
}

// Time to finish what was begun while the app goes to the background.
UIBackgroundTaskIdentifier HoldApp() {
  __block UIBackgroundTaskIdentifier task = UIBackgroundTaskInvalid;
  task = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"Saving a clip" expirationHandler:^{
    [UIApplication.sharedApplication endBackgroundTask:task];
    task = UIBackgroundTaskInvalid;
  }];
  return task;
}
void LetAppGo(UIBackgroundTaskIdentifier task) {
  if (task != UIBackgroundTaskInvalid) {
    [UIApplication.sharedApplication endBackgroundTask:task];
  }
}

// ---- Screenshots ---

// Whether there is anything to see: a layer that iOS does not hand out comes back black.
bool IsBlack(CGImageRef image) {
  constexpr size_t kSide = 32;
  uint8_t pixels[kSide * kSide * 4] = {};
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef context = CGBitmapContextCreate(pixels, kSide, kSide, 8, kSide * 4, space, uint32_t(kCGImageAlphaPremultipliedLast));
  CGContextDrawImage(context, CGRectMake(0, 0, kSide, kSide), image);
  CGContextRelease(context);
  CGColorSpaceRelease(space);
  for (size_t i = 0; i < sizeof(pixels); i += 4) {
    if (pixels[i] > 6 || pixels[i + 1] > 6 || pixels[i + 2] > 6) {
      return false;
    }
  }
  return true;
}

// The view a game is drawn into: the largest one with a Metal layer. The controls are usually other views over it.
UIView* DrawnView(UIView* from) {
  UIView* found = nil;
  CGFloat most = 0;
  NSMutableArray<UIView*>* open = [NSMutableArray arrayWithObject:from];
  while (open.count) {
    UIView* view = open.lastObject;
    [open removeLastObject];
    if (view.hidden || view.alpha < 0.01) {
      continue;
    }
    bool metal = [view.layer isKindOfClass:CAMetalLayer.class];
    for (CALayer* layer in view.layer.sublayers) {  // one of the view's own, not that of a view in it
      metal |= !layer.hidden && [layer isKindOfClass:CAMetalLayer.class] && ![layer.delegate isKindOfClass:UIView.class];
    }
    const CGFloat size = view.bounds.size.width * view.bounds.size.height;
    if (metal && size > most) {
      most = size;
      found = view;
    }
    [open addObjectsFromArray:view.subviews];
  }
  return found;
}

UIImage* PictureOf(UIView* view) {
  if (!view || CGRectIsEmpty(view.bounds)) {
    return nil;
  }
  UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat preferredFormat];
  format.opaque = YES;
  format.scale = view.window.windowScene.screen.scale ?: 2;
  format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
  __block BOOL drawn = NO;
  UIImage* image = [[[UIGraphicsImageRenderer alloc] initWithSize:view.bounds.size format:format] imageWithActions:^(UIGraphicsImageRendererContext*) {
    drawn = [view drawViewHierarchyInRect:view.bounds afterScreenUpdates:NO];
  }];
  return drawn && !IsBlack(image.CGImage) ? image : nil;
}

void Failed(NSString* why) {
  g_shooting = false;
  xenith::ShowNote(why, @"exclamationmark.triangle");
}

// Kept, with a note that shows it. `written` is a file that is already in place.
void Keep(NSData* (^data)(void), fs::path written, NSString* kind, UIImage* shown) {
  const std::string id = g_id, title = g_title;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    fs::path file = written;
    if (file.empty()) {
      file = xenith::NewShot(Gallery(), id, title, Stamp(), kind.UTF8String);
      NSData* bytes = file.empty() ? nil : data();
      if (!bytes.length || ![bytes writeToFile:Str(file.string()) atomically:YES]) {
        file.clear();
      }
    }
    UIImage* small = nil;
    if (!file.empty()) {
      UIImage* whole = shown ?: [UIImage imageWithContentsOfFile:Str(file.string())];
      small = [whole imageByPreparingThumbnailOfSize:CGSizeMake(174, 174 * whole.size.height / MAX(whole.size.width, 1))];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (file.empty()) {
        Failed(@"The screenshot could not be saved. Is there room on the phone?");
        return;
      }
      g_shooting = false;
      [[UIImpactFeedbackGenerator new] impactOccurred];
      xenith::ShowNote(@"Screenshot saved", @"camera.fill", small);
      xenith::GalleryChanged();
      if (xenith::CopiesToPhotos()) {
        xenith::CopyToPhotos(@[ [NSURL fileURLWithPath:Str(file.string())] ], nil);
      }
      Changed();
    });
  });
}

void KeepImage(UIImage* picture) {
  // A small console's picture stays exact; a whole screen of a phone would be 10 MB as PNG.
  const bool large = picture.size.width * picture.scale * picture.size.height * picture.scale > 2'500'000;
  Keep(^{ return large ? UIImageHEICRepresentation(picture) : UIImagePNGRepresentation(picture); }, {}, large ? @"heic" : @"png", picture);
}

// One frame of ReplayKit's, for a game whose picture the other ways do not give. iOS asks the player first.
void FrameFromRecorder() {
  if (g_clip != Clip::None || g_buffer != Buffer::Off || Recorder().recording || !Recorder().available) {
    Failed(@"iOS did not hand out this game’s picture.");
    return;
  }
  static std::atomic<bool> taken;
  taken = false;
  Recorder().microphoneEnabled = NO;
  void (^end)(UIImage*) = ^(UIImage* picture) {
    [Recorder() stopCaptureWithHandler:nil];
    picture ? KeepImage(picture) : Failed(@"iOS did not hand out this game’s picture.");
  };
  const CFTimeInterval began = CACurrentMediaTime();
  [Recorder() startCaptureWithHandler:^(CMSampleBufferRef sample, RPSampleBufferType type, NSError* error) {
    if (type != RPSampleBufferTypeVideo || error || CACurrentMediaTime() - began < 0.3 || taken.exchange(true)) {
      return;
    }
    UIImage* picture = nil;
    if (CVImageBufferRef pixels = CMSampleBufferGetImageBuffer(sample)) {
      CIImage* image = [CIImage imageWithCVPixelBuffer:pixels];
      NSNumber* turned = (__bridge NSNumber*)CMGetAttachment(sample, (__bridge CFStringRef)RPVideoSampleOrientationKey, nullptr);
      if (turned) {
        image = [image imageByApplyingCGOrientation:CGImagePropertyOrientation(turned.unsignedIntValue)];
      }
      CGImageRef drawn = [[CIContext context] createCGImage:image fromRect:image.extent];
      if (drawn) {
        picture = IsBlack(drawn) ? nil : [UIImage imageWithCGImage:drawn];
        CGImageRelease(drawn);
      }
    }
    dispatch_async(dispatch_get_main_queue(), ^{ end(picture); });
  } completionHandler:^(NSError* error) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (error && !taken.exchange(true)) {
        Failed(@"iOS did not hand out this game’s picture.");
        return;
      }
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!taken.exchange(true)) {
          end(nil);
        }
      });
    });
  }];
}

// The screen as it is, from the view the game is drawn into or else the whole window without Xenith's own signs.
void PictureOnScreen() {
  UIWindow* window = xenith::GameWindow();
  Class<XenithEmulatorPart> part = g_part;
  UIView* drawn = xenith::TvPictureView();
  if (!drawn && [part respondsToSelector:@selector(pictureView)]) {
    drawn = [part pictureView];
  }
  drawn = drawn ?: DrawnView(window);
  if (UIImage* picture = PictureOf(drawn)) {
    KeepImage(picture);
    return;
  }
  if (!drawn) {  // not a Metal view: what the window shows is the picture
    xenith::HideOverlay(true);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20), dispatch_get_main_queue(), ^{
      UIImage* picture = PictureOf(window);
      xenith::HideOverlay(false);
      picture ? KeepImage(picture) : FrameFromRecorder();
    });
    return;
  }
  FrameFromRecorder();
}

// ---- Clips ---

// The states of the last seconds, or of the whole clip, for playing on from any moment of it.
void FollowMoments() {
  if ([g_part respondsToSelector:@selector(keepMoments:)]) {
    const bool clip = g_clip == Clip::Starting || g_clip == Clip::Recording || g_clip == Clip::Saving;
    [g_part keepMoments:clip ? double(INFINITY) : g_buffer == Buffer::On ? kSeconds + 8 : 0];
  }
}

// Written as the clip ends, a little more than it can hold: how long it is becomes known only once it is saved.
struct Moments {
  NSString* file = nil;
  double length = 0;
};
Moments WriteMoments(NSURL* clip, CFTimeInterval from) {
  if (![g_part respondsToSelector:@selector(writeMomentsFrom:to:file:done:)]) {
    return {};
  }
  const CFTimeInterval end = CACurrentMediaTime();
  NSString* aside = [clip.path stringByAppendingString:@".moments"];
  [g_part writeMomentsFrom:from to:end file:aside done:^(BOOL worked) { xenith::Log(worked ? "moments of the clip kept" : "the clip has no moments"); }];
  return {aside, end - from};
}

void KeepClip(NSURL* from, NSString* note, Moments moments) {
  const std::string id = g_id, title = g_title;
  const UIBackgroundTaskIdentifier task = HoldApp();
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    const fs::path to = xenith::NewShot(Gallery(), id, title, Stamp(), "mp4");
    NSError* error = nil;
    const bool kept = !to.empty() && [NSFileManager.defaultManager moveItemAtURL:from toURL:[NSURL fileURLWithPath:Str(to.string())] error:&error];
    if (moments.file) {
      for (int i = 0; i < 40 && ![NSFileManager.defaultManager fileExistsAtPath:moments.file]; ++i) {
        usleep(50'000);  // the part may still be writing it
      }
      if (kept) {  // both end at the same time
        const double length = CMTimeGetSeconds([AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:Str(to.string())] options:nil].duration);
        xenith::CutMoments(moments.file.UTF8String, xenith::MomentsOf(to), std::max(0.0, moments.length - length), moments.length);
      }
      [NSFileManager.defaultManager removeItemAtPath:moments.file error:nil];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      xenith::Log(kept ? "clip saved" : std::format("clip not saved: {}", error ? error.localizedDescription.UTF8String : "no folder"));
      xenith::ShowNote(kept ? note : @"The clip could not be saved.", kept ? @"film" : @"exclamationmark.triangle");
      if (kept) {
        xenith::GalleryChanged();
        if (xenith::CopiesToPhotos()) {
          xenith::CopyToPhotos(@[ [NSURL fileURLWithPath:Str(to.string())] ], nil);
        }
      }
      LetAppGo(task);
      Changed();
    });
  });
}

NSURL* Aside() {
  return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"clip-%@.mp4", NSUUID.UUID.UUIDString]]];
}

NSString* Why(NSError* error) {
  if (error.code == RPRecordingErrorUserDeclined) {
    return @"iOS was not allowed to record.";
  }
  if (error.code == RPRecordingErrorInsufficientStorage) {
    return @"There is not enough room on the phone for a clip.";
  }
  return @"iOS could not record now.";
}

void Sign(bool shown) {
  if (shown == (g_sign != nil)) {
    return;
  }
  if (!shown) {
    xenith::RemoveFromOverlay(g_sign);
    g_sign = nil;
    g_time = nil;
    return;
  }
  UIButton* sign = [UIButton buttonWithType:UIButtonTypeCustom primaryAction:[UIAction actionWithHandler:^(UIAction*) { xenith::StopClip(); }]];
  sign.backgroundColor = [UIColor colorWithRed:0.75 green:0.06 blue:0.10 alpha:0.88];
  sign.layer.cornerRadius = 15;
  UIImageView* mark = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"stop.fill" withConfiguration:
      [UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightBold]]];
  mark.tintColor = UIColor.whiteColor;
  mark.contentMode = UIViewContentModeCenter;
  mark.frame = CGRectMake(8, 0, 16, 30);
  g_time = room::Words(14, UIFontWeightBold, UIColor.whiteColor);
  g_time.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightBold];
  g_time.text = @"0:00";
  g_time.frame = CGRectMake(28, 0, 48, 30);
  [sign addSubview:mark];
  [sign addSubview:g_time];
  sign.accessibilityLabel = @"Stop Recording";
  g_sign = sign;
  xenith::AddToOverlay(sign, ^(UIView* view, CGRect bounds, UIEdgeInsets safe) {
    view.frame = CGRectMake(CGRectGetMidX(bounds) - 41, MAX(safe.top, 8) + 2, 82, 30);
  });
}

void StartBuffer();

void StopBuffer(void (^then)(void)) {
  if (g_buffer != Buffer::On) {
    if (then && g_buffer == Buffer::Off) {
      then();
    }
    return;
  }
  g_buffer = Buffer::Stopping;
  [Recorder() stopClipBufferingWithCompletionHandler:^(NSError*) {
    dispatch_async(dispatch_get_main_queue(), ^{
      g_buffer = Buffer::Off;
      if (then) {
        then();
      }
      Changed();
    });
  }];
}

// Kept only while a game is played in front, on the phone.
void StartBuffer() {
  if (!g_playing || g_away || !xenith::KeepsLastSeconds() || g_buffer != Buffer::Off || g_clip != Clip::None || g_buffer_refused ||
      !Recorder().available || Recorder().recording || UIApplication.sharedApplication.applicationState != UIApplicationStateActive ||
      FreeRoom() < kLeast) {
    return;
  }
  g_buffer = Buffer::Starting;
  Recorder().microphoneEnabled = NO;
  [Recorder() startClipBufferingWithCompletionHandler:^(NSError* error) {
    dispatch_async(dispatch_get_main_queue(), ^{
      g_buffer = error ? Buffer::Off : Buffer::On;
      if (error) {
        g_buffer_refused = true;
        xenith::Log(std::format("the last seconds are not kept: {}", error.localizedDescription.UTF8String));
        xenith::ShowNote([Why(error) stringByAppendingString:@" The last 15 seconds are not kept during this game."], @"clock.badge.exclamationmark");
      } else if (!g_playing || g_away || !xenith::KeepsLastSeconds()) {
        StopBuffer(nil);
      }
      Changed();
    });
  }];
}

void BeginClip() {
  Recorder().microphoneEnabled = NO;
  Recorder().cameraEnabled = NO;
  [Recorder() startRecordingWithHandler:^(NSError* error) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (error) {
        g_clip = Clip::None;
        xenith::Log(std::format("clip not started: {} ({})", error.localizedDescription.UTF8String, long(error.code)));
        xenith::ShowNote(Why(error), @"exclamationmark.triangle");
      } else {
        g_clip = Clip::Recording;
        g_since = CACurrentMediaTime();
        Sign(true);
        if (g_stop_soon || !g_playing) {
          xenith::StopClip();
        }
      }
      Changed();
    });
  }];
}

// ---- The controller, the button and the clock ---

bool g_held = false, g_done = false;
CFTimeInterval g_pressed = 0;

void ReadKeys() {
  bool now = false;
  if (xenith::CaptureKeys() && UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
    for (GCController* controller in GCController.controllers) {
      GCExtendedGamepad* pad = controller.extendedGamepad;
      // With Menu as well it is the way out of a game, and in many games of old consoles a restart.
      now |= pad && pad.leftShoulder.pressed && pad.rightShoulder.pressed && pad.buttonOptions.pressed && !pad.buttonMenu.pressed;
    }
  }
  const CFTimeInterval time = CACurrentMediaTime();
  if (now && !g_held) {
    g_pressed = time;
    g_done = false;
  } else if (now && !g_done && time - g_pressed >= 1) {
    g_done = true;
    if (g_clip == Clip::Recording) {
      xenith::StopClip();
    } else if (xenith::LastSecondsReady()) {
      xenith::SaveLastSeconds();
    } else {
      xenith::StartClip();
    }
  } else if (!now && g_held && !g_done) {
    g_done = true;
    if (time - g_pressed < 1) {
      xenith::TakeScreenshot();
    }
  }
  g_held = now;
}

void CloseChoices() {
  xenith::RemoveFromOverlay(g_choices);
  g_choices = nil;
}

UIButton* Small(NSString* title, NSString* symbol, UIAction* action) {
  UIButtonConfiguration* look = [UIButtonConfiguration plainButtonConfiguration];
  look.title = title;
  look.image = [UIImage systemImageNamed:symbol withConfiguration:
      [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]];
  look.imagePadding = 8;
  look.baseForegroundColor = [UIColor colorWithWhite:1 alpha:0.9];
  look.background.backgroundColor = [UIColor colorWithWhite:0.05 alpha:title ? 0.85 : 0.45];
  look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
  return [UIButton buttonWithConfiguration:look primaryAction:action];
}

// Views of our own: a system menu does not open from a view that no view controller has. The rest of the
// screen stays the game's, so they go by themselves after a while.
void OpenChoices() {
  NSMutableArray<UIView*>* buttons = [NSMutableArray array];
  for (NSDictionary* item in [NSClassFromString(@"XenithHost") captureItems]) {
    void (^act)(void) = item[@"act"];
    UIButton* button = Small(item[@"name"], item[@"symbol"], [UIAction actionWithHandler:^(UIAction*) {
      CloseChoices();
      act();
    }]);
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [buttons addObject:button];
  }
  UIStackView* choices = [[UIStackView alloc] initWithArrangedSubviews:buttons];
  choices.axis = UILayoutConstraintAxisVertical;
  choices.alignment = UIStackViewAlignmentLeading;
  choices.spacing = 6;
  g_choices = choices;
  xenith::AddToOverlay(choices, ^(UIView* view, CGRect bounds, UIEdgeInsets safe) {
    const CGSize size = [view systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
    view.frame = CGRectMake(MAX(MIN(safe.left, safe.right), 6) + 46, CGRectGetMidY(bounds) - size.height / 2, size.width, size.height);
  });
  UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, buttons.firstObject);
  __weak UIStackView* shown = choices;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (UIAccessibilityIsVoiceOverRunning() ? 30 : 6) * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    if (shown && shown == g_choices) {
      CloseChoices();
    }
  });
}

void ShowButton() {
  CloseChoices();
  if (!g_playing || !xenith::CaptureButtonShown()) {
    xenith::RemoveFromOverlay(g_button);
    g_button = nil;
    return;
  }
  if (!g_button) {
    g_button = Small(nil, @"camera.fill", [UIAction actionWithHandler:^(UIAction*) { g_choices ? CloseChoices() : OpenChoices(); }]);
    g_button.accessibilityLabel = @"Capture";
    xenith::AddToOverlay(g_button, ^(UIView* view, CGRect bounds, UIEdgeInsets safe) {
      // The left edge at its middle: the corners belong to the games' own menus. Upright on a Duo the controls begin at the
      // middle, so it is above them. The Duo's outer screen keeps room free at one side only, which is not for this.
      const CGFloat width = bounds.size.width, height = bounds.size.height;
      const bool over = height > width && height < width * 1.7;
      view.frame = CGRectMake(MAX(MIN(safe.left, safe.right), 6), CGRectGetMidY(bounds) - (over ? 52 : 22), 44, 44);
    });
  }
}

void Changed() {
  ShowButton();
  FollowMoments();
  if (g_changed) {
    g_changed();
  }
}

void Tick() {
  if (g_clip == Clip::Recording) {
    const int seconds = int(CACurrentMediaTime() - g_since);
    g_time.text = [NSString stringWithFormat:@"%d:%02d", seconds / 60, seconds % 60];
    if (!Recorder().recording && seconds > 2 && !g_testing) {  // iOS ended it, for a call or another app's recording
      g_clip = Clip::None;
      Sign(false);
      xenith::Log("iOS ended the clip");
      xenith::ShowNote(@"iOS ended the clip before it could be saved.", @"exclamationmark.triangle");
      Changed();
    } else if (seconds % 5 == 0 && FreeRoom() < kLeast) {
      xenith::StopClip();
      xenith::ShowNote(@"The phone is almost full, so the clip ends here.", @"internaldrive");
    }
  }
  StartBuffer();
}

void FollowApp() {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
    // A call, the switcher or another app: what iOS would throw away is saved now.
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification*) {
      if (g_clip == Clip::Recording && CACurrentMediaTime() - g_since > 1) {
        xenith::StopClip();
      }
    }];
    [center addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification*) {
      if (g_buffer == Buffer::On) {
        StopBuffer(nil);  // iOS stops it anyway; it begins again in front
      }
    }];
  });
}

bool Kept(NSString* key, bool otherwise) {
  NSNumber* kept = [NSUserDefaults.standardUserDefaults objectForKey:key];
  return kept ? kept.boolValue : otherwise;
}
void Set(NSString* key, bool on) {
  [NSUserDefaults.standardUserDefaults setBool:on forKey:key];
  Changed();
}

}  // namespace

namespace xenith {

bool CaptureKeys() { return Kept(kKeys, true); }
void SetCaptureKeys(bool on) { Set(kKeys, on); }
bool CaptureButtonShown() { return Kept(kButton, false); }
void SetCaptureButtonShown(bool on) { Set(kButton, on); }
bool KeepsLastSeconds() { return Kept(kLast, false); }
void SetKeepsLastSeconds(bool on) {
  g_buffer_refused = false;
  Set(kLast, on);
  if (!on) {
    StopBuffer(nil);
  }
}
// As before the gallery for a player who has already let Xenith add to Photos.
bool CopiesToPhotos() { return Kept(kPhotos, PhotosAllowed()); }
void SetCopiesToPhotos(bool on) { Set(kPhotos, on); }

NSString* CaptureKeysText() {
  GCExtendedGamepad* pad = GCController.current.extendedGamepad;
  NSString* view = pad.buttonOptions.unmappedLocalizedName ?: pad.buttonOptions.localizedName;
  if ([pad isKindOfClass:GCDualShockGamepad.class] || [pad isKindOfClass:GCDualSenseGamepad.class]) {
    return [NSString stringWithFormat:@"L1, R1 and %@", view.length ? view : @"Share"];
  }
  return @"LB, RB and View";
}

void SetCaptureChanged(void (^changed)(void)) { g_changed = [changed copy]; }
Clip ClipNow() { return g_clip; }
bool LastSecondsReady() { return g_buffer == Buffer::On && g_clip == Clip::None; }

void CaptureGameStarts(const Game& game) {
  g_id = game.id;
  g_title = game.title;
  g_part = GamePart(game);
  g_playing = true;
  g_away = g_shooting = g_stop_soon = g_buffer_refused = false;
  FollowMoments();
  g_held = g_done = true;  // what is held now was pressed in the library
  FollowApp();
#if XENITH_PREVIEW
  // The simulator does not record: "--testclip <file>" saves that one as the clip, after as long as it is.
  NSArray<NSString*>* const arguments = NSProcessInfo.processInfo.arguments;
  if (const NSUInteger pick = [arguments indexOfObject:@"--testclip"]; pick != NSNotFound && pick + 1 < arguments.count) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      g_testing = true;
      g_clip = Clip::Recording;
      g_since = CACurrentMediaTime();
      FollowMoments();
      const double length = CMTimeGetSeconds([AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:arguments[pick + 1]] options:nil].duration);
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(length * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSURL* file = Aside();
        [NSFileManager.defaultManager copyItemAtPath:arguments[pick + 1] toPath:file.path error:nil];
        const Moments moments = WriteMoments(file, g_since - 2);
        g_clip = Clip::None;
        KeepClip(file, @"Clip saved", moments);
      });
    });
  }
#endif
  g_tick = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer*) { Tick(); }];
  [NSRunLoop.mainRunLoop addTimer:g_tick forMode:NSRunLoopCommonModes];
  g_link = [CADisplayLink displayLinkWithTarget:NSClassFromString(@"XenithCaptureKeys") selector:@selector(read)];
  g_link.preferredFrameRateRange = CAFrameRateRangeMake(15, 30, 30);
  [g_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  ShowButton();
}

void CaptureGameEnded() {
  g_playing = false;
  [g_tick invalidate];
  [g_link invalidate];
  g_tick = nil;
  g_link = nil;
  ShowButton();
  if (g_clip == Clip::Recording) {
    StopClip();
  } else if (g_clip == Clip::Starting) {
    g_stop_soon = true;
  }
  Sign(false);
  StopBuffer(nil);
}

void CapturePictureMoved(bool away) {
  g_away = away;
  if (away) {
    if (g_clip == Clip::Recording) {
      StopClip();
    }
    StopBuffer(nil);
  }
  Changed();
}

void TakeScreenshot() {
  if (!g_playing || g_shooting) {
    return;
  }
  g_shooting = true;
  // A native game's driver gives the game's own picture, before anything is over it.
  NSString* aside = [NSTemporaryDirectory() stringByAppendingPathComponent:@"screenshot.png"];
  if (SaveDriverPicture(aside, ^(bool written) {
        UIImage* picture = written ? [UIImage imageWithData:[NSData dataWithContentsOfFile:aside]] : nil;
        picture ? KeepImage(picture) : Failed(@"There was no picture to save yet.");
      })) {
    return;
  }
  Class<XenithEmulatorPart> part = g_part;
  if ([part respondsToSelector:@selector(takePicture:)]) {
    __block bool answered = false;
    void (^take)(UIImage*) = ^(UIImage* picture) {
      if (!answered) {
        answered = true;
        picture ? KeepImage(picture) : PictureOnScreen();
      }
    };
    [part takePicture:take];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ take(nil); });
    return;
  }
  PictureOnScreen();
}

bool KeepPicture(UIImage* picture) {
  if (!g_playing || !picture || FreeRoom() < 50'000'000) {
    return false;
  }
  KeepImage(picture);
  return true;
}

void StartClip() {
  if (!g_playing || g_clip != Clip::None) {
    return;
  }
  NSString* why = g_away ? @"The picture is on the TV, and a clip records the phone’s screen."
      : FreeRoom() < kRoom ? @"There is not enough room on the phone for a clip."
      : !Recorder().available ? @"iOS cannot record now. It does not while the screen goes to a TV." : nil;
  if (why) {
    ShowNote(why, @"exclamationmark.triangle");
    return;
  }
  g_clip = Clip::Starting;
  g_stop_soon = false;
  Changed();
  if (g_buffer == Buffer::On) {
    StopBuffer(^{ BeginClip(); });  // iOS does one of the two at a time
  } else if (g_buffer == Buffer::Off) {
    BeginClip();
  } else {
    g_clip = Clip::None;
    ShowNote(@"One moment, then try again.", @"clock");
  }
}

void StopClip() {
  if (g_clip == Clip::Starting) {
    g_stop_soon = true;
    return;
  }
  if (g_clip != Clip::Recording) {
    return;
  }
  g_clip = Clip::Saving;
  Sign(false);
  Changed();
  const UIBackgroundTaskIdentifier task = HoldApp();
  NSURL* file = Aside();
  const Moments moments = WriteMoments(file, g_since - 2);
  [Recorder() stopRecordingWithOutputURL:file completionHandler:^(NSError* error) {
    dispatch_async(dispatch_get_main_queue(), ^{
      g_clip = Clip::None;
      if (error) {
        Log(std::format("clip not saved: {}", error.localizedDescription.UTF8String));
        [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        ShowNote(@"The clip could not be saved.", @"exclamationmark.triangle");
        Changed();
      } else {
        KeepClip(file, @"Clip saved", moments);
      }
      LetAppGo(task);
    });
  }];
}

void SaveLastSeconds() {
  if (!LastSecondsReady()) {
    return;
  }
  NSURL* file = Aside();
  const Moments moments = WriteMoments(file, CACurrentMediaTime() - kSeconds - 3);
  const UIBackgroundTaskIdentifier task = HoldApp();
  [Recorder() exportClipToURL:file duration:kSeconds completionHandler:^(NSError* error) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (error) {
        Log(std::format("the last seconds were not saved: {}", error.localizedDescription.UTF8String));
        ShowNote(@"The last seconds could not be saved.", @"exclamationmark.triangle");
      } else {
        KeepClip(file, @"The last 15 seconds are saved", moments);
      }
      LetAppGo(task);
    });
  }];
}

}  // namespace xenith

@interface XenithCaptureKeys : NSObject
@end
@implementation XenithCaptureKeys
+ (void)read { ReadKeys(); }
@end

@implementation XenithHost (Capture)
+ (NSArray<NSDictionary<NSString*, id>*>*)captureItems {
  NSMutableArray* items = [NSMutableArray array];
  const auto add = ^(NSString* name, NSString* symbol, void (^act)(void)) { [items addObject:@{@"name" : name, @"symbol" : symbol, @"act" : [act copy]}]; };
  if (!g_playing) {
    return items;
  }
  add(@"Take a Screenshot", @"camera", ^{ xenith::TakeScreenshot(); });
  if (g_clip == Clip::Recording) {
    add(@"Stop Recording", @"stop.circle", ^{ xenith::StopClip(); });
  } else if (g_clip == Clip::None && !g_away) {
    add(@"Record a Clip", @"record.circle", ^{ xenith::StartClip(); });
  }
  if (xenith::LastSecondsReady()) {
    add(@"Save the Last 15 Seconds", @"gobackward.15", ^{ xenith::SaveLastSeconds(); });
  }
  return items;
}
+ (BOOL)keepScreenshot:(UIImage*)picture { return xenith::KeepPicture(picture); }
@end
