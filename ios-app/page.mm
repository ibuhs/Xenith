#import "page.h"

#include <algorithm>

#import "style.h"

@implementation ButtonRow {
  UIView* _rest;  // takes what the buttons leave free
  CGFloat _needed;
}

- (instancetype)initWithButtons:(NSArray<UIButton*>*)buttons {
  self = [super initWithFrame:CGRectZero];
  self.spacing = 10;
  _needed = 10 * CGFloat(buttons.count);
  for (UIButton* button in buttons) {
    [self addArrangedSubview:button];
    UIButtonConfiguration* look = button.configuration;
    _needed += look.title ? style::ButtonWidth(look.title, look.image != nil) : button.intrinsicContentSize.width;
  }
  _rest = [UIView new];
  [self addArrangedSubview:_rest];
  return self;
}

- (void)layoutSubviews {
  const bool below = _needed > CGRectGetWidth(self.bounds);
  if (below != _rest.hidden) {
    _rest.hidden = below;
    self.axis = below ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    self.alignment = below ? UIStackViewAlignmentLeading : UIStackViewAlignmentFill;
  }
  [super layoutSubviews];
}
@end

// Cells of one size in rows, as many in each as fit.
@interface PictureGrid : UIView
@property(nonatomic, copy) NSArray<UIView*>* cells;
@end

@implementation PictureGrid {
  CGFloat _height;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat width = CGRectGetWidth(self.bounds), high = 104;
  const NSInteger across = std::max<NSInteger>(3, NSInteger(width / 76));
  const CGFloat wide = width / CGFloat(across);
  [_cells enumerateObjectsUsingBlock:^(UIView* cell, NSUInteger index, BOOL*) {
    cell.frame = CGRectMake(CGFloat(NSInteger(index) % across) * wide, CGFloat(NSInteger(index) / across) * high, wide, high - 4);
  }];
  const CGFloat height = CGFloat((NSInteger(_cells.count) + across - 1) / across) * high;
  if (height != _height) {
    _height = height;
    [self invalidateIntrinsicContentSize];
  }
}

- (CGSize)intrinsicContentSize {
  return CGSizeMake(UIViewNoIntrinsicMetric, _height ?: 104);
}
@end

@implementation RowsPage {
  UIStackView* _rows;
  UIScrollView* _scroll;
  NSMutableArray<UIControl*>* _controls;  // for the controller, top to bottom
  NSMutableArray<UIView*>* _frames;       // what is outlined for each of them
  NSInteger _focus;
}

