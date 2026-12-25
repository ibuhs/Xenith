#pragma once
#import "retro.h"

// Xenith's own skins. They are drawn by the program, for the screen they are on: no files, and sharp at any size.
// To the rest a drawn skin looks like one from a file: its folder is "xenith:<style>", and Picture() asks here.
namespace xr {
struct SkinStyle {
  const char* id;
  NSString* title;
  NSString* detail;
};
extern const std::array<SkinStyle, 11> kSkinStyles;

bool IsDrawn(NSString* path);
// One shape of screen as in a skin's info.json, for the console whose settings are in use.
// `moved`: what the player placed otherwise, as the editor keeps it, or nil; the case is drawn to fit it.
NSDictionary* DrawnSkin(NSString* folder, CGSize size, UIEdgeInsets safe, NSDictionary* moved);
UIImage* DrawnPicture(NSString* path, CGSize size, CGFloat scale);
// Only the case, for controls that somebody else places (ios-app/pad_skins.mm): `controls` as described there.
UIImage* DrawnDeck(NSString* style, CGSize size, NSArray<NSDictionary*>* controls, CGFloat scale);
}  // namespace xr
