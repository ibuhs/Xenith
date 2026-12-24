// The row every game's settings panel starts with in Xenith.

namespace {

UIViewController* Presenter(UIView* view) {
  UIViewController* controller = view.window.rootViewController;
  while (controller.presentedViewController) {
    controller = controller.presentedViewController;
  }
  return controller;
}

}  // namespace

static UIButton* XenithButton(NSString* title, NSString* symbol) {
  UIButtonConfiguration* look = [UIButtonConfiguration tintedButtonConfiguration];
  look.title = title;
  look.titleLineBreakMode = NSLineBreakByTruncatingTail;
  look.image = [UIImage systemImageNamed:symbol];
  look.imagePadding = 8;
  look.preferredSymbolConfigurationForImage =
      [UIImageSymbolConfiguration configurationWithScale:UIImageSymbolScaleSmall];
  look.baseForegroundColor = [UIColor colorWithRed:0.56 green:1 blue:0.16 alpha:1];
  look.baseBackgroundColor = [UIColor colorWithRed:0.30 green:0.85 blue:0.05 alpha:1];
  UIButton* button = [UIButton buttonWithConfiguration:look primaryAction:nil];
  [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
  return button;
}

UIView* XenithQuitRow(void) {
  UIButton* menu = XenithButton(@"Game Menu", @"slider.horizontal.3");
  [menu addAction:[UIAction actionWithHandler:^(UIAction*) { [XenithApp() openMenu]; }] forControlEvents:UIControlEventTouchUpInside];
  UIButton* button = XenithButton(@"Quit to Library", @"square.grid.2x2.fill");
  __weak UIButton* weakButton = button;
  [button addAction:[UIAction actionWithHandler:^(UIAction*) {
    UIAlertController* alert = [UIAlertController
        alertControllerWithTitle:@"Quit to Library?"
                         message:@"Anything since your last save in the game is lost."
                  preferredStyle:UIAlertControllerStyleAlert];
    alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [alert addAction:[UIAlertAction actionWithTitle:@"Keep Playing"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Quit"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction*) { [XenithApp() quitGame]; }]];
    [Presenter(weakButton) presentViewController:alert animated:YES completion:nil];
  }] forControlEvents:UIControlEventTouchUpInside];
  UIStackView* row = [[UIStackView alloc] initWithArrangedSubviews:@[ menu, button ]];
  row.spacing = 8;
  // Not in proportion to the titles: that holds the whole panel to exactly the two titles' width.
  row.distribution = UIStackViewDistributionFillEqually;
  return row;
}

UIView* XenithPictureRow(void) {
  UILabel* label = [UILabel new];
  label.text = @"Upright Picture";
  label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
  label.textColor = UIColor.labelColor;
  label.numberOfLines = 0;
  UISegmentedControl* shapes = [[UISegmentedControl alloc] initWithItems:@[ @"Fit", @"Fill", @"Zoom" ]];
  shapes.accessibilityLabel = label.text;
  shapes.selectedSegmentIndex = [XenithApp() uprightPicture];
  [shapes setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
  [shapes addAction:[UIAction actionWithHandler:^(UIAction* action) {
    UISegmentedControl* control = (UISegmentedControl*)action.sender;
    [XenithApp() setUprightPicture:control.selectedSegmentIndex];
    for (UIView* view = control; view; view = view.superview) {  // up to the game's overlay
      [view setNeedsLayout];
    }
  }] forControlEvents:UIControlEventValueChanged];
  UIStackView* row = [[UIStackView alloc] initWithArrangedSubviews:@[ label, shapes ]];
  row.spacing = 12;
  row.alignment = UIStackViewAlignmentCenter;
  [row.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
  row.hidden = ![XenithApp() uprightGames];
  return row;
}
