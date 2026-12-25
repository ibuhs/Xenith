#import "transfer_pages.h"

#include <algorithm>

#import "dialogs.h"
#import "game_facts.h"
#import "host.h"
#import "phone_link.h"
#import "style.h"
#import "web_door.h"

using namespace room;
using xenith::Game;
using xenith::LinkState;

namespace {

// A line of large letters on a dark plate: an address to type, or a code.
UIView* Sign(NSString* text, NSString* caption, CGFloat wide, UIColor* color, CGFloat most) {
  UIView* plate = [[UIView alloc] initWithFrame:CGRectMake(0, 0, wide, 96)];
  plate.backgroundColor = [UIColor colorWithWhite:0 alpha:0.38];
  plate.layer.cornerRadius = 20;
  plate.layer.cornerCurve = kCACornerCurveContinuous;
  plate.layer.borderWidth = 1;
  plate.layer.borderColor = [color colorWithAlphaComponent:0.35].CGColor;
  UILabel* small = Words(13, UIFontWeightSemibold, style::Quiet());
  small.text = caption;
  small.frame = CGRectMake(18, 14, wide - 36, 18);
  UILabel* large = Words(most, UIFontWeightBold, UIColor.whiteColor);
  large.font = [UIFont monospacedSystemFontOfSize:most weight:UIFontWeightBold];
  large.text = text;
  large.adjustsFontSizeToFitWidth = YES;
  large.minimumScaleFactor = 0.4;
  large.frame = CGRectMake(18, 36, wide - 36, 46);
  [plate addSubview:small];
  [plate addSubview:large];
  plate.isAccessibilityElement = YES;
  plate.accessibilityLabel = [NSString stringWithFormat:@"%@: %@", caption, text];
  return plate;
}

NSString* Pace(uint64_t here, uint64_t size, double speed) {
  NSString* text = [NSString stringWithFormat:@"%@ of %@", ByteText(here), ByteText(size)];
  if (speed > 1000) {
    text = [text stringByAppendingFormat:@", %@ a second", ByteText(uint64_t(speed))];
    const double left = double(size - std::min(size, here)) / speed;
    if (left > 90) {
      text = [text stringByAppendingFormat:@", about %.0f min left", std::ceil(left / 60)];
    }
  }
  return text;
}

double Share(uint64_t here, uint64_t size) { return size ? std::min(1.0, double(here) / double(size)) : 0; }

void Awake(bool on) { UIApplication.sharedApplication.idleTimerDisabled = on; }

}  // namespace

@implementation ComputerPage

- (instancetype)init { return [super initWithTitle:@"From a Computer" color:Hex(0x4FC3FF)]; }

- (void)viewDidLoad {
  [super viewDidLoad];
  Awake(true);
  __weak ComputerPage* weakSelf = self;
  xenith::OpenWebDoor(^{ [weakSelf rebuild]; });
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(rebuild) name:UIApplicationDidBecomeActiveNotification object:nil];
}

- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (self.isBeingDismissed || self.presentingViewController == nil) {
    xenith::CloseWebDoor();
    Awake(false);
  }
}

- (void)back {
  if (!xenith::WebDoorBusy()) {
    [super back];
    return;
  }
  __weak ComputerPage* weakSelf = self;
  Ask(self, @"Stop What Is Coming?", @"Files are still on their way from the computer. They are lost when this page closes.", @"Stop", @"Stay", true,
      ^{ [weakSelf dismissViewControllerAnimated:YES completion:nil]; });
}

