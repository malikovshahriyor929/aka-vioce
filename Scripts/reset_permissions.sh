#!/bin/sh
set -u

BUNDLE_ID="com.voicepilot.mac"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="$HOME/Applications/VoicePilot Mac.app"
RUN=0
RESET_ACCESSIBILITY=0
RESET_MICROPHONE=0
RESET_SPEECH=0
RESET_SCREEN=0

for arg in "$@"; do
  case "$arg" in
    --run)
      RUN=1
      ;;
    --reset-accessibility-only)
      RESET_ACCESSIBILITY=1
      ;;
    --reset-screen-only)
      RESET_SCREEN=1
      ;;
    --reset-all)
      RESET_ACCESSIBILITY=1
      RESET_MICROPHONE=1
      RESET_SPEECH=1
      RESET_SCREEN=1
      ;;
    --help|-h)
      echo "Usage:"
      echo "  Scripts/reset_permissions.sh"
      echo "  Scripts/reset_permissions.sh --run --reset-accessibility-only"
      echo "  Scripts/reset_permissions.sh --run --reset-screen-only"
      echo "  Scripts/reset_permissions.sh --run --reset-all"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg"
      exit 2
      ;;
  esac
done

echo "VoicePilot Mac permission reset helper"
echo "Bundle ID: $BUNDLE_ID"
echo "Packaged app path: $APP_PATH"
echo
echo "Default mode is dry-run only. Nothing is reset unless --run is passed with a reset option."
echo
echo "Available reset commands:"
echo "  tccutil reset Accessibility $BUNDLE_ID"
echo "  tccutil reset Microphone $BUNDLE_ID"
echo "  tccutil reset SpeechRecognition $BUNDLE_ID"
echo "  tccutil reset ScreenCapture $BUNDLE_ID"
echo
echo "Note: TCC service names can vary by macOS version. If SpeechRecognition or ScreenCapture fails, reset from System Settings manually."
echo

if [ "$RESET_ACCESSIBILITY" -eq 0 ] && [ "$RESET_MICROPHONE" -eq 0 ] && [ "$RESET_SPEECH" -eq 0 ] && [ "$RESET_SCREEN" -eq 0 ]; then
  echo "No reset target selected."
  echo "Use --reset-accessibility-only, --reset-screen-only, or --reset-all."
fi

if [ "$RUN" -eq 1 ]; then
  echo "WARNING: This will remove macOS privacy permissions. You must enable them again."
  echo
  if [ "$RESET_ACCESSIBILITY" -eq 1 ]; then
    tccutil reset Accessibility "$BUNDLE_ID" || true
  fi
  if [ "$RESET_MICROPHONE" -eq 1 ]; then
    tccutil reset Microphone "$BUNDLE_ID" || true
  fi
  if [ "$RESET_SPEECH" -eq 1 ]; then
    tccutil reset SpeechRecognition "$BUNDLE_ID" || true
  fi
  if [ "$RESET_SCREEN" -eq 1 ]; then
    tccutil reset ScreenCapture "$BUNDLE_ID" || true
  fi
  echo
  echo "Selected reset commands attempted."
else
  echo "Dry run only. Re-run with --run and a reset option to execute reset commands."
fi

echo
echo "Next steps:"
echo "  Scripts/install_dev_app.sh"
echo "  open \"\$HOME/Applications/VoicePilot Mac.app\""
echo
echo "In Accessibility settings, add/enable exactly:"
echo "  $APP_PATH"
