// What is touched: Xenith's own controls, skins, the row of shortcuts, the player's extra buttons, and their editor.
#pragma once
#import "retro.h"

// One orientation and shape of a skin, in the skin's own measure (`size`).
@interface RetroSkinLayout : NSObject
@property(nonatomic) CGSize size;
@property(nonatomic) CGRect screen;  // null: the skin leaves it to the player's app
@property(nonatomic) CGRect lower;   // the second screen, of a console that has two; else null
@property(nonatomic, copy) NSString* background;  // a file, or nil
@property(nonatomic, copy) NSArray<NSDictionary*>* items;  // frame, reach (NSValue), keys, pad or stick, picture, opacity
@property(nonatomic, copy) NSString* name;  // for what the player moved: "portrait" or "landscape"
@property(nonatomic, copy) NSString* key;   // the skin's
@property(nonatomic) BOOL flex;
@property(nonatomic) BOOL wallpaper;        // the background is the player's own picture
@end

@interface RetroSkin : NSObject
@property(nonatomic, copy) NSString* key;    // as in the setting "Skin"
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSString* folder;
@property(nonatomic, copy) NSString* detail;  // a line about it, or nil
@property(nonatomic) BOOL flex;
+ (NSArray<RetroSkin*>*)all;                 // for the console whose settings are in use, without Xenith's own controls
+ (RetroSkin*)chosen;                        // nil: Xenith's own controls
+ (NSString*)addFile:(NSURL*)file;           // what went wrong, or nil
- (RetroSkinLayout*)layoutFor:(CGSize)size;  // as the player moved it; nil: it has none for this shape
- (UIImage*)previewOf:(CGSize)size;
@end

NSString* SkinSettingKey(RetroSkinLayout* layout);

@protocol RetroControls
@property(nonatomic, readonly) UIView* view;
- (void)letGo;
@end

@interface RetroTouchPad : UIView <RetroControls>  // Xenith's own
@property(nonatomic) CGRect room;  // for the controls: the whole screen, or its lower part when upright
@property(nonatomic) BOOL upright;
@property(nonatomic) CGRect open;  // the touched screen: there only the buttons take touches
@end

@interface RetroSkinPad : UIView <RetroControls>
@property(nonatomic, strong) RetroSkinLayout* layout;
@property(nonatomic, readonly) CGRect picture;   // the skin's screen in this view
@property(nonatomic, readonly) CGRect lower;     // and the second one; null: there is none
@property(nonatomic, readonly) CGRect frameOfSkin;
@property(nonatomic) CGRect open;  // as above
@end

@interface RetroPen : UIView  // lies on the screen that is touched
- (void)letGo;
@end

@interface RetroShortcuts : UIView
- (void)reload;
- (void)placeUnder:(CGRect)picture scale:(CGFloat)scale around:(NSArray<NSValue*>*)keys;  // where the skin has its own
@end

@interface RetroTriggers : UIView
- (void)reload;
- (void)tick;    // turbo and combinations go on in time
- (void)letGo;
@end

@interface RetroEditor : UIView
- (instancetype)initWithFrame:(CGRect)frame pad:(RetroSkinPad*)pad done:(void (^)(void))done;
@end

namespace xr {
void Touched(int part, uint16_t mask);  // 0: the pad, 1: the extra buttons
int Sticks();                           // how many the console's controller has
NSString* TriggerKey();                 // the setting that holds the console's extra buttons for this shape of screen
}  // namespace xr
// The menu's page for one extra button; `changed` with each change (menu.mm).
void OpenTrigger(NSDictionary* trigger, void (^changed)(NSDictionary* trigger));
