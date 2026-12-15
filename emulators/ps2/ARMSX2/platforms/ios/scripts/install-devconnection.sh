#!/usr/bin/env bash
# Copies the in-app JIT pieces into the built app (POST_BUILD of ARMSX2iOS, see
# cmake/DeveloperConnection.cmake).
# usage: install-devconnection.sh <app bundle> <devconnection build dir> <3rdparty/devconnection> <notices dir>
set -euo pipefail

APP="$1"
# Under Xcode the CMake path keeps an unexpanded ${EFFECTIVE_PLATFORM_NAME}; use Xcode's own.
if [[ -n "${TARGET_BUILD_DIR:-}" && -n "${WRAPPER_NAME:-}" ]]; then
	APP="$TARGET_BUILD_DIR/$WRAPPER_NAME"
fi
BUILD="$2"
DEPS="$3"
NOTICES="$4"

mkdir -p "$APP/Extensions" "$APP/PlugIns" "$APP/Frameworks"
rsync -a --delete "$BUILD/ARMSX2JITHelper.appex/" "$APP/Extensions/ARMSX2JITHelper.appex/"
cp -f "$BUILD/ARMSX2.appexpt" "$APP/Extensions/ARMSX2.appexpt"
rsync -a --delete "$BUILD/ARMSX2Tunnel.appex/" "$APP/PlugIns/ARMSX2Tunnel.appex/"
rsync -a --delete "$BUILD/IDeviceFFI.framework/" "$APP/Frameworks/IDeviceFFI.framework/"
# The app needs the binary and the bundled scripts, not the Swift module.
rsync -a --delete --exclude Headers --exclude Modules \
	"$DEPS/StikJIT.framework/" "$APP/Frameworks/StikJIT.framework/"
rsync -a --delete "$NOTICES/" "$APP/DeveloperNotices/"
echo "Developer Connection installed into $APP"
