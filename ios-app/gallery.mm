#import "gallery.h"

#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <CommonCrypto/CommonDigest.h>
#import <ImageIO/ImageIO.h>
#import <Photos/Photos.h>

#include <algorithm>
#include <vector>

#import "capture.h"
#import "controller_input.h"
#import "clip_editor.h"
#import "dialogs.h"
#import "emulators.h"
#import "game_facts.h"
#import "host.h"
#include "gallery_store.h"
#import "style.h"
#import "switch_games.h"

using namespace room;
using xenith::Game;
using xenith::GameShots;
using xenith::Shot;

namespace {

UIColor* Color() { return Hex(0xB48CFF); }

std::vector<GameShots> g_all;
bool g_read = false;
int g_reading = 0;

NSString* CountText(size_t pictures, size_t clips) {
  NSMutableArray* parts = [NSMutableArray array];
  if (pictures) {
    [parts addObject:[NSString stringWithFormat:@"%@ screenshot%s", Number(NSInteger(pictures)), pictures == 1 ? "" : "s"]];
  }
  if (clips) {
    [parts addObject:[NSString stringWithFormat:@"%@ clip%s", Number(NSInteger(clips)), clips == 1 ? "" : "s"]];
  }
  return [parts componentsJoinedByString:@", "];
}
NSString* CountText(const std::vector<Shot>& shots) {
  const size_t clips = size_t(std::ranges::count(shots, true, &Shot::clip));
  return CountText(shots.size() - clips, clips);
}

NSString* When(double when) {
  static NSDateFormatter* const format = [] {
    NSDateFormatter* made = [NSDateFormatter new];
    made.dateStyle = NSDateFormatterMediumStyle;
    made.timeStyle = NSDateFormatterShortStyle;
    made.doesRelativeDateFormatting = YES;
    return made;
  }();
  return [format stringFromDate:[NSDate dateWithTimeIntervalSince1970:when]];
}

NSURL* Link(const Shot& shot) { return [NSURL fileURLWithPath:Str(shot.file.string())]; }

// ---- Small pictures: made aside, kept in the caches folder and for a while in memory ---

NSOperationQueue* Makers() {
  static NSOperationQueue* const queue = [] {
    NSOperationQueue* made = [NSOperationQueue new];
    made.maxConcurrentOperationCount = 3;
    made.qualityOfService = NSQualityOfServiceUserInitiated;
    return made;
  }();
  return queue;
}
NSCache<NSString*, UIImage*>* Small() {
  static NSCache* const cache = [] {
    NSCache* made = [NSCache new];
    made.totalCostLimit = 48 << 20;
    return made;
  }();
  return cache;
}

NSString* KeyOf(const Shot& shot) { return [NSString stringWithFormat:@"%s %llu %.3f", shot.file.c_str(), shot.size, shot.when]; }

NSString* KeptAt(NSString* key) {
  static NSString* const folder = [] {
    NSString* caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    NSString* made = [caches stringByAppendingPathComponent:@"Gallery"];
    [NSFileManager.defaultManager createDirectoryAtPath:made withIntermediateDirectories:YES attributes:nil error:nil];
    return made;
  }();
  unsigned char sum[CC_SHA256_DIGEST_LENGTH];
  NSData* bytes = [key dataUsingEncoding:NSUTF8StringEncoding];
  CC_SHA256(bytes.bytes, CC_LONG(bytes.length), sum);
  NSMutableString* name = [NSMutableString string];
  for (int i = 0; i < 12; ++i) {
    [name appendFormat:@"%02x", sum[i]];
  }
  return [[folder stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"jpg"];
}

UIImage* Reduced(NSURL* file, bool clip, CGFloat side) {
  CGImageRef made = nullptr;
  if (clip) {
    AVAssetImageGenerator* generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset assetWithURL:file]];
    generator.appliesPreferredTrackTransform = YES;
    generator.maximumSize = CGSizeMake(side, side);
    __block CGImageRef frame = nullptr;
    const dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    [generator generateCGImageAsynchronouslyForTime:CMTimeMake(1, 2) completionHandler:^(CGImageRef image, CMTime, NSError*) {
      frame = CGImageRetain(image);
      dispatch_semaphore_signal(ready);
    }];
    if (dispatch_semaphore_wait(ready, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)) == 0) {
      made = frame;
    }
  } else if (CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)file, nullptr)) {
    made = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)@{
      (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES, (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
      (id)kCGImageSourceShouldCacheImmediately : @YES, (id)kCGImageSourceThumbnailMaxPixelSize : @(side)});
    CFRelease(source);
  }
  UIImage* image = made ? [UIImage imageWithCGImage:made] : nil;
  CGImageRelease(made);
  return image;
}

// Gives the small picture at once when it is in memory, else later on the main thread. The operation can be cancelled.
NSOperation* SmallPicture(const Shot& shot, void (^shown)(UIImage*)) {
  NSString* key = KeyOf(shot);
  if (UIImage* kept = [Small() objectForKey:key]) {
    shown(kept);
    return nil;
  }
  NSURL* file = Link(shot);
  const bool clip = shot.clip;
  NSBlockOperation* work = [NSBlockOperation new];
  __weak NSBlockOperation* weakWork = work;
  [work addExecutionBlock:^{
    if (weakWork.cancelled) {
      return;
    }
    NSString* aside = KeptAt(key);
    UIImage* image = [[UIImage imageWithContentsOfFile:aside] imageByPreparingForDisplay];
    if (!image && (image = Reduced(file, clip, 480))) {
      [UIImageJPEGRepresentation(image, 0.82) writeToFile:aside atomically:YES];
    }
    if (image) {
      [Small() setObject:image forKey:key cost:NSUInteger(image.size.width * image.scale * image.size.height * image.scale * 4)];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!weakWork.cancelled) {
        shown(image);
      }
    });
  }];
  [Makers() addOperation:work];
  return work;
}

const GameShots* ShotsOf(const std::string& id) {
  const auto found = std::ranges::find(g_all, id, &GameShots::id);
  return found == g_all.end() ? nullptr : &*found;
}

UIImage* Badge(NSString* symbol, CGFloat size) {
  return [UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightBold]];
}

UIButton* Tool(NSString* symbol, NSString* label, void (^act)(void)) {
  UIButtonConfiguration* look = [UIButtonConfiguration plainButtonConfiguration];
  look.image = Badge(symbol, 15);
  look.baseForegroundColor = UIColor.whiteColor;
  look.background.visualEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
  look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
  look.contentInsets = NSDirectionalEdgeInsetsZero;
  UIButton* button = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction*) { act(); }]];
  button.accessibilityLabel = label;
  return button;
}

}  // namespace

