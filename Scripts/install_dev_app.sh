#!/bin/sh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_APP="$ROOT_DIR/.build/VoicePilotMac.app"
INSTALL_DIR="$HOME/Applications"
INSTALLED_APP="$INSTALL_DIR/VoicePilot Mac.app"
BUNDLE_ID="${BUNDLE_ID:-com.voicepilot.mac}"
CONFIGURATION="${CONFIGURATION:-debug}"
# A stable signing identity keeps macOS permissions (Accessibility, Screen
# Recording, Microphone, Automation) across rebuilds; ad-hoc signing ("-")
# looks like a new app every time and loses them. Use the first Apple
# Development identity in the keychain unless SIGN_IDENTITY is set.
if [ -z "${SIGN_IDENTITY:-}" ]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ { print $2; exit }')"
fi
SIGNING_IDENTITY="${SIGN_IDENTITY:--}"
APP_VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"

cd "$ROOT_DIR"

echo "VoicePilot Mac development install"
echo "Configuration: $CONFIGURATION"
echo "Signing identity: $SIGNING_IDENTITY"

CONFIGURATION="$CONFIGURATION" \
BUNDLE_ID="$BUNDLE_ID" \
APP_VERSION="$APP_VERSION" \
BUILD_NUMBER="$BUILD_NUMBER" \
SIGN_IDENTITY="$SIGNING_IDENTITY" \
Scripts/package_app.sh

/usr/bin/osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
sleep 1
if pgrep -x VoicePilotMac >/dev/null 2>&1; then
  pkill -x VoicePilotMac >/dev/null 2>&1 || true
  sleep 1
fi

mkdir -p "$INSTALL_DIR"
if [ -e "$INSTALLED_APP" ]; then
  case "$INSTALLED_APP" in
    "$HOME/Applications/VoicePilot Mac.app") rm -rf "$INSTALLED_APP" ;;
    *) echo "Refusing to replace unexpected path: $INSTALLED_APP" >&2; exit 1 ;;
  esac
fi
ditto "$SOURCE_APP" "$INSTALLED_APP"

codesign --verify --deep --strict --verbose=2 "$INSTALLED_APP"

if [ "$SIGNING_IDENTITY" = "-" ]; then
  echo "WARNING: This is an ad-hoc development build. macOS may reset Accessibility and Screen Recording approvals after each rebuild."
  echo "Use a stable local signing certificate for repeatable development permissions, and Developer ID for production."
fi

echo "Installed app: $INSTALLED_APP"
echo "Bundle ID: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$INSTALLED_APP/Contents/Info.plist")"
echo "Codesign verification: PASS"
