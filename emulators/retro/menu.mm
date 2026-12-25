#import "menu.h"

#include <dlfcn.h>

#import <PDFKit/PDFKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "controls.h"
#import "discs.h"
#import "picture.h"

using namespace xr;

@implementation RetroMenuRow
+ (RetroMenuRow*)heading:(NSString*)title {
  RetroMenuRow* row = [self new];
  row.title = title;
  row.heading = YES;
  return row;
}
+ (RetroMenuRow*)title:(NSString*)title symbol:(NSString*)symbol value:(NSString*)value action:(void (^)(void))action {
  RetroMenuRow* row = [self new];
  row.title = title;
  row.value = value;
  row.image = symbol ? [UIImage systemImageNamed:symbol] : nil;
  row.action = action;
  return row;
}
+ (RetroMenuRow*)title:(NSString*)title on:(bool)on action:(void (^)(void))action {
  RetroMenuRow* row = [self title:title symbol:nil value:nil action:action];
  row.on = @(on);
  return row;
}
+ (RetroMenuRow*)choice:(NSString*)title checked:(bool)checked action:(void (^)(void))action {
  RetroMenuRow* row = [self title:title symbol:nil value:nil action:action];
  row.checked = checked;
  return row;
}
@end

@implementation RetroPage
+ (RetroPage*)title:(NSString*)title rows:(NSArray<RetroMenuRow*>* (^)(void))rows {
  RetroPage* page = [self new];
  page.title = title;
  page.rows = rows;
  return page;
}
@end

#pragma mark - The menu itself

static __weak RetroMenu* g_current;

@implementation RetroMenu {
  __weak UIViewController* _host;
  void (^_closed)(void);
  UIView* _card;
  UIButton* _back;
  UILabel* _title;
  UIStackView* _list;
  UIScrollView* _scroll;
  NSLayoutConstraint *_middle, *_low, *_tall, *_half;
  NSMutableArray<RetroPage*>* _pages;
  NSMutableArray<NSNumber*>* _places;  // where the controller was on the pages below
  NSArray<RetroMenuRow*>* _rows;
  NSMutableArray<UIView*>* _views;  // of the rows
  NSInteger _at;
  NSString* _note;
}

+ (RetroMenu*)current {
  return g_current;
}
- (UIViewController*)host {
  return _host;
}

- (instancetype)initWithHost:(UIViewController*)host page:(RetroPage*)page closed:(void (^)(void))closed {
  self = [super initWithFrame:host.view.bounds];
  g_current = self;
  _host = host;
  _closed = [closed copy];
  _pages = [NSMutableArray arrayWithObject:page];
  _places = [NSMutableArray array];
  self.accessibilityViewIsModal = YES;
  _card = [UIView new];
  _card.translatesAutoresizingMaskIntoConstraints = NO;
  _card.backgroundColor = [UIColor colorWithWhite:0.09 alpha:0.98];
  _card.layer.cornerRadius = 22;
  _card.layer.cornerCurve = kCACornerCurveContinuous;
  _card.clipsToBounds = YES;
  [self addSubview:_card];
  __weak RetroMenu* weakSelf = self;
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
  top.translatesAutoresizingMaskIntoConstraints = NO;
  [_card addSubview:top];
  _scroll = [UIScrollView new];
  _scroll.translatesAutoresizingMaskIntoConstraints = NO;
  [_card addSubview:_scroll];
  _list = [UIStackView new];
  _list.translatesAutoresizingMaskIntoConstraints = NO;
  _list.axis = UILayoutConstraintAxisVertical;
  _list.spacing = 5;
  [_scroll addSubview:_list];
  UILayoutGuide* safe = self.safeAreaLayoutGuide;
  NSLayoutConstraint* wide = [_card.widthAnchor constraintEqualToConstant:500];
  _tall = [_scroll.heightAnchor constraintEqualToAnchor:_list.heightAnchor];
  wide.priority = UILayoutPriorityDefaultHigh;
  _tall.priority = UILayoutPriorityDefaultHigh - 50;  // below what keeps a label from being squeezed
  _middle = [_card.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor];
  _low = [_card.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8];
  _half = [_card.heightAnchor constraintLessThanOrEqualToAnchor:self.heightAnchor multiplier:0.42];
  [NSLayoutConstraint activateConstraints:@[
    wide, _tall,
    [_card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
    [_card.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-20],
    [_card.heightAnchor constraintLessThanOrEqualToAnchor:safe.heightAnchor constant:-16],
    [top.topAnchor constraintEqualToAnchor:_card.topAnchor constant:12],
    [top.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:14],
    [top.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-14],
    [top.heightAnchor constraintEqualToConstant:38],
    [_scroll.topAnchor constraintEqualToAnchor:top.bottomAnchor constant:10],
    [_scroll.bottomAnchor constraintEqualToAnchor:_card.bottomAnchor constant:-14],
    [_scroll.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:14],
    [_scroll.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-14],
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

- (void)push:(RetroPage*)page {
  if (!page) {
    return;
  }
  [_pages addObject:page];
  [_places addObject:@(_at)];
  _at = 0;
  _note = nil;
  [self reload];
  [_scroll setContentOffset:CGPointZero animated:NO];
}

- (void)pop {
  if (_pages.count < 2) {
    [self close];
    return;
  }
  [_pages removeLastObject];
  _at = _places.lastObject.integerValue;
  [_places removeLastObject];
  _note = nil;
  [self reload];
}

- (void)close {
  if (_closed) {
    void (^closed)(void) = _closed;
    _closed = nil;
    closed();
  }
}

- (void)say:(NSString*)note {
  _note = note;
  [self reload];
  UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, note);
}

- (NSInteger)columns {
  return _pages.lastObject.tiles ? 4 : 1;
}

- (UIView*)tileFor:(RetroMenuRow*)row on:(bool)on {
  UIButtonConfiguration* look = [UIButtonConfiguration filledButtonConfiguration];
  look.title = row.title;
  look.image = row.image;
  look.imagePlacement = NSDirectionalRectEdgeTop;
  look.imagePadding = 6;
  look.titleAlignment = UIButtonConfigurationTitleAlignmentCenter;
  look.contentInsets = NSDirectionalEdgeInsetsMake(8, 2, 8, 2);
  look.titleLineBreakMode = NSLineBreakByTruncatingTail;
  look.subtitle = row.value;
  look.background.cornerRadius = 14;
  look.baseBackgroundColor = on ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.08];
  look.baseForegroundColor = on ? UIColor.blackColor : UIColor.whiteColor;
  look.titleTextAttributesTransformer = ^(NSDictionary<NSAttributedStringKey, id>* text) {
    NSMutableDictionary* own = [text mutableCopy];
    own[NSFontAttributeName] = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    return own;
  };
  look.subtitleTextAttributesTransformer = ^(NSDictionary<NSAttributedStringKey, id>* text) {
    NSMutableDictionary* own = [text mutableCopy];
    own[NSFontAttributeName] = [UIFont systemFontOfSize:10];
    own[NSForegroundColorAttributeName] = [UIColor colorWithWhite:on ? 0 : 1 alpha:0.6];
    return own;
  };
  void (^action)(void) = row.action;
  UIButton* button = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction*) { action(); }]];
  button.accessibilityLabel = row.title;
  button.accessibilityValue = row.value;
  [button.heightAnchor constraintEqualToConstant:78].active = YES;
  return button;
}

