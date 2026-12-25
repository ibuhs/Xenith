// The Rows home screen: a row of covers for Continue, the favorites, every collection and every console, below each other. The
// title of a row opens a page with all its games.
#pragma once

#import <UIKit/UIKit.h>

#include <string>
#include <vector>

#import "controller_input.h"
#include "importer.h"

namespace xenith {

// The settings.
bool HomeInRows();
void SetHomeInRows(bool rows);

inline constexpr const char* kContinueRow = "continue";

struct GameRow {
  std::string id;  // as the tab's
  NSString* name = nil;
  std::vector<const Game*> games;
  std::vector<std::string> consoles;  // Continue only: the name of each game's console
  NSString* hint = nil;               // in place of the covers of an empty one
  UIImage* photo = nil;               // beside the hint: the console
  bool takes_games = false;           // an empty one that offers to add some
  bool Continues() const { return id == kContinueRow; }
};

}  // namespace xenith

// What a row or its page tells the library.
@protocol GameRowsOwner <NSObject>
- (void)rowsSelected:(BOOL)animated;  // another game is the selected one
- (void)rowsPlay:(const xenith::Game&)game;  // or its page when it cannot be played yet
- (void)rowsDetails:(const xenith::Game&)game;
- (UIContextMenuConfiguration*)rowsMenuOf:(const xenith::Game&)game continuing:(BOOL)continuing;
- (UIMenu*)rowsMenuOfTitle:(const std::string&)row;  // nil for none
- (UIMenu*)rowsMenuToAdd;                            // for a console without games
- (UIImage*)rowsArtOf:(const xenith::Game&)game;     // for a game without a picture of where it stopped
- (void)rowsFill;  // `fills` has changed
@end

// One row: its title and its covers, which scroll sideways. Also the Continue row of the Tabs home screen.
@interface GameLine : UIView
@property(nonatomic, weak) id<GameRowsOwner> owner;
@property(nonatomic, copy) void (^tapped)(NSInteger item);
@property(nonatomic, copy) void (^titleTapped)(void);
@property(nonatomic, copy) void (^scrolled)(CGFloat x);  // by the player
@property(nonatomic) NSInteger focus;  // the selected game, or -1
@property(nonatomic, readonly) CGFloat place;
- (void)showRow:(const xenith::GameRow&)row side:(CGFloat)side left:(CGFloat)left right:(CGFloat)right place:(CGFloat)place;
- (void)reveal:(NSInteger)item animated:(BOOL)animated;
- (NSInteger)firstInView;
+ (CGFloat)heightFor:(CGFloat)side;  // with its title
@end

@interface RowsView : UIView
@property(nonatomic, weak) id<GameRowsOwner> owner;
@property(nonatomic, readonly) BOOL fills;    // the whole screen below the top line: swiped up, or a row's page is open
@property(nonatomic, readonly) BOOL pageOpen;
@property(nonatomic, readonly) std::string page;  // the row it shows
@property(nonatomic, readonly) const xenith::Game* selected;  // or null

- (void)showRows:(std::vector<xenith::GameRow>)rows;  // the selected game and every row's place stay
- (void)refreshCards;  // their pictures have changed
// How high the view can become. The rows there are ready from the beginning, so that the first swipe has none to make.
@property(nonatomic) CGFloat reach;
// The size of a cover, the margins beside and below, and the covers next to each other on an upright page.
- (void)placeWithSide:(CGFloat)side left:(CGFloat)left right:(CGFloat)right bottom:(CGFloat)bottom columns:(NSInteger)columns;
- (void)selectGame:(const xenith::Game*)game animated:(BOOL)animated;
- (void)toTop;
- (BOOL)openPage:(const std::string&)row;  // false when there is no such row
- (void)closePage;
- (void)setFull:(BOOL)full;
- (void)press:(PadButton)button;
- (void)showHints;  // a controller came or went
- (NSString*)check;  // for a test: how many covers are on the screen, how many are wrong or not there yet
@end
