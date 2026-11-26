#!/bin/sh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT_DIR/.build/VoicePilotMac.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
CONFIGURATION="${CONFIGURATION:-release}"
BUNDLE_ID="${BUNDLE_ID:-com.voicepilot.mac}"
APP_VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SIGNING_IDENTITY="${SIGN_IDENTITY:--}"
RELEASE_SIGNING="${RELEASE_SIGNING:-0}"
SKIP_BUILD="${SKIP_BUILD:-0}"

cd "$ROOT_DIR"
if [ "$SKIP_BUILD" != "1" ]; then
  swift build -c "$CONFIGURATION"
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$ROOT_DIR/.build/$CONFIGURATION/VoicePilotMac" "$MACOS_DIR/VoicePilotMac"
chmod +x "$MACOS_DIR/VoicePilotMac"

PACKAGE_TIME="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
cat > "$RESOURCES_DIR/PackageBuildInfo.txt" <<EOF
Packaged at: $PACKAGE_TIME
Configuration: $CONFIGURATION
Bundle ID: $BUNDLE_ID
Version: $APP_VERSION ($BUILD_NUMBER)
Signing identity: $SIGNING_IDENTITY
App path: $APP_DIR
EOF

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>VoicePilotMac</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>VoicePilot Mac</string>
    <key>CFBundleDisplayName</key>
    <string>VoicePilot Mac</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$APP_VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSMultipleInstancesProhibited</key>
    <true/>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 VoicePilot. All rights reserved.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>VoicePilot Mac uses the microphone only while listening for your voice commands.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>VoicePilot Mac converts your spoken commands into text so it can perform the actions you request.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>VoicePilot Mac reads your calendar and adds events when you ask, for example "what's on my calendar today?".</string>
    <key>NSCalendarsUsageDescription</key>
    <string>VoicePilot Mac reads your calendar and adds events when you ask, for example "what's on my calendar today?".</string>
    <key>NSRemindersFullAccessUsageDescription</key>
    <string>VoicePilot Mac adds reminders when you ask, for example "remind me to call mom at 5".</string>
    <key>NSRemindersUsageDescription</key>
    <string>VoicePilot Mac adds reminders when you ask, for example "remind me to call mom at 5".</string>
    <key>NSContactsUsageDescription</key>
    <string>VoicePilot Mac learns your contacts' names so it hears them right when you say them, for example "message Dilnoza". Names stay on this Mac.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>VoicePilot Mac controls apps such as Spotify and Music when you ask it to play, pause, or skip.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>VoicePilot Mac reads visible interface content to find and operate the controls you request.</string>
    <key>ITSAppUsesNonExemptEncryption</key>
    <false/>
</dict>
</plist>
EOF

plutil -lint "$CONTENTS_DIR/Info.plist"

if [ -d "$ROOT_DIR/Resources/Assets.xcassets" ]; then
  ASSET_INFO_PLIST="$ROOT_DIR/.build/VoicePilotAssetInfo.plist"
  xcrun actool "$ROOT_DIR/Resources/Assets.xcassets" \
    --compile "$RESOURCES_DIR" \
    --platform macosx \
    --minimum-deployment-target 14.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "$ASSET_INFO_PLIST"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$CONTENTS_DIR/Info.plist"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string AppIcon" "$CONTENTS_DIR/Info.plist"
fi

if [ "$RELEASE_SIGNING" = "1" ]; then
  case "$SIGNING_IDENTITY" in
    "Developer ID Application:"*) ;;
    *)
      echo "Production packaging requires a Developer ID Application identity." >&2
      exit 1
      ;;
  esac
fi

ENTITLEMENTS="$ROOT_DIR/Scripts/VoicePilotMac.entitlements"
if [ "$SIGNING_IDENTITY" = "-" ]; then
  codesign --force --sign - "$APP_DIR"
elif [ "$RELEASE_SIGNING" = "1" ]; then
  codesign --force --sign "$SIGNING_IDENTITY" --options runtime --timestamp --entitlements "$ENTITLEMENTS" "$APP_DIR"
else
  # Development identity: hardened runtime like release, no timestamp server.
  codesign --force --sign "$SIGNING_IDENTITY" --options runtime --timestamp=none --entitlements "$ENTITLEMENTS" "$APP_DIR"
fi

codesign --verify --deep --strict --verbose=2 "$APP_DIR"

echo "Bundle path: $APP_DIR"
echo "Bundle ID: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$CONTENTS_DIR/Info.plist")"
echo "Version: $APP_VERSION ($BUILD_NUMBER)"
echo "Executable path: $MACOS_DIR/VoicePilotMac"
echo "Signing identity: $SIGNING_IDENTITY"
echo "Codesign verification: PASS"
