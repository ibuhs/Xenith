#import "cover_search.h"

#import <PhotosUI/PhotosUI.h>

#include <algorithm>
#include <cmath>
#include <vector>

#import "../emulators/retro/cover_index.h"
#import "host.h"
#import "style.h"

using xenith::Game;

namespace {

NSString* Str(const std::string& text) { return @(text.c_str()); }

// One picture on offer.
struct Offer {
  NSData* data;
  UIImage* small;
  NSString* name;
  NSString* source;
  NSArray<NSURL*>* better;  // the same picture larger, best first
  int rank;                 // by source and likeness, lowest first
};

void GetFirst(NSArray<NSURL*>* urls, void (^done)(NSData*, UIImage*)) {
  if (!urls.count) {
    done(nil, nil);
    return;
  }
  xr::GetPicture(urls.firstObject, ^(NSData* data, UIImage* picture) {
    picture ? done(data, picture) : GetFirst([urls subarrayWithRange:NSMakeRange(1, urls.count - 1)], done);
  });
}

void GetJSON(NSString* address, NSDictionary<NSString*, NSString*>* questions, void (^done)(id answer)) {
  NSURLComponents* url = [NSURLComponents componentsWithString:address];
  NSMutableArray<NSURLQueryItem*>* items = [NSMutableArray array];
  for (NSString* key in questions) {
    [items addObject:[NSURLQueryItem queryItemWithName:key value:questions[key]]];
  }
  url.queryItems = items;
  [[NSURLSession.sharedSession dataTaskWithURL:url.URL completionHandler:^(NSData* data, NSURLResponse*, NSError*) {
    id answer = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{ done([answer isKindOfClass:NSDictionary.class] ? answer : nil); });
  }] resume];
}

struct SteamGame {
  NSString* name;
  NSString* id;
  double score;
};

NSURL* SteamPicture(NSString* id, NSString* file) {
  return [NSURL URLWithString:[NSString stringWithFormat:@"https://cdn.cloudflare.steamstatic.com/steam/apps/%@/%@", id, file]];
}

void AskSteam(NSString* title, void (^done)(std::vector<SteamGame>)) {
  GetJSON(@"https://store.steampowered.com/api/storesearch/", @{@"term" : title, @"cc" : @"us", @"l" : @"english"}, ^(id answer) {
    std::vector<SteamGame> games;
    NSArray* items = answer[@"items"];
    for (NSDictionary* item in [items isKindOfClass:NSArray.class] ? items : @[]) {
      NSString* name = [item isKindOfClass:NSDictionary.class] ? item[@"name"] : nil;
      NSNumber* id = name ? item[@"id"] : nil;
      if ([name isKindOfClass:NSString.class] && [id isKindOfClass:NSNumber.class]) {
        if (const double score = xr::Alike(title, name); score >= 0.5) {
          games.push_back({name, id.stringValue, score});
        }
      }
    }
    std::stable_sort(games.begin(), games.end(), [](const SteamGame& a, const SteamGame& b) { return a.score > b.score; });
    done(games);
  });
}

// Without the even border some scans and photos have around them, and at most 1600 points on its longer side: enough for the
// full screen behind the library.
UIImage* Fitted(UIImage* picture) {
  const auto draw = [](UIImage* from, CGRect to, CGSize size) {
    UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 1;
    format.opaque = YES;
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext*) {
      [from drawInRect:to];
    }];
  };
  const CGSize full = picture.size;
  if (full.width < 1 || full.height < 1) {
    return picture;
  }
  // Looked at small: a row or column belongs to the border while all of it has the corner's colour.
  constexpr int n = 96;
  std::vector<uint8_t> dots(n * n * 4);
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef context = CGBitmapContextCreate(dots.data(), n, n, 8, n * 4, space, uint32_t(kCGImageAlphaPremultipliedLast));
  CGColorSpaceRelease(space);
  CGContextDrawImage(context, CGRectMake(0, 0, n, n), draw(picture, CGRectMake(0, 0, n, n), CGSizeMake(n, n)).CGImage);
  CGContextRelease(context);
  const auto edge = [&](bool row, int at) {
    for (int i = 0; i < n; ++i) {
      const uint8_t* dot = &dots[size_t((row ? at * n + i : i * n + at) * 4)];
      for (int c = 0; c < 3; ++c) {
        if (std::abs(int(dot[c]) - int(dots[size_t(c)])) > 14) {
          return false;
        }
      }
    }
    return true;
  };
  int left = 0, right = 0, top = 0, bottom = 0;  // at most a quarter from each side
  while (left < n / 4 && edge(false, left)) { ++left; }
  while (right < n / 4 && edge(false, n - 1 - right)) { ++right; }
  while (top < n / 4 && edge(true, top)) { ++top; }
  while (bottom < n / 4 && edge(true, n - 1 - bottom)) { ++bottom; }
  if (left == n / 4 || right == n / 4 || top == n / 4 || bottom == n / 4) {
    left = right = top = bottom = 0;  // a picture that is plain there, not a border
  }
  const CGRect keep = CGRectMake(full.width * left / n, full.height * top / n, full.width * (n - left - right) / n,
                                 full.height * (n - top - bottom) / n);
  const CGFloat scale = std::min(1.0, 1600 / std::max(keep.size.width, keep.size.height));
  return draw(picture, CGRectMake(-keep.origin.x * scale, -keep.origin.y * scale, full.width * scale, full.height * scale),
              CGSizeMake(std::round(keep.size.width * scale), std::round(keep.size.height * scale)));
}

