// Xenith's PSP part: PPSSPP's touch controls in Xenith's drawn skin, when a game is held upright. The case fills the
// screen below the picture, and each control in it gets a drawn look in place of PPSSPP's own. PPSSPP's default places
// give way to Xenith's, which leave room between the controls; a layout the player made stays. It is drawn where PPSSPP
// draws its controls, by PPSSPP, so messages, menus and the layout editor are over it or without it as before, and the
// controls keep their touches. Built with PPSSPP's iOS code (stage.py).

#include <algorithm>
#include <cmath>
#include <cstring>

#include "Common/GPU/thin3d.h"
#include "Common/StringUtils.h"
#include "Common/System/Display.h"
#include "Common/System/System.h"
#include "Common/UI/Context.h"
#include "Core/Config.h"
#include "Core/Core.h"
#include "Core/HLE/sceCtrl.h"
#include "GPU/Common/Overlay.h"
#include "GPU/Common/PresentationCommon.h"
#include "UI/GamepadEmu.h"

#include "XenithPSPPad.h"

namespace {

// What a custom button's image says, as text; empty for an image that is no letter or sign.
const char *CustomLabel(int image) {
	static const char *const labels[] = {
		"1", "2", "3", "4", "5", "6", "A", "B", "C", "D", "E", "F", "○", "✕", "□", "△", "L", "R", "START", "SELECT",
		"", "", "", "▲", "▼", "◀", "▶", "", "", "", "◀", "▶", "▲", "▼", "…",
	};
	return image >= 0 && image < (int)ARRAY_SIZE(labels) ? labels[image] : "";
}

XenithPSPControl Describe(GamepadComponent *view) {
	static const struct {
		const char *name;
		XenithPSPControl as;
	} known[] = {
		{ "Cross button", { "round", "✕", 0 } },
		{ "Circle button", { "round", "○", 1 } },
		{ "Square button", { "round", "□", 2 } },
		{ "Triangle button", { "round", "△", 3 } },
		{ "Start button", { "pill", "START", 0 } },
		{ "Select button", { "pill", "SELECT", 0 } },
		{ "Home button", { "pill", "HOME", 0 } },
		{ "Fast-forward button", { "pill", "FAST", 0 } },
		{ "Left shoulder button", { "shoulder", "L", 0 } },
		{ "Right shoulder button", { "shoulder", "R", 0 } },
		{ "D-pad", { "pad", "", 0 } },
		{ "Left analog stick", { "stick", "", 0 } },
		{ "Right analog stick", { "stick", "", 0 } },
		{ "Pause button", { "menu", "", 0 } },
	};
	const std::string name = view->DescribeText();
	for (const auto &one : known) {
		if (name == one.name) {
			// Round in the case, where there is no room for a word below it.
			const Bounds &bounds = view->GetBounds();
			if (!strcmp(one.as.kind, "pill") && bounds.w < bounds.h * 1.3f) {
				return { "small", !strcmp(one.as.label, "FAST") ? "▶▶" : !strcmp(one.as.label, "HOME") ? "⌂" : one.as.label, 0 };
			}
			return one.as;
		}
	}
	int custom = 0;
	if (sscanf(name.c_str(), "Custom %d button", &custom) == 1 && custom >= 1 && custom <= TouchControlConfig::CUSTOM_BUTTON_COUNT) {
		const char *label = CustomLabel(g_Config.CustomButton[custom - 1].image);
		const Bounds &bounds = view->GetBounds();
		if (*label) {
			return { bounds.w > bounds.h * 1.3f || bounds.h > bounds.w * 1.3f ? "shoulder" : "small", label, 0 };
		}
	}
	return { "other", "", 0 };
}

// pad_skins.h's name for a control's place; null for one that has none there.
const char *PlaceKey(const std::string &name) {
	static const char *const known[][2] = {
		{ "Cross button", "south" }, { "Circle button", "east" }, { "Square button", "west" }, { "Triangle button", "north" },
		{ "Start button", "start" }, { "Select button", "select" }, { "Home button", "home" }, { "Fast-forward button", "fast" },
		{ "Left shoulder button", "l1" }, { "Right shoulder button", "r1" }, { "D-pad", "dpad" },
		{ "Left analog stick", "lstick" }, { "Right analog stick", "rstick" },
	};
	for (const auto &one : known) {
		if (name == one[0]) {
			return one[1];
		}
	}
	return nullptr;
}

// Whether the controls are where InitPadLayout puts them. It keeps places as parts of the screen they were made for, which
// may have been another one (the Duo folded, or lying): that screen's size follows from what is a fixed way from an edge.
bool DefaultPlaces(const TouchControlConfig &config) {
	TouchControlConfig fresh;
	fresh.touchAnalogStick.show = config.touchAnalogStick.show;
	fresh.touchRightAnalogStick.show = config.touchRightAnalogStick.show;
	fresh.ResetLayout();
	const float x = config.touchDpad.x, y = config.touchStartKey.y - config.touchSelectKey.y;
	if (x <= 0.0f || y <= 0.0f || config.fActionButtonSpacing != 1.0f || config.fDpadSpacing != 1.0f) {
		return false;
	}
	InitPadLayout(&fresh, DeviceOrientation::Portrait, (int)(2.5 * D_pad_Radius * config.touchDpad.scale) / x, 70.0f / y);
	const auto same = [](const ConfigTouchPos &a, const ConfigTouchPos &b) {
		return !a.show || (fabsf(a.x - b.x) < 0.015f && fabsf(a.y - b.y) < 0.015f && fabsf(a.scale - b.scale) < 0.01f);
	};
	return same(config.touchActionButtonCenter, fresh.touchActionButtonCenter) && same(config.touchDpad, fresh.touchDpad) &&
		same(config.touchStartKey, fresh.touchStartKey) && same(config.touchSelectKey, fresh.touchSelectKey) &&
		same(config.touchHomeKey, fresh.touchHomeKey) && same(config.touchFastForwardKey, fresh.touchFastForwardKey) &&
		same(config.touchLKey, fresh.touchLKey) && same(config.touchRKey, fresh.touchRKey) &&
		same(config.touchAnalogStick, fresh.touchAnalogStick) && same(config.touchRightAnalogStick, fresh.touchRightAnalogStick);
}

}  // namespace

