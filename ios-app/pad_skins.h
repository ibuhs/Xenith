// Skins for the touch controls of a game held upright: the case behind them and the look of every button, drawn by
// emulators/retro/skins.mm for wherever the controls are. For the native Xbox 360 games and the emulators that bring
// controls of their own; the classic consoles have theirs in the retro part.
#pragma once

#import <UIKit/UIKit.h>

#import "page.h"

// Found by name (NSClassFromString) by the games and the emulator parts, which do not link against the app.
// Consoles: xbox360, ps2, psp, vita, gamecube, wii, wiiu, switch, cloud. Main thread only.
//
// A control is a dictionary: `kind` (round, plate, shoulder, pill, small, menu, pad, stick, or other for one that shows
// itself), `label`, `color` (0 to 5, which of the round buttons), `frame` (NSValue, in the deck), and for `dress:`
// instead of the frame `view`, for a stick also `knob`, and for a pad of four buttons `views` (up, down, left, right).
// The controls stay where they are and are nearly invisible while dressed; their looks are in the deck, below them.
@interface XenithPads : NSObject
// NO without a skin for the console; the controls then look as they did.
+ (BOOL)dress:(UIView*)deck console:(NSString*)console controls:(NSArray<NSDictionary*>*)controls;
+ (void)undress:(UIView*)deck;
// For controls that are not views.
+ (BOOL)dresses:(NSString*)console;
+ (UIImage*)deck:(CGSize)size console:(NSString*)console controls:(NSArray<NSDictionary*>*)controls;
// Where the controls of an upright game go on a case of this size, with room between them (pad_places.h). `bottom` is what
// the home indicator takes. Keys: l1 l2 l3 r1 r2 r3 dpad lstick rstick north south west east select start home fast menu
// pressure, a b x y z on a GameCube's, a one two z c b_trigger minus plus home on a Wii's, and skin.
// Consoles as above, and classic for the Wii's Classic Controller. Values: CGRect.
+ (NSDictionary<NSString*, NSValue*>*)places:(CGSize)size bottom:(CGFloat)bottom console:(NSString*)console keys:(NSArray<NSString*>*)keys;
// The key with the brush: a tap takes the next skin, a long press shows them all. It draws itself; `dress:` puts one on
// its deck, at the control of kind "skin" or where there is room. In a deck's own picture it is a small one labelled "skin".
+ (UIControl*)skinKey:(NSString*)console;
// Where that key fits between controls that somebody else placed; null when it does not.
+ (CGRect)skinPlace:(CGSize)size controls:(NSArray<NSDictionary*>*)controls;
+ (UIImage*)button:(NSString*)kind label:(NSString*)label color:(NSInteger)color size:(CGSize)size console:(NSString*)console;
@end

// Posted when another skin was chosen.
#define XenithPadSkinChanged @"XenithPadSkinChanged"

@interface PadSkinsPage : RowsPage
- (instancetype)init;  // all consoles
- (instancetype)initWithConsole:(NSString*)console;
@end