namespace xenith {

NSNotificationName const GalleryRead = @"XenithGalleryRead";

void GalleryChanged() {
  // The games' names are read here; the files on another thread.
  struct Source {
    std::filesystem::path folder;
    std::string name;
    std::vector<std::array<std::string, 3>> games;  // the console's ID, the game's id and title
  };
  std::vector<Source> sources;
  for (const Emulator& emulator : Emulators()) {
    Source source{EmulatorFolder(emulator), emulator.name.UTF8String, {}};
    for (const Game* game : EmulatedGames()) {
      if (game->emulator == emulator.console && !game->title_id.empty()) {
        source.games.push_back({game->title_id, game->id, game->title});
      }
    }
    sources.push_back(std::move(source));
  }
  const int turn = ++g_reading;
  const std::filesystem::path folder = DocumentsFolder() / "Gallery";
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    __block std::vector<GameShots> all = ReadGallery(folder);
    for (const Source& source : sources) {
      std::vector<Shot> left = PicturesOfEmulator(source.folder);
      for (const auto& [console_id, id, title] : source.games) {
        // "ULUS12345_00001.jpg", or a folder with the game's ID.
        const auto mine = [&console_id](const Shot& shot) {
          return shot.file.filename().string().starts_with(console_id) || shot.file.parent_path().filename() == console_id;
        };
        std::vector<Shot> found;
        std::ranges::copy_if(left, std::back_inserter(found), mine);
        std::erase_if(left, mine);
        AddShots(all, id, title, std::move(found));
      }
      AddShots(all, "other:" + source.name, source.name + ": Other Pictures", std::move(left));
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (turn == g_reading) {
        g_all = std::move(all);
        g_read = true;
        [NSNotificationCenter.defaultCenter postNotificationName:GalleryRead object:nil];
      }
    });
  });
}

size_t GalleryCount(const std::string& id) {
  if (!g_read && !g_reading) {
    GalleryChanged();
  }
  const GameShots* game = ShotsOf(id);
  return game ? game->shots.size() : 0;
}

NSURL* GalleryFolder() { return [NSURL fileURLWithPath:Str((DocumentsFolder() / "Gallery").string()) isDirectory:YES]; }

bool CutMoments(const std::filesystem::path& from, const std::filesystem::path& to, double start, double end) {
  NSData* data = [NSData dataWithContentsOfFile:Str(from.string()) options:NSDataReadingMappedIfSafe error:nil];
  NSDictionary* all = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil] : nil;
  if (![all isKindOfClass:NSDictionary.class] || ![all[@"states"] isKindOfClass:NSArray.class]) {
    return false;
  }
  NSMutableArray* states = [NSMutableArray array];
  NSDictionary* before = nil;  // the one the part begins with
  for (NSDictionary* one in all[@"states"]) {
    const double at = [one[@"at"] doubleValue];
    if (at <= start) {
      before = one;
    } else if (at < end) {
      [states addObject:@{@"at" : @(at - start), @"state" : one[@"state"]}];
    }
  }
  if (before) {
    [states insertObject:@{@"at" : @0, @"state" : before[@"state"]} atIndex:0];
  }
  if (!states.count) {
    return false;
  }
  NSMutableDictionary* cut = [all mutableCopy];
  cut[@"states"] = states;
  return [[NSPropertyListSerialization dataWithPropertyList:cut format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil] writeToFile:Str(to.string()) atomically:YES];
}

bool PhotosAllowed() { return [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly] == PHAuthorizationStatusAuthorized; }

void CopyToPhotos(NSArray<NSURL*>* files, void (^done)(NSString*)) {
  void (^answer)(NSString*) = ^(NSString* problem) {
    if (done) {
      dispatch_async(dispatch_get_main_queue(), ^{ done(problem); });
    }
  };
  [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus status) {
    if (status != PHAuthorizationStatusAuthorized && status != PHAuthorizationStatusLimited) {
      answer(@"Allow Xenith to add to Photos in the Settings app, under Apps.");
      return;
    }
    [PHPhotoLibrary.sharedPhotoLibrary performChanges:^{
      for (NSURL* file in files) {
        [file.pathExtension.lowercaseString isEqualToString:@"mp4"] || [file.pathExtension.lowercaseString isEqualToString:@"mov"]
            ? [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:file]
            : [PHAssetChangeRequest creationRequestForAssetFromImageAtFileURL:file];
      }
    } completionHandler:^(BOOL kept, NSError* error) {
      answer(kept ? nil : error.localizedDescription ?: @"Photos did not take it.");
    }];
  }];
}

}  // namespace xenith

// ---- One picture in a grid ---

@interface ShotCell : UICollectionViewCell
@end
@implementation ShotCell {
  UIImageView *_picture, *_clip, *_tick;
  UIView* _veil;
  NSOperation* _work;
  NSString* _key;
}
- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  self.contentView.backgroundColor = Hex(0x131814);
  self.contentView.clipsToBounds = YES;
  self.contentView.layer.cornerRadius = 12;
  self.contentView.layer.cornerCurve = kCACornerCurveContinuous;
  _picture = [UIImageView new];
  _picture.contentMode = UIViewContentModeScaleAspectFill;
  _picture.clipsToBounds = YES;
  _veil = [UIView new];
  _veil.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
  _clip = [[UIImageView alloc] initWithImage:Badge(@"play.circle.fill", 22)];
  _clip.tintColor = UIColor.whiteColor;
  Glow(_clip.layer, UIColor.blackColor, 6, 0.8f);
  _tick = [[UIImageView alloc] initWithImage:Badge(@"checkmark.circle.fill", 22)];
  _tick.tintColor = Color();
  for (UIView* view in @[ _picture, _veil, _clip, _tick ]) {
    [self.contentView addSubview:view];
  }
  self.isAccessibilityElement = YES;
  return self;
}
- (void)show:(const Shot&)shot chosen:(BOOL)chosen focused:(BOOL)focused {
  _veil.hidden = _tick.hidden = !chosen;
  _clip.hidden = !shot.clip;
  self.contentView.layer.borderWidth = focused ? 3 : 0;
  self.contentView.layer.borderColor = UIColor.whiteColor.CGColor;
  self.accessibilityTraits = UIAccessibilityTraitButton | (chosen ? UIAccessibilityTraitSelected : 0);
  self.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", shot.clip ? @"Clip" : @"Screenshot", When(shot.when)];
  NSString* key = KeyOf(shot);
  if ([key isEqualToString:_key]) {
    return;
  }
  [_work cancel];
  _key = key;
  _picture.image = nil;
  __weak ShotCell* weakSelf = self;
  _work = SmallPicture(shot, ^(UIImage* image) {
    ShotCell* cell = weakSelf;
    if (cell && [cell->_key isEqualToString:key]) {
      cell->_picture.image = image;
    }
  });
}
- (void)prepareForReuse {
  [super prepareForReuse];
  [_work cancel];
  _key = nil;
  _picture.image = nil;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGSize size = self.contentView.bounds.size;
  _picture.frame = _veil.frame = self.contentView.bounds;
  _clip.frame = CGRectMake(8, size.height - 36, 28, 28);
  _tick.frame = CGRectMake(size.width - 36, 8, 28, 28);
}
@end

