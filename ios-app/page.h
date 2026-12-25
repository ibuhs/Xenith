// A page of rows over the library, such as the settings. Everything on it works with a controller too.
#pragma once

#import <UIKit/UIKit.h>

#import "controller_input.h"

// What the library needs from a page on top of it.
@protocol ControllerPage
- (void)press:(PadButton)button;
- (void)showFocus;  // a controller was connected or removed
- (void)reload;     // the games' files have changed
@end

// Buttons next to each other, or below each other where they do not fit.
@interface ButtonRow : UIStackView
- (instancetype)initWithButtons:(NSArray<UIButton*>*)buttons;
@end

@interface RowsPage : UIViewController <ControllerPage>
- (instancetype)initWithTitle:(NSString*)title;
// Puts the rows on the page. Called by reload after it has cleared the page.
- (void)build;

- (void)section:(NSString*)name note:(NSString*)note;
- (void)text:(NSString*)text;
- (void)view:(UIView*)view;  // a picture or chart, nothing to press
- (void)row:(NSString*)name help:(NSString*)help choices:(NSArray<NSString*>*)choices chosen:(NSInteger)chosen
     action:(void (^)(NSInteger))action;
// A row that opens something.
- (void)item:(NSString*)name line:(NSString*)line value:(NSString*)value image:(UIImage*)image
      action:(void (^)(void))action;
- (void)buttons:(NSArray<UIButton*>*)buttons;
// Square pictures with their names below, as many next to each other as fit. The chosen one is ringed.
- (void)pictures:(NSArray<UIImage*>*)pictures names:(NSArray<NSString*>*)names chosen:(NSInteger)chosen
          action:(void (^)(NSInteger))action;
@end
