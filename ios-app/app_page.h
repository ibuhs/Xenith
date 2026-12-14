// Opens a streaming app (apps/) over the library.
#pragma once

#import <UIKit/UIKit.h>

#include "importer.h"

// `closed` runs when the player is back in the library.
void OpenApp(UIViewController* from, const xenith::Game& app, void (^closed)(void));
bool AppIsOpen();
// What may be turned how while a Switch game has the screen; null when it is over.
void SetAppOrientations(unsigned long (*orientations)());
void CloseApp();  // what the Library button does