- (instancetype)initWithTitle:(NSString*)title {
  self = [super initWithNibName:nil bundle:nil];
  self.title = title;
  _controls = [NSMutableArray array];
  _frames = [NSMutableArray array];
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  self.modalPresentationStyle = UIModalPresentationPageSheet;
  return self;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
  return UIInterfaceOrientationMaskAllButUpsideDown;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = style::Panel();
  UILabel* title = style::Label(style::Display(22), UIColor.whiteColor);
  title.text = self.title;
  title.accessibilityTraits |= UIAccessibilityTraitHeader;
  __weak RowsPage* weakSelf = self;
  UIButton* close = [UIButton buttonWithType:UIButtonTypeClose
                               primaryAction:[UIAction actionWithHandler:^(UIAction*) {
                                 [weakSelf dismissViewControllerAnimated:YES completion:nil];
                               }]];
  close.translatesAutoresizingMaskIntoConstraints = NO;
  _scroll = [UIScrollView new];
  _scroll.translatesAutoresizingMaskIntoConstraints = NO;
  _rows = [UIStackView new];
  _rows.translatesAutoresizingMaskIntoConstraints = NO;
  _rows.axis = UILayoutConstraintAxisVertical;
  _rows.spacing = 8;
  [_scroll addSubview:_rows];
  for (UIView* view in @[ title, _scroll, close ]) {
    [self.view addSubview:view];
  }
  UILayoutGuide* safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [title.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24],
    [title.centerYAnchor constraintEqualToAnchor:close.centerYAnchor],
    [close.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16],
    [close.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
    [_scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
    [_scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
    [_scroll.topAnchor constraintEqualToAnchor:close.bottomAnchor constant:10],
    [_scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    [_rows.leadingAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.leadingAnchor],
    [_rows.trailingAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.trailingAnchor],
    [_rows.topAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.topAnchor],
    [_rows.bottomAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.bottomAnchor constant:-28],
    [_rows.widthAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.widthAnchor],
  ]];
  [self reload];
}

- (void)build {
}

- (void)reload {
  if (!_rows) {
    return;
  }
  for (UIView* view in _rows.arrangedSubviews) {
    [view removeFromSuperview];
  }
  [_controls removeAllObjects];
  [_frames removeAllObjects];
  [self build];
  _focus = std::clamp<NSInteger>(_focus, 0, std::max<NSInteger>(0, NSInteger(_controls.count) - 1));
  [self outline:NO];
}

- (UIView*)inset:(UIView*)view {
  UIStackView* box = [[UIStackView alloc] initWithArrangedSubviews:@[ view ]];
  box.layoutMargins = UIEdgeInsetsMake(0, 8, 0, 8);
  box.layoutMarginsRelativeArrangement = YES;
  return box;
}

- (void)section:(NSString*)name note:(NSString*)note {
  UILabel* title = style::Label(style::Text(13, UIFontWeightSemibold), style::Accent());
  title.text = name;
  title.accessibilityTraits |= UIAccessibilityTraitHeader;
  UIView* box = [self inset:title];
  if (UIView* last = _rows.arrangedSubviews.lastObject) {
    [_rows setCustomSpacing:26 afterView:last];
  }
  [_rows addArrangedSubview:box];
  if (note) {
    [_rows setCustomSpacing:3 afterView:box];
    [self text:note];
  }
}

- (void)text:(NSString*)text {
  UILabel* label = style::Label(style::Text(13), style::Quiet(), 0);
  label.text = text;
  [_rows addArrangedSubview:[self inset:label]];
}

- (void)view:(UIView*)view {
  [_rows addArrangedSubview:[self inset:view]];
}

- (UIStackView*)name:(NSString*)name line:(NSString*)line {
  UILabel* title = style::Label(style::Text(16, UIFontWeightMedium), UIColor.whiteColor, 0);
  title.text = name;
  UIStackView* text = [[UIStackView alloc] initWithArrangedSubviews:@[ title ]];
  text.axis = UILayoutConstraintAxisVertical;
  text.spacing = 2;
  if (line) {
    UILabel* label = style::Label(style::Text(13), style::Quiet(), 0);
    label.text = line;
    [text addArrangedSubview:label];
  }
  return text;
}

- (void)addRow:(UIStackView*)row control:(UIControl*)control frame:(UIView*)frame {
  row.spacing = 16;
  row.alignment = UIStackViewAlignmentCenter;
  row.layoutMargins = UIEdgeInsetsMake(8, 8, 8, 8);
  row.layoutMarginsRelativeArrangement = YES;
  frame.layer.cornerRadius = 14;
  frame.layer.cornerCurve = kCACornerCurveContinuous;
  [_rows addArrangedSubview:frame];
  [_controls addObject:control];
  [_frames addObject:frame];
}

- (void)row:(NSString*)name help:(NSString*)help choices:(NSArray<NSString*>*)choices chosen:(NSInteger)chosen
     action:(void (^)(NSInteger))action {
  UISegmentedControl* control = [[UISegmentedControl alloc] initWithItems:choices];
  control.selectedSegmentIndex = chosen;
  control.accessibilityLabel = name;
  control.selectedSegmentTintColor = style::Accent();
  [control setTitleTextAttributes:@{NSForegroundColorAttributeName : style::Ink()} forState:UIControlStateSelected];
  [control addAction:[UIAction actionWithHandler:^(UIAction* event) {
    action(((UISegmentedControl*)event.sender).selectedSegmentIndex);
  }] forControlEvents:UIControlEventValueChanged];
  [control.widthAnchor constraintEqualToConstant:choices.count > 2 ? 160 : 132].active = YES;
  [control.heightAnchor constraintEqualToConstant:36].active = YES;
  UIStackView* row = [[UIStackView alloc] initWithArrangedSubviews:@[ [self name:name line:help], control ]];
  [self addRow:row control:control frame:row];
}

- (void)item:(NSString*)name line:(NSString*)line value:(NSString*)value image:(UIImage*)image
      action:(void (^)(void))action {
  UIControl* control = [UIControl new];
  UIStackView* row = [UIStackView new];
  row.userInteractionEnabled = NO;
  row.translatesAutoresizingMaskIntoConstraints = NO;
  if (image) {
    UIImageView* picture = [[UIImageView alloc] initWithImage:image];
    picture.contentMode = UIViewContentModeScaleAspectFill;
    picture.clipsToBounds = YES;
    picture.layer.cornerRadius = 8;
    picture.layer.cornerCurve = kCACornerCurveContinuous;
    [picture.widthAnchor constraintEqualToConstant:44].active = YES;
    [picture.heightAnchor constraintEqualToConstant:44].active = YES;
    [row addArrangedSubview:picture];
  }
  [row addArrangedSubview:[self name:name line:line]];
  UILabel* amount = style::Label(style::Text(15), style::Quiet());
  amount.text = value;
  [amount setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
  [amount setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
  [row addArrangedSubview:amount];
  UIImageView* more = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
  more.tintColor = style::Quiet();
  more.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightSemibold];
  [more setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
  [row addArrangedSubview:more];
  [control addSubview:row];
  [NSLayoutConstraint activateConstraints:@[
    [row.leadingAnchor constraintEqualToAnchor:control.leadingAnchor],
    [row.trailingAnchor constraintEqualToAnchor:control.trailingAnchor],
    [row.topAnchor constraintEqualToAnchor:control.topAnchor],
    [row.bottomAnchor constraintEqualToAnchor:control.bottomAnchor],
  ]];
  control.isAccessibilityElement = YES;
  control.accessibilityTraits = UIAccessibilityTraitButton;
  NSMutableArray<NSString*>* spoken = [NSMutableArray arrayWithObject:name];
  for (NSString* part in @[ line ?: @"", value ?: @"" ]) {
    if (part.length) {
      [spoken addObject:part];
    }
  }
  control.accessibilityLabel = [spoken componentsJoinedByString:@", "];
  UIAction* open = [UIAction actionWithHandler:^(UIAction*) { action(); }];
  [control addAction:open forControlEvents:UIControlEventTouchUpInside];
  [control addAction:open forControlEvents:UIControlEventPrimaryActionTriggered];
  [self addRow:row control:control frame:control];
}

- (void)buttons:(NSArray<UIButton*>*)buttons {
  [_rows addArrangedSubview:[self inset:[[ButtonRow alloc] initWithButtons:buttons]]];
  [_controls addObjectsFromArray:buttons];
  [_frames addObjectsFromArray:buttons];
}

- (void)pictures:(NSArray<UIImage*>*)pictures names:(NSArray<NSString*>*)names chosen:(NSInteger)chosen
          action:(void (^)(NSInteger))action {
  PictureGrid* grid = [PictureGrid new];
  NSMutableArray<UIControl*>* cells = [NSMutableArray array];
  for (NSUInteger index = 0; index < pictures.count; ++index) {
    const bool on = NSInteger(index) == chosen;
    UIControl* cell = [UIControl new];
    cell.layer.cornerRadius = 14;
    cell.layer.cornerCurve = kCACornerCurveContinuous;
    UIView* ring = [UIView new];
    ring.userInteractionEnabled = NO;
    ring.translatesAutoresizingMaskIntoConstraints = NO;
    ring.layer.cornerRadius = 18;
    ring.layer.cornerCurve = kCACornerCurveContinuous;
    ring.layer.borderColor = style::Accent().CGColor;
    ring.layer.borderWidth = on ? 3 : 0;
    UIImageView* picture = [[UIImageView alloc] initWithImage:pictures[index]];
    picture.translatesAutoresizingMaskIntoConstraints = NO;
    picture.clipsToBounds = YES;
    picture.layer.cornerRadius = 14;
    picture.layer.cornerCurve = kCACornerCurveContinuous;
    picture.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.14].CGColor;
    picture.layer.borderWidth = 1 / UIScreen.mainScreen.scale;
    UILabel* name = style::Label(style::Text(12, on ? UIFontWeightSemibold : UIFontWeightRegular), on ? style::Accent() : style::Quiet());
    name.translatesAutoresizingMaskIntoConstraints = NO;
    name.text = names[index];
    name.numberOfLines = 1;
    name.textAlignment = NSTextAlignmentCenter;
    name.adjustsFontSizeToFitWidth = YES;
    name.minimumScaleFactor = 0.7;
    for (UIView* view in @[ ring, picture, name ]) {
      [cell addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
      [ring.centerXAnchor constraintEqualToAnchor:cell.centerXAnchor],
      [ring.topAnchor constraintEqualToAnchor:cell.topAnchor constant:4],
      [ring.widthAnchor constraintEqualToConstant:70],
      [ring.heightAnchor constraintEqualToConstant:70],
      [picture.centerXAnchor constraintEqualToAnchor:ring.centerXAnchor],
      [picture.centerYAnchor constraintEqualToAnchor:ring.centerYAnchor],
      [picture.widthAnchor constraintEqualToConstant:60],
      [picture.heightAnchor constraintEqualToConstant:60],
      [name.topAnchor constraintEqualToAnchor:ring.bottomAnchor constant:2],
      [name.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4],
      [name.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-4],
    ]];
    cell.isAccessibilityElement = YES;
    cell.accessibilityLabel = names[index];
    cell.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
    UIAction* choose = [UIAction actionWithHandler:^(UIAction*) { action(NSInteger(index)); }];
    [cell addAction:choose forControlEvents:UIControlEventTouchUpInside];
    [cell addAction:choose forControlEvents:UIControlEventPrimaryActionTriggered];
    [grid addSubview:cell];
    [cells addObject:cell];
  }
  grid.cells = cells;
  [_rows addArrangedSubview:grid];
  [_controls addObjectsFromArray:cells];
  [_frames addObjectsFromArray:cells];
}

// From a cell of a grid: the nearest one in the row above or below, or -1.
- (NSInteger)from:(NSInteger)now down:(BOOL)down {
  const CGRect here = [_frames[NSUInteger(now)] convertRect:_frames[NSUInteger(now)].bounds toView:_rows];
  NSInteger best = -1;
  CGFloat least = CGFLOAT_MAX;
  for (NSInteger index = 0; index < NSInteger(_frames.count); ++index) {
    const CGRect there = [_frames[NSUInteger(index)] convertRect:_frames[NSUInteger(index)].bounds toView:_rows];
    const CGFloat away = (CGRectGetMidY(there) - CGRectGetMidY(here)) * (down ? 1 : -1);
    const CGFloat far = away * 100 + std::abs(CGRectGetMidX(there) - CGRectGetMidX(here));
    if (away > 8 && far < least) {
      least = far;
      best = index;
    }
  }
  return best;
}

// Up and down move between the rows, left and right change one. B closes the page.
- (void)press:(PadButton)button {
  const NSInteger count = NSInteger(_controls.count);
  if (button == PadB || button == PadMenu) {
    [self dismissViewControllerAnimated:YES completion:nil];
    return;
  }
  if (count == 0) {
    return;
  }
  UIControl* control = _controls[NSUInteger(_focus)];
  UISegmentedControl* choice = [control isKindOfClass:UISegmentedControl.class] ? (UISegmentedControl*)control : nil;
  if (button == PadUp || button == PadDown) {
    if ([control.superview isKindOfClass:PictureGrid.class]) {
      const NSInteger next = [self from:_focus down:button == PadDown];
      _focus = next < 0 ? _focus : next;
    } else {
      _focus = std::clamp<NSInteger>(_focus + (button == PadDown ? 1 : -1), 0, count - 1);
    }
    [self showFocus];
  } else if (choice && (button == PadLeft || button == PadRight || button == PadA)) {
    const NSInteger choices = NSInteger(choice.numberOfSegments), now = choice.selectedSegmentIndex;
    const NSInteger next = now == UISegmentedControlNoSegment ? 0
        : button == PadA ? (now + 1) % choices
                         : std::clamp<NSInteger>(now + (button == PadRight ? 1 : -1), 0, choices - 1);
    if (next != now) {
      choice.selectedSegmentIndex = next;
      [choice sendActionsForControlEvents:UIControlEventValueChanged];
    }
  } else if (!choice && (button == PadLeft || button == PadRight)) {
    _focus = std::clamp<NSInteger>(_focus + (button == PadRight ? 1 : -1), 0, count - 1);
    [self showFocus];
  } else if (button == PadA) {
    [control sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
  }
}

- (void)showFocus {
  [self outline:YES];
}

- (void)outline:(BOOL)follow {
  const BOOL shown = ControllerInput.connected;
  [_frames enumerateObjectsUsingBlock:^(UIView* frame, NSUInteger index, BOOL*) {
    const BOOL focused = shown && NSInteger(index) == self->_focus;
    if ([frame isKindOfClass:UIButton.class]) {
      style::Outline((UIButton*)frame, focused);
    } else {
      frame.layer.borderColor = UIColor.whiteColor.CGColor;
      frame.layer.borderWidth = focused ? 2 : 0;
    }
    if (focused && follow) {
      [self.view layoutIfNeeded];
      [self->_scroll scrollRectToVisible:CGRectInset([frame convertRect:frame.bounds toView:self->_scroll], 0, -40)
                                animated:YES];
    }
  }];
}
@end
