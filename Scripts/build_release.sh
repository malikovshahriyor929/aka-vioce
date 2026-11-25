#!/bin/sh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/.build/distribution"
APP_NAME="VoicePilot Mac"
APP_PATH="$ROOT_DIR/.build/VoicePilotMac.app"
DMG_ROOT="$DIST_DIR/dmg-root"
DMG_PATH="$DIST_DIR/VoicePilot-Mac-${APP_VERSION:-1.0.0}.dmg"
SIGNING_IDENTITY="${SIGN_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"

if [ -z "$SIGNING_IDENTITY" ]; then
  echo "Set SIGN_IDENTITY to your Developer ID Application certificate name." >&2
  echo "Available identities:" >&2
  security find-identity -v -p codesigning >&2 || true
  exit 1
fi

case "$SIGNING_IDENTITY" in
  "Developer ID Application:"*) ;;
  *) echo "SIGN_IDENTITY must be a Developer ID Application certificate." >&2; exit 1 ;;
esac

if [ -z "$NOTARY_PROFILE" ]; then
  echo "Set NOTARY_PROFILE to an xcrun notarytool keychain profile." >&2
  exit 1
fi

cd "$ROOT_DIR"
CONFIGURATION=release \
APP_VERSION="${APP_VERSION:-1.0.0}" \
BUILD_NUMBER="${BUILD_NUMBER:-1}" \
BUNDLE_ID="${BUNDLE_ID:-com.voicepilot.mac}" \
SIGN_IDENTITY="$SIGNING_IDENTITY" \
RELEASE_SIGNING=1 \
Scripts/package_app.sh

rm -rf "$DIST_DIR"
mkdir -p "$DMG_ROOT"
ditto "$APP_PATH" "$DMG_ROOT/$APP_NAME.app"
ln -s /Applications "$DMG_ROOT/Applications"

hdiutil create -fs HFS+ -volname "$APP_NAME" -srcfolder "$DMG_ROOT" -format UDZO "$DMG_PATH"
codesign --force --sign "$SIGNING_IDENTITY" --timestamp "$DMG_PATH"

xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG_PATH"
xcrun stapler validate "$DMG_PATH"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH"

echo "Production artifact: $DMG_PATH"
echo "Developer ID signing: PASS"
echo "Notarization and stapling: PASS"
