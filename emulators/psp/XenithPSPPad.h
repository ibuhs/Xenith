// Xenith's PSP part: the upright skin of the touch controls (ios-app/pad_skins.h), between PPSSPP's drawing
// (XenithPSPPad.cpp) and UIKit's (XenithPSP.mm). Built with PPSSPP's iOS code (stage.py).
#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

// One control, as pad_skins.h describes it; its frame in pixels, in the deck.
struct XenithPSPControl {
	const char *kind;
	const char *label;
	int color;
	float x, y, w, h;
};

struct XenithPSPPicture {
	int width = 0, height = 0;
	std::vector<uint8_t> rgba;  // premultiplied, as PPSSPP's atlas is
};

struct XenithPSPSkin {
	std::string key;
	bool dressed = false;  // false: no skin was chosen
	float change[4] = {};  // the key that changes the skin: x, y, w, h in points, in the deck; no width: no room
	XenithPSPPicture deck;
	std::vector<XenithPSPPicture> looks;  // one for each control; empty for the kind "other"
};

// Whether the player has chosen a skin. Any thread.
bool XenithPSPSkinChosen();
// Where the controls (named as in pad_skins.h) go in a deck of this size, in pixels; empty without Xenith's skins.
struct XenithPSPPlace {
	std::string key;
	float x, y, w, h;
};
std::vector<XenithPSPPlace> XenithPSPPlaces(int width, int height, float bottom, const std::vector<std::string> &keys);
// The skin was just drawn, with its deck's upper edge there: the key that changes it, which is Xenith's, stays for now.
void XenithPSPSkinShown(const std::shared_ptr<const XenithPSPSkin> &skin, int top);

// The cap of a stick, as a part of its ring's width.
constexpr float kXenithPSPCap = 0.66f;

// The skin for these controls, or null while the main thread draws it. Any thread; cheap once it is there.
std::shared_ptr<const XenithPSPSkin> XenithPSPSkinFor(int width, int height, const std::vector<XenithPSPControl> &controls);
