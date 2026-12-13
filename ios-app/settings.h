#pragma once

#import <UIKit/UIKit.h>

#include "importer.h"
#import "page.h"

namespace xenith {

// How the library looks.
bool MovingArt();
enum class Order { Recent, Name, PlayTime };
Order LibraryOrder();
void SetLibraryOrder(Order order);
NSInteger CoversPerRow();  // in the grid of an upright screen

void OpenDiscord();

}  // namespace xenith

// The launcher's settings: files, what applies to every game, how the library looks, and help.
@interface SettingsController : RowsPage
// `changed` is called when the library has to look different, `openGame` shows a game's page.
- (instancetype)initWithChanged:(void (^)(void))changed openGame:(void (^)(const xenith::Game&))openGame;
@end
