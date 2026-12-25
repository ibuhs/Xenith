#!/usr/bin/env python3
"""Copies X360iOS's source into a work folder and makes the few changes it needs to run inside Xenith.

X360iOS itself is not changed. Every change names the text it replaces and stops when the source no longer
has it exactly once, so a newer X360iOS is either staged completely or not at all. Files are copied as
clones (no extra space) and a changed file is written only when its text differs, so a second run does not
make the build start over.
  usage: stage.py <X360iOS folder> <work folder>
"""

import os
import shutil
import subprocess
import sys
from pathlib import Path

SKIP = {".git", "build", "scratch", ".DS_Store"}


def copy_tree(source: Path, out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    for entry in sorted(source.iterdir()):
        if entry.name in SKIP or (out / entry.name).exists() or (out / entry.name).is_symlink():
            continue
        subprocess.run(["cp", "-cRp", str(entry), str(out / entry.name)], check=True)


def change(source: Path, out: Path, name: str, *changes: tuple[str, str], everywhere: tuple[str, str] | None = None) -> None:
    text = (source / name).read_text(encoding="utf-8")
    for before, after in changes:
        if text.count(before) != 1:
            sys.exit(f"stage.py: {name} has this {text.count(before)} times, not once:\n{before}")
        text = text.replace(before, after)
    if everywhere:
        if everywhere[0] not in text:
            sys.exit(f"stage.py: {name} no longer has {everywhere[0]}")
        text = text.replace(*everywhere)
    target = out / name
    if not target.exists() or target.read_text(encoding="utf-8") != text:
        if target.exists():
            target.unlink()  # a clone shares its blocks with the original until written
        target.write_text(text, encoding="utf-8")


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    source, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    if not (source / "src/xenia/app/xenia_main_ios.mm").exists():
        sys.exit(f"stage.py: {source} is not X360iOS")
    copy_tree(source, out)

    delegate = "src/xenia/ui/ios/app/ios_app_delegate.mm"
    change(source, out, delegate,
           # Inside Xenith the application's delegate is Xenith's: X360iOS's own delegate is an object of
           # the Xbox 360 part, made when a game starts.
           ("namespace {\nuint32_t pending_shortcut_title_id = 0;\n}\n",
            "namespace {\nuint32_t pending_shortcut_title_id = 0;\n}\n\n"
            "// Xenith: set by the Xbox 360 part; the application's own delegate is Xenith's.\n"
            "XeniaAppDelegate* xenith_x360_delegate = nil;\n"
            "static XeniaAppDelegate* XeniaSharedAppDelegate(void) {\n"
            "  return xenith_x360_delegate ?: (XeniaAppDelegate*)UIApplication.sharedApplication.delegate;\n}\n"
            "// Xenith: called when a game has ended, in place of showing X360iOS's own library, and when one\n"
            "// did not start. These are what X360iOS does on its own; the Xbox 360 part's replace them.\n"
            "extern \"C\" __attribute__((weak)) void XenithX360GameExited(UIViewController* view_controller) {\n"
            "  [(XeniaViewController*)view_controller showLauncherOverlay];\n}\n"
            "extern \"C\" __attribute__((weak)) void XenithX360GameFailed(UIViewController* view_controller,\n"
            "                                                            NSString* reason) {\n"
            "  [(XeniaViewController*)view_controller presentGameLaunchFailureAlertWithMessage:reason];\n}\n"),
           ("  auto* delegate = (XeniaAppDelegate*)UIApplication.sharedApplication.delegate;\n"
            "  UIViewController* root = delegate.window.rootViewController;",
            "  auto* delegate = XeniaSharedAppDelegate();\n"
            "  UIViewController* root = delegate.window.rootViewController;"),
           ("  auto* delegate = (XeniaAppDelegate*)UIApplication.sharedApplication.delegate;\n"
            "  [[delegate xeniaViewController] evaluateAutomaticJITIfNeeded];",
            "  auto* delegate = XeniaSharedAppDelegate();\n"
            "  [[delegate xeniaViewController] evaluateAutomaticJITIfNeeded];"),
           # Xenith's own switches keep Xenith's colour.
           ("  [UISwitch appearance].onTintColor = [XeniaTheme accent];\n", ""),
           ("  app_context_->set_game_exited_callback([vc]() { [vc showLauncherOverlay]; });",
            "  app_context_->set_game_exited_callback([vc]() { XenithX360GameExited(vc); });"),
           # Xenith tells the player why a game did not start; NotifyGameExited follows on the main thread.
           ("    [vc presentGameLaunchFailureAlertWithMessage:ToNSString(reason)];",
            "    XenithX360GameFailed(vc, ToNSString(reason));"),
           # What the part needs of the delegate: start a game by its path, and end the emulator.
           ("- (XeniaViewController*)xeniaViewController {",
            "- (void)xenithLaunchGameAtPath:(NSString*)path {\n"
            "  if (app_context_) {\n    app_context_->LaunchGame(path.UTF8String ?: \"\");\n  }\n}\n\n"
            "- (void)xenithShutDown {\n  [self applicationWillTerminate:UIApplication.sharedApplication];\n}\n\n"
            "- (XeniaViewController*)xeniaViewController {"),
           # The scene delegate and the JIT probes look for X360iOS's delegate as the application's.
           everywhere=("(XeniaAppDelegate*)[UIApplication sharedApplication].delegate", "XeniaSharedAppDelegate()"))

    change(source, out, "src/xenia/ui/ios/app/ios_main_view_controller.mm",
           # Xenith: every start of a game passes here, also from X360iOS's own pages.
           ("- (void)launchGameAtPath:(const std::filesystem::path&)game_path\n"
            "                     displayName:(NSString*)display_name\n"
            "    skipMemoryEntitlementWarning:(BOOL)skipMemoryEntitlementWarning {\n"
            "  if (launch_preparing_) {\n",
            "- (void)launchGameAtPath:(const std::filesystem::path&)game_path\n"
            "                     displayName:(NSString*)display_name\n"
            "    skipMemoryEntitlementWarning:(BOOL)skipMemoryEntitlementWarning {\n"
            "  if (!launch_preparing_) {\n    XenithX360GameLaunching(game_path.c_str());\n  }\n"
            "  if (launch_preparing_) {\n"),
           ("@implementation XeniaViewController {\n",
            "// Xenith: told of every game start; the Xbox 360 part's replaces this.\n"
            "extern \"C\" __attribute__((weak)) void XenithX360GameLaunching(const char* path) {}\n"
            "// Xenith: told when a game starts to stop, before X360iOS's screens show again.\n"
            "extern \"C\" __attribute__((weak)) void XenithX360GameStopping(void) {}\n\n"
            "@implementation XeniaViewController {\n"),
           # Xenith opens a game's page by its path, as its library has no index into X360iOS's.
           ("- (void)presentGameActionsSheetForIndex:(size_t)game_index {\n",
            "- (BOOL)xenithPresentGameAtPath:(NSString*)path {\n"
            "  const std::filesystem::path wanted(path.UTF8String ?: \"\");\n"
            "  for (size_t i = 0; i < discovered_games_.size(); ++i) {\n"
            "    if (discovered_games_[i].path == wanted) {\n"
            "      [self presentGameActionsSheetForIndex:i];\n      return YES;\n    }\n  }\n"
            "  return NO;\n}\n\n"
            "// Xenith: 1 while a game is being started, runs or stops, or a page is open; 2 while a start waits for JIT.\n"
            "- (int)xenithBusy {\n"
            "  if (launch_preparing_ || self.gameRunning || self.gameStopInProgress || self.presentedViewController) {\n"
            "    return 1;\n  }\n"
            "  return pending_external_launch_path_.empty() ? 0 : 2;\n}\n\n"
            "// Xenith: a start that waits for JIT, withdrawn (Cancel on Xenith's starting screen).\n"
            "- (void)xenithCancelPendingLaunch {\n"
            "  pending_external_launch_path_.clear();\n"
            "  (void)TakePendingExternalLaunchPathPreference();\n}\n\n"
            "- (void)presentGameActionsSheetForIndex:(size_t)game_index {\n"),
           # TV mode: Xenith's panel stands where X360iOS says so, on black, and Xenith says Fit or Fill.
           ("  const XeniaIOSWindowScalingMode mode = [self currentWindowScalingMode];\n"
            "  if (mode == XeniaIOSWindowScalingModeStretch && [self isPresentLetterboxEnabled]) {\n",
            "  const XeniaIOSWindowScalingMode mode = on_external_display\n"
            "      ? (XenithX360FillsPlace() ? XeniaIOSWindowScalingModeStretch : XeniaIOSWindowScalingModeFit)\n"
            "      : [self currentWindowScalingMode];\n"
            "  if (mode == XeniaIOSWindowScalingModeStretch && [self isPresentLetterboxEnabled]) {\n"),
           ("  const BOOL controller = [self hasConnectedGameplayController];\n"
            "  external_display_status_hint_.hidden = !controller;\n",
            "  const BOOL controller = [self hasConnectedGameplayController];\n"
            "  for (UIView* subview in external_display_status_view_.subviews) {  // Xenith\n"
            "    subview.hidden = YES;\n  }\n"
            "  external_display_status_hint_.hidden = !controller;\n"),
           ("      controller ? [UIColor blackColor] : [UIColor systemGroupedBackgroundColor];\n"
            "  for (UIView* subview in external_display_status_view_.subviews) {\n",
            "      [UIColor blackColor];\n"
            "  for (UIView* subview in external_display_status_view_.subviews) {\n"),
           # Xenith: the picture in the upper half while the gamepad with a skin is below it.
           ("  const CGRect parent = on_external_display ? host.bounds : self.view.bounds;\n",
            "  const CGRect parent = on_external_display ? host.bounds\n"
            "      : [self.touchControlsOverlay xenithPictureArea:self.view.bounds\n"
            "                                           stretched:[self currentWindowScalingMode] == XeniaIOSWindowScalingModeStretch];\n"),
           ("  const BOOL overlay_visible = [self shouldShowTouchControlsOverlay];\n  if (self.touchControlsOverlay) {\n",
            "  const BOOL overlay_visible = [self shouldShowTouchControlsOverlay];\n  if (self.touchControlsOverlay) {\n"
            "    [self.touchControlsOverlay xenithSetTouch:cvars::ios_touch_overlay && self.gameRunning &&\n"
            "                                              ![self hasConnectedGameplayController]];\n"),
           # Xenith covers X360iOS's screens while a game it started stops.
           ("  self.gameStopInProgress = YES;\n  self.gameRunning = NO;\n",
            "  self.gameStopInProgress = YES;\n  self.gameRunning = NO;\n  XenithX360GameStopping();\n"))

    # TV mode: the game goes into a view of Xenith's on the television. No scene of X360iOS's: a Duo's second screen
    # counts as an external display, and iOS would give it to X360iOS.
    change(source, out, "src/xenia/ui/ios/app/ios_external_display.h",
           ("void XeniaExternalDisplaySetHostingGame(BOOL hosting_game);\n",
            "void XeniaExternalDisplaySetHostingGame(BOOL hosting_game);\n\n"
            "// Xenith: where the game is shown in place of the device's screen (nil: nowhere else), and whether it fills it.\n"
            "void XenithX360ShowPictureIn(UIView* place, BOOL fill);\n"
            "BOOL XenithX360FillsPlace(void);\n"))
    change(source, out, "src/xenia/ui/ios/app/ios_external_display.mm",
           ("NSObject* XeniaExternalDisplayRegisterSceneAccessory(UIViewController* view_controller) {\n",
            "static UIView* xenith_place = nil;\nstatic BOOL xenith_fill = NO;\n\n"
            "void XenithX360ShowPictureIn(UIView* place, BOOL fill) {\n"
            "  [place retain];\n  UIView* before = xenith_place;\n"
            "  xenith_place = place;\n  xenith_fill = fill;\n"
            "  PostHostDidChange();  // moves the game's view before this returns\n"
            "  [before release];\n}\n\n"
            "BOOL XenithX360FillsPlace(void) {\n  return xenith_fill;\n}\n\n"
            "NSObject* XeniaExternalDisplayRegisterSceneAccessory(UIViewController* view_controller) {\n"
            "  if ((YES)) {\n    return nil;  // Xenith has the only one\n  }\n"),
           ("UIView* XeniaExternalDisplayHostView(void) {\n",
            "UIView* XeniaExternalDisplayHostView(void) {\n  if (xenith_place) {\n    return xenith_place;\n  }\n"))

    # A game held upright with a skin: the picture in the upper half and the whole gamepad below it, in place of the
    # player's layout, which stays as it is for a lying screen and without a skin (XenithUprightPad.h).
    pad = out / "src/xenia/ui/ios/touch/xenith_upright_pad.h"
    text = (Path(__file__).resolve().parent / "XenithUprightPad.h").read_text(encoding="utf-8")
    if not pad.exists() or pad.read_text(encoding="utf-8") != text:
        pad.write_text(text, encoding="utf-8")
    change(source, out, "src/xenia/ui/ios/touch/touch_controls_overlay_ios.h",
           ("- (BOOL)isEditingControlsEnabled;\n",
            "// Xenith: whether the touch controls are in use (no controller), and where the picture goes.\n"
            "- (void)xenithSetTouch:(BOOL)touch;\n"
            "- (CGRect)xenithPictureArea:(CGRect)bounds stretched:(BOOL)stretched;\n"
            "- (BOOL)isEditingControlsEnabled;\n"))
    change(source, out, "src/xenia/ui/ios/touch/touch_controls_overlay_ios.mm",
           ("@interface XeniaTouchControlsOverlayView () <XeniaTouchOverlayEditChromeIOSDelegate,\n",
            "#include \"xenia/ui/ios/touch/xenith_upright_pad.h\"  // Xenith\n\n"
            "@interface XeniaTouchControlsOverlayView () <XeniaTouchOverlayEditChromeIOSDelegate,\n"),
           ("@implementation XeniaTouchControlsOverlayView {\n",
            "@implementation XeniaTouchControlsOverlayView {\n"
            "  XenithUprightPad* xenith_pad_;  // Xenith\n"
            "  BOOL xenith_touch_;\n"),
           ("  [self insertSubview:direct_touch_view_ belowSubview:pause_button_];\n",
            "  [self insertSubview:direct_touch_view_ belowSubview:pause_button_];\n"
            "  xenith_pad_ = [[XenithUprightPad alloc] initWithFrame:CGRectZero];  // Xenith\n"
            "  xenith_pad_.hidden = YES;\n"
            "  __unsafe_unretained XeniaTouchControlsOverlayView* xenith_self = self;\n"
            "  xenith_pad_.changed = ^(BOOL pressed) {\n"
            "    if (pressed) {\n      [xenith_self playPressHaptic];\n    }\n"
            "    [xenith_self publishResolvedState];\n  };\n"
            "  xenith_pad_.menu = ^{\n"
            "    if (xenith_self.pauseHandler) {\n      xenith_self.pauseHandler();\n    }\n  };\n"
            "  [self addSubview:xenith_pad_];\n"
            "  [[NSNotificationCenter defaultCenter] addObserver:self\n"
            "                                           selector:@selector(xenithRelayout)\n"
            "                                               name:@\"XenithPadSkinChanged\"\n"
            "                                             object:nil];\n"),
           ("- (void)dealloc {\n  [display_link_ invalidate];\n",
            "// Xenith\n"
            "- (void)xenithRelayout {\n  [self setNeedsLayout];\n  [self.superview setNeedsLayout];\n}\n\n"
            "- (void)xenithSetTouch:(BOOL)touch {\n"
            "  if (xenith_touch_ != touch) {\n    xenith_touch_ = touch;\n    [self xenithRelayout];\n  }\n}\n\n"
            "- (BOOL)xenithUprightIn:(CGSize)size {\n"
            "  return xenith_touch_ && !editing_controls_enabled_ && size.height > size.width && XenithUprightSkin();\n}\n\n"
            "- (CGRect)xenithPictureArea:(CGRect)bounds stretched:(BOOL)stretched {\n"
            "  if (![self xenithUprightIn:bounds.size]) {\n    return bounds;\n  }\n"
            "  const UIEdgeInsets safe = self.superview.safeAreaInsets;\n"
            "  const CGFloat top = stretched ? 0.0 : safe.top;\n"
            "  return CGRectMake(0.0, top, bounds.size.width, XenithUprightHalf(bounds.size, safe) - top);\n}\n\n"
            "- (void)dealloc {\n"
            "  [[NSNotificationCenter defaultCenter] removeObserver:self name:@\"XenithPadSkinChanged\" object:nil];\n"
            "  [NSObject cancelPreviousPerformRequestsWithTarget:xenith_pad_];\n"
            "  xenith_pad_.changed = nil;\n  xenith_pad_.menu = nil;\n  [xenith_pad_ release];\n"
            "  [display_link_ invalidate];\n"),
           ("- (void)resetInteractionState {\n", "- (void)resetInteractionState {\n  [xenith_pad_ letGo];  // Xenith\n"),
           ("  edit_command_bar_.hidden = !editing_controls_enabled_ || showing_layout_library;\n",
            "  edit_command_bar_.hidden = !editing_controls_enabled_ || showing_layout_library;\n"
            "  const BOOL xenith_upright = [self xenithUprightIn:self.bounds.size];  // Xenith\n"
            "  if (xenith_upright) {\n"
            "    const CGFloat half = XenithUprightHalf(self.bounds.size, self.safeAreaInsets);\n"
            "    xenith_pad_.safe = self.safeAreaInsets;\n"
            "    xenith_pad_.frame = CGRectMake(0.0, half, self.bounds.size.width, self.bounds.size.height - half);\n"
            "    [xenith_pad_ setNeedsLayout];\n"
            "    pause_button_.hidden = YES;\n"
            "    for (NSUInteger i = 0; i < control_count; ++i) {  // the player's own are out of reach; looking by\n"
            "      if (controls[i].type != xe::hid::touch::IOSTouchControlType::kLookSwipeZone) {  // swiping stays\n"
            "        resolved_control_frames_[i] = xe::hid::touch::IOSTouchRect{-10000.0f, -10000.0f, 1.0f, 1.0f};\n"
            "      }\n    }\n"
            "  } else if (!xenith_pad_.hidden) {\n    [xenith_pad_ letGo];\n  }\n"
            "  xenith_pad_.hidden = !xenith_upright;\n"
            "  for (UIView* control_view in control_views_) {\n    control_view.hidden = xenith_upright;\n  }\n"),
           ("  if (!editing_controls_enabled_ && pause_button_ && !pause_button_.hidden) {\n",
            "  if (!xenith_pad_.hidden && CGRectContainsPoint(xenith_pad_.frame, point)) {  // Xenith\n"
            "    // The pad itself, or the key on it that changes the skin.\n"
            "    return [xenith_pad_ hitTest:[self convertPoint:point toView:xenith_pad_] withEvent:event];\n  }\n\n"
            "  if (!editing_controls_enabled_ && pause_button_ && !pause_button_.hidden) {\n"),
           ("- (void)tooltipLongPressTriggered:(UILongPressGestureRecognizer*)recognizer {\n",
            "- (void)tooltipLongPressTriggered:(UILongPressGestureRecognizer*)recognizer {\n"
            "  if (!xenith_pad_.hidden) {  // Xenith\n    return;\n  }\n"),
           ("  const float button_tap_hold_seconds = TouchButtonTapHoldSeconds();\n"
            "  for (NSUInteger control_index = 0; control_index < control_count; ++control_index) {\n",
            "  if (!xenith_pad_.hidden) {  // Xenith\n"
            "    const XenithUprightState pad = [xenith_pad_ state];\n"
            "    state.buttons |= pad.buttons;\n"
            "    state.left_trigger = pad.left_trigger ? 255 : state.left_trigger;\n"
            "    state.right_trigger = pad.right_trigger ? 255 : state.right_trigger;\n"
            "    state.thumb_lx = xe::hid::touch::TouchAxisFromUnit(static_cast<float>(pad.left.x));\n"
            "    state.thumb_ly = xe::hid::touch::TouchAxisFromUnit(static_cast<float>(-pad.left.y));\n"
            "    state.thumb_rx = xe::hid::touch::TouchAxisFromUnit(static_cast<float>(pad.right.x));\n"
            "    state.thumb_ry = xe::hid::touch::TouchAxisFromUnit(static_cast<float>(-pad.right.y));\n  }\n\n"
            "  const float button_tap_hold_seconds = TouchButtonTapHoldSeconds();\n"
            "  for (NSUInteger control_index = 0; control_index < control_count; ++control_index) {\n"))

    change(source, out, "src/xenia/ui/ios/settings/ios_settings_hub_view_controller.mm",
           # Xenith: no Community section (Support XeniOS, Discord, GitHub, Website) in its settings.
           ("  return @[ account, gameplay, games, app, advanced, community ];\n",
            "  (void)community;\n  return @[ account, gameplay, games, app, advanced ];\n"))

    change(source, out, "src/xenia/ui/ios/launcher/ios_zar_conversion_coordinator.mm",
           # Every deletion of a game's files goes through this check: after a conversion to ZAR, and Delete Game.
           # A disc a native game in Xenith plays from is kept, as the native games read only .iso images.
           ("std::string XEZarDeleteRefusalReason(const std::filesystem::path& delete_path) {\n"
            "  const std::filesystem::path target = xe::ui::NormalizedIOSLibraryPath(delete_path);\n",
            "}  // namespace\n"
            "extern \"C\" __attribute__((weak)) bool XenithX360NativeDisc(const char* path) { return false; }\n"
            "namespace {\n\n"
            "std::string XEZarDeleteRefusalReason(const std::filesystem::path& delete_path) {\n"
            "  const std::filesystem::path target = xe::ui::NormalizedIOSLibraryPath(delete_path);\n"
            "  if (XenithX360NativeDisc(target.c_str()) || XenithX360NativeDisc(delete_path.c_str())) {\n"
            "    return \"a native game in Xenith plays from it\";\n  }\n"))

    # Xenith's JIT is shared by its emulators (see ../XenithEmulatorPart.h): this part holds the pairing, the VPN and
    # the helper, and attaches the debugger for another emulator on request, even when Xenia's own JIT is set up
    # (X360JITIsUsable() then says yes with no debugger). The other emulator prepares its region and detaches.
    change(source, out, "src/xenia/app/x360ios/Developer/DeviceSetup.swift",
           ("    @objc static var isEnablingJIT: Bool { DeviceConnection.shared.isEnabling }\n",
            "    @objc static var isEnablingJIT: Bool { DeviceConnection.shared.isEnabling }\n\n"
            "    // Xenith: attaches the debugger for another emulator in Xenith.\n"
            "    @objc(attachForOtherEmulator:)\n"
            "    static func attachForOtherEmulator(completion: @escaping (Bool, String?) -> Void) {\n"
            "        #if targetEnvironment(simulator)\n"
            "        completion(false, \"JIT is not needed in the simulator.\")\n"
            "        #else\n"
            "        DeviceConnection.shared.attachForOtherEmulator(completion: completion)\n"
            "        #endif\n"
            "    }\n\n"
            "    // Xenith: one step of the setup for Xenith's own page, and how things stand after it.\n"
            "    @objc(setup:file:)\n"
            "    static func setup(_ step: String?, file: URL?) -> [String: Any] {\n"
            "        #if targetEnvironment(simulator)\n"
            "        return [:]\n"
            "        #else\n"
            "        return DeviceConnection.shared.setup(step, file: file)\n"
            "        #endif\n"
            "    }\n"),
           ("    func refresh() async {\n        jitReady = X360JITIsUsable()\n",
            "    // Xenith: see DeviceSetup.setup.\n"
            "    func setup(_ step: String?, file: URL?) -> [String: Any] {\n"
            "        let pairing = LocalDevicePairing.shared\n"
            "        switch step {\n"
            "        case \"pair\":\n"
            "            status = \"\"\n"
            "            pairing.start {\n"
            "                try self.saveRecord($0)\n"
            "                self.status = \"Device paired.\"\n"
            "            }\n"
            "        case \"cancel\": pairing.cancel()\n"
            "        case \"record\": if let file { importRecord(file) }\n"
            "        case \"vpn\": Task { await connectVPN() }\n"
            "        case \"look\": Task { await refresh() }\n"
            "        default: break\n"
            "        }\n"
            "        var canPair = false\n"
            "        if #available(iOS 27.0, *) { canPair = true }\n"
            "        return [\"paired\": hasPairing, \"pairing\": pairing.isRunning, \"code\": pairing.pin ?? \"\",\n"
            "                \"pairStatus\": pairing.status.isEmpty ? status : pairing.status, \"canPair\": canPair, \"vpn\": vpnConnected,\n"
            "                \"connecting\": connectingVPN, \"status\": status]\n"
            "    }\n\n"
            "    // Xenith: a helper session for another emulator; it ends when that emulator detaches the debugger.\n"
            "    func attachForOtherEmulator(completion: @escaping (Bool, String?) -> Void) {\n"
            "        guard hasPairing else {\n"
            "            completion(false, \"Pair this device first: Xbox 360 emulator settings, Developer Connection.\")\n"
            "            return\n"
            "        }\n"
            "        guard !isEnabling, !connectingVPN, !LocalDevicePairing.shared.isRunning else {\n"
            "            completion(false, \"JIT is being turned on for another game. Try again in a moment.\")\n"
            "            return\n"
            "        }\n"
            "        isEnabling = true\n"
            "        Task {\n"
            "            defer { isEnabling = false }\n"
            "            do {\n"
            "                await connectVPN()\n"
            "                guard vpnConnected else { throw SetupError.message(status.isEmpty ? \"The local VPN did not connect.\" : status) }\n"
            "                status = \"Starting the developer session…\"\n"
            "                session?.close()\n"
            "                let helper = try await JITHelperSession(pairingData: Data(contentsOf: recordURL)) {\n"
            "                    if self.isEnabling { self.status = $0 }\n"
            "                }\n"
            "                session = helper\n"
            "                let clock = ContinuousClock()\n"
            "                let deadline = clock.now + .seconds(120)\n"
            "                while clock.now < deadline {\n"
            "                    if xenithDebuggerAttached() {\n"
            "                        completion(true, nil)\n"
            "                        return\n"
            "                    }\n"
            "                    if let result = helper.result {\n"
            "                        if case .failed(let message) = result { throw SetupError.message(message) }\n"
            "                        throw SetupError.message(\"The debugger closed before it was attached.\")\n"
            "                    }\n"
            "                    try await Task.sleep(for: .milliseconds(150))\n"
            "                }\n"
            "                throw SetupError.message(\"JIT setup timed out. Check Developer Mode and try again.\")\n"
            "            } catch {\n"
            "                session?.close()\n"
            "                session = nil\n"
            "                status = error.localizedDescription\n"
            "                completion(false, error.localizedDescription)\n"
            "            }\n"
            "        }\n"
            "    }\n\n"
            "    func refresh() async {\n        jitReady = X360JITIsUsable()\n"),
           ("private struct DeviceSetupView: View {\n",
            "// Xenith: whether a debugger is attached to the app now.\n"
            "private func xenithDebuggerAttached() -> Bool {\n"
            "    var info = kinfo_proc()\n"
            "    var size = MemoryLayout<kinfo_proc>.stride\n"
            "    var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]\n"
            "    return sysctl(&name, 4, &info, &size, nil, 0) == 0 && (info.kp_proc.p_flag & P_TRACED) != 0\n"
            "}\n\n"
            "private struct DeviceSetupView: View {\n"))
    change(source, out, "src/xenia/app/x360ios/DeviceSetup.h",
           ("+ (BOOL)isEnablingJIT;\n",
            "+ (BOOL)isEnablingJIT;\n"
            "// Xenith: attaches the debugger for another emulator in Xenith.\n"
            "+ (void)attachForOtherEmulator:(void (^ _Nonnull)(BOOL attached, NSString* _Nullable problem))completion;\n"
            "+ (NSDictionary<NSString*, id>* _Nonnull)setup:(NSString* _Nullable)step file:(NSURL* _Nullable)file;\n"))
    # iOS's Developer Mode page and the notification with the code name the app the player knows.
    change(source, out, "src/xenia/app/x360ios/Developer/LocalPairingListener.swift", ('static let name = "X360iOS"', 'static let name = "Xenith"'))
    change(source, out, "src/xenia/app/x360ios/Developer/LocalDevicePairing.swift",
           ("tap Pair with X360iOS.", "tap Pair with Xenith."), ('title: "Pair X360iOS"', 'title: "Pair Xenith"'),
           ("Return to X360iOS and try", "Return to Xenith and try"), ('content.title = "X360iOS pairing code"', 'content.title = "Xenith pairing code"'),
           ('task.updateTitle("X360iOS pairing code"', 'task.updateTitle("Xenith pairing code"'))

    # The JIT code region (512 MB, below 8 GB) comes from the room Xenith takes as it starts, as the other emulators'
    # do. X360iOS's own reservation at load came after that room and found no 512 MB left below it when the gap was
    # small (Far Cry 2 on an iPhone Duo: a gap of 907 MB, a room of 448, 459 MB below it).
    change(source, out, "src/xenia/cpu/backend/jit_memory_ios.cc",
           ("#include <dirent.h>\n", "#include <dirent.h>\n#include <dlfcn.h>\n"
            + (Path(__file__).resolve().parent.parent / "XenithJITRoom.h").read_text(encoding="utf-8").replace("#pragma once\n", "")),
           ("uint8_t* execute_region_reservation =\n"
            "    MapBelowExecuteRegionLimit(kExecuteRegionReserveSize, PROT_NONE);\n",
            "// Xenith: inside Xenith the region is a share of the JIT room it takes as it starts.\n"
            "bool XenithJITRoom() {\n"
            "  return dlsym(RTLD_DEFAULT, \"XenithJITRoomBorrow\") != nullptr;\n"
            "}\n"
            "uint8_t* execute_region_reservation =\n"
            "    XenithJITRoom() ? nullptr\n"
            "                    : MapBelowExecuteRegionLimit(kExecuteRegionReserveSize,\n"
            "                                                 PROT_NONE);\n"),
           ("  static uint8_t* MapExecuteRegionLow(size_t size) {\n",
            "  static uint8_t* MapExecuteRegionLow(size_t size) {\n"
            "    if (XenithJITRoom()) {\n"
            "      const size_t wanted = (size + 0xFFFFFF) & ~size_t(0xFFFFFF);\n"
            "      size_t granted = wanted;\n"
            "      void* share = XenithRoomBorrow(&granted, \"Xbox 360\");\n"
            "      if (share && granted >= wanted) {\n"
            "        return static_cast<uint8_t*>(share);\n"
            "      }\n"
            "      XELOGW(\"iOS JIT: Xenith's JIT room has no share of 0x{:X} left\", wanted);\n"
            "    }\n"),
           ("    if (!MaybeRequestExternalJitPrepare(execute, size)) {\n",
            "    if (XenithJITRoom()) {\n"
            "      // Xenith has the debugger prepare what no emulator before had prepared.\n"
            "      if (!XenithRoomPrepare(execute, (size + 0xFFFFFF) & ~size_t(0xFFFFFF))) {\n"
            "        XELOGE(\"iOS JIT: the code region was not prepared\");\n"
            "        return false;\n"
            "      }\n"
            "      IOSExternalPrepareIssued().store(true);\n"
            "      IOSExternalDetachIssued().store(false);\n"
            "      MaybeRequestExternalJitDetach();\n"
            "    } else if (!MaybeRequestExternalJitPrepare(execute, size)) {\n"))

    # The scene delegate and main() belong to the app X360iOS builds on its own; Xenith has its own.
    print(f"staged X360iOS in {out}")


if __name__ == "__main__":
    main()
