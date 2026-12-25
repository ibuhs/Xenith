#import "clip_editor.h"

#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CIFilterBuiltins.h>

#include <algorithm>
#include <atomic>
#include <cmath>

#import "dialogs.h"
#import "gallery.h"
#include "gallery_store.h"
#import "game_facts.h"
#import "host.h"
#import "style.h"

using namespace room;
namespace fs = std::filesystem;

namespace {

UIColor* Color() { return Hex(0xB48CFF); }

enum Shape { AsIs, Upright, Square };

// How a clip is drawn. The preview and the saved clip go through the same.
struct Look {
  Shape shape = AsIs;
  bool fill = false;
  bool title = false;
};

CGSize SizeOf(Shape shape, CGSize source) {
  if (shape == Upright) {
    return CGSizeMake(1080, 1920);
  }
  if (shape == Square) {
    return CGSizeMake(1080, 1080);
  }
  return CGSizeMake(std::round(source.width / 2) * 2, std::round(source.height / 2) * 2);  // encoders want even numbers
}

CGRect Placed(CGSize source, CGSize room, bool fill) {
  const CGFloat across = room.width / source.width, down = room.height / source.height;
  const CGFloat scale = fill ? std::max(across, down) : std::min(across, down);
  const CGSize size = CGSizeMake(source.width * scale, source.height * scale);
  return CGRectMake((room.width - size.width) / 2, (room.height - size.height) / 2, size.width, size.height);
}

// The title over the whole picture. In an upright clip it is above the game's picture, but below what other apps put at the top.
CIImage* TitlePicture(NSString* title, NSString* console, CGSize size, CGRect picture, Shape shape) {
  UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat new];
  format.scale = 1;
  format.opaque = NO;
  const CGFloat unit = std::min(size.width, size.height) / 1080, side = 64 * unit;
  UIImage* drawn = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext*) {
    NSShadow* shadow = [NSShadow new];
    shadow.shadowColor = [UIColor colorWithWhite:0 alpha:0.75];
    shadow.shadowBlurRadius = 14 * unit;
    shadow.shadowOffset = CGSizeMake(0, 3 * unit);
    NSMutableParagraphStyle* lines = [NSMutableParagraphStyle new];
    lines.alignment = shape == AsIs ? NSTextAlignmentLeft : NSTextAlignmentCenter;
    const CGFloat wide = size.width - side * 2;
    CGFloat letters = (shape == AsIs ? 54 : 76) * unit;
    NSAttributedString* name = nil;
    CGRect box;
    do {  // two lines at most
      UIFont* font = [UIFont systemFontOfSize:letters weight:UIFontWeightHeavy width:UIFontWidthExpanded];
      name = [[NSAttributedString alloc] initWithString:title attributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : UIColor.whiteColor,
                                                                          NSShadowAttributeName : shadow, NSParagraphStyleAttributeName : lines}];
      box = [name boundingRectWithSize:CGSizeMake(wide, 1e4) options:NSStringDrawingUsesLineFragmentOrigin context:nil];
      if (box.size.height <= font.lineHeight * 2.1) {
        break;
      }
      letters *= 0.9;
    } while (letters > 20 * unit);
    NSAttributedString* line = [[NSAttributedString alloc] initWithString:console ?: @""
        attributes:@{NSFontAttributeName : [UIFont systemFontOfSize:34 * unit weight:UIFontWeightSemibold],
                     NSForegroundColorAttributeName : [UIColor colorWithWhite:1 alpha:0.8], NSShadowAttributeName : shadow, NSParagraphStyleAttributeName : lines}];
    const CGFloat high = std::ceil(box.size.height), below = line.length ? 50 * unit : 0;
    CGFloat y = size.height - side - high - below;
    if (shape != AsIs) {
      const CGFloat top = shape == Upright ? 190 * unit : side;  // other apps have their own signs above
      const CGFloat room = CGRectGetMinY(picture) - 36 * unit;
      y = std::max(top, room - high - below);
    }
    [name drawWithRect:CGRectMake(side, y, wide, high) options:NSStringDrawingUsesLineFragmentOrigin context:nil];
    [line drawInRect:CGRectMake(side, y + high + 6 * unit, wide, 48 * unit)];
  }];
  return [CIImage imageWithCGImage:drawn.CGImage];
}

