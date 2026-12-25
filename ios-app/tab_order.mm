#import "tab_order.h"

#include <algorithm>

#import "dialogs.h"
#import "style.h"
#include "tab_rules.h"

namespace xenith {

static NSString* const kOrder = @"TabOrder";

std::vector<std::string> TabOrder() {
  std::vector<std::string> order;
  for (NSString* id in [NSUserDefaults.standardUserDefaults stringArrayForKey:kOrder]) {
    order.push_back(id.UTF8String);
  }
  return order;
}

void SetTabOrder(const std::vector<std::string>& order) {
  NSMutableArray<NSString*>* ids = [NSMutableArray array];
  for (const std::string& id : order) {
    [ids addObject:Str(id)];
  }
  ids.count ? [NSUserDefaults.standardUserDefaults setObject:ids forKey:kOrder] : [NSUserDefaults.standardUserDefaults removeObjectForKey:kOrder];
}

}  // namespace xenith

@interface TabOrderPage () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation TabOrderPage {
  std::vector<std::pair<std::string, NSString*>> _tabs;
  std::vector<std::string> _natural;
  void (^_changed)(void);
  UITableView* _table;
  UILabel* _help;
  NSInteger _focus;  // with a controller
  BOOL _held;        // the focused tab moves along
}

- (instancetype)initWithTabs:(std::vector<std::pair<std::string, NSString*>>)tabs natural:(std::vector<std::string>)natural
                     changed:(void (^)(void))changed {
  self = [super initWithNibName:nil bundle:nil];
  _tabs = std::move(tabs);
  _natural = std::move(natural);
  _changed = changed;
  self.modalPresentationStyle = UIModalPresentationPageSheet;
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  __weak TabOrderPage* weakSelf = self;
  self.view.backgroundColor = [UIColor colorWithWhite:0.07 alpha:1];
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  UILabel* title = style::Label(style::Text(24, UIFontWeightBold), UIColor.whiteColor);
  title.text = @"Tabs";
  title.accessibilityTraits = UIAccessibilityTraitHeader;
  _help = style::Label(style::Text(14), style::Quiet());
  _help.numberOfLines = 0;
  UIButton* reset = style::Button(@"Reset", @"arrow.counterclockwise", false, ^{ [weakSelf reset]; });
  UIButton* done = style::Button(@"Done", @"checkmark", true, ^{ [weakSelf dismissViewControllerAnimated:YES completion:nil]; });
  _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
  _table.backgroundColor = UIColor.clearColor;
  _table.dataSource = self;
  _table.delegate = self;
  _table.editing = YES;
  _table.rowHeight = 52;
  [_table registerClass:UITableViewCell.class forCellReuseIdentifier:@"tab"];
  for (UIView* view in @[ title, _help, reset, done, _table ]) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:view];
  }
  UILayoutGuide* safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [title.topAnchor constraintEqualToAnchor:safe.topAnchor constant:22],
    [title.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:22],
    [title.trailingAnchor constraintLessThanOrEqualToAnchor:reset.leadingAnchor constant:-8],
    [done.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
    [done.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-18],
    [reset.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
    [reset.trailingAnchor constraintEqualToAnchor:done.leadingAnchor constant:-8],
    [_help.topAnchor constraintEqualToAnchor:done.bottomAnchor constant:10],
    [_help.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
    [_help.trailingAnchor constraintEqualToAnchor:done.trailingAnchor],
    [_table.topAnchor constraintEqualToAnchor:_help.bottomAnchor constant:2],
    [_table.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
    [_table.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
    [_table.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
  ]];
  [self showFocus];
}

- (void)keep {
  std::vector<std::string> now;
  for (const auto& tab : _tabs) {
    now.push_back(tab.first);
  }
  xenith::SetTabOrder(xenith::Remembered(now, xenith::TabOrder()));
  _changed();
}

- (void)reset {
  xenith::SetTabOrder({});
  std::ranges::stable_sort(_tabs, {}, [&](const auto& tab) { return std::ranges::find(_natural, tab.first) - _natural.begin(); });
  _held = NO;
  [_table reloadData];
  [self showFocus];
  _changed();
}

- (void)moveFrom:(NSInteger)from to:(NSInteger)to {
  auto tab = _tabs[size_t(from)];
  _tabs.erase(_tabs.begin() + from);
  _tabs.insert(_tabs.begin() + to, std::move(tab));
  [self keep];
}

- (NSInteger)tableView:(UITableView*)table numberOfRowsInSection:(NSInteger)section {
  return NSInteger(_tabs.size());
}

- (UITableViewCell*)tableView:(UITableView*)table cellForRowAtIndexPath:(NSIndexPath*)path {
  UITableViewCell* cell = [table dequeueReusableCellWithIdentifier:@"tab" forIndexPath:path];
  UIListContentConfiguration* text = UIListContentConfiguration.cellConfiguration;
  text.text = _tabs[size_t(path.row)].second;
  text.textProperties.font = style::Text(17, UIFontWeightMedium);
  text.textProperties.color = UIColor.whiteColor;
  cell.contentConfiguration = text;
  [self paint:cell at:path.row];
  return cell;
}

- (void)paint:(UITableViewCell*)cell at:(NSInteger)row {
  const BOOL on = ControllerInput.connected && row == _focus;
  UIBackgroundConfiguration* back = UIBackgroundConfiguration.listCellConfiguration;
  back.backgroundColor = on && _held ? [style::Accent() colorWithAlphaComponent:0.35] : [UIColor colorWithWhite:1 alpha:on ? 0.18 : 0.08];
  back.strokeColor = on ? style::Accent() : nil;
  back.strokeWidth = on ? 2 : 0;
  cell.backgroundConfiguration = back;
}

- (BOOL)tableView:(UITableView*)table canMoveRowAtIndexPath:(NSIndexPath*)path { return YES; }
- (UITableViewCellEditingStyle)tableView:(UITableView*)table editingStyleForRowAtIndexPath:(NSIndexPath*)path { return UITableViewCellEditingStyleNone; }
- (BOOL)tableView:(UITableView*)table shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath*)path { return NO; }
- (void)tableView:(UITableView*)table moveRowAtIndexPath:(NSIndexPath*)from toIndexPath:(NSIndexPath*)to { [self moveFrom:from.row to:to.row]; }

- (void)press:(PadButton)button {
  const NSInteger last = NSInteger(_tabs.size()) - 1;
  if (button == PadUp || button == PadDown) {
    const NSInteger to = std::clamp<NSInteger>(_focus + (button == PadUp ? -1 : 1), 0, last);
    if (to != _focus && _held) {
      [self moveFrom:_focus to:to];
      [_table moveRowAtIndexPath:[NSIndexPath indexPathForRow:_focus inSection:0] toIndexPath:[NSIndexPath indexPathForRow:to inSection:0]];
    }
    _focus = to;
    [self showFocus];
  } else if (button == PadA) {
    _held = !_held;
    [self showFocus];
  } else if (button == PadB) {
    if (_held) {
      _held = NO;
      [self showFocus];
    } else {
      [self dismissViewControllerAnimated:YES completion:nil];
    }
  }
}

- (void)showFocus {
  _help.text = ControllerInput.connected ? @"Pick a tab up with A, move it, and put it down with A." : @"Drag a tab by its handle. Rows use the same order.";
  for (NSIndexPath* path in _table.indexPathsForVisibleRows) {
    [self paint:[_table cellForRowAtIndexPath:path] at:path.row];
  }
  if (ControllerInput.connected && _focus < NSInteger(_tabs.size())) {
    [_table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:_focus inSection:0] atScrollPosition:UITableViewScrollPositionNone animated:YES];
  }
}

- (void)reload {}
@end
