// The menu over the game, and the settings in the library: pages of rows, for touch and for a controller.
#pragma once
#import "retro.h"

@interface RetroMenuRow : NSObject
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSString* detail;  // smaller, below
@property(nonatomic, copy) NSString* value;   // on the right
@property(nonatomic, strong) UIImage* image;  // before the title
@property(nonatomic) BOOL large;              // the image is a picture to look at, not a sign
@property(nonatomic) BOOL heading;            // nothing to choose
@property(nonatomic, strong) NSNumber* on;    // a switch
@property(nonatomic) BOOL checked;            // the one of several that is in use
@property(nonatomic, copy) void (^action)(void);
@property(nonatomic, copy) void (^remove)(void);
@property(nonatomic) double least, most, step, now;  // a slider when most > least
@property(nonatomic, copy) void (^slide)(double now);
+ (RetroMenuRow*)heading:(NSString*)title;
+ (RetroMenuRow*)title:(NSString*)title symbol:(NSString*)symbol value:(NSString*)value action:(void (^)(void))action;
+ (RetroMenuRow*)title:(NSString*)title on:(bool)on action:(void (^)(void))action;
+ (RetroMenuRow*)choice:(NSString*)title checked:(bool)checked action:(void (^)(void))action;
@end

@interface RetroPage : NSObject
@property(nonatomic, copy) NSString* title;
@property(nonatomic) BOOL tiles;  // the rows as a grid
@property(nonatomic) BOOL clear;  // what it changes can be seen: the game stays in view
@property(nonatomic, copy) NSArray<RetroMenuRow*>* (^rows)(void);
+ (RetroPage*)title:(NSString*)title rows:(NSArray<RetroMenuRow*>* (^)(void))rows;
@end

@interface RetroMenu : UIView
+ (RetroMenu*)current;
- (instancetype)initWithHost:(UIViewController*)host page:(RetroPage*)page closed:(void (^)(void))closed;
- (void)push:(RetroPage*)page;
- (void)pop;
- (void)close;
- (void)reload;
- (void)say:(NSString*)note;
- (void)press:(uint16_t)pressed;
- (UIViewController*)host;
@end

namespace xr {
RetroPage* MainPage();
RetroPage* PageOf(NSString* function);  // nil: it is done at once
RetroPage* AchievementsPage();
RetroPage* NetPage();
void Pick(NSArray<NSString*>* endings, void (^then)(NSURL* file));  // a file of the player's; it may be read during `then`
void Ask(NSString* title, NSString* text, NSArray<NSString*>* fields, NSArray<NSString*>* now, void (^then)(NSArray<NSString*>* said));
void Tell(NSString* text);  // in the menu when it is open, else over the game
}  // namespace xr