- (UIView*)viewFor:(RetroMenuRow*)row on:(bool)on {
  UIColor* ink = on ? UIColor.blackColor : UIColor.whiteColor;
  UILabel* title = [UILabel new];
  title.text = row.title;
  title.numberOfLines = 0;
  title.font = [UIFont systemFontOfSize:row.heading ? 13 : 16 weight:row.heading ? UIFontWeightRegular : UIFontWeightSemibold];
  title.textColor = row.heading ? [UIColor colorWithWhite:1 alpha:0.6] : ink;
  if (row.heading) {
    UIStackView* box = [[UIStackView alloc] initWithArrangedSubviews:@[ title ]];
    box.layoutMarginsRelativeArrangement = YES;
    box.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(8, 6, 2, 6);
    return box;
  }
  UIStackView* words = [[UIStackView alloc] initWithArrangedSubviews:@[ title ]];
  words.axis = UILayoutConstraintAxisVertical;
  words.spacing = 2;
  words.alignment = UIStackViewAlignmentFill;
  if (row.detail.length) {
    UILabel* detail = [UILabel new];
    detail.text = row.detail;
    detail.numberOfLines = 4;
    detail.font = [UIFont systemFontOfSize:12];
    detail.textColor = [ink colorWithAlphaComponent:0.6];
    [words addArrangedSubview:detail];
  }
  UIStackView* line = [[UIStackView alloc] initWithArrangedSubviews:@[ words ]];
  line.alignment = UIStackViewAlignmentCenter;
  line.spacing = 12;
  if (row.image) {
    UIImageView* image = [[UIImageView alloc] initWithImage:row.image];
    image.contentMode = UIViewContentModeScaleAspectFit;
    image.tintColor = ink;
    if (row.large) {
      image.layer.cornerRadius = 6;
      image.clipsToBounds = YES;
    }
    [image.widthAnchor constraintEqualToConstant:row.large ? 84 : 24].active = YES;
    [image.heightAnchor constraintEqualToConstant:row.large ? 72 : 22].active = YES;
    [line insertArrangedSubview:image atIndex:0];
  }
  const bool slides = row.most > row.least;
  if (row.value || slides) {
    UILabel* value = [UILabel new];
    value.text = row.value;
    value.font = [UIFont systemFontOfSize:14];
    value.textColor = [ink colorWithAlphaComponent:0.6];
    value.textAlignment = NSTextAlignmentRight;
    value.tag = 77;
    [value setContentCompressionResistancePriority:740 forAxis:UILayoutConstraintAxisHorizontal];
    [value setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [line addArrangedSubview:value];
  }
  if (row.on) {
    UISwitch* toggle = [UISwitch new];
    toggle.on = row.on.boolValue;
    toggle.userInteractionEnabled = NO;  // the row is the button
    toggle.isAccessibilityElement = NO;
    [toggle setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [toggle setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [line addArrangedSubview:toggle];
  }
  if (row.checked) {
    UIImageView* check = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark"]];
    check.tintColor = on ? UIColor.blackColor : UIColor.systemGreenColor;
    [check setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [check setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [line addArrangedSubview:check];
  }
  line.userInteractionEnabled = NO;
  UIStackView* all = [[UIStackView alloc] initWithArrangedSubviews:@[ line ]];
  all.axis = UILayoutConstraintAxisVertical;
  all.spacing = 4;
  all.translatesAutoresizingMaskIntoConstraints = NO;
  UIControl* button = [UIControl new];
  button.backgroundColor = on ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.08];
  button.layer.cornerRadius = 12;
  button.isAccessibilityElement = !slides;
  button.accessibilityLabel = row.title;
  button.accessibilityTraits = UIAccessibilityTraitButton | (row.checked ? UIAccessibilityTraitSelected : 0);
  button.accessibilityValue = row.on ? (row.on.boolValue ? @"On" : @"Off") : row.value;
  void (^action)(void) = row.action;
  if (action) {
    [button addAction:[UIAction actionWithHandler:^(UIAction*) { action(); }] forControlEvents:UIControlEventTouchUpInside];
  }
  [button addSubview:all];
  if (slides) {
    all.userInteractionEnabled = YES;
    UISlider* slider = [UISlider new];
    slider.minimumValue = float(row.least);
    slider.maximumValue = float(row.most);
    slider.value = float(row.now);
    slider.accessibilityLabel = row.title;
    void (^slide)(double) = row.slide;
    const double step = row.step, least = row.least;
    __weak UILabel* value = [line viewWithTag:77];
    [slider addAction:[UIAction actionWithHandler:^(UIAction* from) {
      double now = ((UISlider*)from.sender).value;
      now = step > 0 ? least + std::round((now - least) / step) * step : now;
      row.now = now;
      slide(now);
      value.text = row.value;
    }] forControlEvents:UIControlEventValueChanged];
    [all addArrangedSubview:slider];
  } else {
    all.userInteractionEnabled = NO;
  }
  [NSLayoutConstraint activateConstraints:@[
    [all.topAnchor constraintEqualToAnchor:button.topAnchor constant:10],
    [all.bottomAnchor constraintEqualToAnchor:button.bottomAnchor constant:-10],
    [all.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:14],
    [all.trailingAnchor constraintEqualToAnchor:button.trailingAnchor constant:-14],
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:46],
  ]];
  if (!row.remove) {
    return button;
  }
  void (^remove)(void) = row.remove;
  UIButton* bin = [self round:@"trash" name:[@"Delete " stringByAppendingString:row.title] does:^{ remove(); }];
  UIStackView* both = [[UIStackView alloc] initWithArrangedSubviews:@[ button, bin ]];
  both.alignment = UIStackViewAlignmentCenter;
  both.spacing = 6;
  return both;
}

- (void)reload {
  RetroPage* page = _pages.lastObject;
  _rows = page.rows();
  const NSInteger count = NSInteger(_rows.count);
  _at = std::clamp<NSInteger>(_at, 0, MAX(0, count - 1));
  while (_at < count - 1 && _rows[NSUInteger(_at)].heading) {
    ++_at;
  }
  _back.hidden = _pages.count < 2;
  _title.text = _note ?: page.title;
  self.backgroundColor = [UIColor colorWithWhite:0 alpha:page.clear ? 0 : 0.6];
  const bool low = page.clear && self.bounds.size.height > self.bounds.size.width;
  _middle.active = !low;
  _low.active = low;
  _half.active = low;
  for (UIView* view in _list.arrangedSubviews) {
    [view removeFromSuperview];
  }
  _views = [NSMutableArray array];
  const bool pads = Pads().count > 0;
  UIStackView* line = nil;
  for (NSInteger i = 0; i < count; ++i) {
    RetroMenuRow* row = _rows[NSUInteger(i)];
    const bool on = pads && i == _at && !row.heading;
    if (!page.tiles) {
      [_views addObject:[self viewFor:row on:on]];
      [_list addArrangedSubview:_views.lastObject];
      continue;
    }
    if (i % 4 == 0) {
      line = [UIStackView new];
      line.distribution = UIStackViewDistributionFillEqually;
      line.spacing = 6;
      [_list addArrangedSubview:line];
    }
    [_views addObject:[self tileFor:row on:on]];
    [line addArrangedSubview:_views.lastObject];
  }
  for (NSInteger i = count; page.tiles && i % 4; ++i) {
    [line addArrangedSubview:[UIView new]];
  }
  if (pads && count) {
    UIView* view = _views[NSUInteger(_at)];
    __weak UIScrollView* scroll = _scroll;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (view.window) {
        [scroll scrollRectToVisible:CGRectInset([view convertRect:view.bounds toView:scroll], 0, -24) animated:NO];
      }
    });
  }
}

- (void)press:(uint16_t)pressed {
  const NSInteger count = NSInteger(_rows.count);
  const auto has = [pressed](unsigned id) { return (pressed & Bit(id)) != 0; };
  if (has(RETRO_DEVICE_ID_JOYPAD_A)) {
    [self pop];
    return;
  }
  if (!count) {
    return;
  }
  RetroMenuRow* row = _rows[NSUInteger(_at)];
  const bool left = has(RETRO_DEVICE_ID_JOYPAD_LEFT), right = has(RETRO_DEVICE_ID_JOYPAD_RIGHT);
  const bool up = has(RETRO_DEVICE_ID_JOYPAD_UP), down = has(RETRO_DEVICE_ID_JOYPAD_DOWN);
  if (up || down || (self.columns > 1 && (left || right))) {
    const NSInteger by = up ? -self.columns : down ? self.columns : left ? -1 : 1;
    NSInteger to = _at + by;
    if (up || down) {
      to = to < 0 ? count - 1 : to >= count ? (self.columns > 1 && _at / 4 < (count - 1) / 4 ? count - 1 : 0) : to;
    }
    to = (to + count) % count;
    for (NSInteger tries = 0; tries < count && _rows[NSUInteger(to)].heading; ++tries) {
      to = (to + (up || left ? count - 1 : 1)) % count;
    }
    _at = to;
    [self reload];
  } else if ((left || right) && row.most > row.least) {
    const double step = row.step > 0 ? MAX(row.step, (row.most - row.least) / 40) : (row.most - row.least) / 20;
    row.slide(std::clamp(row.now + (right ? step : -step), row.least, row.most));
    [self reload];
  } else if (has(RETRO_DEVICE_ID_JOYPAD_B) && row.action) {  // the lower button, which chooses all over Xenith
    row.action();
  } else if (has(RETRO_DEVICE_ID_JOYPAD_Y) && row.remove) {  // the left one
    row.remove();
  }
}
@end

#pragma mark - Files, questions

@interface RetroPicker : NSObject <UIDocumentPickerDelegate>
@property(nonatomic, copy) void (^then)(NSURL*);
@end
static RetroPicker* g_picker;
@implementation RetroPicker
- (void)documentPicker:(UIDocumentPickerViewController*)picker didPickDocumentsAtURLs:(NSArray<NSURL*>*)files {
  NSURL* file = files.firstObject;
  const BOOL reading = [file startAccessingSecurityScopedResource];
  self.then(file);
  if (reading) {
    [file stopAccessingSecurityScopedResource];
  }
  g_picker = nil;
}
@end

@interface RetroManual : UIViewController
@end
@implementation RetroManual {
  PDFView* _view;
}
+ (NSString*)path {
  return [[Folder(Folder(g_documents, @"Manuals"), @(g_machine->id))
      stringByAppendingPathComponent:g_game.lastPathComponent.stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.blackColor;
  self.title = @"Manual";
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self
                                                                                        action:@selector(close)];
  _view = [[PDFView alloc] initWithFrame:self.view.bounds];
  _view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _view.autoScales = YES;
  _view.backgroundColor = UIColor.blackColor;
  [self.view addSubview:_view];
  _view.document = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:RetroManual.path]];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  const NSInteger page = Number(@"Manual page");
  if (page > 0 && page < NSInteger(_view.document.pageCount)) {
    [_view goToPage:[_view.document pageAtIndex:NSUInteger(page)]];
  }
}
- (void)close {
  if (_view.currentPage) {
    SetForGame(@"Manual page", @([_view.document indexForPage:_view.currentPage]));
  }
  [self dismissViewControllerAnimated:YES completion:nil];
}
@end

@protocol XenithCapture <NSObject>  // of Xenith's own program (ios-app/capture.h), found by name
@optional
+ (NSArray<NSDictionary<NSString*, id>*>*)captureItems;
+ (BOOL)keepScreenshot:(UIImage*)picture;
@end

namespace xr {

static UIViewController* Host() { return RetroMenu.current.host ?: g_screen; }

void Pick(NSArray<NSString*>* endings, void (^then)(NSURL*)) {
  NSMutableArray<UTType*>* types = [NSMutableArray array];
  for (NSString* each in endings) {
    if (UTType* type = [each isEqualToString:@"/"] ? UTTypeFolder : [UTType typeWithFilenameExtension:each]) {
      [types addObject:type];
    }
  }
  [types addObject:UTTypeData];  // kinds iOS has no name for
  g_picker = [RetroPicker new];
  g_picker.then = then;
  UIDocumentPickerViewController* pick = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types];
  pick.delegate = g_picker;
  [Host() presentViewController:pick animated:YES completion:nil];
}

static void Share(NSArray* items) {
  UIActivityViewController* share = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil];
  UIView* view = Host().view;
  share.popoverPresentationController.sourceView = view;
  share.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(view.bounds), CGRectGetMidY(view.bounds), 1, 1);
  [Host() presentViewController:share animated:YES completion:nil];
}

void Ask(NSString* title, NSString* text, NSArray<NSString*>* fields, NSArray<NSString*>* now, void (^then)(NSArray<NSString*>*)) {
  UIAlertController* ask = [UIAlertController alertControllerWithTitle:title message:text preferredStyle:UIAlertControllerStyleAlert];
  [fields enumerateObjectsUsingBlock:^(NSString* name, NSUInteger i, BOOL*) {
    [ask addTextFieldWithConfigurationHandler:^(UITextField* field) {
      field.placeholder = name;
      field.text = i < now.count ? now[i] : nil;
      field.secureTextEntry = [name isEqualToString:@"Password"];
      field.autocorrectionType = UITextAutocorrectionTypeNo;
      field.autocapitalizationType = UITextAutocapitalizationTypeNone;
      field.accessibilityLabel = name;
    }];
  }];
  __weak UIAlertController* weakAsk = ask;
  [ask addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
    NSMutableArray* said = [NSMutableArray array];
    for (UITextField* field in weakAsk.textFields) {
      [said addObject:field.text ?: @""];
    }
    then(said);
  }]];
  [ask addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [Host() presentViewController:ask animated:YES completion:nil];
}

void Tell(NSString* text) {
  if (RetroMenu* menu = RetroMenu.current; menu.window) {
    [menu say:text];
  } else {
    [g_screen say:text picture:nil];
  }
}

namespace {

void Again() { [RetroMenu.current reload]; }
void Looks() {  // after a change that can be seen
  [g_screen lookChanged];
  Again();
}
NSString* Date(NSDate* date) {
  static NSDateFormatter* const format = [] {
    NSDateFormatter* made = [NSDateFormatter new];
    made.dateStyle = NSDateFormatterMediumStyle;
    made.timeStyle = NSDateFormatterShortStyle;
    made.doesRelativeDateFormatting = YES;
    return made;
  }();
  return [format stringFromDate:date];
}
NSString* Times(double number) { return [NSString stringWithFormat:@"%g×", number]; }
constexpr int kFastest = 16;
NSString* SpeedName(int speed) { return speed == 1 ? @"Off" : speed == kFastest ? @"Max" : Times(speed); }
bool InSkin() { return ![Setting(@"Skin") isEqualToString:@"xenith"] && RetroSkin.chosen; }

bool Barred(NSString* what) {  // in hardcore, and in a game with somebody else
  if (NetOn()) {
    Tell([what stringByAppendingString:@" is off during netplay"]);
    return true;
  }
  if (Hardcore()) {
    Tell([what stringByAppendingString:@" is off in hardcore"]);
    return true;
  }
  return false;
}

RetroPage* StatesPage() {
  return [RetroPage title:@"States" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    [rows addObject:[RetroMenuRow title:@"Save a New State" symbol:@"plus" value:nil action:^{ Perform(@"save"); }]];
    if (g_run->can_undo) {
      [rows addObject:[RetroMenuRow title:@"Undo the Last Load" symbol:@"arrow.uturn.backward" value:nil action:^{
        Order([] { return LoadState(std::vector<uint8_t>(g_run->undo)); }, ^(bool) { [RetroMenu.current close]; });
      }]];
    }
    const auto states = States();
    for (const bool automatic : {false, true}) {
      bool first = true;
      for (const Kept_State& state : states) {
        if (state.automatic != automatic) {
          continue;
        }
        if (first) {
          [rows addObject:[RetroMenuRow heading:automatic ? @"Kept by Itself" : @"Yours"]];
          first = false;
        }
        NSString* path = state.path;
        RetroMenuRow* row = [RetroMenuRow title:state.title symbol:nil value:nil action:^{
          if (!Barred(@"Loading a state")) {
            LoadFrom(path, ^(bool worked) { worked ? [RetroMenu.current close] : Tell(@"This state could not be loaded"); });
          }
        }];
        row.detail = Date(state.date);
        row.image = [UIImage imageWithContentsOfFile:PictureOf(path)] ?: [UIImage systemImageNamed:@"photo"];
        row.large = YES;
        row.remove = ^{
          [NSFileManager.defaultManager removeItemAtPath:path error:nil];
          [NSFileManager.defaultManager removeItemAtPath:PictureOf(path) error:nil];
          Again();
        };
        [rows addObject:row];
      }
    }
    return rows;
  }];
}

