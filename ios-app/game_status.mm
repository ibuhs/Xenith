#import "game_status.h"

#include <algorithm>

#import "dialogs.h"
#import "play_time.h"
#import "style.h"

using namespace room;
using xenith::Game;
using xenith::Status;

namespace xenith {

namespace {
NSString* Key(const Game& game) { return [@"Journal." stringByAppendingString:Str(game.id)]; }
NSArray<NSString*>* const kNames = @[ @"", @"upnext", @"playing", @"finished", @"dropped" ];
long Whole(id value) { return [value isKindOfClass:NSNumber.class] ? [value longValue] : 0; }
}  // namespace

Journal JournalOf(const Game& game) {
  NSDictionary* kept = [NSUserDefaults.standardUserDefaults dictionaryForKey:Key(game)];
  Journal journal;
  if (!kept) {
    return journal;
  }
  const NSUInteger at = [kNames indexOfObject:kept[@"status"] ?: @""];
  journal.status = at == NSNotFound ? Status::None : Status(at);
  journal.stars = int(std::clamp(Whole(kept[@"stars"]), 0L, 5L));
  journal.note = [kept[@"note"] isKindOfClass:NSString.class] && [kept[@"note"] length] ? kept[@"note"] : nil;
  journal.noted = [kept[@"noted"] isKindOfClass:NSNumber.class] ? [kept[@"noted"] doubleValue] : 0;
  journal.players = int(std::clamp(Whole(kept[@"players"]), 0L, 2L));
  return journal;
}

void SetJournal(const Game& game, const Journal& journal) {
  NSMutableDictionary* kept = [NSMutableDictionary dictionary];
  if (journal.status != Status::None) {
    kept[@"status"] = kNames[NSUInteger(journal.status)];
  }
  if (journal.stars) {
    kept[@"stars"] = @(journal.stars);
  }
  if (journal.note.length) {
    kept[@"note"] = journal.note;
    kept[@"noted"] = @(journal.noted);
  }
  if (journal.players) {
    kept[@"players"] = @(journal.players);
  }
  kept.count ? [NSUserDefaults.standardUserDefaults setObject:kept forKey:Key(game)] : [NSUserDefaults.standardUserDefaults removeObjectForKey:Key(game)];
}

NSString* StatusName(Status status) { return @[ @"No Status", @"Up Next", @"Playing", @"Finished", @"Dropped" ][NSUInteger(status)]; }
NSString* StatusSymbol(Status status) {
  return @[ @"circle.dashed", @"bookmark.fill", @"play.fill", @"checkmark.seal.fill", @"moon.zzz.fill" ][NSUInteger(status)];
}
UIColor* StatusColor(Status status) {
  const unsigned colors[] = {0x7C877E, 0x5AB6FF, 0x8CFA1A, 0xFFB937, 0x9AA59C};
  return Hex(colors[size_t(status)]);
}

UIImage* StatusBadge(Status status, CGFloat side) {
  if (status == Status::None) {
    return nil;
  }
  static NSCache<NSString*, UIImage*>* const kept = [NSCache new];
  NSString* key = [NSString stringWithFormat:@"%d %.0f", int(status), side];
  if (UIImage* image = [kept objectForKey:key]) {
    return image;
  }
  UIImage* image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext*) {
    const CGRect all = CGRectMake(0, 0, side, side);
    [StatusColor(status) setFill];
    [[UIBezierPath bezierPathWithOvalInRect:all] fill];
    UIImage* sign = [UIImage systemImageNamed:StatusSymbol(status)
                            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:side * 0.5 weight:UIImageSymbolWeightBold]];
    Centered([sign imageWithTintColor:style::Ink() renderingMode:UIImageRenderingModeAlwaysOriginal], CGRectInset(all, side * 0.24, side * 0.24));
  }];
  [kept setObject:image forKey:key];
  return image;
}

NSString* Stars(int stars) {
  NSMutableString* text = [NSMutableString string];
  for (int i = 0; i < 5; ++i) {
    [text appendString:i < stars ? @"★" : @"☆"];
  }
  return text;
}