void Compose(AVAsset* asset, CGSize source, Look look, NSString* title, NSString* console, void (^done)(AVVideoComposition*)) {
  const CGSize size = SizeOf(look.shape, source);
  const CGRect place = Placed(source, size, look.shape == AsIs || look.fill);
  CIImage* words = look.title ? TitlePicture(title, console, size, place, look.shape) : nil;
  const CGRect all = CGRectMake(0, 0, size.width, size.height);
  const bool behind = !CGRectContainsRect(CGRectInset(place, -1, -1), all);
  [AVMutableVideoComposition videoCompositionWithAsset:asset applyingCIFiltersWithHandler:^(AVAsynchronousCIImageFilteringRequest* request) {
    CIImage* picture = request.sourceImage;
    const CGRect extent = picture.extent;
    const auto put = [&](CIImage* image, CGRect in) {
      const CGFloat x = in.size.width / extent.size.width, y = in.size.height / extent.size.height;
      return [[image imageByApplyingTransform:CGAffineTransformMakeTranslation(-extent.origin.x, -extent.origin.y)]
          imageByApplyingTransform:CGAffineTransformConcat(CGAffineTransformMakeScale(x, y), CGAffineTransformMakeTranslation(in.origin.x, in.origin.y))];
    };
    CIImage* made = put(picture, place);
    if (behind) {  // the picture itself, large, soft and dark; blurred small, which is faster and looks the same
      constexpr CGFloat kSmall = 0.125;
      CIImage* soft = put(picture, Placed(extent.size, CGSizeMake(size.width * kSmall, size.height * kSmall), true));
      soft = [[[soft imageByClampingToExtent] imageByApplyingGaussianBlurWithSigma:7] imageByApplyingFilter:@"CIColorMatrix"
          withInputParameters:@{@"inputRVector" : [CIVector vectorWithX:0.45 Y:0 Z:0 W:0], @"inputGVector" : [CIVector vectorWithX:0 Y:0.45 Z:0 W:0],
                                @"inputBVector" : [CIVector vectorWithX:0 Y:0 Z:0.45 W:0]}];
      soft = [soft imageByApplyingTransform:CGAffineTransformMakeScale(1 / kSmall, 1 / kSmall)];
      made = [made imageByCompositingOverImage:soft];
    }
    if (words) {
      made = [words imageByCompositingOverImage:made];
    }
    [request finishWithImage:[made imageByCroppingToRect:all] context:nil];
  } completionHandler:^(AVMutableVideoComposition* composition, NSError*) {
    composition.renderSize = size;
    composition.renderScale = 1;
    dispatch_async(dispatch_get_main_queue(), ^{ done(composition); });
  }];
}

NSString* Clock(double seconds) {
  const int tenths = int(std::round(std::max(0.0, seconds) * 10));
  return [NSString stringWithFormat:@"%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10];
}

}  // namespace

// ---- The strip: pictures of the clip, two handles and where it plays ---

@interface ClipStrip : UIControl
@property(nonatomic) double length, start, end, now;
@property(nonatomic, readonly) int held;  // 1: the start, 2: the end, 3: where it plays
- (void)show:(UIImage*)picture at:(NSInteger)at;
@end