RetroPage* SkinsPage() {
  RetroPage* page = [RetroPage title:[NSString stringWithFormat:@"%s Skins", g_machine->name] rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    const CGSize size = Host().view.bounds.size;
    NSString* now = RetroSkin.chosen.key ?: @"xenith";
    for (RetroSkin* skin in RetroSkin.all) {
      NSString* key = skin.key;
      RetroMenuRow* row = [RetroMenuRow choice:skin.title checked:[key isEqualToString:now] action:^{
        SetSetting(@"Skin", key);
        Looks();
      }];
      row.detail = skin.detail;
      row.image = [skin previewOf:size];
      row.large = YES;
      if ([key hasPrefix:@"*"]) {
        NSString* folder = skin.folder;
        row.remove = ^{
          [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
          Looks();
        };
      }
      [rows addObject:row];
    }
    RetroMenuRow* plain = [RetroMenuRow choice:@"No Skin" checked:[now isEqualToString:@"xenith"] action:^{
      SetSetting(@"Skin", @"xenith");
      Looks();
    }];
    plain.detail = @"No console around the game: a large picture and plain controls";
    plain.image = [UIImage systemImageNamed:@"gamecontroller"];
    [rows addObject:plain];
    if (InSkin()) {
      [rows addObject:[RetroMenuRow title:@"Skin With a Controller Connected" on:!On(@"Pad hides skin") action:^{
        SetSetting(@"Pad hides skin", @(!On(@"Pad hides skin")));
        Looks();
      }]];
    }
    RetroMenuRow* import = [RetroMenuRow title:@"Import a Skin…" symbol:@"square.and.arrow.down" value:nil action:^{
      Pick(@[ @"manicskin", @"deltaskin", @"zip" ], ^(NSURL* file) {
        NSString* problem = [RetroSkin addFile:file];
        if (!problem) {
          SetSetting(@"Skin", [@"*" stringByAppendingString:file.lastPathComponent.stringByDeletingPathExtension]);
        }
        Looks();
        Tell(problem ?: @"The skin is in use");
      });
    }];
    import.detail = @"A .manicskin or .deltaskin";
    [rows addObject:import];
    return rows;
  }];
  return page;
}

// ---- Shaders ---

NSArray<NSDictionary*>* Stack() { return Setting(@"Shaders") ?: @[]; }
void PutStack(NSArray* stack) { SetSetting(@"Shaders", stack.count ? stack : nil); }

RetroPage* ParametersPage(NSUInteger index) {
  NSString* path = Stack()[index][@"path"];
  const auto parameters = ShaderParameters(path);
  RetroPage* page = [RetroPage title:path.lastPathComponent.stringByDeletingPathExtension rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    if (index >= Stack().count) {
      return rows;
    }
    NSDictionary* values = Stack()[index][@"values"];
    for (const auto& each : parameters) {
      const double now = values[each.name] ? [values[each.name] doubleValue] : double(each.preset);
      RetroMenuRow* row = [RetroMenuRow title:each.title symbol:nil value:[NSString stringWithFormat:@"%.4g", now] action:nil];
      row.least = double(each.least);
      row.most = double(each.most);
      row.step = double(each.step);
      row.now = now;
      NSString* name = each.name;
      __weak RetroMenuRow* weakRow = row;
      row.slide = ^(double value) {
        NSMutableArray* stack = [Stack() mutableCopy];
        NSMutableDictionary* shader = [stack[index] mutableCopy];
        NSMutableDictionary* changed = [shader[@"values"] mutableCopy] ?: [NSMutableDictionary dictionary];
        changed[name] = @(value);
        shader[@"values"] = changed;
        stack[index] = shader;
        PutStack(stack);
        weakRow.value = [NSString stringWithFormat:@"%.4g", value];
      };
      [rows addObject:row];
    }
    [rows addObject:[RetroMenuRow title:@"Reset" symbol:@"arrow.uturn.backward" value:nil action:^{
      NSMutableArray* stack = [Stack() mutableCopy];
      NSMutableDictionary* all = [NSMutableDictionary dictionary];
      for (const auto& each : parameters) {
        all[each.name] = @(each.preset);
      }
      stack[index] = @{@"path" : path, @"values" : all};
      PutStack(stack);
      Again();
    }]];
    return rows;
  }];
  page.clear = YES;
  return page;
}

RetroPage* AddShaderPage() {
  RetroPage* page = [RetroPage title:@"Add on Top" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    for (const ShaderFile& shader : Shaders()) {
      NSString* path = shader.path;
      [rows addObject:[RetroMenuRow title:shader.title symbol:nil value:nil action:^{
        PutStack([Stack() arrayByAddingObject:@{@"path" : path}]);
        [RetroMenu.current pop];
      }]];
    }
    return rows;
  }];
  page.clear = YES;
  return page;
}

RetroPage* ShadersPage() {
  RetroPage* page = [RetroPage title:@"Shaders" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    NSArray* stack = Stack();
    if (stack.count) {
      [rows addObject:[RetroMenuRow heading:stack.count > 1 ? @"In use, one after the other" : @"In use"]];
    }
    for (NSUInteger i = 0; i < stack.count; ++i) {
      RetroMenuRow* row = [RetroMenuRow title:[@"Adjust " stringByAppendingString:[stack[i][@"path"] lastPathComponent].stringByDeletingPathExtension] symbol:@"slider.horizontal.3"
                                        value:nil action:^{ [RetroMenu.current push:ParametersPage(i)]; }];
      row.remove = ^{
        NSMutableArray* fewer = [Stack() mutableCopy];
        [fewer removeObjectAtIndex:i];
        PutStack(fewer);
        Again();
      };
      [rows addObject:row];
    }
    if (stack.count && stack.count < 4) {
      [rows addObject:[RetroMenuRow title:@"Add Another on Top" symbol:@"plus" value:nil action:^{ [RetroMenu.current push:AddShaderPage()]; }]];
    }
    [rows addObject:[RetroMenuRow heading:@"Choose"]];
    [rows addObject:[RetroMenuRow choice:@"None" checked:!stack.count action:^{
      PutStack(nil);
      Again();
    }]];
    for (const ShaderFile& shader : Shaders()) {
      NSString* path = shader.path;
      RetroMenuRow* row = [RetroMenuRow choice:shader.title checked:stack.count == 1 && [stack[0][@"path"] isEqualToString:path] action:^{
        PutStack(@[ @{@"path" : path} ]);
        Again();
      }];
      if ([path hasPrefix:@"*/"]) {
        row.remove = ^{
          // All that came with it: the folder of its import.
          NSString* top = [path substringFromIndex:2].pathComponents.firstObject;
          [NSFileManager.defaultManager removeItemAtPath:[Folder(g_documents, @"Shaders") stringByAppendingPathComponent:top] error:nil];
          NSMutableArray* left = [NSMutableArray array];
          for (NSDictionary* each in Stack()) {
            if (![each[@"path"] hasPrefix:[@"*/" stringByAppendingString:top]]) {
              [left addObject:each];
            }
          }
          PutStack(left);
          Again();
        };
      }
      [rows addObject:row];
    }
    RetroMenuRow* import = [RetroMenuRow title:@"Import Shaders…" symbol:@"square.and.arrow.down" value:nil action:^{
      Pick(@[ @"zip", @"/" ], ^(NSURL* file) {
        NSString* to = [Folder(g_documents, @"Shaders") stringByAppendingPathComponent:file.lastPathComponent.stringByDeletingPathExtension];
        const size_t before = Shaders().size();
        UnpackAll(file, to);
        if (Shaders().size() == before) {
          [NSFileManager.defaultManager removeItemAtPath:to error:nil];
          Tell(@"There is no .slangp shader in it");
        } else {
          Tell(@"Imported");
        }
      });
    }];
    import.detail = @"RetroArch's .slangp with the files they use, as a .zip or a folder";
    [rows addObject:import];
    return rows;
  }];
  page.clear = YES;
  return page;
}

// ---- The core ---

void UseOption(NSString* key, NSString* value) {
  if (NetOn()) {
    Tell(@"The core's settings are fixed during netplay");
    return;
  }
  SetOption(key, value);
}

RetroPage* ValuesPage(const Option& from) {
  const Option option = from;
  RetroPage* page = [RetroPage title:@(option.title.c_str()) rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    if (!option.info.empty()) {
      [rows addObject:[RetroMenuRow heading:@(option.info.c_str())]];
    }
    NSString* now = OptionValue(option);
    for (const auto& value : option.values) {
      NSString* own = @(value.first.c_str());
      [rows addObject:[RetroMenuRow choice:@(value.second.c_str()) checked:[own isEqualToString:now] action:^{
        UseOption(@(option.key.c_str()), own);
        Again();
      }]];
    }
    return rows;
  }];
  page.clear = YES;
  return page;
}

NSString* LabelOf(const Option& option) {
  NSString* now = OptionValue(option);
  for (const auto& value : option.values) {
    if ([now isEqualToString:@(value.first.c_str())]) {
      return @(value.second.c_str());
    }
  }
  return now;
}

NSArray<RetroMenuRow*>* OptionRows(const std::string& category, bool all) {
  NSMutableArray* rows = [NSMutableArray array];
  for (const Option& option : Options()) {
    if (!option.shown || option.values.size() < 2 || (!all && option.category != category)) {
      continue;
    }
    const Option copy = option;
    RetroMenuRow* row = [RetroMenuRow title:@(option.title.c_str()) symbol:nil value:LabelOf(option)
                                     action:^{ [RetroMenu.current push:ValuesPage(copy)]; }];
    [rows addObject:row];
  }
  return rows;
}

RetroPage* OptionsPage() {
  return [RetroPage title:[NSString stringWithFormat:@"%s Settings", ChosenCore().name] rows:^NSArray* {
    NSMutableArray* rows = [NSMutableArray array];
    if (!LearnOptions() && Options().empty()) {
      return @[ [RetroMenuRow heading:@"This core has no settings."] ];
    }
    std::vector<std::string> categories;
    bool loose = false;
    for (const Option& option : Options()) {
      if (!option.shown || option.values.size() < 2) {
        continue;
      }
      loose |= option.category.empty();
      if (!option.category.empty() && std::find(categories.begin(), categories.end(), option.category) == categories.end()) {
        categories.push_back(option.category);
      }
    }
    for (const std::string& each : categories) {
      NSString* name = @(each.c_str());
      [rows addObject:[RetroMenuRow title:name symbol:@"folder" value:nil action:^{
        [RetroMenu.current push:[RetroPage title:name rows:^{ return OptionRows(name.UTF8String, false); }]];
      }]];
    }
    if (loose) {
      [rows addObjectsFromArray:OptionRows("", categories.empty())];
    }
    RetroMenuRow* reset = [RetroMenuRow title:@"Reset All" symbol:@"arrow.uturn.backward" value:nil action:^{
      SetSetting([@"Core " stringByAppendingString:@(ChosenCore().id)], nil);
      ApplyOptions();
      Tell(@"All as the core has it");
    }];
    [rows addObject:reset];
    if (!strcmp(g_machine->id, "arcade")) {
      [rows addObject:[RetroMenuRow heading:g_run ? @"The game's own switches and cheats are here too." : @"During a game, its own switches and cheats are here too."]];
    }
    [rows addObject:[RetroMenuRow heading:@"Some take effect when the game is started again."]];
    return rows;
  }];
}