UIMenu* StatusMenu(const Game& game, void (^changed)(void)) {
  const Game* one = &game;
  const Journal now = JournalOf(game);
  NSMutableArray<UIMenuElement*>* items = [NSMutableArray array];
  for (const Status status : {Status::UpNext, Status::Playing, Status::Finished, Status::Dropped, Status::None}) {
    UIAction* item = [UIAction actionWithTitle:StatusName(status) image:[UIImage systemImageNamed:StatusSymbol(status)] identifier:nil
                                       handler:^(UIAction*) {
      Journal journal = JournalOf(*one);
      journal.status = status;
      SetJournal(*one, journal);
      changed();
    }];
    item.state = now.status == status ? UIMenuElementStateOn : UIMenuElementStateOff;
    [items addObject:item];
  }
  return [UIMenu menuWithTitle:@"Status" image:[UIImage systemImageNamed:StatusSymbol(now.status)] identifier:nil options:0 children:items];
}

}  // namespace xenith

@interface JournalPage () <UITextViewDelegate>
@end

@implementation JournalPage {
  const Game* _game;
  void (^_changed)(void);
  UITextView* _text;
  UILabel* _hint;
}

- (instancetype)initWithGame:(const Game&)game changed:(void (^)(void))changed {
  const Status status = xenith::JournalOf(game).status;
  self = [super initWithTitle:Str(game.title) color:status == Status::None ? Hex(0x5AB6FF) : xenith::StatusColor(status)];
  _game = &game;
  _changed = changed;
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
  [center addObserver:self selector:@selector(keepNote) name:UIApplicationWillResignActiveNotification object:nil];
  return self;
}

- (void)keyboard:(NSNotification*)note {
  const CGRect end = [self.view convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
  self.scroll.contentInset = UIEdgeInsetsMake(0, 0, MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(end)), 0);
  if (_text.isFirstResponder) {
    [self.scroll scrollRectToVisible:CGRectInset([_text.superview convertRect:_text.frame toView:self.scroll], 0, -16) animated:YES];
  }
}

- (void)keepNote {
  if (!_text) {
    return;
  }
  NSString* now = [_text.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  xenith::Journal journal = xenith::JournalOf(*_game);
  if (![now isEqualToString:journal.note ?: @""]) {
    journal.note = now;
    journal.noted = NSDate.date.timeIntervalSince1970;
    xenith::SetJournal(*_game, journal);
    _changed();
  }
}

- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated];
  [self keepNote];
}

- (void)change:(void (^)(xenith::Journal&))change {
  [self keepNote];
  xenith::Journal journal = xenith::JournalOf(*_game);
  change(journal);
  xenith::SetJournal(*_game, journal);
  _changed();
  [self rebuild];
}

