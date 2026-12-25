// The look of the achievements page, for every page like it: a dark room with slow light in its corners, glass cards,
// tiles with covers and rings that fill. RoomPage lays its pieces out from the top and works with a controller.
#pragma once

#import <UIKit/UIKit.h>

#import "importer.h"
#import "page.h"

UIImage* Cover(const xenith::Game& game);               // library.mm
NSString* ConsoleTitle(const std::string& console);  // as on its tab

namespace room {

UIColor* Hex(unsigned value, CGFloat alpha = 1);
NSString* Number(NSInteger value);
bool Still();  // the player asked for less motion
void Shade(CGContextRef to, UIBezierPath* path, NSArray<UIColor*>* colors, CGPoint from, CGPoint until);
void Centered(UIImage* image, CGRect r);
void Glow(CALayer* layer, UIColor* color, CGFloat radius, float strength);
UIButton* CloseButton(void (^action)(void));
UILabel* Words(CGFloat size, UIFontWeight weight, UIColor* color, NSInteger lines = 1);

UIColor* Lighter(UIColor* color, CGFloat by);
// A symbol on a small lit plate of that color.
UIImage* Plate(NSString* symbol, UIColor* color, CGFloat side);
// "in 3 weeks" turned round: "3 weeks ago", from seconds since 1970.
NSString* Ago(double when);

}  // namespace room

// A ring that fills, with room for something in its middle.
@interface TrophyRing : UIView
@property(nonatomic) CGFloat share;
@property(nonatomic) CGFloat thickness;
@property(nonatomic) UIColor *from, *to;
- (void)setShare:(CGFloat)share animated:(BOOL)animated;
@end

// The dark room: slow light in two corners and a little dust in it.
@interface TrophyLight : UIView
- (instancetype)initWithColor:(UIColor*)color;
@end

// A glass card: a plate, a title, a line below it, and at its end a value, a view or an arrow.
@interface RoomCard : UIControl
@property(nonatomic) BOOL chosen;      // with a controller
@property(nonatomic) BOOL plain;       // no arrow
@property(nonatomic) UIView* accessory;  // in place of the value
@property(nonatomic, readonly) UILabel *title, *line, *value;
@property(nonatomic) CGFloat progress;  // below the text; less than 0 for none
@property(nonatomic) UIImage* picture;  // in place of the plate, a cover
- (instancetype)initWithSymbol:(NSString*)symbol color:(UIColor*)color title:(NSString*)title line:(NSString*)line
                         value:(NSString*)value action:(void (^)(void))action;
- (CGFloat)heightFor:(CGFloat)width;
@end

// A game: its cover, title and one line. The cover is read when the tile comes into view.
@interface RoomTile : UIControl
@property(nonatomic) BOOL chosen;
@property(nonatomic) UIImage* badge;
@property(nonatomic) UIColor* tint;  // of the line
- (instancetype)initWithGame:(const xenith::Game&)game line:(NSString*)line action:(void (^)(void))action;
// Something that is not in the library: `load` is asked for its picture when the tile comes into view, and may answer later.
- (instancetype)initWithTitle:(NSString*)title line:(NSString*)line load:(void (^)(void (^)(UIImage*)))load action:(void (^)(void))action;
@property(nonatomic) NSString* words;  // the line, to change it while the tile is shown
@property(nonatomic, copy) UIMenu* (^menuFor)(void);  // when it is held
- (void)inView:(BOOL)shown;
@end

@interface RoomPage : UIViewController <ControllerPage>
- (instancetype)initWithTitle:(NSString*)title color:(UIColor*)color;
@property(nonatomic, readonly) UIScrollView* scroll;
@property(nonatomic, readonly) CGFloat side;  // where the pieces begin
@property(nonatomic, readonly) CGFloat wide;  // and how wide the page is between its margins
@property(nonatomic) CGFloat y;               // where the next piece goes
@property(nonatomic, readonly) UIColor* color;
@property(nonatomic, readonly) BOOL shown;    // it has been on the screen, so nothing needs to make an entrance

- (void)build;    // for the page: puts its pieces on
- (void)rebuild;  // clears the page and builds it again where it was
- (void)back;     // B, and the cross

- (void)put:(UIView*)view height:(CGFloat)height gap:(CGFloat)gap;
- (void)heading:(NSString*)text;
- (UILabel*)text:(NSString*)text;
- (void)cards:(NSArray<RoomCard*>*)cards;  // next to each other where there is room
- (void)tiles:(NSArray<RoomTile*>*)tiles;
- (void)buttons:(NSArray<UIButton*>*)buttons;  // as many in a line as fit
// One of several: the chosen one is lit.
- (void)choices:(NSArray<NSString*>*)names symbols:(NSArray<NSString*>*)symbols chosen:(NSInteger)chosen action:(void (^)(NSInteger))action;
// A line of figures, each with a symbol over it; `action` may be nil.
- (void)figures:(NSArray<NSString*>*)figures names:(NSArray<NSString*>*)names symbols:(NSArray<NSString*>*)symbols
         colors:(NSArray<UIColor*>*)colors action:(void (^)(NSInteger))action;
@end
