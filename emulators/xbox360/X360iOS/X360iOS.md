# X360iOS

X360iOS is a separate local build of XeniOS with its own app container and `x360ios://` links. The Xbox 360 library, emulator, and per-game settings come from XeniOS.

## Home Screen shortcuts

1. Import or link a game and let the library refresh.
2. Open the game’s details, tap **More → Add to Home Screen**, and open Apple Shortcuts.
3. Create a shortcut with **X360iOS → Launch Game** and choose the game.
4. Open the shortcut’s menu and choose **Add to Home Screen**. Set the name and icon there.

The shortcut opens the game by Xbox 360 title ID, including after a supported file is moved and the library finds it again. When you change games, X360iOS asks before replacing a running game. A game link copied from the library also asks before launching.

## Developer Connection

Open **Settings → Developer Connection**, or tap **Turn On** on the library’s JIT card.

- **iOS or iPadOS 27 and later**. Tap **Pair This Device**. On Wi-Fi, allow Local Network access and use **Settings → Privacy & Security → Developer Mode → Pair with X360iOS**. Enter the code shown by the pairing session.
- **iOS or iPadOS 26**, or when you already have a remote pairing record. Tap **Pairing Record** and pick the record for this device in Files. Long-press the row to remove a saved record.
- With **Enable JIT on Launch** on, X360iOS uses the saved pairing record to connect the local VPN and enable JIT each time the app starts. Approve the system’s VPN prompt on first use. The helper may download a matching Developer Disk Image. Tap **Enable JIT** to retry or to start JIT manually when automatic startup is off.
- The screen also offers **Open StikDebug** for existing setups.

## Performance HUD

In the in-game menu, tap **Display → Performance HUD**, then resume the game. A translucent row at the top shows guest FPS, average frame time, estimated GPU time per frame, the app’s memory footprint, and iOS thermal level. The toggle is saved for later sessions.

## Build and sign

Use Xcode 27.2, CMake, Ninja, the XeniOS host shader compiler, and the bundled Slang version from the original build. From this folder in the supplied workspace:

```sh
export SLANGC_PATH="$PWD/../build/iphone-source/.slang/2026.8/bin/slangc"
cmake -S . -B build/device -G Ninja \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_BUILD_TYPE=Release \
  -DXENIA_BUILD_TESTS=OFF -DXENIA_BUILD_MISC=OFF \
  -DXENIA_IOS_HOST_SHADER_COMPILER="$PWD/../build/iphone-host/host_tools/xenia-shader-cc" \
  -DXENIA_IOS_COMPATIBILITY_DATA_DIR="$PWD/build/data_repos/game-compatibility"
cmake --build build/device --target xenia-app-ios-package
```

The package is `build/device/bin/iOS/X360iOS.ipa`. It is ad-hoc signed for packaging. Installation on stock iOS requires development signing for the app and both extensions. The app needs the debug and packet-tunnel entitlements, and the VPN extension needs the packet-tunnel entitlement. Set `-DX360IOS_BUNDLE_ID=your.bundle.id` before building if your signing team needs a different identifier. The JIT helper, ExtensionKit registry, background task identifier, and VPN extension all derive their IDs from that setting.

## Credits

X360iOS is based on Xenia and XeniOS. The Shortcuts workflow was inspired by NX2Apple. The Developer Mode pairing and helper integration adapt ubuntuiOS/Lintra, and the embedded local VPN uses code from LocalDevVPN by the SideStore Team, Stossy11, and Magesh K. The pairing library is idevice and the debugger library is StikJIT. Licenses and source references are bundled under `DeveloperNotices`. [Lintra](https://github.com/ibuhs/Lintra), [LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN), [idevice](https://github.com/jkcoxson/idevice), [StikDebug](https://github.com/StephenDev0/StikDebug)