// Discs of the running game.
RetroPage* DiscPage() {
  return [RetroPage title:@"Change Disc" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    for (int i = 0; g_run && i < g_run->discs; ++i) {
      const bool in = g_run->disc == i;
      [rows addObject:[RetroMenuRow choice:[NSString stringWithFormat:@"Disc %d", i + 1] checked:in action:^{
        if (in) {
          return;
        }
        Order([i] {
          ChangeDisc(i);
          return true;
        }, ^(bool) {
          [RetroMenu.current close];
          Tell([NSString stringWithFormat:@"Disc %d is in", i + 1]);
        });
      }]];
    }
    [rows addObject:[RetroMenuRow heading:@"When the game asks for another disc, choose it here."]];
    return rows;
  }];
}

RetroPage* CorePage() {
  return [RetroPage title:@"Core" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    const bool apart = g_machine->cores[1] && g_machine->cores[1]->saves == CoreKind::kItself;
    [rows addObject:[RetroMenuRow heading:[@"The emulator that plays the game. The game starts again with the one you choose. Each core has its own states. "
                                              stringByAppendingString:apart ? @"Their saves are separate too." : @"Saves are shared."]]];
    const CoreKind* now = g_run ? g_run->kind : &ChosenCore();
    for (const CoreKind* each : g_machine->cores) {
      if (!each) {
        continue;
      }
      NSString* id = @(each->id);
      const bool used = each == now;
      RetroMenuRow* row = [RetroMenuRow choice:@(each->name) checked:used action:^{
        if (used || NetOn()) {
          return;
        }
        if (NSString* problem = SystemFileProblem(*g_machine, *each, g_run ? g_run->path : nil)) {
          UIAlertController* told = [UIAlertController alertControllerWithTitle:@"A System File Is Needed" message:problem
                                                                 preferredStyle:UIAlertControllerStyleAlert];
          [told addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
          [Host() presentViewController:told animated:YES completion:nil];
          return;
        }
        SetSetting(@"Core", id);
        if (g_run) {
          g_run->again = true;
          [XenithRetro quit];
        } else {
          Again();
        }
      }];
      const std::string name = each->id;
      row.detail = !strcmp(g_machine->id, "arcade") && g_machine->cores[1] ? (each == g_machine->first ? @"Used for the games it knows, unless you choose another" : @"Used for the other games")
                   : name == "mednafen.saturn" ? @"Exact. Needs a Saturn's system file (BIOS), and is used as soon as there is one"
                   : name == "yabause" ? @"Runs without a system file; some games do not start with it"
                   : name == "mednafen.psx.hw" ? @"Sharper pictures. Needs a PlayStation's system file (BIOS)"
                   : each == g_machine->cores[0] ? @"Used unless you choose another" : nil;
      [rows addObject:row];
    }
    return rows;
  }];
}

// ---- Palette ---

void UsePalette(NSString* file) {  // Nestopia reads a palette of the player's only as a game is loaded
  SetSetting(@"Palette file", file);
  UseOption(@"nestopia_palette", @"custom");
  PreparePalette();
  if (g_run) {
    Order([] { return xr::Reload(true); }, ^(bool) { [RetroMenu.current reload]; });
  }
}

RetroPage* PalettePage() {
  RetroPage* page = [RetroPage title:@"Palette" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    LearnOptions();
    const bool nes = strcmp(ChosenCore().id, "nestopia") == 0;
    bool custom = false;
    for (const Option& option : Options()) {
      const bool wanted = nes ? option.key == "nestopia_palette"
                              : option.key.find("palette") != std::string::npos || option.key.find("gb_color") != std::string::npos;
      if (!wanted || !option.shown || option.values.size() < 2) {
        continue;
      }
      NSString* now = OptionValue(option);
      custom |= nes && [now isEqualToString:@"custom"];
      if (!nes && option.values.size() > 12) {
        const Option copy = option;
        [rows addObject:[RetroMenuRow title:@(option.title.c_str()) symbol:@"paintpalette" value:LabelOf(option)
                                     action:^{ [RetroMenu.current push:ValuesPage(copy)]; }]];
        continue;
      }
      [rows addObject:[RetroMenuRow heading:@(option.title.c_str())]];
      NSString* key = @(option.key.c_str());
      for (const auto& value : option.values) {
        NSString* own = @(value.first.c_str());
        if (nes && value.first == "custom") {
          continue;
        }
        [rows addObject:[RetroMenuRow choice:@(value.second.c_str()) checked:[own isEqualToString:now] action:^{
          UseOption(key, own);
          Again();
        }]];
      }
    }
    if (nes) {
      [rows addObject:[RetroMenuRow heading:@"More palettes"]];
      NSString* chosen = Setting(@"Palette file");
      for (NSString* folder in @[ [Part().bundlePath stringByAppendingPathComponent:@"Palettes"], Folder(g_documents, @"Palettes") ]) {
        const bool own = [folder hasPrefix:g_documents];
        for (NSString* name in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil]
                 sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
          if (![name.pathExtension.lowercaseString isEqualToString:@"pal"]) {
            continue;
          }
          NSString* kept = own ? [@"*" stringByAppendingString:name] : name;
          RetroMenuRow* row = [RetroMenuRow choice:name.stringByDeletingPathExtension checked:custom && [kept isEqualToString:chosen]
                                            action:^{ UsePalette(kept); }];
          if (own) {
            NSString* path = [folder stringByAppendingPathComponent:name];
            row.remove = ^{
              [NSFileManager.defaultManager removeItemAtPath:path error:nil];
              Again();
            };
          }
          [rows addObject:row];
        }
      }
      [rows addObject:[RetroMenuRow title:@"Import a Palette…" symbol:@"square.and.arrow.down" value:nil action:^{
        Pick(@[ @"pal" ], ^(NSURL* file) {
          NSData* data = [NSData dataWithContentsOfURL:file];
          if (data.length < 192 || data.length > 1 << 16) {
            Tell(@"This file is not a NES palette");
            return;
          }
          NSString* name = [file.lastPathComponent.stringByDeletingPathExtension stringByAppendingPathExtension:@"pal"];
          [data writeToFile:[Folder(g_documents, @"Palettes") stringByAppendingPathComponent:name] atomically:YES];
          UsePalette([@"*" stringByAppendingString:name]);
        });
      }]];
    }
    return rows;
  }];
  page.clear = YES;
  return page;
}

// ---- Cheats ---

NSString* CheatHelp() {
  const std::string machine = g_machine->id;
  return machine == "ps1" ? @"GameShark: XXXXXXXX YYYY."
       : machine == "md" ? @"Game Genie: XXXX-YYYY. Pro Action Replay: XXXXXX:YYYY."
       : machine == "ms" || machine == "gg" ? @"Game Genie: XXX-YYY-ZZZ. Pro Action Replay: XXXX-YYYY."
       : machine == "nds" ? @"Action Replay: XXXXXXXX YYYYYYYY."
       : machine == "nes" ? @"Game Genie: SXIOPO, or 8 letters. Raw: 0032:09."
       : machine == "snes" ? @"Game Genie: XXXX-YYYY. Pro Action Replay: XXXXXXYY."
       : machine == "gba" ? @"GameShark, Action Replay or CodeBreaker: XXXXXXXX YYYYYYYY."
       : machine == "n64" ? @"GameShark: XXXXXXXX YYYY."
       : machine == "saturn" ? @"Action Replay: XXXXXXXX YYYY."
       : machine == "ws" ? @"Pro Action Replay, as the core knows it: XXXXXX-YY."
                          : @"Game Genie: XXX-YYY-ZZZ. GameShark: XXXXXXXX.";
}

void AskCheat(NSInteger index) {
  NSArray* all = Setting(@"Cheats");
  NSDictionary* cheat = index >= 0 ? all[NSUInteger(index)] : nil;
  Ask(cheat ? @"Change the Cheat" : @"New Cheat", [CheatHelp() stringByAppendingString:@" A code of several lines: put + between them."],
      @[ @"Name", @"Code" ], cheat ? @[ cheat[@"name"], [cheat[@"code"] stringByReplacingOccurrencesOfString:@"\n" withString:@"+"] ] : @[],
      ^(NSArray<NSString*>* said) {
        if (!said[1].length) {
          return;
        }
        NSMutableArray* list = [Setting(@"Cheats") mutableCopy] ?: [NSMutableArray array];
        NSDictionary* made = @{@"name" : said[0].length ? said[0] : said[1],
                               @"code" : [said[1] stringByReplacingOccurrencesOfString:@"+" withString:@"\n"], @"on" : @YES};
        if (index >= 0) {
          list[NSUInteger(index)] = made;
        } else {
          [list addObject:made];
        }
        SetForGame(@"Cheats", list);
        if (g_run) {
          ApplyCheats();
        }
        Again();
      });
}

// RetroArch's .cht: cheat0_desc = "…", cheat0_code = "…"
NSArray* CheatsIn(NSString* text) {
  NSMutableDictionary<NSString*, NSString*>* values = [NSMutableDictionary dictionary];
  for (NSString* line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
    const NSRange is = [line rangeOfString:@"="];
    if (is.location != NSNotFound) {
      NSCharacterSet* around = [NSCharacterSet characterSetWithCharactersInString:@" \t\""];
      values[[[line substringToIndex:is.location] stringByTrimmingCharactersInSet:around]] =
          [[line substringFromIndex:NSMaxRange(is)] stringByTrimmingCharactersInSet:around];
    }
  }
  NSMutableArray* found = [NSMutableArray array];
  for (NSInteger i = 0; i < MIN(2000, values[@"cheats"].integerValue); ++i) {
    NSString* code = values[[NSString stringWithFormat:@"cheat%ld_code", (long)i]];
    if (code.length) {
      [found addObject:@{@"name" : values[[NSString stringWithFormat:@"cheat%ld_desc", (long)i]] ?: code,
                         @"code" : [code stringByReplacingOccurrencesOfString:@"+" withString:@"\n"], @"on" : @NO}];
    }
  }
  return found;
}