- (void)build {
  NSString* address = xenith::WebDoorAddress();
  if (NSString* problem = xenith::WebDoorProblem()) {
    [self text:problem];
    __weak ComputerPage* weakSelf = self;
    [self buttons:@[ style::Button(@"Try Again", @"arrow.clockwise", true, ^{
      xenith::CloseWebDoor();
      xenith::OpenWebDoor(^{ [weakSelf rebuild]; });
      [weakSelf rebuild];
    }) ]];
    return;
  }
  if (!address) {
    [self text:@"Connect this phone to the Wi-Fi your computer is in. The address to type appears here."];
  } else {
    [self text:@"On a PC or Mac in the same Wi-Fi, open this address in any browser, type the code and drop your games there."];
    const bool wide = self.wide > 620;
    const CGFloat each = wide ? (self.wide - 12) / 2 : self.wide;
    UIView* first = Sign([address stringByReplacingOccurrencesOfString:@"http://" withString:@""], @"Address", each, self.color, 30);
    UIView* second = Sign(xenith::WebDoorCode(), @"Code", each, self.color, 38);
    if (wide) {
      UIView* both = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.wide, 96)];
      second.frame = CGRectMake(each + 12, 0, each, 96);
      [both addSubview:first];
      [both addSubview:second];
      [self put:both height:96 gap:22];
    } else {
      [self put:first height:96 gap:12];
      [self put:second height:96 gap:22];
    }
  }
  const auto& arrivals = xenith::WebArrivals();
  if (!arrivals.empty()) {
    [self heading:@"Arriving"];
    NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
    for (const xenith::WebArrival& one : arrivals) {
      using State = xenith::WebArrival::State;
      NSString* line = one.state == State::Coming      ? Pace(one.here, std::max(one.size, one.here), 0)
                       : one.state == State::Importing ? @"Importing…"
                                                       : Str(one.text);
      const Game* game = one.games.empty() ? nullptr : xenith::LibraryGame(one.games.front());
      RoomCard* card = [[RoomCard alloc]
          initWithSymbol:one.state == State::Done ? @"checkmark" : one.state == State::Failed ? @"exclamationmark.triangle" : @"arrow.down"
                   color:one.state == State::Failed ? Hex(0xFF7A66) : one.state == State::Done ? Hex(0x6BE38A) : self.color
                   title:game ? Str(game->title) : Str(one.name) line:line value:nil action:^{}];
      card.plain = YES;
      card.progress = one.state == State::Coming ? Share(one.here, one.size) : -1;
      if (game) {
        card.picture = Cover(*game);
      }
      [cards addObject:card];
    }
    [self cards:cards];
  }
  [self heading:@"Good to Know"];
  [self text:@"Keep this page open until everything has arrived: iOS stops it when you leave Xenith.\n\nA whole folder can be dropped too, and a backup of your saves. "
             @"Files that belong together, such as .cue and .bin, are best dropped together.\n\nOnly someone in your Wi-Fi who sees the code can send anything, and nothing "
             @"on this phone can be read from the page."];
}
@end

@implementation ReceivePage

- (instancetype)init { return [super initWithTitle:@"From Another iPhone" color:Hex(0x7C8CFF)]; }

- (void)viewDidLoad {
  [super viewDidLoad];
  Awake(true);
  __weak ReceivePage* weakSelf = self;
  xenith::OpenPhoneDoor(^{ [weakSelf rebuild]; }, ^(NSString* title, void (^answer)(bool)) { [weakSelf askAbout:title then:answer]; });
}

- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (self.isBeingDismissed || self.presentingViewController == nil) {
    xenith::ClosePhoneDoor();
    Awake(false);
  }
}

- (void)askAbout:(NSString*)title then:(void (^)(bool))answer {
  UIAlertController* ask = [UIAlertController
      alertControllerWithTitle:@"Replace the Saves Here?"
                       message:[NSString stringWithFormat:@"This phone has saves for %@ too. The ones that arrive take their place, and yours go into Settings, Saves, "
                                                          @"where you can bring them back.", title]
                preferredStyle:UIAlertControllerStyleAlert];
  [ask addAction:[UIAlertAction actionWithTitle:@"Keep Mine" style:UIAlertActionStyleCancel handler:^(UIAlertAction*) { answer(false); }]];
  [ask addAction:[UIAlertAction actionWithTitle:@"Take the Arriving Ones" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) { answer(true); }]];
  [TopPage(self) presentViewController:ask animated:YES completion:nil];
}

