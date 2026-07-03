#!/bin/sh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_APP="$ROOT_DIR/.build/VoicePilotMac.app"
INSTALL_DIR="$HOME/Applications"
INSTALLED_APP="$INSTALL_DIR/VoicePilot Mac.app"
BUNDLE_ID="com.voicepilot.mac"
CONFIGURATION="${CONFIGURATION:-debug}"
SIGNING_IDENTITY="${SIGN_IDENTITY:--}"

cd "$ROOT_DIR"

echo "VoicePilot Mac dev install"
echo "Root: $ROOT_DIR"
echo "Configuration: $CONFIGURATION"
echo

echo "1. Building Swift package..."
swift build -c "$CONFIGURATION"

echo
echo "2. Packaging app bundle..."
CONFIGURATION="$CONFIGURATION" Scripts/package_app.sh

echo
echo "3. Stopping any running stable app..."
/usr/bin/osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
sleep 1
if pgrep -x VoicePilotMac >/dev/null 2>&1; then
  pkill -x VoicePilotMac >/dev/null 2>&1 || true
  sleep 1
fi

echo
echo "4. Installing stable app..."
mkdir -p "$INSTALL_DIR"
if [ -e "$INSTALLED_APP" ]; then
  case "$INSTALLED_APP" in
    "$HOME/Applications/VoicePilot Mac.app")
      rm -rf "$INSTALLED_APP"
      ;;
    *)
      echo "Refusing to remove unexpected path: $INSTALLED_APP" >&2
      exit 1
      ;;
  esac
fi
cp -R "$SOURCE_APP" "$INSTALLED_APP"

echo
echo "5. Signing installed app..."
if [ "$SIGNING_IDENTITY" = "-" ]; then
  echo "WARNING: Ad-hoc signing is okay for testing, but macOS may require re-enabling Accessibility/Screen permissions after rebuilds. For stable dev permissions, create and use a local VoicePilot Dev signing certificate."
else
  echo "Using signing identity: $SIGNING_IDENTITY"
fi
codesign --force --deep --sign "$SIGNING_IDENTITY" "$INSTALLED_APP"

echo
echo "6. Verifying codesign..."
codesign --verify --deep --strict --verbose=2 "$INSTALLED_APP"

EXECUTABLE_PATH="$INSTALLED_APP/Contents/MacOS/VoicePilotMac"
PLIST_PATH="$INSTALLED_APP/Contents/Info.plist"
INSTALLED_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST_PATH")"
VERIFY_RESULT="PASS"

echo
echo "Installed app path: $INSTALLED_APP"
echo "Bundle id: $INSTALLED_BUNDLE_ID"
echo "Executable path: $EXECUTABLE_PATH"
echo "Signing identity used: $SIGNING_IDENTITY"
echo "Codesign verification result: $VERIFY_RESULT"
echo "Exact open command:"
echo "open \"\$HOME/Applications/VoicePilot Mac.app\""