@implementation ClipStrip {
  UIView *_band, *_before, *_after, *_frame, *_needle;
  NSMutableArray<UIImageView*>* _pictures;
}
static const CGFloat kHandle = 18;
static const NSInteger kPictures = 10;

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  _band = [UIView new];
  _band.clipsToBounds = YES;
  _band.layer.cornerRadius = 10;
  _band.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
  _pictures = [NSMutableArray array];
  for (NSInteger i = 0; i < kPictures; ++i) {
    UIImageView* one = [UIImageView new];
    one.contentMode = UIViewContentModeScaleAspectFill;
    one.clipsToBounds = YES;
    [_band addSubview:one];
    [_pictures addObject:one];
  }
  _before = [UIView new];
  _after = [UIView new];
  _before.backgroundColor = _after.backgroundColor = [UIColor colorWithWhite:0 alpha:0.66];
  [_band addSubview:_before];
  [_band addSubview:_after];
  _frame = [UIView new];
  _frame.layer.borderWidth = 3;
  _frame.layer.cornerRadius = 10;
  _frame.layer.borderColor = Color().CGColor;
  for (int i = 0; i < 2; ++i) {
    UIView* handle = [UIView new];
    handle.tag = i + 1;
    handle.backgroundColor = Color();
    handle.layer.cornerRadius = 10;
    handle.layer.maskedCorners = i ? kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner : kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner;
    UIView* grip = [[UIView alloc] initWithFrame:CGRectMake(kHandle / 2 - 1.5, 19, 3, 20)];
    grip.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    grip.layer.cornerRadius = 1.5;
    [handle addSubview:grip];
    [_frame addSubview:handle];
  }
  _needle = [UIView new];
  _needle.backgroundColor = UIColor.whiteColor;
  _needle.layer.cornerRadius = 2;
  Glow(_needle.layer, UIColor.blackColor, 4, 0.7f);
  for (UIView* view in @[ _band, _frame, _needle ]) {
    view.userInteractionEnabled = NO;
    [self addSubview:view];
  }
  self.isAccessibilityElement = YES;
  self.accessibilityLabel = @"Part of the clip";
  return self;
}
- (void)show:(UIImage*)picture at:(NSInteger)at { _pictures[NSUInteger(at)].image = picture; }
- (CGFloat)room { return self.bounds.size.width - kHandle * 2; }
- (CGFloat)xOf:(double)time { return kHandle + (_length > 0 ? CGFloat(time / _length) * [self room] : 0); }
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat h = self.bounds.size.height, each = [self room] / CGFloat(kPictures);
  _band.frame = CGRectMake(kHandle, 0, [self room], h);
  for (NSInteger i = 0; i < kPictures; ++i) {
    _pictures[NSUInteger(i)].frame = CGRectMake(CGFloat(i) * each, 0, each + 1, h);
  }
  const CGFloat from = [self xOf:_start], to = [self xOf:_end];
  _before.frame = CGRectMake(0, 0, from - kHandle, h);
  _after.frame = CGRectMake(to - kHandle, 0, self.bounds.size.width, h);
  _frame.frame = CGRectMake(from - kHandle, 0, to - from + kHandle * 2, h);
  _frame.subviews[0].frame = CGRectMake(0, 0, kHandle, h);
  _frame.subviews[1].frame = CGRectMake(_frame.bounds.size.width - kHandle, 0, kHandle, h);
  _needle.frame = CGRectMake([self xOf:_now] - 2, -4, 4, h + 8);
  self.accessibilityValue = [NSString stringWithFormat:@"%@ to %@", Clock(_start), Clock(_end)];
}
- (void)setNow:(double)now {
  _now = now;
  [self setNeedsLayout];
}
- (BOOL)beginTrackingWithTouch:(UITouch*)touch withEvent:(UIEvent*)event {
  const CGFloat x = [touch locationInView:self].x, from = [self xOf:_start] - kHandle / 2, to = [self xOf:_end] + kHandle / 2;
  const CGFloat first = std::abs(x - from), last = std::abs(x - to);
  _held = std::min(first, last) < 30 ? first < last || (first == last && x < from) ? 1 : 2 : 3;
  return [self continueTrackingWithTouch:touch withEvent:event];
}
- (BOOL)continueTrackingWithTouch:(UITouch*)touch withEvent:(UIEvent*)event {
  const double time = std::clamp(double(([touch locationInView:self].x - kHandle) / [self room]) * _length, 0.0, _length);
  constexpr double kLeast = 1;
  if (_held == 1) {
    _now = _start = std::clamp(time, 0.0, std::max(0.0, _end - kLeast));
  } else if (_held == 2) {
    _now = _end = std::clamp(time, std::min(_length, _start + kLeast), _length);
  } else {
    _now = std::clamp(time, _start, _end);
  }
  [self setNeedsLayout];
  [self sendActionsForControlEvents:UIControlEventValueChanged];
  return YES;
}
- (void)endTrackingWithTouch:(UITouch*)touch withEvent:(UIEvent*)event {
  _held = 0;
  [self sendActionsForControlEvents:UIControlEventEditingDidEnd];
}
- (void)cancelTrackingWithEvent:(UIEvent*)event { [self endTrackingWithTouch:nil withEvent:event]; }
@end

