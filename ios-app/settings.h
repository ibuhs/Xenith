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
void OpenGitHub();  // Xenith's repository

}  // namespace xenith

// The launcher's settings: files, what applies to every game, how the library looks, and help.
@interface SettingsController : RowsPage
// `changed` is called when the library has to look different, `openGame` shows a game's page.
- (instancetype)initWithChanged:(void (^)(void))changed openGame:(void (^)(const xenith::Game&))openGame;
@end

// Who made what Xenith is built on, and the licenses of all of it (Licenses.json, made by tools/prepare.py).
@interface LicensesPage : RowsPage
@end

// The icons Xenith can have on the Home Screen: dictionaries of icons.json, with id, title, group and file.
NSArray<NSDictionary*>* AppIcons();
NSDictionary* AppIconNow();
UIImage* AppIconPicture(NSDictionary* icon);