void Save(UIImage* picture, NSString* file) {
  [NSFileManager.defaultManager createDirectoryAtPath:file.stringByDeletingLastPathComponent withIntermediateDirectories:YES
                                           attributes:nil error:nil];
  [UIImageJPEGRepresentation(picture, 0.9) writeToFile:file atomically:YES];
}

void Tell(const std::string& id) {
  NSString* name = Str(id);  // a block keeps a reference as one: `id` may be gone when it runs
  dispatch_async(dispatch_get_main_queue(), ^{
    [NSNotificationCenter.defaultCenter postNotificationName:xenith::CoverChanged object:name];
  });
}

// The cover at once; then a wide picture for behind the library, when the game is on Steam under the same name.
void Use(UIImage* picture, const Game& game, NSString* title) {
  const std::string id = game.id;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    Save(Fitted(picture), xenith::CustomCoverFile(id));
    [NSFileManager.defaultManager removeItemAtPath:xenith::CustomBannerFile(id) error:nil];
    Tell(id);
  });
  if (!title) {
    return;
  }
  AskSteam(title, ^(std::vector<SteamGame> games) {
    if (games.empty() || games[0].score < xr::kSameGame) {
      return;
    }
    xr::GetPicture(SteamPicture(games[0].id, @"library_hero.jpg"), ^(NSData* data, UIImage*) {
      // Not after the player has gone back to the game's own.
      if (data && [NSFileManager.defaultManager fileExistsAtPath:xenith::CustomCoverFile(id)]) {
        [data writeToFile:xenith::CustomBannerFile(id) atomically:YES];
        Tell(id);
      }
    });
  });
}

}  // namespace

namespace xenith {

NSNotificationName const CoverChanged = @"XenithCoverChanged";

static NSString* CoverFile(const std::string& id, NSString* ending) {
  static NSString* const folder = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject
      stringByAppendingPathComponent:@"Covers"];
  return [folder stringByAppendingPathComponent:[Str(id) stringByAppendingString:ending]];
}
NSString* CustomCoverFile(const std::string& id) { return CoverFile(id, @".jpg"); }
NSString* CustomBannerFile(const std::string& id) { return CoverFile(id, @".banner.jpg"); }

void RemoveCustomCover(const std::string& id) {
  [NSFileManager.defaultManager removeItemAtPath:CustomCoverFile(id) error:nil];
  [NSFileManager.defaultManager removeItemAtPath:CustomBannerFile(id) error:nil];
}

}  // namespace xenith

@interface OfferCell : UICollectionViewCell
- (void)show:(const Offer&)offer;
@property(nonatomic) BOOL focus;
@end