// ---- One picture or clip, large ---

@interface ShotView : UIViewController
- (instancetype)initWithShot:(const Shot&)shot at:(NSInteger)at;
@property(nonatomic, readonly) NSInteger at;
@property(nonatomic, copy) void (^tapped)(void);
- (void)act;  // A on a controller: plays a clip or stops it, zooms a picture
- (void)leave;
- (double)time;  // where a clip is, in seconds
@end

@implementation ShotView {
  Shot _shot;
  UIScrollView* _scroll;
  UIImageView* _picture;
  AVPlayerViewController* _player;
}
- (instancetype)initWithShot:(const Shot&)shot at:(NSInteger)at {
  self = [super init];
  _shot = shot;
  _at = at;
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  if (_shot.clip) {
    _player = [AVPlayerViewController new];
    _player.player = [AVPlayer playerWithURL:Link(_shot)];
    _player.allowsPictureInPicturePlayback = NO;
    _player.additionalSafeAreaInsets = UIEdgeInsetsMake(0, 0, 68, 0);  // its controls stay above the bar
    [self addChildViewController:_player];
    [self.view addSubview:_player.view];
    [_player didMoveToParentViewController:self];
    return;
  }
  _scroll = [UIScrollView new];
  _scroll.delegate = (id<UIScrollViewDelegate>)self;
  _scroll.maximumZoomScale = 5;
  _scroll.showsHorizontalScrollIndicator = _scroll.showsVerticalScrollIndicator = NO;
  _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  _picture = [UIImageView new];
  _picture.contentMode = UIViewContentModeScaleAspectFit;
  _picture.isAccessibilityElement = YES;
  _picture.accessibilityTraits = UIAccessibilityTraitImage;
  _picture.accessibilityLabel = [@"Screenshot, " stringByAppendingString:When(_shot.when)];
  [_scroll addSubview:_picture];
  [self.view addSubview:_scroll];
  UITapGestureRecognizer* twice = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(zoomed:)];
  twice.numberOfTapsRequired = 2;
  UITapGestureRecognizer* once = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tappedOnce)];
  [once requireGestureRecognizerToFail:twice];
  [_scroll addGestureRecognizer:twice];
  [_scroll addGestureRecognizer:once];
  // The small one at once, then the whole.
  UIImageView* picture = _picture;
  __block bool whole = false;
  SmallPicture(_shot, ^(UIImage* image) {
    if (!whole) {
      picture.image = image;
    }
  });
  NSString* path = Str(_shot.file.string());
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    UIImage* image = [[UIImage imageWithContentsOfFile:path] imageByPreparingForDisplay];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (image) {
        whole = true;
        picture.image = image;
      }
    });
  });
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  _player.view.frame = self.view.bounds;
  if (!CGSizeEqualToSize(_scroll.bounds.size, self.view.bounds.size)) {
    _scroll.zoomScale = 1;
    _scroll.frame = _picture.frame = self.view.bounds;
    _scroll.contentSize = self.view.bounds.size;
  }
}
- (UIView*)viewForZoomingInScrollView:(UIScrollView*)scroll { return _picture; }
- (void)zoomed:(UITapGestureRecognizer*)tap { [self zoomTo:[tap locationInView:_picture]]; }
- (void)zoomTo:(CGPoint)point {
  if (_scroll.zoomScale > 1) {
    [_scroll setZoomScale:1 animated:!Still()];
  } else {
    const CGSize size = CGSizeMake(_scroll.bounds.size.width / 2.5, _scroll.bounds.size.height / 2.5);
    [_scroll zoomToRect:CGRectMake(point.x - size.width / 2, point.y - size.height / 2, size.width, size.height) animated:!Still()];
  }
}
- (void)tappedOnce {
  if (self.tapped) {
    self.tapped();
  }
}
- (void)act {
  if (!_player) {
    [self zoomTo:CGPointMake(CGRectGetMidX(_picture.bounds), CGRectGetMidY(_picture.bounds))];
  } else if (_player.player.rate > 0) {
    [_player.player pause];
  } else {
    if (CMTimeCompare(_player.player.currentTime, _player.player.currentItem.duration) >= 0) {
      [_player.player seekToTime:kCMTimeZero];
    }
    [_player.player play];
  }
}
- (void)leave { [_player.player pause]; }
- (double)time {
  const double time = CMTimeGetSeconds(_player.player.currentTime);
  return std::isfinite(time) ? time : 0;
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  [self leave];
}
@end

// ---- The viewer ---

@interface ShotViewer : UIViewController <ControllerPage, UIPageViewControllerDataSource, UIPageViewControllerDelegate>
- (instancetype)initWithShots:(std::vector<Shot>)shots at:(NSInteger)at;
@property(nonatomic, copy) void (^left)(NSInteger at);
@end

