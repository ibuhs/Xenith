// The menu over a game, and the settings in the library: pages of rows, for touch and for a controller.
#import "xbox.h"

@implementation XboxRow
+ (XboxRow*)heading:(NSString*)title {
  XboxRow* row = [self new];
  row.title = title;
  row.heading = YES;
  return row;
}
+ (XboxRow*)title:(NSString*)title symbol:(NSString*)symbol value:(NSString*)value action:(void (^)(void))action {
  XboxRow* row = [self new];
  row.title = title;
  row.symbol = symbol;
  row.value = value;
  row.action = action;
  return row;
}
@end

@implementation XboxPage
+ (XboxPage*)title:(NSString*)title rows:(NSArray<XboxRow*>* (^)(void))rows {
  XboxPage* page = [self new];
  page.title = title;
  page.rows = rows;
  return page;
}
@end

@interface XboxRowView : UIControl
@end
@implementation XboxRowView
- (instancetype)initWithRow:(XboxRow*)row focus:(BOOL)focus {
  self = [super init];
  UIColor* const ink = focus ? UIColor.blackColor : row.danger ? [UIColor colorWithRed:1 green:0.45 blue:0.42 alpha:1] : UIColor.whiteColor;
  UILabel* title = [UILabel new];
  title.text = row.title;
  title.numberOfLines = 0;
  title.adjustsFontForContentSizeCategory = NO;
  title.font = [UIFont systemFontOfSize:row.heading ? 13 : 16 weight:row.heading ? UIFontWeightRegular : UIFontWeightSemibold];
  title.textColor = row.heading ? [UIColor colorWithWhite:1 alpha:0.6] : ink;
  UIStackView* words = [[UIStackView alloc] initWithArrangedSubviews:@[ title ]];
  words.axis = UILayoutConstraintAxisVertical;
  words.spacing = 2;
  if (row.detail.length) {
    UILabel* detail = [UILabel new];
    detail.text = row.detail;
    detail.numberOfLines = 0;
    detail.font = [UIFont systemFontOfSize:12];
    detail.textColor = [ink colorWithAlphaComponent:0.62];
    [words addArrangedSubview:detail];
  }
  UIStackView* line = [[UIStackView alloc] initWithArrangedSubviews:@[ words ]];
  line.alignment = UIStackViewAlignmentCenter;
  line.spacing = 12;
  line.userInteractionEnabled = NO;
  line.translatesAutoresizingMaskIntoConstraints = NO;
  if (row.symbol) {
    UIImageView* sign = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:row.symbol]];
    sign.contentMode = UIViewContentModeScaleAspectFit;
    sign.tintColor = ink;
    [sign.widthAnchor constraintEqualToConstant:24].active = YES;
    [sign.heightAnchor constraintEqualToConstant:21].active = YES;
    [line insertArrangedSubview:sign atIndex:0];
  }
  if (row.value) {
    UILabel* value = [UILabel new];
    value.text = row.value;
    value.font = [UIFont systemFontOfSize:14];
    value.textColor = [ink colorWithAlphaComponent:0.7];
    [value setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [value setContentCompressionResistancePriority:760 forAxis:UILayoutConstraintAxisHorizontal];
    [line addArrangedSubview:value];
  }
  if (row.on) {
    UISwitch* toggle = [UISwitch new];
    toggle.on = row.on.boolValue;
    toggle.isAccessibilityElement = NO;
    [toggle setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [toggle setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [line addArrangedSubview:toggle];
  }
  [self addSubview:line];
  const CGFloat above = row.heading ? 8 : 10, below = row.heading ? 2 : 10;
  [NSLayoutConstraint activateConstraints:@[
    [line.topAnchor constraintEqualToAnchor:self.topAnchor constant:above],
    [line.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-below],
    [line.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:row.heading ? 6 : 14],
    [line.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:row.heading ? -6 : -14],
  ]];
  self.isAccessibilityElement = YES;
  self.accessibilityLabel = row.title;
  self.accessibilityHint = row.detail;
  if (row.heading || !row.action) {
    self.userInteractionEnabled = NO;
    self.accessibilityTraits = row.heading ? UIAccessibilityTraitHeader : UIAccessibilityTraitStaticText;
    self.accessibilityValue = row.value;
    return self;
  }
  [self.heightAnchor constraintGreaterThanOrEqualToConstant:46].active = YES;
  self.backgroundColor = focus ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.08];
  self.layer.cornerRadius = 12;
  self.layer.cornerCurve = kCACornerCurveContinuous;
  self.accessibilityTraits = UIAccessibilityTraitButton;
  self.accessibilityValue = row.on ? (row.on.boolValue ? @"On" : @"Off") : row.value;
  void (^action)(void) = row.action;
  [self addAction:[UIAction actionWithHandler:^(UIAction*) { action(); }] forControlEvents:UIControlEventTouchUpInside];
  return self;
}
- (void)setHighlighted:(BOOL)highlighted {
  [super setHighlighted:highlighted];
  self.alpha = highlighted ? 0.6 : 1;
}
@end

@implementation XboxMenu {
  void (^_closed)(void);
  UIButton* _back;
  UILabel* _title;
  UIStackView* _list;
  UIScrollView* _scroll;
  NSMutableArray<XboxPage*>* _pages;
  NSMutableArray<NSNumber*>* _places;  // where the controller was on the pages below
  NSArray<XboxRow*>* _rows;
  NSInteger _at;
  BOOL _pad;  // a controller moves through it
  uint32_t _held;
  CFTimeInterval _again;
}

- (instancetype)initWithPage:(XboxPage*)page closed:(void (^)(void))closed {
  self = [super initWithFrame:CGRectZero];
  _closed = [closed copy];
  _pages = [NSMutableArray arrayWithObject:page];
  _places = [NSMutableArray array];
  _held = ~0u;  // what is still held from before it was opened does nothing
  self.accessibilityViewIsModal = YES;
  self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
  UIView* card = [UIView new];
  card.translatesAutoresizingMaskIntoConstraints = NO;
  card.backgroundColor = [UIColor colorWithWhite:0.09 alpha:0.98];
  card.layer.cornerRadius = 22;
  card.layer.cornerCurve = kCACornerCurveContinuous;
  card.clipsToBounds = YES;
  [self addSubview:card];
  __weak XboxMenu* weakSelf = self;
  _back = [self round:@"chevron.left" name:@"Back" does:^{ [weakSelf pop]; }];
  UIButton* close = [self round:@"xmark" name:@"Close Menu" does:^{ [weakSelf close]; }];
  _title = [UILabel new];
  _title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
  _title.textColor = UIColor.whiteColor;
  _title.textAlignment = NSTextAlignmentCenter;
  _title.numberOfLines = 2;
  _title.adjustsFontSizeToFitWidth = YES;
  _title.minimumScaleFactor = 0.7;
  UIStackView* top = [[UIStackView alloc] initWithArrangedSubviews:@[ _back, _title, close ]];
  top.alignment = UIStackViewAlignmentCenter;
  top.spacing = 8;
  _scroll = [UIScrollView new];
  _list = [UIStackView new];
  _list.axis = UILayoutConstraintAxisVertical;
  _list.spacing = 5;
  for (UIView* view in @[ top, _scroll, _list ]) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
  }
  [card addSubview:top];
  [card addSubview:_scroll];
  [_scroll addSubview:_list];
  UILayoutGuide* safe = self.safeAreaLayoutGuide;
  NSLayoutConstraint* wide = [card.widthAnchor constraintEqualToConstant:500];
  NSLayoutConstraint* tall = [_scroll.heightAnchor constraintEqualToAnchor:_list.heightAnchor];
  wide.priority = UILayoutPriorityDefaultHigh;
  tall.priority = UILayoutPriorityDefaultHigh - 50;  // below what keeps a label from being squeezed
  [NSLayoutConstraint activateConstraints:@[
    wide, tall,
    [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
    [card.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
    [card.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-20],
    [card.heightAnchor constraintLessThanOrEqualToAnchor:safe.heightAnchor constant:-16],
    [top.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
    [top.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14],
    [top.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14],
    [top.heightAnchor constraintEqualToConstant:38],
    [_scroll.topAnchor constraintEqualToAnchor:top.bottomAnchor constant:10],
    [_scroll.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
    [_scroll.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14],
    [_scroll.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14],
    [_list.topAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.topAnchor],
    [_list.bottomAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.bottomAnchor],
    [_list.leadingAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.leadingAnchor],
    [_list.trailingAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.trailingAnchor],
    [_list.widthAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.widthAnchor],
  ]];
  [self reload];
  return self;
}

- (UIButton*)round:(NSString*)symbol name:(NSString*)name does:(void (^)(void))action {
  UIButtonConfiguration* look = [UIButtonConfiguration filledButtonConfiguration];
  look.image = [UIImage systemImageNamed:symbol];
  look.baseBackgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
  look.baseForegroundColor = UIColor.whiteColor;
  look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
  look.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightBold];
  UIButton* button = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction*) { action(); }]];
  button.accessibilityLabel = name;
  [button.widthAnchor constraintEqualToConstant:38].active = YES;
  [button.heightAnchor constraintEqualToConstant:34].active = YES;
  return button;
}

