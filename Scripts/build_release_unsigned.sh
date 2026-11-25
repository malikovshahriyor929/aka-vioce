#!/bin/sh
# Builds a distributable, ad-hoc signed (NOT notarized) release DMG and ZIP.
# Use this while there is no Apple Developer ID certificate.
# For notarized production builds use Scripts/build_release.sh instead.
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/.build/distribution"
APP_NAME="VoicePilot Mac"
APP_PATH="$ROOT_DIR/.build/VoicePilotMac.app"
APP_VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
BUNDLE_ID="${BUNDLE_ID:-com.voicepilot.mac}"
UNIVERSAL="${UNIVERSAL:-1}"
DMG_ROOT="$DIST_DIR/dmg-root"
DMG_PATH="$DIST_DIR/VoicePilot-Mac-$APP_VERSION.dmg"
ZIP_PATH="$DIST_DIR/VoicePilot-Mac-$APP_VERSION.zip"

cd "$ROOT_DIR"

CONFIGURATION=release \
APP_VERSION="$APP_VERSION" \
BUILD_NUMBER="$BUILD_NUMBER" \
BUNDLE_ID="$BUNDLE_ID" \
Scripts/package_app.sh

if [ "$UNIVERSAL" = "1" ]; then
  echo "Building universal (arm64 + x86_64) binary..."
  swift build -c release --arch arm64 --arch x86_64
  cp "$ROOT_DIR/.build/apple/Products/Release/VoicePilotMac" "$APP_PATH/Contents/MacOS/VoicePilotMac"
  chmod +x "$APP_PATH/Contents/MacOS/VoicePilotMac"
  codesign --force --sign - "$APP_PATH"
  codesign --verify --deep --strict --verbose=2 "$APP_PATH"
fi

lipo -info "$APP_PATH/Contents/MacOS/VoicePilotMac"

rm -rf "$DIST_DIR"
mkdir -p "$DMG_ROOT"
ditto "$APP_PATH" "$DMG_ROOT/$APP_NAME.app"
ln -s /Applications "$DMG_ROOT/Applications"

hdiutil create -fs HFS+ -volname "$APP_NAME" -srcfolder "$DMG_ROOT" -format UDZO -ov "$DMG_PATH"
ditto -c -k --sequesterRsrc --keepParent "$DMG_ROOT/$APP_NAME.app" "$ZIP_PATH"

echo
echo "Distribution artifacts:"
ls -lh "$DMG_PATH" "$ZIP_PATH" | awk '{print "  " $5 "  " $9}'
echo
echo "SHA-256 checksums:"
shasum -a 256 "$DMG_PATH" "$ZIP_PATH" | sed 's/^/  /'
echo
echo "NOTE: This build is ad-hoc signed and NOT notarized."
echo "Users must approve the first launch via System Settings -> Privacy & Security -> Open Anyway"
echo "(or right-click -> Open on macOS 14). See INSTALL.md for the exact user steps."