- (void)build {
  const Game& game = *_game;
  const xenith::Journal journal = xenith::JournalOf(game);
  __weak JournalPage* weakSelf = self;

  // The cover on the left, and what is known of it.
  UIView* head = [UIView new];
  const CGFloat side = 112;
  UIImageView* cover = [[UIImageView alloc] initWithImage:Cover(game)];
  cover.contentMode = UIViewContentModeScaleAspectFill;
  cover.clipsToBounds = YES;
  cover.layer.cornerRadius = 20;
  cover.layer.cornerCurve = kCACornerCurveContinuous;
  cover.frame = CGRectMake(0, 0, side, side);
  UIView* lit = [[UIView alloc] initWithFrame:cover.frame];
  Glow(lit.layer, self.color, 26, 0.7f);
  lit.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:lit.bounds cornerRadius:20].CGPath;
  UILabel* facts = Words(14, UIFontWeightMedium, style::Quiet(), 0);
  NSMutableArray<NSString*>* lines = [NSMutableArray array];
  if (NSString* time = xenith::PlayTimeText(game)) {
    [lines addObject:[time stringByAppendingString:@" played"]];
  }
  if (const long sessions = xenith::PlaySessions(game)) {
    [lines addObject:sessions == 1 ? @"1 session" : [NSString stringWithFormat:@"%ld sessions", sessions]];
  }
  facts.text = lines.count ? [lines componentsJoinedByString:@"\n"] : @"Not played yet";
  facts.frame = CGRectMake(side + 18, 0, [self wide] - side - 18, side);
  for (UIView* view in @[ lit, cover, facts ]) {
    [head addSubview:view];
  }
  [self put:head height:side gap:22];

  [self choices:@[ @"Up Next", @"Playing", @"Finished", @"Dropped" ]
        symbols:@[ xenith::StatusSymbol(Status::UpNext), xenith::StatusSymbol(Status::Playing), xenith::StatusSymbol(Status::Finished),
                   xenith::StatusSymbol(Status::Dropped) ]
         chosen:NSInteger(journal.status) - 1
         action:^(NSInteger index) {
           [weakSelf change:^(xenith::Journal& kept) {
             kept.status = kept.status == Status(index + 1) ? Status::None : Status(index + 1);  // again takes it off
           }];
         }];

  [self heading:@"Your Rating"];
  UIView* stars = [UIView new];
  const CGFloat each = MIN(56, [self wide] / 5);
  for (int i = 1; i <= 5; ++i) {
    UIButton* star = [UIButton buttonWithType:UIButtonTypeCustom primaryAction:[UIAction actionWithHandler:^(UIAction*) {
      [[UIImpactFeedbackGenerator new] impactOccurred];
      [weakSelf change:^(xenith::Journal& kept) { kept.stars = kept.stars == i ? 0 : i; }];
    }]];
    const bool on = i <= journal.stars;
    [star setImage:[UIImage systemImageNamed:on ? @"star.fill" : @"star"
                           withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:28 weight:UIImageSymbolWeightSemibold]]
          forState:UIControlStateNormal];
    star.tintColor = on ? Hex(0xFFB937) : [UIColor colorWithWhite:1 alpha:0.3];
    if (on) {
      Glow(star.layer, Hex(0xFFB937), 9, 0.7f);
    }
    star.accessibilityLabel = i == 1 ? @"1 star" : [NSString stringWithFormat:@"%d stars", i];
    star.frame = CGRectMake(CGFloat(i - 1) * each, 0, each, 48);
    [stars addSubview:star];
  }
  [self put:stars height:48 gap:14];

  [self heading:@"Note for Next Time"];
  UIView* box = [UIView new];
  box.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
  box.layer.cornerRadius = 20;
  box.layer.cornerCurve = kCACornerCurveContinuous;
  box.layer.borderWidth = 1;
  box.layer.borderColor = style::Line().CGColor;
  [self put:box height:150 gap:8];
  _text = [[UITextView alloc] initWithFrame:CGRectMake(10, 6, [self wide] - 20, 138)];
  _text.backgroundColor = UIColor.clearColor;
  _text.textColor = UIColor.whiteColor;
  _text.font = style::Text(16);
  _text.text = journal.note;
  _text.delegate = self;
  _text.keyboardAppearance = UIKeyboardAppearanceDark;
  _text.accessibilityLabel = @"Note";
  _hint = Words(16, UIFontWeightRegular, [UIColor colorWithWhite:1 alpha:0.3], 0);
  _hint.text = @"Stuck at the bridge, need the red key.";
  _hint.frame = CGRectMake(15, 12, [self wide] - 40, 44);
  _hint.hidden = journal.note.length > 0;
  [_hint sizeToFit];
  [box addSubview:_hint];
  [box addSubview:_text];
  if (journal.note.length && journal.noted > 0) {
    UILabel* when = Words(12, UIFontWeightMedium, style::Quiet());
    when.text = [@"Written " stringByAppendingString:Ago(journal.noted)];
    [self put:when height:16 gap:8];
  }

  [self heading:@"At One Screen"];
  const int players = journal.players ?: std::min(game.players, 2);
  RoomCard* two = [[RoomCard alloc] initWithSymbol:@"person.2.fill" color:Hex(0xFF6B9A) title:@"Two Players"
      line:players == 2 ? @"In the Two Players collection. Tap if it is for one." : @"Tap if two can play it here, with a controller each."
      value:players == 2 ? @"Yes" : @"No" action:^{
        [weakSelf change:^(xenith::Journal& kept) { kept.players = players == 2 ? 1 : 2; }];
      }];
  two.plain = YES;
  [self cards:@[ two ]];
}

- (void)textViewDidChange:(UITextView*)text { _hint.hidden = text.text.length > 0; }
@end