@implementation OfferCell {
  UIImageView* _picture;
  UILabel *_name, *_source;
}
- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  _picture = [UIImageView new];
  _picture.contentMode = UIViewContentModeScaleAspectFill;  // as the library will show it
  _picture.clipsToBounds = YES;
  _picture.layer.cornerRadius = 14;
  _picture.layer.cornerCurve = kCACornerCurveContinuous;
  _picture.layer.borderColor = UIColor.whiteColor.CGColor;
  _name = style::Label(style::Text(12, UIFontWeightSemibold), UIColor.whiteColor);
  _source = style::Label(style::Text(11), style::Quiet());
  for (UIView* view in @[ _picture, _name, _source ]) {
    view.translatesAutoresizingMaskIntoConstraints = YES;
    [self.contentView addSubview:view];
  }
  self.isAccessibilityElement = YES;
  self.accessibilityTraits = UIAccessibilityTraitButton;
  return self;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat w = self.contentView.bounds.size.width;
  _picture.frame = CGRectMake(0, 0, w, w);
  _name.frame = CGRectMake(2, w + 7, w - 4, 16);
  _source.frame = CGRectMake(2, w + 24, w - 4, 15);
}
- (void)show:(const Offer&)offer {
  _picture.image = offer.small;
  _name.text = offer.name;
  _source.text = offer.source;
  self.accessibilityLabel = [NSString stringWithFormat:@"%@, from %@", offer.name, offer.source];
}
- (void)setFocus:(BOOL)focus {
  _focus = focus;
  _picture.layer.borderWidth = focus ? 3 : 0;
}
@end

@interface CoverPage () <UICollectionViewDataSource, UICollectionViewDelegate, UISearchBarDelegate, PHPickerViewControllerDelegate>
@end

@implementation CoverPage {
  Game _game;
  UILabel *_title, *_note;
  UIButton *_close, *_photos, *_own;
  UISearchBar* _search;
  UIActivityIndicatorView* _busy;
  UICollectionView* _list;
  UICollectionViewFlowLayout* _flow;
  std::vector<Offer> _offers;
  NSMutableSet<NSData*>* _seen;  // the same picture is often there for several editions
  NSUInteger _asked;             // which search an answer belongs to
  int _open;                     // answers still to come
  NSInteger _focus;
  BOOL _chosen;
}

- (instancetype)initWithGame:(const Game&)game {
  self = [super initWithNibName:nil bundle:nil];
  _game = game;
  self.modalPresentationStyle = UIModalPresentationFullScreen;
  self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  return self;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }
- (BOOL)prefersStatusBarHidden { return YES; }

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor colorWithRed:0.03 green:0.045 blue:0.035 alpha:1];
  __weak CoverPage* weakSelf = self;
  _title = style::Label(style::Display(22), UIColor.whiteColor);
  _title.text = @"Change Cover";
  _title.accessibilityTraits |= UIAccessibilityTraitHeader;
  _note = style::Label(style::Text(14), style::Quiet(), 0);
  _note.textAlignment = NSTextAlignmentCenter;
  _close = style::Button(nil, @"xmark", false, ^{ [weakSelf dismissViewControllerAnimated:YES completion:nil]; });
  _close.accessibilityLabel = @"Close";
  _photos = style::Button(@"Photos", @"photo", false, ^{ [weakSelf pick]; });
  _photos.accessibilityLabel = @"Choose from Photos";
  _own = style::Button(@"Original", @"arrow.uturn.backward", false, ^{ [weakSelf useOwn]; });
  _own.accessibilityLabel = @"Use Original Cover";
  _own.hidden = ![NSFileManager.defaultManager fileExistsAtPath:xenith::CustomCoverFile(_game.id)];
  _search = [UISearchBar new];
  _search.searchBarStyle = UISearchBarStyleMinimal;
  _search.placeholder = @"Name of the game";
  _search.delegate = self;
  _search.returnKeyType = UIReturnKeySearch;
  _search.autocorrectionType = UITextAutocorrectionTypeNo;
  _search.text = [self cleanTitle];
  _busy = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
  _busy.color = style::Accent();
  _flow = [UICollectionViewFlowLayout new];
  _flow.minimumInteritemSpacing = 14;
  _flow.minimumLineSpacing = 18;
  _list = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:_flow];
  _list.backgroundColor = UIColor.clearColor;
  _list.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  _list.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
  _list.alwaysBounceVertical = YES;
  _list.dataSource = self;
  _list.delegate = self;
  [_list registerClass:OfferCell.class forCellWithReuseIdentifier:@"offer"];
  for (UIView* view in @[ _list, _title, _note, _search, _busy, _photos, _own, _close ]) {
    view.translatesAutoresizingMaskIntoConstraints = YES;
    [self.view addSubview:view];
  }
  [self look];
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  const CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
  const UIEdgeInsets safe = self.view.safeAreaInsets;
  const CGFloat left = MAX(20, safe.left + 8), right = w - MAX(20, safe.right + 8), top = MAX(safe.top, 16);
  _close.frame = CGRectMake(right - 44, top, 44, 44);
  CGFloat x = CGRectGetMinX(_close.frame) - 10;
  const bool narrow = right - left < 560;  // then the two buttons have a line of their own
  CGFloat y = top + 52;
  if (narrow) {
    x = left;
    for (UIButton* button in @[ _photos, _own ]) {
      const CGFloat wide = style::ButtonWidth(button.configuration.title, true) + 14;
      button.frame = CGRectMake(x, y, wide, 40);
      x += wide + 10;
    }
    y += 48;
    _title.frame = CGRectMake(left, top, right - left - 54, 44);
  } else {
    for (UIButton* button in @[ _photos, _own ]) {
      if (button.hidden) {
        continue;
      }
      const CGFloat wide = style::ButtonWidth(button.configuration.title, true) + 14;
      x -= wide;
      button.frame = CGRectMake(x, top + 2, wide, 40);
      x -= 10;
    }
    _title.frame = CGRectMake(left, top, x - left, 44);
  }
  _search.frame = CGRectMake(left - 8, y, right - left + 16 - 30, 48);
  _busy.frame = CGRectMake(right - 24, y + 12, 24, 24);
  y += 54;
  _list.frame = CGRectMake(0, y, w, h - y);
  _list.contentInset = UIEdgeInsetsMake(6, left, MAX(safe.bottom, 16) + 8, w - right);
  _note.frame = CGRectMake(left, y + 24, right - left, 90);
  const CGFloat room = right - left, columns = MAX(2, std::floor((room + 14) / 174));
  const CGFloat side = std::floor((room - 14 * (columns - 1)) / columns);
  if (_flow.itemSize.width != side) {
    _flow.itemSize = CGSizeMake(side, side + 42);
  }
}

