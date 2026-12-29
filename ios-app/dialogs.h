// Messages, questions and file pickers of the library's screens. All of them open over whatever page
// is on top.
#pragma once

#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <cstdint>
#include <string>

#import "controller_input.h"

NSString* Str(const std::string& text);
NSString* ByteText(uint64_t bytes);

UIViewController* TopPage(UIViewController* from);

// `confirm` may be nil for a message with nothing to decide.
void Ask(UIViewController* from, NSString* title, NSString* message, NSString* yes, NSString* no,
         bool destructive, void (^confirm)(void));
void ShowText(UIViewController* from, NSString* title, NSString* message);

// Answers the question on screen: A confirms and B declines. Removing something takes X, so that a
// second press of A cannot do it.
void AnswerWithController(UIAlertController* alert, PadButton button);

// Adds how to answer with a controller to the text of a question that removes something.
NSString* WithControllerHint(NSString* message, NSString* yes, NSString* no);

// `picked` is not called when the player cancels.
// `cancelled` runs when the page was closed without a choice.
void PickFiles(UIViewController* from, NSArray<UTType*>* types, bool several, void (^picked)(NSArray<NSURL*>* urls),
               void (^cancelled)(void) = nil);
// Whether iOS made this copy for Xenith when it was picked (dialogs.mm, PickCopies): then nobody else needs it.
bool IsPickedCopy(NSURL* file);
void SaveFile(UIViewController* from, NSURL* file);
// Copies files or folders to where the player chooses in the Files app; `ended` runs after the copy or a cancel.
void ExportFiles(UIViewController* from, NSArray<NSURL*>* files, void (^ended)(void));
void ShareFiles(UIViewController* from, NSArray<NSURL*>* files);