// Puts the controls where the case has them, or back.
void GamepadEmuView::XenithPlace(int width, int height, int top) {
	std::vector<std::string> keys;
	std::vector<UI::View *> views;
	bool ours = top > 0 && XenithPSPSkinChosen() && DefaultPlaces(g_Config.GetTouchControlsConfig(DeviceOrientation::Portrait));
	if (ours) {
		for (UI::View *view : views_) {
			GamepadComponent *component = dynamic_cast<GamepadComponent *>(view);
			const std::string name = component && view->GetVisibility() == UI::V_VISIBLE ? component->DescribeText() : "";
			if (const char *key = PlaceKey(name)) {
				keys.push_back(key);
				views.push_back(view);
			} else if (startsWith(name, "Custom ")) {
				ours = false;  // a button the player added stands among the others where they put it
				break;
			}
		}
	}
	if (!ours || keys.empty()) {
		if (!xenithPlaced_.empty()) {
			xenithPlaced_.clear();
			AnchorLayout::Layout();
		}
		return;
	}
	keys.push_back("skin");
	const float bottom = System_GetPropertyFloat(SYSPROP_DISPLAY_SAFE_INSET_BOTTOM) / g_display.dpi_scale_y;
	std::string made = StringFromFormat("%d %d %.0f", width, height - top, bottom);
	for (const std::string &key : keys) {
		made += " " + key;
	}
	if (made != xenithPlaced_) {
		xenithPlaces_ = std::make_shared<const std::vector<XenithPSPPlace>>(XenithPSPPlaces(width, height - top, bottom, keys));
		xenithPlaced_ = made;
	}
	for (const XenithPSPPlace &place : *xenithPlaces_) {
		for (size_t i = 0; i < views.size(); i++) {
			if (keys[i] == place.key) {
				views[i]->SetBounds(Bounds(place.x * g_display.dpi_scale_x, (place.y + top) * g_display.dpi_scale_y,
					place.w * g_display.dpi_scale_x, place.h * g_display.dpi_scale_y));
			}
		}
	}
}

