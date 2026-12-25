#pragma once

#import <UIKit/UIKit.h>

#include "importer.h"

// Opens the window with the games. Called once.
void ShowLibrary(UIWindowScene* scene);

// For the pages over it. The first three close every page first.
void LibraryPlay(const xenith::Game& game);
void LibraryImport();
void LibraryShowTab(NSString* tab);  // a tab's id, as "smart:never"
void LibraryShowGame(const xenith::Game& game);  // its page, over the one that is open
void LibraryRefresh();
UIViewController* LibraryOrderPage();  // the order of its tabs
