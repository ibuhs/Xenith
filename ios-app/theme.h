// The library's colors and what is behind it. The colors of style.h read the theme, and change where they are shown.
#pragma once

#import <UIKit/UIKit.h>

#include <vector>

#include "importer.h"
#import "room.h"

namespace xenith {

struct Theme {
  NSString *key, *title;
  unsigned accent, second, base;  // second: the light in the other corner; base: the dark behind it
  NSString* icon;                 // the app icon of the same colors, as in icons.json
};

const std::vector<Theme>& Themes();
NSString* ThemeKey();  // "Cover": the colors follow the selected game
void SetTheme(NSString* key);
bool ThemeFollowsCover();
void ShowThemeOf(const Game* game);  // for the selected game; does nothing unless the theme follows it

// Picture: where the player stopped in the selected game, else its art. The numbers are kept in the settings.
enum class Behind { Art, Light, Plain, Photo, Picture };
Behind WhatIsBehind();  // Photo only while there is one
void SetBehind(Behind what);
UIImage* BehindPhoto();
bool SetBehindPhoto(UIImage* photo);

UIColor* ThemeSecond();
UIColor* ThemeBase();

// Calls `change` on `view` whenever the colors change: for layers, which keep the color they were given.
void OnTheme(UIView* view, void (^change)(__kindof UIView* view));

extern NSNotificationName const BehindChanged;

}  // namespace xenith

// Light of the theme's two colors, slowly moving; fills the screen behind the library.
@interface ThemeLight : UIView
- (void)setMoving:(BOOL)moving;
@end

@interface ThemePage : RoomPage
- (instancetype)initWithChanged:(void (^)(void))changed;
@end