- (NSString*)cleanTitle {  // "Mario Kart DS (U)(SCZ)": without what is in brackets
  NSString* title = Str(_game.title);
  NSString* plain = [[title stringByReplacingOccurrencesOfString:@"\\s*[\\(\\[][^\\)\\]]*[\\)\\]]" withString:@""
      options:NSRegularExpressionSearch range:NSMakeRange(0, title.length)]
      stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  return plain.length ? plain : title;
}

#pragma mark Looking

- (void)look {
  NSString* title = [_search.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  const NSUInteger mine = ++_asked;
  _offers.clear();
  _seen = [NSMutableSet set];
  _focus = 0;
  _open = 0;
  [_list reloadData];
  if (!title.length) {
    [self answered:mine];
    return;
  }
  NSString* console = Str(_game.console);
  __weak CoverPage* weakSelf = self;
  _open = 1;  // until every question is asked
  // The game's own number first: it finds the cover whatever the file is called.
  if (!_game.file.empty() && [title isEqualToString:[self cleanTitle]]) {
    _open++;
    const std::string file = _game.file;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      NSString* code = xr::GameCode(console, Str(file));
      NSArray<NSURL*>* urls = code ? xr::GameTDBCovers(console, code) : @[];
      dispatch_async(dispatch_get_main_queue(), ^{
        GetFirst(urls, ^(NSData* data, UIImage* picture) {
          [weakSelf got:data picture:picture name:title source:@"GameTDB" better:nil rank:0 of:mine];
        });
      });
    });
  }
  for (NSString* folder in xr::CoverFolders(console)) {
    _open++;
    xr::FindInFolder(folder, title, 10, ^(std::vector<xr::CoverHit> hits) {
      int at = 0;
      for (const xr::CoverHit& hit : hits) {
        [weakSelf get:@[ xr::CoverURL(folder, @"Named_Boxarts", hit.name) ] name:hit.name source:@"libretro" better:nil
                 rank:(hit.score >= xr::kSameGame ? 100 : 1000) + at++ of:mine];
      }
      [weakSelf answered:mine];
    });
  }
  _open++;
  xr::FindInGameTDB(console, title, 10, ^(std::vector<xr::CoverHit> hits) {
    int at = 0;
    for (const xr::CoverHit& hit : hits) {
      NSMutableArray<NSURL*>*small = [NSMutableArray array], *large = [NSMutableArray array];
      for (NSURL* url in xr::GameTDBCovers(console, hit.code)) {
        [[url.path containsString:@"/coverHQ/"] ? large : small addObject:url];
      }
      [weakSelf get:small name:hit.name source:@"GameTDB" better:large
               rank:(hit.score >= xr::kSameGame ? 200 : 1100) + at++ of:mine];
    }
    [weakSelf answered:mine];
  });
  _open++;
  AskSteam(title, ^(std::vector<SteamGame> games) {
    int at = 0;
    for (const SteamGame& game : games) {
      if (at == 6) {
        break;
      }
      const int rank = (game.score >= xr::kSameGame ? 300 : 1200) + 2 * at++;
      [weakSelf get:@[ SteamPicture(game.id, @"library_600x900_2x.jpg"), SteamPicture(game.id, @"library_600x900.jpg") ]
               name:game.name source:@"Steam" better:nil rank:rank of:mine];
      [weakSelf get:@[ SteamPicture(game.id, @"library_hero.jpg") ] name:game.name source:@"Steam, wide" better:nil rank:rank + 1 of:mine];
    }
    [weakSelf answered:mine];
  });
  _open++;
  GetJSON(@"https://en.wikipedia.org/w/api.php",
          @{@"action" : @"query", @"format" : @"json", @"generator" : @"search", @"gsrlimit" : @"8",
            @"gsrsearch" : [title stringByAppendingString:@" video game"], @"prop" : @"pageimages",
            @"piprop" : @"original", @"pilicense" : @"any"},
          ^(id answer) {
            NSDictionary* query = answer[@"query"];
            NSDictionary* pages = [query isKindOfClass:NSDictionary.class] ? query[@"pages"] : nil;
            for (NSDictionary* page in [pages isKindOfClass:NSDictionary.class] ? pages.allValues : @[]) {
              if (![page isKindOfClass:NSDictionary.class]) {
                continue;
              }
              NSDictionary* original = page[@"original"];
              NSString *name = page[@"title"], *source = [original isKindOfClass:NSDictionary.class] ? original[@"source"] : nil;
              NSURL* url = [source isKindOfClass:NSString.class] ? [NSURL URLWithString:source] : nil;
              const double score = [name isKindOfClass:NSString.class] ? xr::Alike(title, name) : 0;
              if (url && score >= 0.5 && ![url.pathExtension.lowercaseString isEqualToString:@"svg"]) {
                [weakSelf get:@[ url ] name:name source:@"Wikipedia" better:nil
                         rank:(score >= xr::kSameGame ? 400 : 1300) + [page[@"index"] intValue] of:mine];
              }
            }
            [weakSelf answered:mine];
          });
  [self answered:mine];
}