RetroPage* CheatsPage() {
  return [RetroPage title:@"Cheats" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    if (Hardcore()) {
      [rows addObject:[RetroMenuRow heading:@"Off while hardcore achievements are on."]];
    }
    NSArray* cheats = Setting(@"Cheats");
    [cheats enumerateObjectsUsingBlock:^(NSDictionary* cheat, NSUInteger i, BOOL*) {
      RetroMenuRow* row = [RetroMenuRow title:cheat[@"name"] on:[cheat[@"on"] boolValue] action:^{
        NSMutableArray* list = [Setting(@"Cheats") mutableCopy];
        NSMutableDictionary* one = [list[i] mutableCopy];
        one[@"on"] = @(![one[@"on"] boolValue]);
        list[i] = one;
        SetForGame(@"Cheats", list);
        if (g_run) {
          ApplyCheats();
        }
        Again();
      }];
      row.detail = [cheat[@"code"] stringByReplacingOccurrencesOfString:@"\n" withString:@" + "];
      row.remove = ^{
        NSMutableArray* list = [Setting(@"Cheats") mutableCopy];
        [list removeObjectAtIndex:i];
        SetForGame(@"Cheats", list);
        if (g_run) {
          ApplyCheats();
        }
        Again();
      };
      [rows addObject:row];
    }];
    [rows addObject:[RetroMenuRow title:@"Add a Cheat…" symbol:@"plus" value:nil action:^{ AskCheat(-1); }]];
    [rows addObject:[RetroMenuRow title:@"Import Cheats…" symbol:@"square.and.arrow.down" value:@".cht" action:^{
      Pick(@[ @"cht", @"txt" ], ^(NSURL* file) {
        NSString* text = [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil];
        NSArray* found = CheatsIn(text ?: @"");
        SetForGame(@"Cheats", [Setting(@"Cheats") ?: @[] arrayByAddingObjectsFromArray:found]);
        Tell([NSString stringWithFormat:@"%lu cheats imported", (unsigned long)found.count]);
      });
    }]];
    if (cheats.count > 1) {
      [rows addObject:[RetroMenuRow title:@"Sort by Name" symbol:@"arrow.up.arrow.down" value:nil action:^{
        SetForGame(@"Cheats", [Setting(@"Cheats") sortedArrayUsingDescriptors:@[
          [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES selector:@selector(localizedStandardCompare:)] ]]);
        Again();
      }]];
      [rows addObject:[RetroMenuRow title:@"Change a Cheat…" symbol:@"pencil" value:nil action:^{
        [RetroMenu.current push:[RetroPage title:@"Change Which?" rows:^{
          NSMutableArray* names = [NSMutableArray array];
          [Setting(@"Cheats") enumerateObjectsUsingBlock:^(NSDictionary* cheat, NSUInteger i, BOOL*) {
            [names addObject:[RetroMenuRow title:cheat[@"name"] symbol:nil value:nil action:^{
              [RetroMenu.current pop];
              AskCheat(NSInteger(i));
            }]];
          }];
          return names;
        }]];
      }]];
    } else if (cheats.count == 1) {
      [rows addObject:[RetroMenuRow title:@"Change the Cheat…" symbol:@"pencil" value:nil action:^{ AskCheat(0); }]];
    }
    [rows addObject:[RetroMenuRow heading:CheatHelp()]];
    return rows;
  }];
}

// ---- Controllers ---

struct Button {
  NSString *name, *title;
  int preset, other;  // the console's button at that place, and what it is when the console has none there; -1: nothing
};
constexpr int kButtons = 14;
const std::array<Button, kButtons>& Buttons() {
  static const std::array<Button, kButtons> all{{
      {@"A", @"A (lower)", RETRO_DEVICE_ID_JOYPAD_B, -1}, {@"B", @"B (right)", RETRO_DEVICE_ID_JOYPAD_A, -1},
      {@"X", @"X (left)", RETRO_DEVICE_ID_JOYPAD_Y, -1}, {@"Y", @"Y (upper)", RETRO_DEVICE_ID_JOYPAD_X, -1},
      {@"LB", @"LB", RETRO_DEVICE_ID_JOYPAD_L, -1}, {@"RB", @"RB", RETRO_DEVICE_ID_JOYPAD_R, -1},
      {@"LT", @"LT", RETRO_DEVICE_ID_JOYPAD_L2, RETRO_DEVICE_ID_JOYPAD_L}, {@"RT", @"RT", RETRO_DEVICE_ID_JOYPAD_R2, RETRO_DEVICE_ID_JOYPAD_R},
      {@"Menu", @"Menu", RETRO_DEVICE_ID_JOYPAD_START, -1}, {@"Options", @"View", RETRO_DEVICE_ID_JOYPAD_SELECT, -1},
      {@"LS", @"Left stick pressed", RETRO_DEVICE_ID_JOYPAD_L3, -1}, {@"RS", @"Right stick pressed", RETRO_DEVICE_ID_JOYPAD_R3, -1},
      {@"RU", @"Right stick up", -1, -1}, {@"RD", @"Right stick down", -1, -1},
  }};
  return all;
}

}  // namespace

// Asked once the game shows something, as some cores take no state before.
static void AskToCarryOn(NSString* from, int tries) {
  Running* const run = g_run;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    if (g_run != run || !run || g_menu || NetOn() || Hardcore()) {
      return;
    }
    if (!run->width || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
      if (tries) {
        AskToCarryOn(from, tries - 1);
      }
      return;
    }
    NSString* state = BeforeState();
    [g_screen openMenu];
    [RetroMenu.current push:[RetroPage title:@"Carry On?" rows:^{
      RetroMenuRow* carry = [RetroMenuRow title:[@"Carry on from " stringByAppendingString:from] symbol:nil value:nil action:^{
        LoadFrom(state, ^(bool worked) { worked ? [RetroMenu.current close] : Tell(@"This state could not be loaded"); });
      }];
      carry.detail = Date([NSFileManager.defaultManager attributesOfItemAtPath:state error:nil].fileModificationDate ?: NSDate.date);
      carry.image = [UIImage imageWithContentsOfFile:PictureOf(state)] ?: [UIImage systemImageNamed:@"photo"];
      carry.large = YES;
      return @[ carry, [RetroMenuRow title:@"Start the Game Normally" symbol:@"play" value:nil action:^{ [RetroMenu.current close]; }] ];
    }]];
  });
}

void OfferToCarryOn() {
  NSString* game = [NSString stringWithFormat:@"%s/%@", g_run->machine->id, g_run->path.lastPathComponent.stringByDeletingPathExtension];
  NSMutableDictionary* offers = [[Kept() dictionaryForKey:@"CarryOnFromDevice"] mutableCopy];
  NSString* from = offers[game];
  if (!from) {
    return;
  }
  offers[game] = nil;
  [Kept() setObject:offers forKey:@"CarryOnFromDevice"];
  if ([NSFileManager.defaultManager fileExistsAtPath:BeforeState()]) {  // of the core that plays it here
    AskToCarryOn(from, 40);
  }
}

NSString* TargetOf(NSString* name) {
  NSString* chosen = Setting(@"Pad")[name];
  if (!chosen) {  // where a controller of today and the console's have other shapes
    static NSDictionary<NSString*, NSDictionary<NSString*, NSString*>*>* const own = @{
      @"n64" : @{@"LB" : @"l", @"RB" : @"r", @"LT" : @"z", @"RT" : @"r", @"B" : @"cdown", @"Y" : @"cup", @"Options" : @"l"},
      @"ws" : @{@"LB" : @"", @"RB" : @"", @"LT" : @"", @"RT" : @"", @"X" : @"", @"Y" : @""},
      @"vb" : @{@"LT" : @"l", @"RT" : @"r", @"LS" : @"", @"RS" : @""},
      @"a26" : @{@"LT" : @"", @"RT" : @"", @"B" : @"", @"X" : @"", @"Y" : @"", @"RB" : @"r"},
      @"a78" : @{@"Y" : @"", @"LT" : @"", @"RT" : @""},
      @"scummvm" : @{@"A" : @"a", @"B" : @"b", @"X" : @"x", @"Y" : @"keyboard", @"LB" : @"", @"RB" : @"", @"LT" : @"", @"RT" : @""},
    };
    chosen = own[@(g_machine->id)][name];
  }
  for (const Button& button : Buttons()) {
    if (!chosen && [button.name isEqualToString:name]) {
      const Key* key = button.preset < 0 ? nullptr : KeyOf(unsigned(button.preset));
      if (button.preset == RETRO_DEVICE_ID_JOYPAD_L2 && !strcmp(g_machine->id, "pce")) {
        key = nullptr;  // the switch between two and six buttons is not to be hit by chance
      }
      key = key || button.other < 0 ? key : KeyOf(unsigned(button.other));
      chosen = key ? key->name : @"";
    }
  }
  return chosen;
}

namespace {

NSString* TargetName(NSString* target) {
  if (!target.length) {
    return @"Nothing";
  }
  const bool turbo = [target hasPrefix:@"turbo "];
  NSString* plain = turbo ? [target substringFromIndex:6] : target;
  for (const Key& key : Keys()) {
    if ([key.name isEqualToString:plain]) {
      return turbo ? [@"Turbo " stringByAppendingString:key.title] : key.title;
    }
  }
  const Function* function = FunctionNamed(target);
  return function ? function->title : [target isEqualToString:@"menu"] ? @"Menu" : target;
}

RetroPage* TargetPage(NSString* button, NSString* title) {
  return [RetroPage title:title rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    const auto choice = [&](NSString* target) {
      [rows addObject:[RetroMenuRow choice:TargetName(target) checked:false action:^{
        NSMutableDictionary* map = [Setting(@"Pad") mutableCopy] ?: [NSMutableDictionary dictionary];
        map[button] = target;
        SetSetting(@"Pad", map);
        [RetroMenu.current pop];
      }]];
    };
    [rows addObject:[RetroMenuRow heading:@"The console's buttons"]];
    for (const Key& key : Keys()) {
      choice(key.name);
    }
    [rows addObject:[RetroMenuRow heading:@"Pressed again and again"]];
    static NSSet* const quick = [NSSet setWithArray:@[ @"a", @"b", @"c", @"x", @"y", @"z" ]];
    for (const Key& key : Keys()) {
      if ([quick containsObject:key.name]) {
        choice([@"turbo " stringByAppendingString:key.name]);
      }
    }
    [rows addObject:[RetroMenuRow heading:@"Xenith"]];
    for (NSString* each in @[ @"menu", @"forward", @"rewind", @"slow", @"save", @"load", @"screenshot", @"volume", @"hide", @"swap", @"analog", @"keyboard", @"gamemenu", @"restart", @"quit" ]) {
      if ([each isEqualToString:@"menu"] || Offered(each)) {
        choice(each);
      }
    }
    choice(@"");
    return rows;
  }];
}

RetroPage* PadsPage() {
  return [RetroPage title:@"Controller" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    [rows addObject:[RetroMenuRow heading:@"What each button of your controller does. LB + RB + Menu held always opens the menu."]];
    for (const Button& button : Buttons()) {
      NSString *name = button.name, *title = button.title;
      [rows addObject:[RetroMenuRow title:title symbol:nil value:TargetName(TargetOf(name))
                                   action:^{ [RetroMenu.current push:TargetPage(name, title)]; }]];
    }
    RetroMenuRow* dead = [RetroMenuRow title:@"Stick Dead Zone" symbol:nil value:[NSString stringWithFormat:@"%ld %%", (long)Number(@"DeadZone")] action:nil];
    dead.least = 5;
    dead.most = 95;
    dead.step = 5;
    dead.now = double(Number(@"DeadZone"));
    __weak RetroMenuRow* weakRow = dead;
    dead.slide = ^(double now) {
      SetSetting(@"DeadZone", @(std::lround(now)));
      weakRow.value = [NSString stringWithFormat:@"%.0f %%", now];
    };
    dead.detail = @"How far the left stick is pushed before it counts as a direction";
    [rows addObject:dead];
    [rows addObject:[RetroMenuRow title:@"Fast Forward While Held" symbol:nil value:SpeedName(int(Number(@"Hold"))) action:^{
      const NSInteger now = Number(@"Hold");
      SetSetting(@"Hold", @(now >= kFastest ? 2 : now >= 5 ? kFastest : now + 1));
      Again();
    }]];
    [rows addObject:[RetroMenuRow title:@"Reset" symbol:@"arrow.uturn.backward" value:nil action:^{
      for (NSString* key in @[ @"Pad", @"DeadZone", @"Hold" ]) {
        SetSetting(key, nil);
      }
      Again();
    }]];
    return rows;
  }];
}

