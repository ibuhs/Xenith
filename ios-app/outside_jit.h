// JIT from StikDebug, an app of its own, for where Xenith's own way (a pairing record, a VPN extension and a helper
// extension, all in the Xbox 360 part) cannot work: inside LiveContainer, which runs no app extensions of its guests, and
// with a free Apple ID, which may not sign a VPN.
//
// Xenith gives StikDebug its process and the script that prepares code memory. StikDebug attaches and brings the player
// back; from there on everything is as with Xenith's own helper.
#pragma once

#import <Foundation/Foundation.h>

namespace xenith {

// Xenith runs inside LiveContainer (or an app made from it).
bool InsideAnotherApp();

// Whether JIT comes from StikDebug: always inside another app, else the player's choice in Settings.
bool JITFromStikDebug();
void SetJITFromStikDebug(bool on);

bool DebuggerAttached();
void LetDebuggerGo();  // one that attached for nothing but a test

// Main thread. `done` runs there too, with why it did not work. At once when a debugger is attached already, as after
// "Launch with JIT" in LiveContainer.
void AskStikDebug(void (^done)(BOOL attached, NSString* problem));

}  // namespace xenith