- (void)push:(XboxPage*)page {
  [_pages addObject:page];
  [_places addObject:@(_at)];
  _at = 0;
  [self reload];
  [_scroll setContentOffset:CGPointZero animated:NO];
  UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, _title);
}

- (void)pop {
  if (_pages.count < 2) {
    [self close];
    return;
  }
  [_pages removeLastObject];
  _at = _places.lastObject.integerValue;
  [_places removeLastObject];
  [self reload];
}

- (void)close {
  if (void (^closed)(void) = _closed) {
    _closed = nil;
    closed();
  }
}

- (void)say:(NSString*)text {
  [self reload];
  _title.text = text;
  UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);
}

- (BOOL)takesFocus:(NSInteger)i { return _rows[NSUInteger(i)].action != nil; }

- (void)reload {
  XboxPage* page = _pages.lastObject;
  _rows = page.rows();
  const NSInteger count = NSInteger(_rows.count);
  _at = std::clamp<NSInteger>(_at, 0, MAX(0, count - 1));
  while (_at < count - 1 && ![self takesFocus:_at]) {
    ++_at;
  }
  _back.hidden = _pages.count < 2;
  _title.text = page.title;
  for (UIView* view in _list.arrangedSubviews) {
    [view removeFromSuperview];
  }
  for (NSInteger i = 0; i < count; ++i) {
    [_list addArrangedSubview:[[XboxRowView alloc] initWithRow:_rows[NSUInteger(i)] focus:_pad && i == _at && [self takesFocus:i]]];
  }
  if (_pad && count) {
    UIView* view = _list.arrangedSubviews[NSUInteger(_at)];
    __weak UIScrollView* scroll = _scroll;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (view.window) {
        [scroll scrollRectToVisible:CGRectInset([view convertRect:view.bounds toView:scroll], 0, -24) animated:NO];
      }
    });
  }
}