- (void)back {
  const auto step = xenith::PhoneDoorState().step;
  if (step != LinkState::Copying && step != LinkState::Connecting) {
    [super back];
    return;
  }
  __weak ReceivePage* weakSelf = self;
  Ask(self, @"Stop the Copy?", @"The game has not arrived yet.", @"Stop", @"Stay", true, ^{ [weakSelf dismissViewControllerAnimated:YES completion:nil]; });
}

- (void)build {
  const LinkState& state = xenith::PhoneDoorState();
  [self text:@"On the other iPhone, hold a game in Xenith’s library, choose Send to Another iPhone, pick this phone and type the code."];
  [self put:Sign(xenith::PhoneDoorCode(), @"Code", self.wide, self.color, 38) height:96 gap:22];
  if (state.step != LinkState::Idle) {
    NSString *title = state.title.empty() ? @"Not Ready" : Str(state.title), *line = Str(state.text), *symbol = @"arrow.down";
    UIColor* color = self.color;
    switch (state.step) {
      case LinkState::Asking: line = [NSString stringWithFormat:@"From %@", Str(state.from)]; break;
      case LinkState::Connecting: line = @"The connection broke. Waiting for the other iPhone…"; break;
      case LinkState::Copying: line = Pace(state.here, state.size, state.speed); break;
      case LinkState::Finishing: line = @"Importing…"; break;
      case LinkState::Done: symbol = @"checkmark"; color = Hex(0x6BE38A); break;
      case LinkState::Failed: symbol = @"exclamationmark.triangle"; color = Hex(0xFF7A66); break;
      default: break;
    }
    RoomCard* card = [[RoomCard alloc] initWithSymbol:symbol color:color title:title line:line value:nil action:^{}];
    card.plain = YES;
    card.progress = state.step == LinkState::Copying ? Share(state.here, state.size) : -1;
    if (const Game* game = xenith::LibraryGame(state.game)) {
      card.picture = Cover(*game);
    }
    [self cards:@[ card ]];
  }
  [self heading:@"Good to Know"];
  [self text:@"Both phones need this version of Xenith, open in front, with Wi-Fi and Bluetooth on. They do not have to be in the same network.\n\nEverything between them is "
             @"encrypted. A copy that breaks off goes on by itself."];
}
@end

@implementation SendToPhonePage {
  const Game* _game;
  xenith::ToSend _what;
  BOOL _looked, _saves;
  std::string _phone, _code;
}

- (instancetype)initWithGame:(const Game&)game {
  self = [super initWithTitle:@"Send to Another iPhone" color:Hex(0x7C8CFF)];
  _game = &game;
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  Awake(true);
  __weak SendToPhonePage* weakSelf = self;
  xenith::LookForPhones(^{ [weakSelf rebuild]; });
  _what = xenith::WhatToSend(*_game);
  _saves = _what.saves && _what.shared.empty();
  _looked = YES;
#if XENITH_PREVIEW
  if ([NSProcessInfo.processInfo.arguments containsObject:@"--sendnow"]) {  // to the first phone found, with the code of the tests
    if (_what.saves) {
      _saves = YES;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      if (SendToPhonePage* page = weakSelf; page && !xenith::NearPhones().empty()) {
        page->_phone = xenith::NearPhones().front().name;
        [page sendWith:"123456"];
      }
    });
  }
#endif
}

- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (self.isBeingDismissed || self.presentingViewController == nil) {
    xenith::StopSending();
    xenith::StopLooking();
    Awake(false);
  }
}

- (BOOL)busy {
  const auto step = xenith::SendState().step;
  return step == LinkState::Connecting || step == LinkState::Asking || step == LinkState::Copying || step == LinkState::Finishing;
}

- (void)back {
  if (![self busy]) {
    [super back];
    return;
  }
  __weak SendToPhonePage* weakSelf = self;
  Ask(self, @"Stop the Copy?", @"The game has not arrived yet.", @"Stop", @"Stay", true, ^{ [weakSelf dismissViewControllerAnimated:YES completion:nil]; });
}

