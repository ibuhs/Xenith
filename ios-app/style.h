// Colours and type shared by the library's screens.
#pragma once

#import <UIKit/UIKit.h>

#include <cmath>

namespace style {

inline UIColor* Accent() { return [UIColor colorWithRed:0.55 green:0.98 blue:0.10 alpha:1]; }
inline UIColor* Ink() { return [UIColor colorWithRed:0.02 green:0.06 blue:0.02 alpha:1]; }
inline UIColor* Panel() { return [UIColor colorWithRed:0.065 green:0.085 blue:0.07 alpha:1]; }
inline UIColor* Line() { return [UIColor colorWithWhite:1 alpha:0.09]; }
inline UIColor* Quiet() { return [UIColor colorWithRed:0.66 green:0.71 blue:0.66 alpha:1]; }

inline UIFont* Display(CGFloat size) {
  UIFont* font = [UIFont systemFontOfSize:size weight:UIFontWeightHeavy width:UIFontWidthExpanded];
  return [UIFontMetrics.defaultMetrics scaledFontForFont:font maximumPointSize:size * 1.25];
}
inline UIFont* Text(CGFloat size, UIFontWeight weight = UIFontWeightRegular) {
  return [UIFontMetrics.defaultMetrics scaledFontForFont:[UIFont systemFontOfSize:size weight:weight]
                                        maximumPointSize:size * 1.35];
}

inline UILabel* Label(UIFont* font, UIColor* color, NSInteger lines = 1) {
  UILabel* label = [UILabel new];
  label.translatesAutoresizingMaskIntoConstraints = NO;
  label.font = font;
  label.textColor = color;
  label.numberOfLines = lines;
  label.adjustsFontForContentSizeCategory = YES;
  return label;
}

// The width a button with this title needs. A button's own answer is too small until it has been laid out once.
inline CGFloat ButtonWidth(NSString* title, bool symbol) {
  return std::ceil([title sizeWithAttributes:@{NSFontAttributeName : Text(16, UIFontWeightSemibold)}].width) + 44 +
         (symbol ? 30 : 0);
}

// `strong` is the one action a screen is about.
inline UIButton* Button(NSString* title, NSString* symbol, bool strong, void (^action)(void)) {
  UIButtonConfiguration* look = strong ? [UIButtonConfiguration filledButtonConfiguration]
                                       : [UIButtonConfiguration grayButtonConfiguration];
  look.title = title;
  look.image = symbol ? [UIImage systemImageNamed:symbol] : nil;
  look.imagePadding = 8;
  look.titleLineBreakMode = NSLineBreakByTruncatingTail;  // one line, so a button has the width it needs
  look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
  look.contentInsets = NSDirectionalEdgeInsetsMake(11, 20, 11, 22);
  look.preferredSymbolConfigurationForImage =
      [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightBold];
  look.baseBackgroundColor = strong ? Accent() : [UIColor colorWithWhite:1 alpha:0.11];
  look.baseForegroundColor = strong ? Ink() : UIColor.whiteColor;
  look.titleTextAttributesTransformer = ^(NSDictionary<NSAttributedStringKey, id>* attributes) {
    NSMutableDictionary* changed = [attributes mutableCopy];
    changed[NSFontAttributeName] = Text(16, UIFontWeightSemibold);
    return changed;
  };
  UIButton* button = [UIButton buttonWithConfiguration:look
                                         primaryAction:[UIAction actionWithHandler:^(UIAction*) { action(); }]];
  button.translatesAutoresizingMaskIntoConstraints = NO;
  [button setContentCompressionResistancePriority:UILayoutPriorityRequired
                                          forAxis:UILayoutConstraintAxisHorizontal];
  if (title) {
    NSLayoutConstraint* width = [button.widthAnchor constraintGreaterThanOrEqualToConstant:ButtonWidth(title, symbol != nil)];
    width.priority = UILayoutPriorityRequired - 1;
    width.active = YES;
  }
  return button;
}

// Shows which button a controller would press.
inline void Outline(UIButton* button, bool focused) {
  UIButtonConfiguration* look = button.configuration;
  look.background.strokeColor = focused ? UIColor.whiteColor : UIColor.clearColor;
  look.background.strokeWidth = focused ? 3 : 0;
  button.configuration = look;
}

// A mark from the app's pictures, drawn in the button's colour.
inline UIImage* Mark(NSString* file, CGFloat side) {
  UIImage* mark = [UIImage imageNamed:file];
  UIGraphicsImageRenderer* canvas = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)];
  return [[canvas imageWithActions:^(UIGraphicsImageRendererContext*) { [mark drawInRect:CGRectMake(0, 0, side, side)]; }]
      imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

inline UIImage* DiscordMark(CGFloat side) { return Mark(@"discord.png", side); }
inline UIImage* GitHubMark(CGFloat side) { return Mark(@"github.png", side); }

}  // namespace style