@implementation ShotViewer {
  std::vector<Shot> _shots;
  NSInteger _at;
  UIPageViewController* _pages;
  UIView* _bar;
  UILabel *_when, *_facts;
  NSArray<UIButton*>* _tools;
  UIButton *_close, *_edit, *_from;
  NSInteger _focus;
  BOOL _bare;
}
- (instancetype)initWithShots:(std::vector<Shot>)shots at:(NSInteger)at {
  self = [super init];
  _shots = std::move(shots);
  _at = at;
  _focus = -1;
  self.modalPresentationStyle = UIModalPresentationFullScreen;
  self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  return self;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return _bare; }

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.blackColor;
  self.view.tintColor = style::Accent();
  _pages = [[UIPageViewController alloc] initWithTransitionStyle:UIPageViewControllerTransitionStyleScroll
                                           navigationOrientation:UIPageViewControllerNavigationOrientationHorizontal
                                                         options:@{UIPageViewControllerOptionInterPageSpacingKey : @16}];
  _pages.dataSource = self;
  _pages.delegate = self;
  [self addChildViewController:_pages];
  [self.view addSubview:_pages.view];
  [_pages didMoveToParentViewController:self];
  _bar = [UIView new];
  _bar.backgroundColor = [UIColor colorWithRed:0.03 green:0.045 blue:0.035 alpha:0.86];
  _when = Words(15, UIFontWeightBold, UIColor.whiteColor);
  _facts = Words(12, UIFontWeightMedium, style::Quiet());
  _when.adjustsFontSizeToFitWidth = _facts.adjustsFontSizeToFitWidth = YES;
  [_bar addSubview:_when];
  [_bar addSubview:_facts];
  __weak ShotViewer* weakSelf = self;
  _edit = Tool(@"scissors", @"Edit", ^{ [weakSelf edit]; });
  _tools = @[
    _edit,
    Tool(@"square.and.arrow.up", @"Share", ^{ [weakSelf share]; }),
    Tool(@"photo.badge.plus", @"Save to Photos", ^{ [weakSelf keep]; }),
    Tool(@"trash", @"Delete", ^{ [weakSelf remove]; }),
  ];
  for (UIButton* tool in _tools) {
    [_bar addSubview:tool];
  }
  _close = CloseButton(^{ [weakSelf leave]; });
  _from = style::Button(@"Play from Here", @"gamecontroller.fill", true, ^{ [weakSelf playFrom]; });
  _from.translatesAutoresizingMaskIntoConstraints = YES;
  _from.hidden = YES;
  [self.view addSubview:_bar];
  [self.view addSubview:_from];
  [self.view addSubview:_close];
  [self go:_at forward:YES animated:NO];
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  const CGSize size = self.view.bounds.size;
  const UIEdgeInsets safe = self.view.safeAreaInsets;
  _pages.view.frame = self.view.bounds;
  _close.frame = CGRectMake(size.width - MAX(safe.right, 16) - 38, MAX(safe.top, 16) - 2, 38, 38);
  const CGFloat high = 60 + MAX(safe.bottom, 8), left = MAX(safe.left, 16), right = MAX(safe.right, 16);
  _bar.frame = CGRectMake(0, size.height - high, size.width, high);
  CGFloat x = size.width - right;
  for (UIButton* tool in _tools.reverseObjectEnumerator) {
    if (!tool.hidden) {
      x -= 42;
      tool.frame = CGRectMake(x, 10, 42, 42);
      x -= 8;
    }
  }
  const CGFloat wide = std::ceil([_from sizeThatFits:CGSizeMake(400, 44)].width) + 2;
  _from.frame = CGRectMake(left, MAX(safe.top, 16) - 4, wide, 44);  // the player's own controls are below
  _when.frame = CGRectMake(left, 11, x - left - 6, 20);
  _facts.frame = CGRectMake(left, 32, x - left - 6, 17);
}

- (ShotView*)viewAt:(NSInteger)at {
  if (at < 0 || at >= NSInteger(_shots.size())) {
    return nil;
  }
  ShotView* view = [[ShotView alloc] initWithShot:_shots[size_t(at)] at:at];
  __weak ShotViewer* weakSelf = self;
  view.tapped = ^{ [weakSelf bare]; };
  return view;
}
- (void)bare {
  _bare = !_bare;
  [UIView animateWithDuration:0.2 animations:^{ self->_bar.alpha = self->_close.alpha = self->_from.alpha = self->_bare ? 0 : 1; }];
  [self setNeedsUpdateOfHomeIndicatorAutoHidden];
}
- (void)go:(NSInteger)at forward:(BOOL)forward animated:(BOOL)animated {
  ShotView* view = [self viewAt:at];
  if (!view) {
    return;
  }
  _at = at;
  [_pages setViewControllers:@[ view ] direction:forward ? UIPageViewControllerNavigationDirectionForward : UIPageViewControllerNavigationDirectionReverse
                    animated:animated && !Still() completion:nil];
  [self words];
}
- (void)words {
  const Shot& shot = _shots[size_t(_at)];
  _when.text = When(shot.when);
  _facts.text = [NSString stringWithFormat:@"%ld of %zu · %@", long(_at + 1), _shots.size(), ByteText(shot.size)];
  _tools.lastObject.hidden = !shot.own;  // the emulator's own file
  _edit.hidden = !shot.clip || !shot.own;
  _from.hidden = !shot.moments || ![self game];
  [self.view setNeedsLayout];
}
- (UIViewController*)pageViewController:(UIPageViewController*)pages viewControllerBeforeViewController:(UIViewController*)view {
  return [self viewAt:((ShotView*)view).at - 1];
}
- (UIViewController*)pageViewController:(UIPageViewController*)pages viewControllerAfterViewController:(UIViewController*)view {
  return [self viewAt:((ShotView*)view).at + 1];
}
- (void)pageViewController:(UIPageViewController*)pages didFinishAnimating:(BOOL)finished
    previousViewControllers:(NSArray<UIViewController*>*)before transitionCompleted:(BOOL)completed {
  if (completed) {
    _at = ((ShotView*)pages.viewControllers.firstObject).at;
    [self words];
  }
}

// The game the pictures are of, when it is still in the library.
- (const GameShots*)owner {
  for (const GameShots& game : g_all) {
    for (const Shot& shot : game.shots) {
      if (shot.file == _shots[size_t(_at)].file) {
        return &game;
      }
    }
  }
  return nullptr;
}
- (const Game*)game {
  const GameShots* owner = [self owner];
  const Game* game = owner ? xenith::LibraryGame(owner->id) : nullptr;
  return game && xenith::GameIsReady(*game) ? game : nullptr;
}
- (void)playFrom {
  const Game* game = [self game];
  if (!game) {
    return;
  }
  const Shot shot = _shots[size_t(_at)];
  const double at = [(ShotView*)_pages.viewControllers.firstObject time];
  [(ShotView*)_pages.viewControllers.firstObject leave];
  xenith::PlayFromMoment(*game, Str(xenith::MomentsOf(shot.file).string()), at);
}
- (void)edit {
  [(ShotView*)_pages.viewControllers.firstObject leave];
  const GameShots* owner = [self owner];
  const Shot& shot = _shots[size_t(_at)];
  const std::string title = owner ? owner->title : shot.file.parent_path().filename().string();
  [self presentViewController:[[ClipEditor alloc] initWithClip:shot.file game:owner ? owner->id : "folder:" + title title:title] animated:YES completion:nil];
}
- (void)share { ShareFiles(self, @[ Link(_shots[size_t(_at)]) ]); }
- (void)keep {
  __weak ShotViewer* weakSelf = self;
  xenith::CopyToPhotos(@[ Link(_shots[size_t(_at)]) ], ^(NSString* problem) {
    if (weakSelf) {
      ShowText(weakSelf, problem ? @"Not saved" : @"Saved to Photos", problem);
    }
  });
}
- (void)remove {
  const Shot shot = _shots[size_t(_at)];
  if (!shot.own) {
    return;
  }
  __weak ShotViewer* weakSelf = self;
  Ask(self, shot.clip ? @"Delete This Clip?" : @"Delete This Screenshot?",
      WithControllerHint(@"It is deleted from this phone. A copy in Photos stays there.", @"Delete", @"Keep"), @"Delete", @"Keep", true, ^{ [weakSelf removed]; });
}
- (void)removed {
  const Shot shot = _shots[size_t(_at)];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    xenith::DeleteShot(shot);
    dispatch_async(dispatch_get_main_queue(), ^{ xenith::GalleryChanged(); });
  });
  _shots.erase(_shots.begin() + _at);
  if (_shots.empty()) {
    [self leave];
    return;
  }
  const bool last = _at >= NSInteger(_shots.size());
  [self go:last ? _at - 1 : _at forward:!last animated:YES];
}
- (void)leave {
  [(ShotView*)_pages.viewControllers.firstObject leave];
  if (self.left) {
    self.left(_at);
  }
  [self dismissViewControllerAnimated:YES completion:nil];
}