// ---- The page ---

@interface ClipScreen : UIView
@property(nonatomic, readonly) AVPlayerLayer* player;
@end
@implementation ClipScreen
+ (Class)layerClass { return AVPlayerLayer.class; }
- (AVPlayerLayer*)player { return (AVPlayerLayer*)self.layer; }
@end

@implementation ClipEditor {
  fs::path _file;
  std::string _id, _title;
  NSString* _console;
  AVURLAsset* _asset;
  AVAssetImageGenerator* _generator;
  CGSize _source;
  Look _look;
  ClipScreen* _screen;
  AVPlayer* _player;
  ClipStrip* _strip;
  UILabel* _times;
  UIButton* _play;
  id _watch;
  int _composing;
  AVAssetExportSession* _saving;
  NSTimer* _tick;
  UIProgressView* _bar;
  CFTimeInterval _sought;
  BOOL _composedForTest;
}

- (instancetype)initWithClip:(const fs::path&)file game:(const std::string&)id title:(const std::string&)title {
  self = [super initWithTitle:@"Edit Clip" color:Color()];
  _file = file;
  _id = id;
  _title = title;
  if (const xenith::Game* game = xenith::LibraryGame(id)) {
    _console = ConsoleTitle(game->console);
  }
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  _asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:Str(_file.string())] options:nil];
  AVAssetTrack* track = [_asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
  const CGRect turned = CGRectApplyAffineTransform(CGRectMake(0, 0, track.naturalSize.width, track.naturalSize.height), track.preferredTransform);
  _source = CGSizeMake(std::max<CGFloat>(2, std::abs(turned.size.width)), std::max<CGFloat>(2, std::abs(turned.size.height)));
  const double length = std::max(0.0, CMTimeGetSeconds(_asset.duration));
  _screen = [ClipScreen new];
  _screen.player.videoGravity = AVLayerVideoGravityResizeAspect;
  _screen.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
  _screen.layer.cornerRadius = 18;
  _screen.clipsToBounds = YES;
  AVPlayerItem* item = [AVPlayerItem playerItemWithAsset:_asset];
  _player = [AVPlayer playerWithPlayerItem:item];
  _player.actionAtItemEnd = AVPlayerActionAtItemEndPause;
  _screen.player.player = _player;
  _strip = [[ClipStrip alloc] initWithFrame:CGRectZero];
  _strip.length = _strip.end = length;
  [_strip addTarget:self action:@selector(moved) forControlEvents:UIControlEventValueChanged];
  [_strip addTarget:self action:@selector(settled) forControlEvents:UIControlEventEditingDidEnd];
  __weak ClipEditor* weakSelf = self;
  _watch = [_player addPeriodicTimeObserverForInterval:CMTimeMake(1, 20) queue:dispatch_get_main_queue() usingBlock:^(CMTime time) {
    [weakSelf playedTo:CMTimeGetSeconds(time)];
  }];
  ClipStrip* strip = _strip;
  NSMutableArray<NSValue*>* times = [NSMutableArray array];
  for (NSInteger i = 0; i < kPictures; ++i) {
    [times addObject:[NSValue valueWithCMTime:CMTimeMakeWithSeconds(length * (double(i) + 0.5) / double(kPictures), 600)]];
  }
  _generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:_asset];
  _generator.appliesPreferredTrackTransform = YES;
  _generator.maximumSize = CGSizeMake(260, 260);
  [_generator generateCGImagesAsynchronouslyForTimes:times completionHandler:^(CMTime asked, CGImageRef frame, CMTime, AVAssetImageGeneratorResult, NSError*) {
    UIImage* picture = frame ? [UIImage imageWithCGImage:frame] : nil;
    const NSInteger at = NSInteger([times indexOfObject:[NSValue valueWithCMTime:asked]]);
    if (picture && at < kPictures) {
      dispatch_async(dispatch_get_main_queue(), ^{ [strip show:picture at:at]; });
    }
  }];
  [self compose];
}

- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated];
  [_player pause];
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (self.isBeingDismissed && _watch) {
    [_player removeTimeObserver:_watch];
    _watch = nil;
  }
}
- (void)back {
  if (_saving) {
    [_saving cancelExport];
    return;
  }
  [super back];
}

- (void)compose {
  const int turn = ++_composing;
  __weak ClipEditor* weakSelf = self;
  Compose(_asset, _source, _look, Str(_title), _console, ^(AVVideoComposition* composition) {
    ClipEditor* page = weakSelf;
    if (page && page->_composing == turn) {
      page->_player.currentItem.videoComposition = composition;
    }
  });
}

- (void)playedTo:(double)time {
  if (_strip.held) {
    return;
  }
  if (_player.rate > 0 && time >= _strip.end - 0.03) {  // again from the start
    [_player pause];
    [self seek:_strip.start exactly:YES];
    _strip.now = _strip.start;
  } else if (CACurrentMediaTime() - _sought > 0.15) {
    _strip.now = std::clamp(time, _strip.start, _strip.end);
  }
  [self words];
}

- (void)words {
  _times.text = [NSString stringWithFormat:@"%@ to %@, %@ long", Clock(_strip.start), Clock(_strip.end), Clock(_strip.end - _strip.start)];
  UIImage* sign = [UIImage systemImageNamed:_player.rate > 0 ? @"pause.fill" : @"play.fill"];
  if (![_play.configuration.image isEqual:sign]) {
    UIButtonConfiguration* look = _play.configuration;
    look.image = sign;
    _play.configuration = look;
    _play.accessibilityLabel = _player.rate > 0 ? @"Pause" : @"Play";
  }
}

- (void)seek:(double)time exactly:(BOOL)exactly {
  _sought = CACurrentMediaTime();
  const CMTime slack = exactly ? kCMTimeZero : CMTimeMake(1, 10);
  [_player seekToTime:CMTimeMakeWithSeconds(time, 600) toleranceBefore:slack toleranceAfter:slack];
}
- (void)moved {
  [_player pause];
  [self seek:_strip.now exactly:NO];
  [self words];
}
- (void)settled { [self seek:_strip.held == 2 ? _strip.end - 0.05 : _strip.now exactly:YES]; }

- (void)toggle {
  if (_player.rate > 0) {
    [_player pause];
  } else {
    if (_strip.now >= _strip.end - 0.1 || _strip.now < _strip.start) {
      [self seek:_strip.start exactly:YES];
    }
    [_player play];
  }
  [self words];
}