// ---- Smaller pages ---

RetroPage* ChoicePage(NSString* title, NSString* key, NSArray<NSString*>* names, void (^after)(void)) {
  return [RetroPage title:title rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    const NSInteger now = Number(key);
    [names enumerateObjectsUsingBlock:^(NSString* name, NSUInteger i, BOOL*) {
      [rows addObject:[RetroMenuRow choice:name checked:NSInteger(i) == now action:^{
        SetSetting(key, @(i));
        after();
        Again();
      }]];
    }];
    return rows;
  }];
}

NSArray<NSString*>* const kHaptics = @[ @"Off", @"Soft", @"Light", @"Medium", @"Heavy", @"Rigid" ];
NSArray<NSString*>* const kTurns = @[ @"As You Hold It", @"Upright", @"Lying" ];

RetroPage* ForwardPage() {
  return [RetroPage title:@"Fast Forward" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    for (const int speed : {1, 2, 3, 4, 5, kFastest}) {
      [rows addObject:[RetroMenuRow choice:SpeedName(speed) checked:g_run->speed == speed action:^{
        if (speed == 1 || !NetOn()) {
          g_run->speed = speed;
          g_run->slow = 1;
          ApplySpeed();
        }
        [RetroMenu.current close];
      }]];
    }
    [rows addObject:[RetroMenuRow heading:@"Hold the button in the row under the game, or a controller's button you chose for it, to go fast only for that long."]];
    return rows;
  }];
}

RetroPage* SlowPage() {
  return [RetroPage title:@"Slow Motion" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    for (const double slow : {1.0, 1.2, 1.5, 3.0, 5.0, 10.0}) {
      [rows addObject:[RetroMenuRow choice:slow == 1 ? @"Off" : [NSString stringWithFormat:@"%g× slower", slow] checked:g_run->slow == slow action:^{
        if (slow == 1 || !Barred(@"Slow motion")) {
          g_run->slow = slow;
          g_run->speed = 1;
          ApplySpeed();
          [RetroMenu.current close];
        }
      }]];
    }
    return rows;
  }];
}

RetroPage* RewindPage() {
  return [RetroPage title:@"Rewind" rows:^{
    RetroMenuRow* on = [RetroMenuRow title:@"Rewind" on:On(@"Rewind") action:^{
      SetSetting(@"Rewind", @(!On(@"Rewind")));
      if (g_run) {
        ApplySpeed();
      }
      Again();
    }];
    on.detail = @"Keeps the last minutes of play, up to 96 MB";
    RetroMenuRow* row = [RetroMenuRow title:@"Rewind in the Row Under the Game" on:[Setting(@"Shortcuts") containsObject:@"rewind"] action:^{
      NSMutableArray* names = [Setting(@"Shortcuts") mutableCopy];
      [names containsObject:@"rewind"] ? [names removeObject:@"rewind"] : [names addObject:@"rewind"];
      SetSetting(@"Shortcuts", names);
      Looks();
    }];
    return @[ on, row, [RetroMenuRow heading:@"Hold the button to go back. A controller's button can be set to it under Controller."] ];
  }];
}

RetroPage* SaveFilePage() {
  return [RetroPage title:@"Save File" rows:^{
    NSString* path = SavePath();
    NSDictionary* file = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    RetroMenuRow* import = [RetroMenuRow title:@"Import a Save…" symbol:@"square.and.arrow.down" value:nil action:^{
      if (NetOn()) {
        return;
      }
      Pick(@[ @"sav", @"srm", @"mcr", @"mcd", @"mc" ], ^(NSURL* from) {
        NSData* data = [NSData dataWithContentsOfURL:from];
        if (!data.length || data.length > 1 << 20) {
          Tell(@"This file is not a save of this console");
          return;
        }
        Order([data, path] {
          KeepOwnSave();
          KeepSave();
          // The one that was there stays beside it.
          [NSFileManager.defaultManager removeItemAtPath:[path stringByAppendingString:@".before"] error:nil];
          [NSFileManager.defaultManager copyItemAtPath:path toPath:[path stringByAppendingString:@".before"] error:nil];
          if (!xr::Reload(false, [&] {
                if (![data writeToFile:path atomically:YES]) {
                  Trace(@"the imported save was not written");
                }
              })) {
            return false;
          }
          const size_t size = g_run->core->retro_get_memory_size(RETRO_MEMORY_SAVE_RAM);
          if (auto* memory = static_cast<uint8_t*>(g_run->core->retro_get_memory_data(RETRO_MEMORY_SAVE_RAM)); memory && size) {
            memcpy(memory, data.bytes, std::min<size_t>(size, data.length));
            g_run->save.assign(memory, memory + size);
          }
          return true;
        }, ^(bool worked) {
          Tell(worked ? @"Imported. The game has started again" : @"The save could not be used");
          ApplyCheats();
        });
      });
    }];
    import.detail = !strcmp(g_machine->id, "ps1") ? @"A memory card: .srm, .mcr or .mcd. The game starts again with it" : @"A .sav or .srm. The game starts again with it";
    RetroMenuRow* share = [RetroMenuRow title:@"Export the Save…" symbol:@"square.and.arrow.up"
                                        value:file ? [NSByteCountFormatter stringFromByteCount:(long long)file.fileSize countStyle:NSByteCountFormatterCountStyleFile] : @"None yet"
                                       action:^{
      Order([] {
        KeepSave();
        return KeepOwnSave();
      }, ^(bool) {
        if ([NSFileManager.defaultManager fileExistsAtPath:path]) {
          Share(@[ [NSURL fileURLWithPath:path] ]);
        } else {
          Tell(@"The game has not saved anything yet");
        }
      });
    }];
    share.detail = file ? Date(file.fileModificationDate) : nil;
    return @[ import, share, [RetroMenuRow heading:@"What the game itself saves. All games' saves together: Xenith's Settings, Back Up Saves."] ];
  }];
}

RetroPage* ManualPage() {
  return [RetroPage title:@"Manual" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    NSString* path = RetroManual.path;
    if ([NSFileManager.defaultManager fileExistsAtPath:path]) {
      RetroMenuRow* open = [RetroMenuRow title:@"Open the Manual" symbol:@"book" value:nil action:^{
        UINavigationController* frame = [[UINavigationController alloc] initWithRootViewController:[RetroManual new]];
        frame.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        frame.modalPresentationStyle = UIModalPresentationFullScreen;
        [Host() presentViewController:frame animated:YES completion:nil];
      }];
      open.remove = ^{
        [NSFileManager.defaultManager removeItemAtPath:path error:nil];
        Again();
      };
      [rows addObject:open];
    }
    RetroMenuRow* import = [RetroMenuRow title:@"Import a Manual…" symbol:@"square.and.arrow.down" value:@"PDF" action:^{
      Pick(@[ @"pdf" ], ^(NSURL* file) {
        NSData* data = [NSData dataWithContentsOfURL:file];
        if (data.length > 4 && memcmp(data.bytes, "%PDF", 4) == 0 && [data writeToFile:path atomically:YES]) {
          Tell(@"Imported");
        } else {
          Tell(@"This file is not a PDF");
        }
      });
    }];
    import.detail = @"It opens where you left it";
    [rows addObject:import];
    return rows;
  }];
}

RetroPage* ShortcutsPage() {
  return [RetroPage title:@"Shortcuts" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    [rows addObject:[RetroMenuRow heading:@"The row under the game, in the order you choose them. Up to six. Fast forward and rewind also work while held."]];
    NSArray* chosen = Setting(@"Shortcuts");
    for (const Function& function : Functions()) {
      if (!Offered(function.id)) {
        continue;
      }
      NSString* id = function.id;
      const NSUInteger place = [chosen indexOfObject:id];
      RetroMenuRow* row = [RetroMenuRow choice:function.title checked:place != NSNotFound action:^{
        NSMutableArray* names = [Setting(@"Shortcuts") mutableCopy];
        if ([names containsObject:id]) {
          [names removeObject:id];
        } else if (names.count < 6) {
          [names addObject:id];
        }
        SetSetting(@"Shortcuts", names);
        Looks();
      }];
      row.image = IconOf(function, 17);
      row.value = place != NSNotFound ? [NSString stringWithFormat:@"%lu", (unsigned long)place + 1] : nil;
      [rows addObject:row];
    }
    [rows addObject:[RetroMenuRow title:@"Reset" symbol:@"arrow.uturn.backward" value:nil action:^{
      SetSetting(@"Shortcuts", nil);
      Looks();
    }]];
    return rows;
  }];
}

std::vector<const Function*> InOrder() {
  std::vector<const Function*> all;
  for (NSString* name in Setting(@"Order")) {
    if (const Function* each = FunctionNamed(name)) {
      all.push_back(each);
    }
  }
  for (const Function& each : Functions()) {
    if (std::find(all.begin(), all.end(), &each) == all.end()) {
      all.push_back(&each);
    }
  }
  std::erase_if(all, [](const Function* each) { return !Offered(each->id); });
  return all;
}

RetroPage* OrderPage() {
  static int moving = -1;
  moving = -1;
  return [RetroPage title:@"Menu Order" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    [rows addObject:[RetroMenuRow heading:moving < 0 ? @"Choose one, then the place it should have." : @"Now choose the place for it."]];
    const auto all = InOrder();
    for (int i = 0; i < int(all.size()); ++i) {
      RetroMenuRow* row = [RetroMenuRow choice:all[size_t(i)]->title checked:i == moving action:^{
        if (moving >= 0) {
          auto now = InOrder();
          const Function* taken = now[size_t(moving)];
          now.erase(now.begin() + moving);
          now.insert(now.begin() + std::min<long>(i, long(now.size())), taken);
          NSMutableArray* names = [NSMutableArray array];
          for (const Function* each : now) {
            [names addObject:each->id];
          }
          SetSetting(@"Order", names);
          moving = -1;
        } else {
          moving = i;
        }
        Again();
      }];
      row.image = IconOf(*all[size_t(i)], 17);
      [rows addObject:row];
    }
    [rows addObject:[RetroMenuRow title:@"Reset" symbol:@"arrow.uturn.backward" value:nil action:^{
      SetSetting(@"Order", nil);
      moving = -1;
      Again();
    }]];
    return rows;
  }];
}

RetroPage* ClipPage() {
  return [RetroPage title:@"Clips" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    Class<XenithCapture> xenith = (Class<XenithCapture>)NSClassFromString(@"XenithHost");
    if ([xenith respondsToSelector:@selector(captureItems)]) {
      for (NSDictionary* item in [xenith captureItems]) {
        void (^act)(void) = item[@"act"];
        [rows addObject:[RetroMenuRow title:item[@"name"] symbol:item[@"symbol"] value:nil action:^{
          [RetroMenu.current close];
          dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), act);  // without the menu in it
        }]];
      }
    }
    [rows addObject:[RetroMenuRow heading:@"What you take is in the gallery: touch and hold the game in Xenith, or open Discover."]];
    return rows;
  }];
}

RetroPage* AirPlayPage() {
  return [RetroPage title:@"TV Mode" rows:^{
    return @[ [RetroMenuRow heading:@"Open the Control Centre, touch Screen Mirroring and choose your Apple TV, television or Mac. A screen on a cable works too."],
              [RetroMenuRow heading:@"The game then fills that screen and the iPhone is its controller. How: Xenith's Settings, TV Mode."] ];
  }];
}