// Left and right turn the pages; down goes to the buttons.
- (void)press:(PadButton)button {
  NSMutableArray<UIButton*>* tools = [NSMutableArray array];
  for (UIButton* tool in _tools) {
    if (!tool.hidden) {
      [tools addObject:tool];
    }
  }
  _focus = MIN(_focus, NSInteger(tools.count) - 1);
  if (button == PadB) {
    [self leave];
    return;
  } else if (button == PadX) {
    [self remove];
  } else if (button == PadY && !_from.hidden) {
    [self playFrom];
  } else if (button == PadA) {
    _focus >= 0 ? [tools[NSUInteger(_focus)] sendActionsForControlEvents:UIControlEventPrimaryActionTriggered]
                : [(ShotView*)_pages.viewControllers.firstObject act];
  } else if (button == PadDown && _focus < 0) {
    _focus = 0;
    if (_bare) {
      [self bare];
    }
  } else if (button == PadUp) {
    _focus = -1;
  } else if (button == PadLeft || button == PadRight) {
    const NSInteger step = button == PadRight ? 1 : -1;
    if (_focus >= 0) {
      _focus = std::clamp<NSInteger>(_focus + step, 0, NSInteger(tools.count) - 1);
    } else {
      [self go:_at + step forward:step > 0 animated:YES];
    }
  }
  for (UIButton* tool in _tools) {
    style::Outline(tool, _focus >= 0 && tool == tools[NSUInteger(_focus)]);
  }
}
- (void)showFocus {
  if (!ControllerInput.connected) {
    _focus = -1;
    for (UIButton* tool in _tools) {
      style::Outline(tool, false);
    }
  }
}
- (void)reload {}
@end

// ---- One game's pictures ---

@interface GameShotsPage : UIViewController <ControllerPage, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>
- (instancetype)initWithGame:(const std::string&)id title:(const std::string&)title;
@end

@implementation GameShotsPage {
  std::string _id;
  NSString* _title;
  std::vector<Shot> _shots;
  TrophyLight* _light;
  UICollectionView* _grid;
  UILabel *_name, *_line, *_none;
  UIButton *_close, *_select, *_settings;
  UIView* _bar;  // while pictures are chosen
  NSArray<UIButton*>* _tools;
  NSMutableSet<NSString*>* _chosen;  // file paths
  BOOL _choosing;
  NSInteger _focus;     // a picture, with a controller
  NSInteger _focusTop;  // or 0 and 1, the buttons above; or 0 to 2 below; -1 for none
}
- (instancetype)initWithGame:(const std::string&)id title:(const std::string&)title {
  self = [super init];
  _id = id;
  _title = Str(title);
  _chosen = [NSMutableSet set];
  _focus = _focusTop = -1;
  self.modalPresentationStyle = UIModalPresentationFullScreen;
  self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  return self;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }
- (BOOL)prefersStatusBarHidden { return YES; }

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.blackColor;
  self.view.tintColor = style::Accent();
  _light = [[TrophyLight alloc] initWithColor:Color()];
  UICollectionViewFlowLayout* layout = [UICollectionViewFlowLayout new];
  layout.minimumLineSpacing = layout.minimumInteritemSpacing = 8;
  _grid = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
  _grid.backgroundColor = UIColor.clearColor;
  _grid.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  _grid.alwaysBounceVertical = YES;
  _grid.indicatorStyle = UIScrollViewIndicatorStyleWhite;
  _grid.dataSource = self;
  _grid.delegate = self;
  [_grid registerClass:ShotCell.class forCellWithReuseIdentifier:@"shot"];
  _name = style::Label(style::Display(22), UIColor.whiteColor);
  _name.translatesAutoresizingMaskIntoConstraints = YES;
  _name.adjustsFontSizeToFitWidth = YES;
  _name.minimumScaleFactor = 0.6;
  _name.accessibilityTraits |= UIAccessibilityTraitHeader;
  _name.text = _title;
  _line = Words(13, UIFontWeightMedium, style::Quiet());
  _line.adjustsFontSizeToFitWidth = YES;
  _none = Words(16, UIFontWeightRegular, style::Quiet(), 0);
  _none.textAlignment = NSTextAlignmentCenter;
  __weak GameShotsPage* weakSelf = self;
  _close = CloseButton(^{ [weakSelf back]; });
  _select = Tool(@"checkmark.circle", @"Select", ^{ [weakSelf choose:YES]; });
  _settings = Tool(@"gearshape", @"Screenshots and Clips", ^{ [weakSelf presentViewController:[CapturePage new] animated:YES completion:nil]; });
  _bar = [UIView new];
  _bar.backgroundColor = [UIColor colorWithRed:0.05 green:0.07 blue:0.055 alpha:0.96];
  _bar.layer.cornerRadius = 24;
  _bar.layer.cornerCurve = kCACornerCurveContinuous;
  _bar.layer.borderWidth = 1;
  _bar.layer.borderColor = style::Line().CGColor;
  _bar.hidden = YES;
  _tools = @[
    Tool(@"checklist", @"Select All", ^{ [weakSelf chooseAll]; }), Tool(@"square.and.arrow.up", @"Share", ^{ [weakSelf share]; }),
    Tool(@"photo.badge.plus", @"Save to Photos", ^{ [weakSelf keep]; }), Tool(@"trash", @"Delete", ^{ [weakSelf remove]; }),
  ];
  for (UIButton* tool in _tools) {
    [_bar addSubview:tool];
  }
  for (UIView* view in @[ _light, _grid, _name, _line, _none, _settings, _select, _close, _bar ]) {
    [self.view addSubview:view];
  }
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(read) name:xenith::GalleryRead object:nil];
  [self read];
  xenith::GalleryChanged();
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  const CGRect all = self.view.bounds;
  const UIEdgeInsets safe = self.view.safeAreaInsets;
  const CGFloat top = MAX(safe.top, 16), left = MAX(20, safe.left + 8), right = MAX(20, safe.right + 8);
  _light.frame = all;
  CGFloat x = all.size.width - MAX(safe.right, 16) - 38;
  for (UIButton* button in @[ _close, _select, _settings ]) {
    if (!button.hidden) {
      button.frame = CGRectMake(x, top - 2, 38, 38);
      x -= 46;
    }
  }
  _name.frame = CGRectMake(left, top - 4, x + 38 - left, 28);
  _line.frame = CGRectMake(left, top + 24, x + 38 - left, 18);
  const CGFloat under = top + 52;
  const CGRect grid = CGRectMake(0, under, all.size.width, all.size.height - under);
  if (!CGRectEqualToRect(grid, _grid.frame)) {
    _grid.frame = grid;
    [_grid.collectionViewLayout invalidateLayout];
  }
  UICollectionViewFlowLayout* layout = (UICollectionViewFlowLayout*)_grid.collectionViewLayout;
  layout.sectionInset = UIEdgeInsetsMake(0, left, safe.bottom + (_choosing ? 96 : 24), right);
  _none.frame = CGRectMake(left + 10, under, all.size.width - left - right - 20, MIN(240, grid.size.height));
  const CGFloat wide = CGFloat(_tools.count) * 56 + 16;
  _bar.frame = CGRectMake((all.size.width - wide) / 2, all.size.height - MAX(safe.bottom, 12) - 62, wide, 58);
  for (NSUInteger i = 0; i < _tools.count; ++i) {
    _tools[i].frame = CGRectMake(15 + CGFloat(i) * 56, 8, 42, 42);
  }
}