- (void)pads:(const xbox::Pads&)pads {
  if ((pads.count > 0) != _pad) {
    _pad = pads.count > 0;
    [self reload];
  }
  uint32_t now = 0;
  for (int i = 0; i < pads.count; ++i) {
    const XboxPad& pad = pads.pads[i];
    now |= pad.buttons;
    now |= pad.left_y > 16000 ? XBOX_PAD_UP : pad.left_y < -16000 ? XBOX_PAD_DOWN : 0;
  }
  const CFTimeInterval time = CACurrentMediaTime();
  uint32_t pressed = now & ~_held;
  const uint32_t moves = now & (XBOX_PAD_UP | XBOX_PAD_DOWN);
  if (pressed & (XBOX_PAD_UP | XBOX_PAD_DOWN)) {
    _again = time + 0.4;
  } else if (moves && (_held & moves) == moves && time > _again) {  // held: on it goes
    pressed |= moves;
    _again = time + 0.12;
  }
  _held = now;
  const NSInteger count = NSInteger(_rows.count);
  if (pressed & XBOX_PAD_B) {
    [self pop];
  } else if (pressed & XBOX_PAD_START) {
    [self close];
  } else if (pressed & XBOX_PAD_A) {
    if (count && [self takesFocus:_at]) {
      _rows[NSUInteger(_at)].action();
    }
  } else if (pressed & (XBOX_PAD_UP | XBOX_PAD_DOWN)) {
    const NSInteger step = pressed & XBOX_PAD_UP ? -1 : 1;
    for (NSInteger at = _at + step; at >= 0 && at < count; at += step) {
      if ([self takesFocus:at]) {
        _at = at;
        [self reload];
        break;
      }
    }
  }
}

- (BOOL)accessibilityPerformEscape {
  [self pop];
  return YES;
}
@end
