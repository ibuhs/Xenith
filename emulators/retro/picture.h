// The game's picture, drawn with Metal; through RetroArch shaders when the player chose some.
#pragma once
#import "retro.h"

@interface RetroPicture : UIView
@property(nonatomic) CGRect room;    // where the picture may be; of two screens, the upper one
@property(nonatomic) CGRect lower;   // the other one; null: it is not shown
@property(nonatomic) BOOL stretched;  // it fills the room, whatever its shape
- (void)draw;
- (void)again;  // drawn even if the game has shown nothing new
- (CGRect)boxOf:(int)part;  // where a screen (0, 1) is, as it is drawn; null: it is not
@end

namespace xr {
// Two screens in a room without a skin, as the player wants them ("Screens", "Swapped"): the upper one's place, the lower one's.
void Arrange(CGRect room, CGRect places[2]);
struct ShaderFile {
  NSString* path;   // as kept in the settings: "crt/CRT v1.slangp", or "*/..." for one of the player's
  NSString* title;
};
std::vector<ShaderFile> Shaders();
NSString* ShaderPath(NSString* kept);
struct ShaderParameter {
  NSString *name, *title;
  float preset, least, most, step;
};
std::vector<ShaderParameter> ShaderParameters(NSString* kept);
}  // namespace xr