- (void)read {
  const GameShots* game = ShotsOf(_id);
  _shots = game ? game->shots : std::vector<Shot>{};
  NSMutableSet* there = [NSMutableSet set];
  for (const Shot& shot : _shots) {
    [there addObject:Str(shot.file.string())];
  }
  [_chosen intersectSet:there];
  _none.text = !g_read ? @"Looking…" : [NSString stringWithFormat:
      @"Nothing here yet. Take a screenshot or record a clip from the menu while you play, or press %@ together on a controller.", xenith::CaptureKeysText()];
  _none.hidden = !_shots.empty();
  _select.hidden = _shots.empty();
  if (_shots.empty()) {
    _choosing = NO;
  }
  _focus = MIN(_focus, NSInteger(_shots.size()) - 1);
  [self words];
  [_grid reloadData];
  [self.view setNeedsLayout];
}

- (void)words {
  uint64_t size = 0;
  for (const Shot& shot : _shots) {
    if (!_choosing || [_chosen containsObject:Str(shot.file.string())]) {
      size += shot.size;
    }
  }
  _line.text = _shots.empty() ? @"" : _choosing
      ? _chosen.count ? [NSString stringWithFormat:@"%lu selected · %@", (unsigned long)_chosen.count, ByteText(size)] : @"Tap what you want to select"
      : [NSString stringWithFormat:@"%@ · %@", CountText(_shots), ByteText(size)];
  _bar.hidden = !_choosing;
  for (NSUInteger i = 1; i < _tools.count; ++i) {
    _tools[i].enabled = _chosen.count > 0;
  }
  UIButtonConfiguration* look = _select.configuration;
  look.baseForegroundColor = _choosing ? Color() : UIColor.whiteColor;
  look.image = Badge(_choosing ? @"checkmark.circle.fill" : @"checkmark.circle", 15);
  _select.configuration = look;
  _select.accessibilityLabel = _choosing ? @"Done Selecting" : @"Select";
}

- (void)choose:(BOOL)on {
  _choosing = on && !_choosing;
  [_chosen removeAllObjects];
  _focusTop = -1;
  [self words];
  [self.view setNeedsLayout];
  [self again];
}
- (void)chooseAll {
  const bool all = _chosen.count == _shots.size();
  [_chosen removeAllObjects];
  for (const Shot& shot : _shots) {
    if (!all) {
      [_chosen addObject:Str(shot.file.string())];
    }
  }
  [self words];
  [self again];
}
// What is in view, without reading any picture again.
- (void)again {
  for (NSIndexPath* path in _grid.indexPathsForVisibleItems) {
    [self dress:(ShotCell*)[_grid cellForItemAtIndexPath:path] at:path.item];
  }
}
- (void)dress:(ShotCell*)cell at:(NSInteger)at {
  if (at < NSInteger(_shots.size())) {
    const Shot& shot = _shots[size_t(at)];
    [cell show:shot chosen:_choosing && [_chosen containsObject:Str(shot.file.string())] focused:at == _focus && _focusTop < 0];
  }
}

- (std::vector<Shot>)chosen {
  std::vector<Shot> chosen;
  for (const Shot& shot : _shots) {
    if ([_chosen containsObject:Str(shot.file.string())]) {
      chosen.push_back(shot);
    }
  }
  return chosen;
}
- (NSArray<NSURL*>*)links {
  NSMutableArray* links = [NSMutableArray array];
  for (const Shot& shot : [self chosen]) {
    [links addObject:Link(shot)];
  }
  return links;
}
- (void)share { ShareFiles(self, [self links]); }
- (void)keep {
  __weak GameShotsPage* weakSelf = self;
  xenith::CopyToPhotos([self links], ^(NSString* problem) {
    if (GameShotsPage* page = weakSelf) {
      ShowText(page, problem ? @"Not saved" : @"Saved to Photos", problem);
    }
  });
}
- (void)remove {
  __block std::vector<Shot> chosen = [self chosen];
  const size_t before = chosen.size();
  std::erase_if(chosen, [](const Shot& shot) { return !shot.own; });
  if (chosen.empty()) {
    ShowText(self, @"Kept by the Emulator", @"These pictures are in the emulator’s own folder. Delete them there, in the Files app.");
    return;
  }
  NSString* text = [NSString stringWithFormat:@"%@ will be deleted from this phone. Copies in Photos stay there.", CountText(chosen)];
  if (chosen.size() < before) {
    text = [text stringByAppendingString:@" Pictures in the emulator’s own folder stay."];
  }
  __weak GameShotsPage* weakSelf = self;
  Ask(self, @"Delete?", WithControllerHint(text, @"Delete", @"Keep"), @"Delete", @"Keep", true, ^{
    [weakSelf choose:NO];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      for (const Shot& shot : chosen) {
        xenith::DeleteShot(shot);
      }
      dispatch_async(dispatch_get_main_queue(), ^{ xenith::GalleryChanged(); });
    });
  });
}

