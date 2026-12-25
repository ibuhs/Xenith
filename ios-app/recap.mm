#import "recap.h"

#include <algorithm>
#include <vector>

#import "continue_row.h"
#import "dialogs.h"
#import "gallery.h"
#import "game_status.h"
#import "host.h"
#import "play_time.h"
#import "style.h"
#import "trophies.h"

using namespace room;
using xenith::Game;

namespace xenith {

namespace {
NSString* const kOff = @"RecapOff";
constexpr NSTimeInterval kAway = 21 * 86400, kPlayed = 600;
}  // namespace

bool RecapOn() { return ![NSUserDefaults.standardUserDefaults boolForKey:kOff]; }
void SetRecapOn(bool on) { [NSUserDefaults.standardUserDefaults setBool:!on forKey:kOff]; }

bool HasRecap(const Game& game) { return CanContinue(game) && LastPlayed(game) && PlayTime(game) >= kPlayed; }
bool NeedsRecap(const Game& game) { return RecapOn() && HasRecap(game) && -LastPlayed(game).timeIntervalSinceNow >= kAway; }

}  // namespace xenith

@implementation RecapPage {
  const Game* _game;
  void (^_play)(void);
  UIImageView* _picture;
  UIImage* _last;
}

- (instancetype)initWithGame:(const Game&)game play:(void (^)(void))play {
  self = [super initWithTitle:@"Where Was I?" color:style::Accent()];
  _game = &game;
  _play = [play copy];
  __weak RecapPage* weakSelf = self;
  _last = xenith::LastPictureOf(game.id, ^(UIImage* picture) {
    RecapPage* page = weakSelf;
    if (page && picture) {
      page->_last = picture;
      if (page.isViewLoaded) {
        [page rebuild];
      }
    }
  });
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(rebuild) name:xenith::GalleryRead object:nil];
  if (!xenith::GalleryCount(game.id)) {
    xenith::GalleryChanged();  // perhaps not read yet
  }
  return self;
}

- (void)rebuild {
  if (self.isViewLoaded) {
    [super rebuild];
  }
}

- (void)go {
  void (^play)(void) = _play;
  [self.presentingViewController dismissViewControllerAnimated:YES completion:play];
}

- (void)press:(PadButton)button {
  if (button == PadMenu) {
    [self go];
    return;
  }
  [super press:button];
}

- (void)build {
  __weak RecapPage* weakSelf = self;
  const Game* game = _game;
  // Where the player stopped, whole, or the cover beside nothing else.
  UIImage* shown = _last ?: Cover(*game);
  if (shown.size.width > 0 && shown.size.height > 0) {
    const CGSize page = self.view.bounds.size;
    const CGFloat most = page.height * (page.height > page.width ? 0.36 : 0.52);
    const CGFloat high = std::round(MIN(most, self.wide * shown.size.height / shown.size.width));
    const CGFloat across = std::round(high * shown.size.width / shown.size.height);
    UIView* place = [UIView new];
    [self put:place height:high gap:16];
    UIView* light = [[UIView alloc] initWithFrame:CGRectMake((self.wide - across) / 2, 0, across, high)];
    light.backgroundColor = UIColor.blackColor;
    light.layer.cornerRadius = 18;
    Glow(light.layer, self.color, 26, 0.35f);
    _picture = [[UIImageView alloc] initWithFrame:light.bounds];
    _picture.image = shown;
    _picture.contentMode = UIViewContentModeScaleAspectFill;
    _picture.layer.cornerRadius = 18;
    _picture.clipsToBounds = YES;
    _picture.isAccessibilityElement = YES;
    _picture.accessibilityLabel = _last ? @"Where you stopped" : @"Cover";
    [light addSubview:_picture];
    [place addSubview:light];
  }
  [self heading:Str(game->title)];
  NSDate* when = xenith::LastPlayed(*game);
  NSString* time = xenith::PlayTimeText(*game);
  const long times = xenith::PlaySessions(*game);
  NSMutableString* line = [NSMutableString stringWithFormat:@"You last played %@", when ? Ago(when.timeIntervalSince1970) : @"some time ago"];
  if (time) {
    [line appendFormat:@", after %@ of play", time];
    if (times > 1) {
      [line appendFormat:@", in %@ sessions", Number(times)];
    }
  }
  [line appendString:@"."];
  [self text:line];
  [self buttons:@[ style::Button(@"Continue", @"play.fill", true, ^{ [weakSelf go]; }), style::Button(@"Not Now", nil, false, ^{ [weakSelf back]; }) ]];

  const xenith::Journal journal = xenith::JournalOf(*game);
  if (journal.note.length) {
    [self heading:@"Your Note"];
    RoomCard* note = [[RoomCard alloc] initWithSymbol:@"note.text" color:Hex(0xFFC24B) title:journal.note
        line:journal.noted > 0 ? [NSString stringWithFormat:@"Written %@", Ago(journal.noted)] : @"" value:nil action:nil];
    note.title.numberOfLines = 0;
    note.plain = YES;
    [self cards:@[ note ]];
  }

  const xenith::TrophySet set = xenith::TrophiesOf(*game);
  std::vector<const xenith::Trophy*> got, open;
  for (const xenith::Trophy& one : set.all) {
    one.unlocked ? got.push_back(&one) : one.secret ? void() : open.push_back(&one);
  }
  if (!got.empty()) {
    std::ranges::stable_sort(got, std::greater{}, [](const xenith::Trophy* one) { return one->time; });
    [self heading:@"What You Achieved Last"];
    NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
    for (size_t i = 0; i < std::min<size_t>(3, got.size()); ++i) {
      const xenith::Trophy& one = *got[i];
      RoomCard* card = [[RoomCard alloc] initWithSymbol:@"trophy.fill" color:Hex(0xFFC24B) title:one.name line:one.done ?: one.todo
                                                  value:one.time > 0 ? Ago(one.time) : nil action:nil];
      card.plain = YES;
      [cards addObject:card];
    }
    [self cards:cards];
    if (!open.empty()) {
      const xenith::Trophy& one = *open.front();
      RoomCard* card = [[RoomCard alloc] initWithSymbol:@"flag.fill" color:Hex(0x62E6E8) title:one.name line:one.todo ?: one.done
          value:[NSString stringWithFormat:@"%d of %zu", set.got, set.all.size()]
          action:^{ [weakSelf presentViewController:[[TrophyTrail alloc] initWithGame:*game] animated:YES completion:nil]; }];
      [self heading:@"Still Open"];
      [self cards:@[ card ]];
    }
  }

  if (const size_t count = xenith::GalleryCount(game->id)) {
    [self heading:@"Pictures and Clips"];
    [self cards:@[ [[RoomCard alloc] initWithSymbol:@"photo.on.rectangle.angled" color:Hex(0xB48CFF) title:@"What you captured"
        line:@"Your screenshots and clips of this game, the newest first" value:Number(NSInteger(count))
        action:^{ xenith::OpenGameGallery(weakSelf, game->id, game->title); }] ]];
  }
  if (!journal.note.length) {
    [self text:@"Tip: a note on the game's page (\"stuck at the bridge, need the red key\") is shown here the next time."];
  }
}
@end