// With a controller, or for a cut just where the picture is.
- (void)cutHere:(BOOL)end {
  if (end) {
    _strip.end = std::clamp(_strip.now, std::min(_strip.length, _strip.start + 1), _strip.length);
  } else {
    _strip.start = std::clamp(_strip.now, 0.0, std::max(0.0, _strip.end - 1));
  }
  [_strip setNeedsLayout];
  [self words];
}

- (void)change:(void (^)(Look& look))change {
  change(_look);
  [self compose];
  [self rebuild];
}

- (void)build {
  __weak ClipEditor* weakSelf = self;
  const CGSize size = SizeOf(_look.shape, _source);
  const CGFloat most = self.view.bounds.size.height * (self.view.bounds.size.height > self.view.bounds.size.width ? 0.46 : 0.62);
  const CGFloat high = std::round(MIN(most, self.wide * size.height / size.width)), wide = std::round(high * size.width / size.height);
  UIView* place = [UIView new];
  [self put:place height:high gap:14];
  _screen.frame = CGRectMake((self.wide - wide) / 2, 0, wide, high);
  [place addSubview:_screen];
  if (_saving) {
    [self heading:@"Saving…"];
    _bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _bar.progressTintColor = Color();
    [self put:_bar height:6 gap:18];
    [self buttons:@[ style::Button(@"Cancel", nil, false, ^{ [weakSelf back]; }) ]];
    return;
  }
  [self put:_strip height:58 gap:10];
  _times = Words(14, UIFontWeightSemibold, style::Quiet());
  _times.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightSemibold];
  _times.textAlignment = NSTextAlignmentCenter;
  [self put:_times height:20 gap:12];
  _play = style::Button(nil, @"play.fill", false, ^{ [weakSelf toggle]; });
  [self buttons:@[ _play, style::Button(@"Start", @"arrow.right.to.line", false, ^{ [weakSelf cutHere:NO]; }),
                   style::Button(@"End", @"arrow.left.to.line", false, ^{ [weakSelf cutHere:YES]; }) ]];
  [self words];
  [self heading:@"Shape"];
  [self choices:@[ @"As Recorded", @"Upright", @"Square" ] symbols:@[ @"film", @"rectangle.portrait", @"square" ] chosen:_look.shape
         action:^(NSInteger index) { [weakSelf change:^(Look& look) { look.shape = Shape(index); }]; }];
  if (_look.shape == Upright) {
    [self text:@"9:16, as TikTok, Reels and Shorts show clips."];
  }
  if (_look.shape != AsIs) {
    [self choices:@[ @"Whole Picture", @"Fill" ] symbols:@[ @"rectangle.center.inset.filled", @"arrow.up.left.and.arrow.down.right" ] chosen:_look.fill
           action:^(NSInteger index) { [weakSelf change:^(Look& look) { look.fill = index == 1; }]; }];
  }
  [self heading:@"Title of the Game"];
  [self choices:@[ @"Without", @"With" ] symbols:@[ @"textformat.alt", @"textformat" ] chosen:_look.title
         action:^(NSInteger index) { [weakSelf change:^(Look& look) { look.title = index == 1; }]; }];
  [self buttons:@[ style::Button(@"Save as a New Clip", @"checkmark", true, ^{ [weakSelf save]; }) ]];
  [self text:@"The clip you began with stays as it is."];
}