RetroPage* TriggersPage() {
  return [RetroPage title:@"Extra Buttons" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    NSString* key = TriggerKey();
    NSArray* all = Setting(key);
    [all enumerateObjectsUsingBlock:^(NSDictionary* trigger, NSUInteger i, BOOL*) {
      NSMutableArray* names = [NSMutableArray array];
      for (NSString* each in trigger[@"keys"]) {
        [names addObject:TargetName(each)];
      }
      const int does = [trigger[@"does"] intValue];
      RetroMenuRow* row = [RetroMenuRow title:trigger[@"text"] symbol:nil value:does == 2 ? @"Combination" : does == 1 ? @"Lock" : @"Press" action:^{
        OpenTrigger(trigger, ^(NSDictionary* changed) {
          NSMutableArray* list = [Setting(key) mutableCopy];
          if (i < list.count) {
            list[i] = changed;
            SetSetting(key, list);
            [g_screen lookChanged];
          }
        });
      }];
      row.detail = [names componentsJoinedByString:does == 2 ? @", then " : @" + "];
      row.remove = ^{
        NSMutableArray* list = [Setting(key) mutableCopy];
        [list removeObjectAtIndex:i];
        SetSetting(key, list);
        Looks();
      };
      [rows addObject:row];
    }];
    if (g_run) {
      [rows addObject:[RetroMenuRow title:@"Add or Move Buttons" symbol:@"plus" value:nil action:^{ Perform(@"edit"); }]];
    }
    [rows addObject:[RetroMenuRow heading:@"Buttons of your own on the screen: turbo, several at once, a button that stays pressed, or a whole combination. "
                                          @"Upright and lying screens have their own."]];
    return rows;
  }];
}

RetroPage* RestartPage() {
  return [RetroPage title:@"Restart the Game?" rows:^{
    return @[ [RetroMenuRow title:@"Restart" symbol:@"arrow.counterclockwise" value:nil action:^{
      if (!NetOn()) {
        Order([] {
          g_run->core->retro_reset();
          AchievementsReset();
          return true;
        }, ^(bool) { [RetroMenu.current close]; });
      }
    }], [RetroMenuRow heading:@"What was not saved in the game is lost. Load Last Session under All States brings back where you were."] ];
  }];
}

// Only the console's own files a core can use: none is needed, as both consoles' cores bring what most games ask for.
RetroPage* SystemPage() {
  return [RetroPage title:@"System Files" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    const std::string machine = g_machine->id;
    const bool ds = machine == "nds";
    [rows addObject:[RetroMenuRow heading:machine == "ps1" ? @"Most games run without one. For the others, and for Beetle PSX, add the system file (BIOS) of your own console: scph5501.bin "
                                                             @"(America), scph5502.bin (Europe) or scph5500.bin (Japan)."
                                          : machine == "pce" ? @"CD games need the System Card of your own console, syscard3.pce. Games on cards need nothing."
                                          : machine == "arcade" ? @"Files of a board that many games share, such as neogeo.zip, are imported like games. Here are the cheat files, and what else the cores look for."
                                          : machine == "saturn" ? @"Many games run without one. For the others, and for the exact core Beetle Saturn, add the system file (BIOS) of your own console: "
                                                                  @"sega_101.bin (Japan) or mpr-17933.bin (America and Europe). Another name is fine too: saturn_bios.bin."
                                          : machine == "dc" ? @"Most games run without one. For the others, add dc_boot.bin from your own console: it is used as soon as it is there."
                                          : machine == "lynx" ? @"Not needed. With your own console's lynxboot.img the start picture is shown."
                                          : machine == "dos" ? @"Not needed for games. SoundFonts (.sf2) and MT-32 files give music through General MIDI and Roland MT-32."
                                          : machine == "scummvm" ? @"ScummVM's own data, and what some games ask for besides, such as MT-32 files or a SoundFont."
                                          : ds ? @"Not needed for DS games. With your own console's bios7.bin, bios9.bin and firmware.bin, its menu can be used; "
                                               @"dsi_bios7.bin, dsi_bios9.bin, dsi_firmware.bin and dsi_nand.bin are for DSi mode."
                                             : @"Not needed for most games. Some use fonts or system data of your own console (aes_keys.txt, sysdata)."]];
    NSString* folder = SystemFolder(*g_machine);
    if (machine == "dc") {
      folder = Folder(folder, @"dc");  // where Flycast looks
    }
    NSString* own = nil;  // the files ScummVM came with are not listed
    if (machine == "scummvm") {
      folder = Folder(Folder(folder, @"scummvm"), @"extra");
      own = [Part().bundlePath stringByAppendingPathComponent:@"System/scummvm/extra"];
    }
    for (NSString* name in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil] sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
      if ([name hasPrefix:@"."] || (own && [NSFileManager.defaultManager fileExistsAtPath:[own stringByAppendingPathComponent:name]])) {
        continue;
      }
      BOOL inside = NO;
      NSString* path = [folder stringByAppendingPathComponent:name];
      [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&inside];
      RetroMenuRow* row = [RetroMenuRow title:name symbol:inside ? @"folder" : @"doc" value:nil action:nil];
      if (!inside) {
        row.remove = ^{
          [NSFileManager.defaultManager removeItemAtPath:path error:nil];
          Again();
        };
      }
      [rows addObject:row];
    }
    [rows addObject:[RetroMenuRow title:@"Add a File…" symbol:@"plus" value:nil action:^{
      Pick(@[ @"bin", @"rom", @"txt", @"nds", @"pce", @"img", @"sf2", @"sf3", @"zip" ], ^(NSURL* file) {
        bool worked;
        if ([file.pathExtension.lowercaseString isEqualToString:@"zip"]) {
          worked = UnpackAll(file, folder);
        } else if (AddSystemFile(file.path)) {
          worked = true;
        } else {
          NSString* to = [folder stringByAppendingPathComponent:file.lastPathComponent];
          NSData* data = [NSData dataWithContentsOfURL:file];
          worked = data && [data writeToFile:to atomically:YES];
        }
        Again();
        Tell(worked ? @"Added. It is used when a game is started" : @"The file could not be copied");
      });
    }]];
    return rows;
  }];
}

RetroPage* ScreensPage() {
  static NSArray<NSArray<NSString*>*>* const kinds = @[
    @[ @"auto", @"Automatic", @"The largest for the shape of your screen" ], @[ @"stacked", @"One Above the Other", @"" ], @[ @"side", @"Side by Side", @"" ],
    @[ @"large", @"One Large, One Small", @"" ], @[ @"upper", @"Only the Upper One", @"" ], @[ @"lower", @"Only the Lower One", @"" ],
  ];
  RetroPage* page = [RetroPage title:@"Screens" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    if (InSkin()) {
      [rows addObject:[RetroMenuRow heading:@"For play without a skin, and for hidden controls. This skin has places of its own for both screens; in Xenith's "
                                            @"own skins, Edit Layout moves them."]];
    }
    for (NSArray<NSString*>* kind in kinds) {
      RetroMenuRow* row = [RetroMenuRow choice:kind[1] checked:[Setting(@"Screens") isEqualToString:kind[0]] action:^{
        SetSetting(@"Screens", kind[0]);
        Looks();
      }];
      row.detail = kind[2].length ? kind[2] : nil;
      [rows addObject:row];
    }
    return rows;
  }];
  page.clear = YES;
  return page;
}

// The functions that need no running game.
bool Always(NSString* id) {
  static NSSet* const names = [NSSet setWithArray:@[ @"rewind", @"skins", @"nextskin", @"shaders", @"palette", @"scaling", @"pixels", @"hide", @"turn", @"volume",
                                                      @"screens", @"swap", @"jit", @"system", @"analog",
                                                      @"haptics", @"pads", @"options", @"core", @"vram", @"shortcuts", @"order", @"trophies", @"airplay" ]];
  return [names containsObject:id] || (g_game && ([id isEqualToString:@"cheats"] || [id isEqualToString:@"manual"]));
}

}  // namespace

RetroPage* PageOf(NSString* id) {
  static NSDictionary<NSString*, RetroPage* (^)(void)>* const pages = @{
    @"states" : ^{ return StatesPage(); }, @"skins" : ^{ return SkinsPage(); }, @"shaders" : ^{ return ShadersPage(); },
    @"palette" : ^{ return PalettePage(); }, @"options" : ^{ return OptionsPage(); }, @"core" : ^{ return CorePage(); },
    @"cheats" : ^{ return CheatsPage(); }, @"pads" : ^{ return PadsPage(); }, @"forward" : ^{ return ForwardPage(); },
    @"slow" : ^{ return SlowPage(); }, @"rewind" : ^{ return RewindPage(); }, @"savefile" : ^{ return SaveFilePage(); },
    @"manual" : ^{ return ManualPage(); }, @"shortcuts" : ^{ return ShortcutsPage(); }, @"order" : ^{ return OrderPage(); },
    @"airplay" : ^{ return AirPlayPage(); }, @"clip" : ^{ return ClipPage(); }, @"triggers" : ^{ return TriggersPage(); }, @"restart" : ^{ return RestartPage(); },
    @"screens" : ^{ return ScreensPage(); }, @"system" : ^{ return SystemPage(); }, @"disc" : ^{ return DiscPage(); },
    @"trophies" : ^{ return AchievementsPage(); }, @"net" : ^{ return NetPage(); },
    @"haptics" : ^{ return ChoicePage(@"Haptics", @"Haptics", kHaptics, ^{ Haptic(); }); },
    @"turn" : ^{ return ChoicePage(@"Orientation", @"Turn", kTurns, ^{ [g_screen lookChanged]; }); },
  };
  RetroPage* (^page)(void) = pages[id];
  return page ? page() : nil;
}

NSString* StateOf(NSString* id) {
  const auto is = [&](NSString* name) { return [id isEqualToString:name]; };
  if (is(@"forward")) {
    return g_run ? SpeedName(g_run->speed) : nil;
  }
  if (is(@"slow")) {
    return g_run && g_run->slow != 1 ? Times(g_run->slow) : @"Off";
  }
  if (is(@"rewind")) {
    return On(@"Rewind") ? @"On" : @"Off";
  }
  if (is(@"screens")) {
    return @{@"auto" : @"Automatic", @"stacked" : @"Stacked", @"side" : @"Side by Side", @"large" : @"Large & Small", @"upper" : @"Upper",
             @"lower" : @"Lower"}[Setting(@"Screens")];
  }
  if (is(@"swap")) {
    return On(@"Swapped") ? @"Swapped" : @"Normal";
  }
  if (is(@"analog")) {
    return On(@"Analog") ? @"On" : @"Off";
  }
  if (is(@"disc")) {
    return g_run ? [NSString stringWithFormat:@"%d of %d", g_run->disc + 1, g_run->discs.load()] : nil;
  }
  if (is(@"jit")) {  // what the game has, and what the next start will ask for
    return !g_run || g_run->jit == On(@"JIT") ? (On(@"JIT") ? @"On" : @"Off") : On(@"JIT") ? @"Not Available" : @"Off Next Time";
  }
  if (is(@"volume")) {
    return On(@"Volume") ? @"On" : @"Off";
  }
  if (is(@"hide")) {
    return On(@"Hide") ? @"Hidden" : @"Shown";
  }
  if (is(@"pixels")) {
    return On(@"Smooth") ? @"Smooth" : @"Sharp";
  }
  if (is(@"scaling")) {
    return On(InSkin() && !On(@"Hide") ? @"Stretch" : @"Fill") ? @"Stretch" : @"Fit";
  }
  if (is(@"haptics")) {
    return kHaptics[NSUInteger(std::clamp<NSInteger>(Number(@"Haptics"), 0, 5))];
  }
  if (is(@"turn")) {
    return @[ @"Auto", @"Upright", @"Lying" ][NSUInteger(std::clamp<NSInteger>(Number(@"Turn"), 0, 2))];
  }
  if (is(@"skins")) {
    return RetroSkin.chosen.title ?: @"No Skin";
  }
  if (is(@"shaders")) {
    NSArray* stack = Setting(@"Shaders");
    return stack.count > 1 ? [NSString stringWithFormat:@"%lu", (unsigned long)stack.count]
                           : stack.count ? [stack[0][@"path"] lastPathComponent].stringByDeletingPathExtension : @"None";
  }
  if (is(@"core")) {
    return @(ChosenCore().name);
  }
  if (is(@"vram")) {
    NSDictionary* chosen = Setting(@"Core bsnes");
    return [chosen[@"bsnes_ppu_no_vram_blocking"] isEqualToString:@"ON"] ? @"Unblocked" : @"Normal";
  }
  if (is(@"cheats")) {
    NSUInteger on = 0;
    for (NSDictionary* cheat in Setting(@"Cheats")) {
      on += [cheat[@"on"] boolValue];
    }
    return on ? [NSString stringWithFormat:@"%lu on", (unsigned long)on] : nil;
  }
  if (is(@"net")) {
    return NetOn() ? @"Playing" : nil;
  }
  if (is(@"trophies")) {
    return AchievementsUser();
  }
  return nil;
}

