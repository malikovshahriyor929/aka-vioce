#!/bin/sh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT_DIR/.build/VoicePilotMac.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
CONFIGURATION="${CONFIGURATION:-debug}"

cd "$ROOT_DIR"
swift build -c "$CONFIGURATION"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$ROOT_DIR/.build/$CONFIGURATION/VoicePilotMac" "$MACOS_DIR/VoicePilotMac"
chmod +x "$MACOS_DIR/VoicePilotMac"

PACKAGE_TIME="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
cat > "$RESOURCES_DIR/PackageBuildInfo.txt" <<EOF
Packaged at: $PACKAGE_TIME
Configuration: $CONFIGURATION
Bundle ID: com.voicepilot.mac
App path: $APP_DIR
EOF

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>VoicePilotMac</string>
    <key>CFBundleIdentifier</key>
    <string>com.voicepilot.mac</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>VoicePilotMac</string>
    <key>CFBundleDisplayName</key>
    <string>VoicePilot Mac</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>VoicePilot Mac needs microphone access to hear voice commands.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>VoicePilot Mac needs speech recognition to convert voice commands into text.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>VoicePilot Mac may need screen recording access later for OCR and screen understanding features.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>VoicePilot Mac may need automation access for future app control features.</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict --verbose=2 "$APP_DIR"

echo "Temporary bundle path: $APP_DIR"
echo "Bundle ID: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$CONTENTS_DIR/Info.plist")"
echo "Executable path: $MACOS_DIR/VoicePilotMac"
echo "Codesign verification: PASS"
echo
echo "For permission testing, run:"
echo "  Scripts/install_dev_app.sh"
echo "  open \"\$HOME/Applications/VoicePilot Mac.app\""
echo "Do not grant Accessibility or Screen Recording permissions to this temporary .build app."