- (void)askCodeOf:(const std::string&)phone {
  _phone = phone;
  UIAlertController* ask = [UIAlertController alertControllerWithTitle:[@"Code on " stringByAppendingString:Str(phone)]
                                                               message:@"The six numbers its page From Another iPhone shows." preferredStyle:UIAlertControllerStyleAlert];
  [ask addTextFieldWithConfigurationHandler:^(UITextField* field) {
    field.keyboardType = UIKeyboardTypeNumberPad;
    field.placeholder = @"000 000";
    field.textAlignment = NSTextAlignmentCenter;
    field.font = [UIFont monospacedDigitSystemFontOfSize:22 weight:UIFontWeightSemibold];
  }];
  __weak SendToPhonePage* weakSelf = self;
  __weak UIAlertController* weakAsk = ask;
  [ask addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  UIAlertAction* send = [UIAlertAction actionWithTitle:@"Send" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
    [weakSelf sendWith:weakAsk.textFields.firstObject.text.UTF8String ?: ""];
  }];
  [ask addAction:send];
  ask.preferredAction = send;
  [self presentViewController:ask animated:YES completion:nil];
}

- (void)sendWith:(std::string)code {
  _code = code;
  __weak SendToPhonePage* weakSelf = self;
  xenith::SendToPhone(_phone, _code, *_game, _saves, ^{ [weakSelf rebuild]; });
}

- (void)build {
  __weak SendToPhonePage* weakSelf = self;
  const LinkState& state = xenith::SendState();
  const bool mine = state.title == _game->title && state.step != LinkState::Idle;
  RoomCard* card = [[RoomCard alloc] initWithSymbol:@"iphone" color:self.color title:Str(_game->title) line:@"" value:nil action:^{}];
  card.plain = YES;
  card.picture = Cover(*_game);
  card.progress = -1;
  card.line.text = [NSString stringWithFormat:@"%@%@", ByteText(_what.size), _saves ? @" and its saves" : @""];
  if (mine) {
    switch (state.step) {
      case LinkState::Connecting: card.line.text = [NSString stringWithFormat:@"Connecting to %@…", Str(_phone)]; break;
      case LinkState::Asking: card.line.text = [NSString stringWithFormat:@"Waiting for %@…", Str(_phone)]; break;
      case LinkState::Copying:
        card.line.text = Pace(state.here, state.size, state.speed);
        card.progress = Share(state.here, state.size);
        break;
      case LinkState::Finishing: card.line.text = [NSString stringWithFormat:@"%@ is importing it…", Str(_phone)]; break;
      default: card.line.text = Str(state.text); break;
    }
    if (state.step == LinkState::Failed) {
      card.line.textColor = Hex(0xFF9C8C);
    }
  }
  [self cards:@[ card ]];
  if ([self busy]) {
    [self text:@"Keep Xenith open on both phones."];
    return;
  }
  if (_what.saves) {
    [self choices:@[ @"Game and Saves", @"Game Only" ] symbols:@[ @"square.and.arrow.down.on.square", @"opticaldisc" ] chosen:_saves ? 0 : 1 action:^(NSInteger index) {
      if (SendToPhonePage* page = weakSelf) {
        page->_saves = index == 0;
        [page rebuild];
      }
    }];
    if (!_what.shared.empty()) {
      [self text:[NSString stringWithFormat:@"%@ keeps the saves of all its games together, so with this game go those of the others. On the other iPhone they take the "
                                            @"place of all saves it has for %@.", Str(_what.shared), Str(_what.shared)]];
    }
  }
  [self heading:@"Phones in Reach"];
  NSMutableArray<RoomCard*>* phones = [NSMutableArray array];
  for (const xenith::NearPhone& phone : xenith::NearPhones()) {
    const std::string name = phone.name;
    [phones addObject:[[RoomCard alloc] initWithSymbol:@"iphone.gen3" color:self.color title:Str(name) line:@"Tap to send it there" value:nil
                                                action:^{ [weakSelf askCodeOf:name]; }]];
  }
  if (phones.count) {
    [self cards:phones];
  } else {
    [self text:@"Looking… On the other iPhone, open Xenith and choose Import, From Another iPhone. It appears here."];
  }
}
@end