- (void)get:(NSArray<NSURL*>*)urls name:(NSString*)name source:(NSString*)source better:(NSArray<NSURL*>*)better rank:(int)rank
         of:(NSUInteger)search {
  if (search != _asked) {
    return;
  }
  _open++;
  __weak CoverPage* weakSelf = self;
  GetFirst(urls, ^(NSData* data, UIImage* picture) {
    [weakSelf got:data picture:picture name:name source:source better:better rank:rank of:search];
  });
}

- (void)got:(NSData*)data picture:(UIImage*)picture name:(NSString*)name source:(NSString*)source better:(NSArray<NSURL*>*)better
       rank:(int)rank of:(NSUInteger)search {
  if (search != _asked) {
    return;
  }
  if (!picture || [_seen containsObject:data]) {
    [self answered:search];
    return;
  }
  [_seen addObject:data];
  if ([self isScan:source]) {
    picture = xr::WithoutSpine(Str(_game.console), picture);
  }
  const CGFloat scale = 440 / MIN(picture.size.width, picture.size.height);
  __weak CoverPage* weakSelf = self;
  [picture prepareThumbnailOfSize:CGSizeMake(picture.size.width * scale, picture.size.height * scale)
                completionHandler:^(UIImage* small) {
                  dispatch_async(dispatch_get_main_queue(), ^{
                    CoverPage* page = weakSelf;
                    if (page && search == page->_asked) {
                      const Offer offer{data, small ?: picture, name, source, better, rank};
                      const auto at = std::upper_bound(page->_offers.begin(), page->_offers.end(), offer,
                                                       [](const Offer& a, const Offer& b) { return a.rank < b.rank; });
                      page->_offers.insert(at, offer);
                      [page->_list reloadData];
                      [page answered:search];
                    }
                  });
                }];
}

- (BOOL)isScan:(NSString*)source { return [source isEqualToString:@"libretro"] || [source isEqualToString:@"GameTDB"]; }