GamepadEmuView::~GamepadEmuView() {
	XenithRelease();
}

void GamepadEmuView::DeviceLost() {
	XenithRelease();
	AnchorLayout::DeviceLost();
}

void GamepadEmuView::XenithRelease() {
	for (Draw::Texture *texture : xenithTextures_) {
		if (texture) {
			texture->Release();
		}
	}
	xenithTextures_.clear();
	xenithSkin_.reset();
}

void GamepadEmuView::Draw(UIContext &dc) {
	if (!XenithDraw(dc)) {
		if (!xenithPlaced_.empty() && !XenithPSPSkinChosen()) {
			XenithPlace(0, 0, 0);
		}
		AnchorLayout::Draw(dc);
	}
}

// False when the controls are to look as PPSSPP has them.
bool GamepadEmuView::XenithDraw(UIContext &dc) {
	const DisplayLayoutConfig &layout = g_Config.GetDisplayLayoutConfig(DeviceOrientation::Portrait);
	if (g_display.GetDeviceOrientation() != DeviceOrientation::Portrait || !g_Config.bShowTouchControls || g_Config.iTouchButtonOpacity <= 0 ||
		coreState == CORE_RUNTIME_ERROR || coreState == CORE_POWERDOWN || coreState == CORE_STEPPING_GE ||
		layout.iInternalScreenRotation != ROTATION_LOCKED_HORIZONTAL || layout.bEnableCardboardVR) {
		return false;
	}
	const int width = g_display.pixel_xres, height = g_display.pixel_yres;
	const FRect frame = GetScreenFrame(layout.bIgnoreScreenInsets, (float)width, (float)height);
	OverlayLayout overlay;
	if (GetOverlayLayout(layout, frame.x, frame.y, frame.w, frame.h, &overlay)) {
		return false;  // the player's own picture around the game
	}
	FRect picture;
	CalculateDisplayOutputRect(layout, &picture, 480.0f, 272.0f, frame, layout.iInternalScreenRotation);
	const int top = (int)ceilf(picture.y + picture.h);
	if (top < 0 || height - top < height / 4) {
		return false;
	}

	XenithPlace(width, height, top);

	// The controls that are in the case. One the player put over the picture stays as it is.
	const float toPixels = 1.0f / g_display.dpi_scale_x;
	std::vector<XenithPSPControl> controls;
	std::vector<GamepadComponent *> dressed;
	std::vector<UI::View *> own;
	for (UI::View *view : views_) {
		if (view->GetVisibility() != UI::V_VISIBLE) {
			continue;
		}
		GamepadComponent *component = dynamic_cast<GamepadComponent *>(view);
		const Bounds &bounds = view->GetBounds();
		if (component && bounds.w > 0.0f && bounds.h > 0.0f && bounds.y * toPixels >= top) {
			XenithPSPControl control = Describe(component);
			control.x = bounds.x * toPixels;
			control.y = bounds.y * toPixels - top;
			control.w = bounds.w * toPixels;
			control.h = bounds.h * toPixels;
			controls.push_back(control);
			dressed.push_back(component);
		} else {
			own.push_back(view);
		}
	}
	if (controls.empty()) {
		return false;
	}
	const std::shared_ptr<const XenithPSPSkin> skin = XenithPSPSkinFor(width, height - top, controls);
	if (!skin || !skin->dressed || skin->looks.size() != controls.size()) {
		return false;
	}

	Draw::DrawContext *draw = dc.GetDrawContext();
	if (skin != xenithSkin_) {
		XenithRelease();
		const auto make = [&](const XenithPSPPicture &from) -> Draw::Texture * {
			if (from.rgba.empty()) {
				return nullptr;
			}
			Draw::TextureDesc desc{};
			desc.type = Draw::TextureType::LINEAR2D;
			desc.format = Draw::DataFormat::R8G8B8A8_UNORM;
			desc.width = from.width;
			desc.height = from.height;
			desc.depth = 1;
			desc.mipLevels = 1;
			desc.tag = "xenith_skin";
			desc.initData.push_back(from.rgba.data());
			return draw->CreateTexture(desc);
		};
		xenithTextures_.push_back(make(skin->deck));
		for (const XenithPSPPicture &look : skin->looks) {
			xenithTextures_.push_back(make(look));
		}
		xenithSkin_ = skin;
	}
	if (!xenithTextures_[0]) {
		return false;
	}

	const auto paint = [&](Draw::Texture *texture, const Bounds &where, float alpha) {
		dc.Flush();
		draw->BindTexture(0, texture);
		dc.Draw()->DrawTexRect(where, 0.0f, 0.0f, 1.0f, 1.0f, 0x00FFFFFF | (uint32_t)(alpha * 255.0f) << 24);
	};
	paint(xenithTextures_[0], Bounds(0.0f, top * g_display.dpi_scale_y, width * g_display.dpi_scale_x, (height - top) * g_display.dpi_scale_y), 1.0f);
	for (size_t i = 0; i < dressed.size(); i++) {
		Draw::Texture *texture = xenithTextures_[i + 1];
		if (!texture) {
			own.push_back(dressed[i]);
			continue;
		}
		const Bounds &bounds = dressed[i]->GetBounds();
		if (PSPStick *stick = dynamic_cast<PSPStick *>(dressed[i])) {
			float dx = 0.0f, dy = 0.0f;
			if (PSPCustomStick *custom = dynamic_cast<PSPCustomStick *>(stick)) {
				dx = custom->posX_;
				dy = -custom->posY_;
			} else {
				__CtrlPeekAnalog(stick->stick_, &dx, &dy);
			}
			const float cap = bounds.w * kXenithPSPCap, way = std::min(stick->stick_size_ * stick->scale_, bounds.w * 0.3f);
			paint(texture, Bounds(bounds.centerX() + dx * way - cap / 2, bounds.centerY() - dy * way - cap / 2, cap, cap), 1.0f);
		} else if (dynamic_cast<PSPDpad *>(dressed[i])) {
			paint(texture, bounds, 1.0f);
			// The arms that are held are drawn again, darker and a little further in.
			static const struct { int button; float u, v; } arms[] = { { CTRL_UP, 1, 0 }, { CTRL_DOWN, 1, 2 }, { CTRL_LEFT, 0, 1 }, { CTRL_RIGHT, 2, 1 } };
			const u32 buttons = __CtrlPeekButtons();
			for (const auto &arm : arms) {
				if (buttons & arm.button) {
					const float w = bounds.w / 3.0f, h = bounds.h / 3.0f;
					dc.Draw()->DrawTexRect(Bounds(bounds.x + arm.u * w, bounds.y + arm.v * h, w, h), arm.u / 3.0f, arm.v / 3.0f, (arm.u + 1) / 3.0f, (arm.v + 1) / 3.0f, 0xFF707070);
				}
			}
		} else {
			const MultiTouchButton *button = dynamic_cast<const MultiTouchButton *>(dressed[i]);
			const bool held = button && button->IsDownVisually();
			const float w = bounds.w * (held ? 0.93f : 1.0f), h = bounds.h * (held ? 0.93f : 1.0f);
			paint(texture, Bounds(bounds.centerX() - w / 2, bounds.centerY() - h / 2, w, h), held ? 0.7f : 1.0f);
		}
	}
	dc.Flush();
	dc.RebindTexture();
	XenithPSPSkinShown(skin, top);

	// The rest draws itself. PPSSPP lets its controls fade away after a while; those in the case stay.
	const float faded = GamepadGetOpacity();
	for (UI::View *view : own) {
		const bool inside = std::find(dressed.begin(), dressed.end(), view) != dressed.end();
		if (inside) {
			GamepadUpdateOpacity(std::max(faded, g_Config.iTouchButtonOpacity / 100.0f));
		}
		view->Draw(dc);
		if (inside) {
			GamepadUpdateOpacity(faded);
		}
	}
	return true;
}
