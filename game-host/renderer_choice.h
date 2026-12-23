// For a game with a second renderer ("secondRenderer" in games.json): which one it runs on, and the
// row in its settings to choose. tools/prepare.py includes this only in that game's sources.
#pragma once

#import <UIKit/UIKit.h>

@protocol XenithRenderers
+ (NSString*)rendererLibrary;  // of the running game, as it was started
+ (NSString*)rendererSetting;
+ (NSString*)rendererCache;
+ (BOOL)originalRenderer;  // what the player chose for the next start
+ (void)setOriginalRenderer:(BOOL)original;
@end

static inline Class<XenithRenderers> XenithRenderer(void) {
  return (Class<XenithRenderers>)NSClassFromString(@"XenithHost");
}

static inline UIView* XenithRendererRow(void) {
  UILabel* label = [UILabel new];
  label.text = @"Renderer";
  label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
  label.textColor = UIColor.labelColor;
  UISegmentedControl* choice = [[UISegmentedControl alloc] initWithItems:@[ @"Xenalloy", @"Original" ]];
  choice.accessibilityLabel = label.text;
  choice.selectedSegmentIndex = [XenithRenderer() originalRenderer] ? 1 : 0;
  [choice setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
  [choice addAction:[UIAction actionWithHandler:^(UIAction* action) {
    [XenithRenderer() setOriginalRenderer:((UISegmentedControl*)action.sender).selectedSegmentIndex == 1];
  }] forControlEvents:UIControlEventValueChanged];
  UIStackView* row = [[UIStackView alloc] initWithArrangedSubviews:@[ label, choice ]];
  row.spacing = 12;
  row.alignment = UIStackViewAlignmentCenter;
  [row.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
  UILabel* help = [UILabel new];
  help.text = @"Applies the next time you start the game: save, then Quit to Library and press Play.";
  help.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
  help.textColor = UIColor.secondaryLabelColor;
  help.numberOfLines = 0;
  UIStackView* rows = [[UIStackView alloc] initWithArrangedSubviews:@[ row, help ]];
  rows.axis = UILayoutConstraintAxisVertical;
  return rows;
}
