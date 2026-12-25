// Xenith's PSP part: the PPSSPP screens the glue opens (XenithPSP.mm), in C++ of their own, as PPSSPP's UIScreen class
// and UIKit's cannot be in one file. Built with PPSSPP's iOS code (stage.py).

#include <string>

#include "Common/File/Path.h"
#include "Common/System/System.h"
#include "Common/UI/ScreenManager.h"
#include "Core/Screenshot.h"
#include "UI/GameScreen.h"
#include "UI/GameSettingsScreen.h"

extern ScreenManager *g_screenManager;

// PPSSPP's settings, or the page of one game, over its main screen; on PPSSPP's UI thread.
extern "C" void XenithPSPOpenScreen(const char *game) {
	const std::string path = game ? game : "";
	System_RunOnMainThread([path]() {
		if (path.empty()) {
			g_screenManager->push(new GameSettingsScreen(Path()));
		} else {
			g_screenManager->push(new GameScreen(Path(path), false));
		}
	});
}

// The game's own picture as a PNG, without the controls (the gallery). `done` on some thread.
extern "C" void XenithPSPTakePicture(const char *file, void (*done)(void *context, bool written), void *context) {
	ScheduleScreenshot(Path(std::string(file)), ScreenshotFormat::PNG, ScreenshotType::Display, -1, [done, context](ScreenshotResult result) {
		done(context, result == ScreenshotResult::Success);
	});
}