- (void)save {
  [_player pause];
  const Look look = _look;
  const double start = _strip.start, end = _strip.end;
  _saving = [[AVAssetExportSession alloc] initWithAsset:_asset presetName:AVAssetExportPresetHighestQuality];
  if (!_saving) {
    ShowText(self, @"Not Saved", @"iOS cannot make a clip from this file.");
    return;
  }
  AVAssetExportSession* session = _saving;
  UIApplication.sharedApplication.idleTimerDisabled = YES;
  [self rebuild];
  __weak ClipEditor* weakSelf = self;
  _tick = [NSTimer scheduledTimerWithTimeInterval:0.15 repeats:YES block:^(NSTimer*) {
    if (ClipEditor* page = weakSelf) {
      [page->_bar setProgress:session.progress animated:YES];
    }
  }];
  NSURL* aside = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".mp4"]]];
  const fs::path from = _file;
  const std::string id = _id, title = _title;
  Compose(_asset, _source, look, Str(_title), _console, ^(AVVideoComposition* composition) {
    session.videoComposition = composition;
    session.timeRange = CMTimeRangeFromTimeToTime(CMTimeMakeWithSeconds(start, 600), CMTimeMakeWithSeconds(end, 600));
    session.outputURL = aside;
    session.outputFileType = AVFileTypeMPEG4;
    session.shouldOptimizeForNetworkUse = YES;
    [session exportAsynchronouslyWithCompletionHandler:^{
      fs::path to;
      NSString* problem = nil;
      if (session.status == AVAssetExportSessionStatusCompleted) {
        NSDateFormatter* format = [NSDateFormatter new];
        format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        format.dateFormat = @"yyyy-MM-dd HH.mm.ss";
        to = xenith::NewShot(xenith::GalleryFolder().fileSystemRepresentation, id, title, [format stringFromDate:NSDate.date].UTF8String, "mp4");
        NSError* error = nil;
        if (to.empty() || ![NSFileManager.defaultManager moveItemAtURL:aside toURL:[NSURL fileURLWithPath:Str(to.string())] error:&error]) {
          problem = error.localizedDescription ?: @"There is no room for it.";
        } else {
          xenith::CutMoments(xenith::MomentsOf(from), xenith::MomentsOf(to), start, end);
        }
      } else if (session.status != AVAssetExportSessionStatusCancelled) {
        problem = session.error.localizedDescription ?: @"iOS could not make the clip.";
      }
      const bool made = !to.empty() && !problem;
      [NSFileManager.defaultManager removeItemAtURL:aside error:nil];
      dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf saved:made ? Str(to.string()) : nil problem:problem]; });
    }];
  });
}

- (void)saved:(NSString*)file problem:(NSString*)problem {
  UIApplication.sharedApplication.idleTimerDisabled = NO;
  [_tick invalidate];
  _tick = nil;
  _saving = nil;
  [self rebuild];
  xenith::Log(std::string("edited clip: ") + (file ? "saved" : problem ? problem.UTF8String : "cancelled"));
  if (problem) {
    ShowText(self, @"Not Saved", problem);
    return;
  }
  if (!file) {
    return;
  }
  xenith::GalleryChanged();
  __weak ClipEditor* weakSelf = self;
  Ask(self, @"Clip Saved", @"It is in the gallery, beside the one it was made from.", @"Share", @"Done", false, ^{
    if (weakSelf) {
      ShareFiles(weakSelf, @[ [NSURL fileURLWithPath:file] ]);
    }
  });
}

#if XENITH_PREVIEW
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  NSArray<NSString*>* const arguments = NSProcessInfo.processInfo.arguments;
  if (const NSUInteger pick = [arguments indexOfObject:@"--try"]; pick != NSNotFound && pick + 1 < arguments.count && !_composedForTest) {
    _composedForTest = YES;
    [self tryOut:[arguments[pick + 1] componentsSeparatedByString:@","]];
  }
}
// For pictures and tests: "upright", "square", "fill", "title", "cut" and "save".
- (void)tryOut:(NSArray<NSString*>*)words {
  [self change:^(Look& look) {
    look.shape = [words containsObject:@"upright"] ? Upright : [words containsObject:@"square"] ? Square : AsIs;
    look.fill = [words containsObject:@"fill"];
    look.title = [words containsObject:@"title"];
  }];
  if ([words containsObject:@"cut"]) {
    _strip.start = _strip.length * 0.25;
    _strip.end = _strip.length * 0.75;
    [self seek:_strip.start exactly:YES];
    [self rebuild];
  }
  if ([words containsObject:@"save"]) {
    [self save];
  }
}
#endif
@end