- (void)back {
  _choosing ? [self choose:NO] : [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)across {
  UICollectionViewFlowLayout* layout = (UICollectionViewFlowLayout*)_grid.collectionViewLayout;
  const CGFloat wide = _grid.bounds.size.width - layout.sectionInset.left - layout.sectionInset.right;
  return MAX(2, NSInteger((wide + 8) / 178));
}
- (CGSize)collectionView:(UICollectionView*)grid layout:(UICollectionViewLayout*)layout sizeForItemAtIndexPath:(NSIndexPath*)path {
  const UIEdgeInsets inset = ((UICollectionViewFlowLayout*)layout).sectionInset;
  const CGFloat n = CGFloat([self across]);
  const CGFloat side = std::floor((grid.bounds.size.width - inset.left - inset.right - 8 * (n - 1)) / n);
  return CGSizeMake(side, std::round(side * 0.68));
}
- (NSInteger)collectionView:(UICollectionView*)grid numberOfItemsInSection:(NSInteger)section { return NSInteger(_shots.size()); }
- (UICollectionViewCell*)collectionView:(UICollectionView*)grid cellForItemAtIndexPath:(NSIndexPath*)path {
  ShotCell* cell = [grid dequeueReusableCellWithReuseIdentifier:@"shot" forIndexPath:path];
  [self dress:cell at:path.item];
  return cell;
}
- (void)collectionView:(UICollectionView*)grid didSelectItemAtIndexPath:(NSIndexPath*)path {
  [grid deselectItemAtIndexPath:path animated:NO];
  [self open:path.item];
}
- (void)open:(NSInteger)at {
  if (at < 0 || at >= NSInteger(_shots.size())) {
    return;
  }
  if (_choosing) {
    NSString* file = Str(_shots[size_t(at)].file.string());
    [_chosen containsObject:file] ? [_chosen removeObject:file] : [_chosen addObject:file];
    [self words];
    [self again];
    return;
  }
  ShotViewer* viewer = [[ShotViewer alloc] initWithShots:_shots at:at];
  __weak GameShotsPage* weakSelf = self;
  viewer.left = ^(NSInteger seen) { [weakSelf show:seen]; };
  [self presentViewController:viewer animated:YES completion:nil];
}
- (void)show:(NSInteger)at {
  if (_focus >= 0) {
    _focus = at;
  }
  if (at < [_grid numberOfItemsInSection:0]) {
    [_grid scrollToItemAtIndexPath:[NSIndexPath indexPathForItem:at inSection:0] atScrollPosition:UICollectionViewScrollPositionCenteredVertically animated:NO];
  }
  [self again];
}

- (void)press:(PadButton)button {
  if (button == PadB) {
    [self back];
    return;
  }
  NSArray<UIButton*>* top = _choosing ? _tools : _select.hidden ? @[ _settings ] : @[ _settings, _select ];
  const NSInteger count = NSInteger(_shots.size()), across = [self across];
  if (button == PadX && count) {
    [self choose:YES];
  } else if (button == PadA) {
    if (_focusTop >= 0) {
      UIButton* tool = top[NSUInteger(MIN(_focusTop, NSInteger(top.count) - 1))];
      if (tool.enabled) {
        [tool sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
      }
    } else {
      [self open:_focus];
    }
  } else if (button <= PadDown) {
    const NSInteger step = button == PadLeft ? -1 : button == PadRight ? 1 : button == PadUp ? -across : across;
    if (_focusTop >= 0) {
      if (button == PadLeft || button == PadRight) {
        _focusTop = std::clamp<NSInteger>(_focusTop + step, 0, NSInteger(top.count) - 1);
      } else if ((button == PadDown) != bool(_choosing) && count) {
        _focusTop = -1;
        _focus = MAX(_focus, 0);
      }
    } else if (!count) {
      _focusTop = 0;
    } else if (_focus < 0) {
      _focus = 0;
    } else if (button == PadUp && _focus < across && !_choosing) {
      _focusTop = 0;
    } else if (button == PadDown && _focus / across == (count - 1) / across && _choosing) {
      _focusTop = 0;
    } else if (button == PadUp && _focus < across) {
    } else {
      _focus = std::clamp<NSInteger>(_focus + step, 0, count - 1);
    }
    if (_focusTop < 0 && _focus >= 0) {
      [_grid scrollToItemAtIndexPath:[NSIndexPath indexPathForItem:_focus inSection:0] atScrollPosition:UICollectionViewScrollPositionCenteredVertically
                            animated:!Still()];
    }
  }
  [self outline];
}
- (void)outline {
  NSArray<UIButton*>* top = _choosing ? _tools : _select.hidden ? @[ _settings ] : @[ _settings, _select ];
  for (UIButton* button in [_tools arrayByAddingObjectsFromArray:@[ _settings, _select ]]) {
    style::Outline(button, _focusTop >= 0 && _focusTop < NSInteger(top.count) && top[NSUInteger(_focusTop)] == button);
  }
  [self again];
}
- (void)showFocus {
  if (!ControllerInput.connected) {
    _focus = _focusTop = -1;
    [self outline];
  }
}
- (void)reload {}
@end

// ---- All games ---

@interface GameShotsTile : UIControl
@end
@implementation GameShotsTile {
  UIImageView* _picture;
  UILabel *_title, *_line;
  CAGradientLayer* _shade;
}
- (instancetype)initWithShots:(const GameShots&)game action:(void (^)(void))action {
  self = [super initWithFrame:CGRectZero];
  self.backgroundColor = Hex(0x131814);
  self.clipsToBounds = YES;
  self.layer.cornerRadius = 20;
  self.layer.cornerCurve = kCACornerCurveContinuous;
  _picture = [UIImageView new];
  _picture.contentMode = UIViewContentModeScaleAspectFill;
  _picture.clipsToBounds = YES;
  _shade = [CAGradientLayer layer];
  _shade.colors = @[ (id)Hex(0x070A08, 0).CGColor, (id)Hex(0x070A08, 0.92).CGColor ];
  _shade.startPoint = CGPointMake(0, 0.35);
  _shade.endPoint = CGPointMake(0, 1);
  [_picture.layer addSublayer:_shade];
  _title = Words(15, UIFontWeightBold, UIColor.whiteColor, 2);
  _title.text = Str(game.title);
  _line = Words(12, UIFontWeightSemibold, Lighter(Color(), 0.35));
  _line.text = [NSString stringWithFormat:@"%@ · %@", CountText(game.shots), ByteText(game.size)];
  _line.adjustsFontSizeToFitWidth = YES;
  _line.minimumScaleFactor = 0.7;
  for (UIView* view in @[ _picture, _title, _line ]) {
    view.userInteractionEnabled = NO;
    [self addSubview:view];
  }
  self.isAccessibilityElement = YES;
  self.accessibilityTraits = UIAccessibilityTraitButton;
  self.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", _title.text, _line.text];
  [self addAction:[UIAction actionWithHandler:^(UIAction*) { action(); }] forControlEvents:UIControlEventTouchUpInside];
  UIImageView* picture = _picture;
  SmallPicture(game.shots.front(), ^(UIImage* image) { picture.image = image; });
  return self;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
  _picture.frame = self.bounds;
  [CATransaction begin];
  CATransaction.disableActions = YES;
  _shade.frame = _picture.bounds;
  [CATransaction commit];
  const CGFloat tall = MIN(40, std::ceil([_title sizeThatFits:CGSizeMake(w - 24, 60)].height));
  _title.frame = CGRectMake(12, h - 30 - tall, w - 24, tall);
  _line.frame = CGRectMake(12, h - 28, w - 24, 17);
}
@end

@implementation GalleryPage
- (instancetype)init { return [super initWithTitle:@"Gallery" color:Color()]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(rebuild) name:xenith::GalleryRead object:nil];
  xenith::GalleryChanged();
}
- (void)build {
  __weak GalleryPage* weakSelf = self;
  size_t pictures = 0, clips = 0;
  uint64_t size = 0;
  for (const GameShots& game : g_all) {
    const size_t of_game = size_t(std::ranges::count(game.shots, true, &Shot::clip));
    clips += of_game;
    pictures += game.shots.size() - of_game;
    size += game.size;
  }
  if (!g_all.empty()) {
    [self figures:@[ Number(NSInteger(pictures)), Number(NSInteger(clips)), ByteText(size) ] names:@[ @"Screenshots", @"Clips", @"On This Phone" ]
          symbols:@[ @"camera.fill", @"film", @"internaldrive.fill" ] colors:@[ Color(), Hex(0xFF8A5B), Hex(0x62E6E8) ] action:nil];
  }
  [self cards:@[ [[RoomCard alloc] initWithSymbol:@"record.circle" color:Color() title:@"Screenshots and Clips"
      line:@"How they are taken: the controller, a button on the screen, the last 15 seconds." value:nil action:^{
        [weakSelf presentViewController:[CapturePage new] animated:YES completion:nil];
      }] ]];
  if (g_all.empty()) {
    [self text:g_read ? @"Nothing here yet. Screenshots and clips you take while playing are kept here, by game. They are files too, in Xenith’s folder in the Files app."
                      : @"Looking…"];
    return;
  }
  [self heading:@"Games"];
  const NSUInteger across = NSUInteger(MAX(2, NSInteger(([self wide] + 12) / 210)));
  const CGFloat w = std::floor(([self wide] - 12 * CGFloat(across - 1)) / CGFloat(across)), h = std::round(w * 0.72);
  for (size_t i = 0; i < g_all.size(); i += across) {
    UIView* row = [UIView new];
    for (size_t j = i; j < std::min<size_t>(g_all.size(), i + across); ++j) {
      const std::string id = g_all[j].id, title = g_all[j].title;
      GameShotsTile* tile = [[GameShotsTile alloc] initWithShots:g_all[j] action:^{ xenith::OpenGameGallery(weakSelf, id, title); }];
      tile.frame = CGRectMake(CGFloat(j - i) * (w + 12), 0, w, h);
      [row addSubview:tile];
    }
    [self put:row height:h gap:12];
  }
}
@end

// ---- How they are taken ---

@implementation CapturePage
- (instancetype)init { return [super initWithTitle:@"Screenshots and Clips" color:Color()]; }
- (void)build {
  __weak CapturePage* weakSelf = self;
  const auto choice = ^(NSString* name, NSString* text, bool on, void (^set)(bool)) {
    [weakSelf heading:name];
    [weakSelf choices:@[ @"Off", @"On" ] symbols:@[ @"circle", @"checkmark.circle.fill" ] chosen:on action:^(NSInteger index) {
      set(index == 1);
      [weakSelf rebuild];
    }];
    [weakSelf text:text];
  };
  choice(@"Controller", [NSString stringWithFormat:@"Press %@ together for a screenshot. Hold them for a second to record a clip, and again to end it; "
                         "with the last 15 seconds kept, holding saves those. The game gets the buttons too.", xenith::CaptureKeysText()],
         xenith::CaptureKeys(), ^(bool on) { xenith::SetCaptureKeys(on); });
  choice(@"Capture Button", @"A small camera at the left edge while you play, for every kind of game. It is not in the screenshots.",
         xenith::CaptureButtonShown(), ^(bool on) { xenith::SetCaptureButtonShown(on); });
  choice(@"Keep the Last 15 Seconds", @"iOS records all the time while you play, so that you can save what just happened. iOS asks for your permission "
         "each time a game starts. It records only Xenith, never the microphone, and costs some battery and heat.",
         xenith::KeepsLastSeconds(), ^(bool on) { xenith::SetKeepsLastSeconds(on); });
  choice(@"Copy to Photos", @"New screenshots and clips are added to Photos as well.", xenith::CopiesToPhotos(), ^(bool on) {
    if (!on) {
      xenith::SetCopiesToPhotos(false);
      return;
    }
    [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus status) {
      dispatch_async(dispatch_get_main_queue(), ^{
        const bool allowed = status == PHAuthorizationStatusAuthorized;
        xenith::SetCopiesToPhotos(allowed);
        [weakSelf rebuild];
        if (!allowed && weakSelf) {
          ShowText(weakSelf, @"Photos Is Closed to Xenith", @"Allow Xenith to add to Photos in the Settings app, under Apps.");
        }
      });
    }];
  });
  [self heading:@"Good to Know"];
  [self text:@"A screenshot has the game’s picture alone wherever the game hands it out. A clip shows the phone’s screen with the touch controls, "
              "as iOS records it, and iOS asks before each one. It ends and is saved when the game ends, when a call comes and when you leave Xenith."];
}
@end

namespace xenith {

void OpenGallery(UIViewController* from) { [TopPage(from) presentViewController:[GalleryPage new] animated:YES completion:nil]; }

void OpenGameGallery(UIViewController* from, const std::string& id, const std::string& title) {
  [TopPage(from) presentViewController:[[GameShotsPage alloc] initWithGame:id title:title] animated:YES completion:nil];
}

}  // namespace xenith