- (void)answered:(NSUInteger)search {
  if (search != _asked) {
    return;
  }
  _open = MAX(0, _open - 1);
  _open ? [_busy startAnimating] : [_busy stopAnimating];
  _note.hidden = _open || !_offers.empty();
  _note.text = _search.text.length ? @"No pictures found. Try a shorter or different name, check the connection, or choose one from Photos."
                                   : @"Type the game's name to look for its cover.";
}

- (void)searchBarSearchButtonClicked:(UISearchBar*)bar {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(look) object:nil];
  [bar resignFirstResponder];
  [self look];
}
- (void)searchBar:(UISearchBar*)bar textDidChange:(NSString*)text {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(look) object:nil];
  [self performSelector:@selector(look) withObject:nil afterDelay:0.7];
}

#pragma mark Choosing

- (NSInteger)collectionView:(UICollectionView*)view numberOfItemsInSection:(NSInteger)section { return NSInteger(_offers.size()); }

- (UICollectionViewCell*)collectionView:(UICollectionView*)view cellForItemAtIndexPath:(NSIndexPath*)path {
  OfferCell* cell = [view dequeueReusableCellWithReuseIdentifier:@"offer" forIndexPath:path];
  [cell show:_offers[size_t(path.item)]];
  cell.focus = ControllerInput.connected && path.item == _focus;
  return cell;
}

- (void)collectionView:(UICollectionView*)view didSelectItemAtIndexPath:(NSIndexPath*)path { [self choose:path.item]; }

- (void)choose:(NSInteger)index {
  if (_chosen || index < 0 || size_t(index) >= _offers.size()) {
    return;
  }
  _chosen = YES;
  _asked++;  // nothing more is taken in
  const Offer offer = _offers[size_t(index)];
  [_busy startAnimating];
  self.view.userInteractionEnabled = NO;
  xenith::Log("cover of " + _game.id + " from " + offer.source.UTF8String);
  const Game game = _game;
  NSString* title = [self cleanTitle];
  GetFirst(offer.better, ^(NSData*, UIImage* large) {
    if (UIImage* picture = large ?: [UIImage imageWithData:offer.data]) {
      Use([self isScan:offer.source] ? xr::WithoutSpine(Str(game.console), picture) : picture, game, title);
    }
    [self dismissViewControllerAnimated:YES completion:nil];
  });
}

- (void)pick {
  PHPickerConfiguration* configuration = [PHPickerConfiguration new];
  configuration.filter = PHPickerFilter.imagesFilter;
  configuration.selectionLimit = 1;
  PHPickerViewController* picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
  picker.delegate = self;
  [self presentViewController:picker animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController*)picker didFinishPicking:(NSArray<PHPickerResult*>*)results {
  NSItemProvider* item = results.firstObject.itemProvider;
  const bool good = [item canLoadObjectOfClass:UIImage.class];
  [picker dismissViewControllerAnimated:YES completion:^{
    if (good) {
      [self dismissViewControllerAnimated:YES completion:nil];
    }
  }];
  if (good) {
    const Game game = _game;
    [item loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> object, NSError*) {
      if ([(NSObject*)object isKindOfClass:UIImage.class]) {
        Use((UIImage*)object, game, nil);
      }
    }];
  }
}

- (void)useOwn {
  xenith::RemoveCustomCover(_game.id);
  Tell(_game.id);
  [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark Controller

- (void)press:(PadButton)button {
  const NSInteger count = NSInteger(_offers.size());
  const NSInteger columns = MAX(1, NSInteger((_list.bounds.size.width - _list.contentInset.left - _list.contentInset.right + 14) /
                                             (_flow.itemSize.width + 14)));
  NSInteger to = _focus;
  switch (button) {
    case PadB: [self dismissViewControllerAnimated:YES completion:nil]; return;
    case PadA: [self choose:_focus]; return;
    case PadX: [self pick]; return;
    case PadLeft: to -= 1; break;
    case PadRight: to += 1; break;
    case PadUp: to -= columns; break;
    case PadDown: to += columns; break;
    default: return;
  }
  if (to >= 0 && to < count) {
    _focus = to;
    [self showFocus];
    [_list scrollToItemAtIndexPath:[NSIndexPath indexPathForItem:to inSection:0]
                  atScrollPosition:UICollectionViewScrollPositionCenteredVertically animated:YES];
  }
}
- (void)showFocus { [_list reloadData]; }
- (void)reload {}
@end
