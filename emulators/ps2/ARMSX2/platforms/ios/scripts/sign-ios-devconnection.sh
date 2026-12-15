#!/usr/bin/env bash
# Signs a built ARMSX2iOS.app with in-app JIT (Developer Connection) for development
# installs: the frameworks, the JIT helper, the LocalDevVPN tunnel, then the app.
#
# usage: SIGN_IDENTITY=<sha1 or name> APP_PROFILE=<.mobileprovision> \
#        TUNNEL_PROFILE=<.mobileprovision> HELPER_PROFILE=<.mobileprovision> \
#        sign-ios-devconnection.sh <ARMSX2iOS.app> <output.ipa>
#
# APP_PROFILE needs packet-tunnel-provider, TUNNEL_PROFILE is for <bundle>.Tunnel and
# HELPER_PROFILE may be a team wildcard profile covering <bundle>.JITHelper.
set -euo pipefail

SRC_APP="${1:?usage: sign-ios-devconnection.sh <ARMSX2iOS.app> <output.ipa>}"
OUT_IPA="${2:?usage: sign-ios-devconnection.sh <ARMSX2iOS.app> <output.ipa>}"
: "${SIGN_IDENTITY:?set SIGN_IDENTITY}" "${APP_PROFILE:?set APP_PROFILE}"
: "${TUNNEL_PROFILE:?set TUNNEL_PROFILE}" "${HELPER_PROFILE:?set HELPER_PROFILE}"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/Payload/$(basename "$SRC_APP")"
mkdir -p "$WORK/Payload"
ditto "$SRC_APP" "$APP"
find "$APP" -name _CodeSignature -type d -prune -exec rm -rf {} +
find "$APP" -name embedded.mobileprovision -delete

profile_value() { security cms -D -i "$1" | plutil -extract "$2" raw -o - -; }
TEAM="$(profile_value "$APP_PROFILE" TeamIdentifier.0)"
BUNDLE="$(plutil -extract CFBundleIdentifier raw "$APP/Info.plist")"
TUNNEL="$APP/PlugIns/ARMSX2Tunnel.appex"
HELPER="$APP/Extensions/ARMSX2JITHelper.appex"

for b in "$TUNNEL" "$HELPER"; do
	[[ -d "$b" ]] || { echo "error: $b is missing; build with ARMSX2_DEVELOPER_CONNECTION=ON" >&2; exit 1; }
	id="$(plutil -extract CFBundleIdentifier raw "$b/Info.plist")"
	[[ "$id" == "$BUNDLE".* ]] || { echo "error: $b has bundle id $id, not under $BUNDLE" >&2; exit 1; }
done
[[ "$(profile_value "$APP_PROFILE" Entitlements.application-identifier)" == "$TEAM.$BUNDLE" ]] ||
	{ echo "error: APP_PROFILE is not for $TEAM.$BUNDLE" >&2; exit 1; }
[[ "$(profile_value "$TUNNEL_PROFILE" Entitlements.application-identifier)" == "$TEAM.$BUNDLE.Tunnel" ]] ||
	{ echo "error: TUNNEL_PROFILE is not for $TEAM.$BUNDLE.Tunnel" >&2; exit 1; }

write_entitlements() { # <file> <app id> [extra plist body]
	cat > "$1" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>application-identifier</key><string>$TEAM.$2</string>
  <key>com.apple.developer.team-identifier</key><string>$TEAM</string>
  <key>get-task-allow</key><true/>
  ${3:-}
</dict></plist>
EOF
}
NE='<key>com.apple.developer.networking.networkextension</key><array><string>packet-tunnel-provider</string></array>'
APP_EXTRA="$NE"
for key in com.apple.developer.kernel.increased-memory-limit com.apple.developer.kernel.extended-virtual-addressing; do
	# plutil key paths split on dots, so read these keys with PlistBuddy.
	security cms -D -i "$APP_PROFILE" > "$WORK/app-profile.plist"
	if [[ "$(/usr/libexec/PlistBuddy -c "Print :Entitlements:$key" "$WORK/app-profile.plist" 2>/dev/null || true)" == true ]]; then
		APP_EXTRA+="<key>$key</key><true/>"
	fi
done
write_entitlements "$WORK/app.plist" "$BUNDLE" "$APP_EXTRA"
write_entitlements "$WORK/tunnel.plist" "$BUNDLE.Tunnel" "$NE"
write_entitlements "$WORK/helper.plist" "$BUNDLE.JITHelper"

cp "$APP_PROFILE" "$APP/embedded.mobileprovision"
cp "$TUNNEL_PROFILE" "$TUNNEL/embedded.mobileprovision"
cp "$HELPER_PROFILE" "$HELPER/embedded.mobileprovision"

# Inside out: frameworks and dylibs, the extensions, then the app.
find "$APP/Frameworks" -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) 2>/dev/null |
	while read -r f; do codesign -f -s "$SIGN_IDENTITY" --timestamp=none "$f"; done
codesign -f -s "$SIGN_IDENTITY" --timestamp=none --entitlements "$WORK/helper.plist" "$HELPER"
codesign -f -s "$SIGN_IDENTITY" --timestamp=none --entitlements "$WORK/tunnel.plist" "$TUNNEL"
codesign -f -s "$SIGN_IDENTITY" --timestamp=none --entitlements "$WORK/app.plist" "$APP"
codesign --verify --deep --strict "$APP"

mkdir -p "$(dirname "$OUT_IPA")"
OUT_IPA="$(cd "$(dirname "$OUT_IPA")" && pwd)/$(basename "$OUT_IPA")"
rm -f "$OUT_IPA"
(cd "$WORK" && zip -qry "$OUT_IPA" Payload)
echo "Signed IPA: $OUT_IPA (team $TEAM, bundle $BUNDLE)"
