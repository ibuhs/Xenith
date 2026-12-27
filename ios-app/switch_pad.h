// The upright skins for the native Switch games that bring NX2Apple's gamepad. Those games know nothing of XenithPads, so
// their controls are covered by Xenith's own from here; NX18's games dress themselves and are left alone.
#pragma once

namespace xenith {

// Between a Switch game's start and its end. Main thread. Nothing of the game is changed: what is pressed is given to its
// gamepad view, and a game whose gamepad is not built as expected keeps its own controls.
void SkinSwitchPad(bool playing);

}  // namespace xenith