bool Holds(NSString* id) { return [id isEqualToString:@"forward"] || [id isEqualToString:@"rewind"]; }

void Hold(NSString* id, bool down) {
  static int before = 1;
  if (!g_run || (down && (g_menu || NetOn()))) {
    return;
  }
  if ([id isEqualToString:@"forward"]) {
    if (down) {
      before = g_run->speed;
      g_run->speed = int(Number(@"Hold"));
    } else {
      g_run->speed = before;
      before = 1;
    }
  } else if (down && !On(@"Rewind")) {
    if (!Barred(@"Rewind") && !g_machine->heavy && !g_machine->large_states) {
      SetSetting(@"Rewind", @YES);
      ApplySpeed();
      Tell(@"Rewind is on from here. Hold the key again to go back in time");
    }
    return;
  } else if (!down || !Barred(@"Rewind")) {
    g_run->rewinding = down;
  }
  ApplySpeed();
}

// Done at once. False: it has a page.
static bool Act(NSString* id) {
  const auto is = [&](NSString* name) { return [id isEqualToString:name]; };
  const auto flip = [](NSString* key) { SetSetting(key, @(!On(key))); };
  if (is(@"save")) {
    SaveNow(^(bool worked) { Tell(worked ? @"State saved" : @"The state could not be saved"); });
  } else if (is(@"load")) {
    if (!Barred(@"Loading a state")) {
      for (const Kept_State& state : States()) {
        if (!state.automatic) {
          LoadFrom(state.path, ^(bool worked) {
            [RetroMenu.current close];
            Tell(worked ? @"State loaded" : @"The state could not be loaded");
          });
          return true;
        }
      }
      Tell(@"There is no state yet");
    }
  } else if (is(@"volume")) {
    flip(@"Volume");
    ApplySpeed();
  } else if (is(@"hide")) {
    flip(@"Hide");
    [g_screen lookChanged];
  } else if (is(@"swap")) {
    flip(@"Swapped");
    [g_screen lookChanged];
  } else if (is(@"analog")) {
    flip(@"Analog");
    if (g_run) {
      g_run->analog = On(@"Analog");
      Later([] { UseControllers(); });
    }
    Tell(On(@"Analog") ? @"Controller with sticks (DualShock)" : @"Controller without sticks: they are directions");
  } else if (is(@"jit")) {
    flip(@"JIT");
    if (g_run) {
      Tell(@"Used when a game is started again");
    }
  } else if (is(@"nextskin")) {
    NSArray<RetroSkin*>* all = RetroSkin.all;
    NSString* now = Setting(@"Skin");
    const NSUInteger at = [all indexOfObjectPassingTest:^(RetroSkin* each, NSUInteger, BOOL*) { return [each.key isEqualToString:now]; }];
    RetroSkin* next = all[at == NSNotFound ? 0 : (at + 1) % all.count];
    SetSetting(@"Skin", next.key);
    Looks();
    [g_screen say:next.title picture:nil];
  } else if (is(@"pixels")) {
    flip(@"Smooth");
    [g_screen lookChanged];
  } else if (is(@"scaling")) {
    flip(InSkin() && !On(@"Hide") ? @"Stretch" : @"Fill");
    [g_screen lookChanged];
  } else if (is(@"vram")) {
    LearnOptions();
    UseOption(@"bsnes_ppu_no_vram_blocking", [StateOf(@"vram") isEqualToString:@"Normal"] ? @"ON" : @"OFF");
  } else if (is(@"screenshot")) {
    UIImage* image = PictureNow(4);
    if (image) {
      Class<XenithCapture> xenith = (Class<XenithCapture>)NSClassFromString(@"XenithHost");
      if ([xenith respondsToSelector:@selector(keepScreenshot:)]) {
        if (![xenith keepScreenshot:image]) {  // else Xenith itself says so
          [g_screen say:@"The picture could not be saved" picture:nil];
        }
      } else {
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil);
        [g_screen say:@"Saved to Photos" picture:image];
      }
    }
  } else if (is(@"edit")) {
    [RetroMenu.current close];
    [g_screen editLayout];
  } else if (is(@"keyboard")) {
    [RetroMenu.current close];
    [g_screen toggleKeyboard];
  } else if (is(@"gamemenu")) {
    [RetroMenu.current close];
    Later([] {
      if (const auto open = reinterpret_cast<void (*)()>(dlsym(g_run->core->library, "xenith_scummvm_menu"))) {
        open();
      }
    });
  } else if (is(@"menu")) {
    [g_screen openMenu];
  } else if (is(@"quit")) {
    [XenithRetro quit];
  } else {
    return false;
  }
  return true;
}

void Perform(NSString* id) {
  if (!g_run) {
    return;
  }
  // From the row under the game, fast forward goes on by one step.
  if ([id isEqualToString:@"forward"] && !g_menu) {
    if (!NetOn()) {
      const int now = g_run->speed;
      g_run->speed = now >= kFastest ? 1 : now >= 5 ? kFastest : now + 1;
      g_run->slow = 1;
      ApplySpeed();
      [g_screen say:g_run->speed == 1 ? @"Fast forward off" : [@"Fast forward " stringByAppendingString:SpeedName(g_run->speed)] picture:nil];
      [g_screen lookChanged];
    }
    return;
  }
  if (!Act(id)) {
    [g_screen openMenu];
    [RetroMenu.current push:PageOf(id)];
  } else if (g_menu) {
    Again();
  }
}

RetroPage* MainPage() {
  RetroPage* page = [RetroPage title:g_game ? TitleOf(g_game) : @(g_machine->name) rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    for (const Function* function : InOrder()) {
      NSString* id = function->id;
      if (!g_run && !Always(id)) {
        continue;
      }
      RetroMenuRow* row = [RetroMenuRow title:function->title symbol:nil value:StateOf(id) action:^{
        if (g_run ? Act(id) : false) {
          Again();
        } else if (RetroPage* next = PageOf(id)) {
          [RetroMenu.current push:next];
        } else {  // in the library
          Act(id);
          Again();
        }
      }];
      row.image = IconOf(*function, 20);
      [rows addObject:row];
    }
    if (g_game) {
      RetroMenuRow* whose = [RetroMenuRow title:@"Changes For" symbol:@"scope" value:g_only_this ? @"This Game" : [NSString stringWithFormat:@"All %s", g_machine->name] action:^{
        g_only_this = !g_only_this;
        Again();
      }];
      [rows addObject:whose];
    }
    return rows;
  }];
  page.tiles = YES;
  return page;
}

}  // namespace xr

#pragma mark - An extra button's page

void OpenTrigger(NSDictionary* trigger, void (^changed)(NSDictionary*)) {
  NSMutableDictionary* now = [trigger mutableCopy];
  const auto set = ^(NSString* key, id value) {
    now[key] = value;
    changed([now copy]);
    [RetroMenu.current reload];
  };
  const auto number = [now, changed](NSString* title, NSString* key, double least, double most, double step, double preset, NSString* unit) {
    const double value = now[key] ? [now[key] doubleValue] : preset;
    const auto words = ^(double of) { return of == 0 && least == 0 ? @"Off" : [NSString stringWithFormat:@"%g %@", of, unit]; };
    RetroMenuRow* row = [RetroMenuRow title:title symbol:nil value:words(value) action:nil];
    row.least = least;
    row.most = most;
    row.step = step;
    row.now = value;
    __weak RetroMenuRow* weakRow = row;
    row.slide = ^(double to) {
      now[key] = @(to);
      weakRow.value = words(to);
      changed([now copy]);
    };
    return row;
  };
  RetroPage* page = [RetroPage title:@"Extra Button" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    const int does = [now[@"does"] intValue];
    [rows addObject:[RetroMenuRow title:@"Text" symbol:@"textformat" value:now[@"text"] action:^{
      Ask(@"Text on the Button", nil, @[ @"Text" ], @[ now[@"text"] ?: @"" ], ^(NSArray<NSString*>* said) { set(@"text", said[0]); });
    }]];
    [rows addObject:[RetroMenuRow title:@"Look" symbol:@"circle.circle" value:[now[@"look"] intValue] ? @"Flat" : @"Classic" action:^{
      set(@"look", @([now[@"look"] intValue] ? 0 : 1));
    }]];
    RetroMenuRow* what = [RetroMenuRow title:@"Works As" symbol:@"hand.tap" value:@[ @"Press", @"Lock", @"Combination" ][NSUInteger(does % 3)] action:^{
      set(@"does", @((does + 1) % 3));
    }];
    what.detail = @[ @"Pressed as long as you touch it", @"One touch presses it, the next lets go", @"One touch presses the buttons one after the other" ][NSUInteger(does % 3)];
    [rows addObject:what];
    if (does == 2) {
      [rows addObject:number(@"Each Is Pressed For", @"press", 17, 500, 1, 50, @"ms")];
      [rows addObject:number(@"Pause Between Them", @"pause", 0, 500, 1, 50, @"ms")];
    } else {
      [rows addObject:number(@"Turbo", @"turbo", 0, 30, 1, 0, @"times a second")];
    }
    if (does == 1) {
      [rows addObject:number(@"Lets Go by Itself After", @"stop", 0, 60, 1, 0, @"s")];
    }
    [rows addObject:[RetroMenuRow heading:does == 2 ? @"Presses, in this order" : @"Presses"]];
    NSArray* keys = now[@"keys"] ?: @[];
    if (does == 2) {
      NSMutableArray* names = [NSMutableArray array];
      for (NSString* each in keys) {
        [names addObject:TargetName(each)];
      }
      RetroMenuRow* line = [RetroMenuRow title:names.count ? [names componentsJoinedByString:@", "] : @"Nothing yet" symbol:@"list.number" value:nil action:nil];
      line.remove = ^{ set(@"keys", @[]); };
      [rows addObject:line];
    }
    for (const Key& key : Keys()) {
      NSString* name = key.name;
      const bool used = [keys containsObject:name];
      [rows addObject:[RetroMenuRow choice:does == 2 ? [@"Add " stringByAppendingString:key.title] : key.title checked:does != 2 && used action:^{
        NSMutableArray* list = [now[@"keys"] mutableCopy] ?: [NSMutableArray array];
        does != 2 && used ? [list removeObject:name] : [list addObject:name];
        set(@"keys", list);
      }]];
    }
    return rows;
  }];
  if (!RetroMenu.current.window) {
    [g_screen openMenu];
  }
  [RetroMenu.current push:page];
}
