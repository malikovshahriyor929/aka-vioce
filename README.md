# VoicePilot Mac

VoicePilot Mac is a native macOS menu bar utility for controlling common Mac actions with voice commands. Phase 1 is local and rule-based: no Ollama connection, no local model execution, no cloud API, no OCR, and no AccessibilityReader/click automation.

## Current Phase 1 Features

- Native SwiftUI macOS menu bar app.
- Notch-style floating HUD near the top center of the screen.
- Subtle click-through cursor assistant near the pointer.
- Permission manager for microphone, speech recognition, accessibility, and screen recording status.
- Proactive permission checks on launch and before listening/actions.
- Apple Speech recognition foundation with live transcript updates.
- Deterministic English and Uzbek-style command parser.
- Basic actions: app launch, keyboard shortcuts, scroll, text typing, and search.
- Manual command input in the menu bar and Diagnostics tab.
- Diagnostics tab with runtime state, permission states, command logs, and real action test buttons.
- In-memory command history.
- Future AI interfaces only: `AIProvider`, `LocalModelProvider`, and `ActionPlan`.

## Recommended Dev Workflow

Use the stable installed app for permission testing:

```bash
cd /Users/shaxriyor/Desktop/aka
Scripts/install_dev_app.sh
open "$HOME/Applications/VoicePilot Mac.app"
```

Do not grant permissions to:

```text
.build/VoicePilotMac.app
```

Do not run:

```bash
Scripts/reset_permissions.sh --run
```

unless troubleshooting.

For a stable development signature, create a local signing certificate named `VoicePilot Dev`, then install with:

```bash
SIGN_IDENTITY="VoicePilot Dev" Scripts/install_dev_app.sh
```

Without `SIGN_IDENTITY`, the install script uses ad-hoc signing. That is okay for testing, but macOS may require re-enabling Accessibility or Screen Recording after rebuilds.

## Build And Package Internals

```bash
swift build
Scripts/package_app.sh
```

`Scripts/install_dev_app.sh` runs both commands, copies the app to `~/Applications/VoicePilot Mac.app`, signs the installed copy, verifies codesign, and prints the exact open command.

## Permission Flow

VoicePilot checks permission state on launch and whenever you click `Check Permissions` or `Refresh Permissions`.

### Can VoicePilot Automatically Grant Permissions?

- Microphone: yes, VoicePilot can request the macOS permission popup.
- Speech Recognition: yes, VoicePilot can request the macOS permission popup.
- Accessibility: no, Apple requires manual user approval.
- Screen Recording: no, Apple requires manual user approval.

Microphone and Speech Recognition can be requested by the app:

- Menu bar -> `Start Listening` requests missing Microphone and Speech permissions before starting.
- Settings -> Permissions has `Request Microphone` and `Request Speech Recognition` buttons.
- Settings -> Diagnostics has permission test buttons.

Accessibility cannot be granted automatically by any macOS app:

- VoicePilot checks whether Accessibility is trusted.
- If it is missing, keyboard shortcuts, scroll, typing, and search actions are blocked.
- The HUD shows `Accessibility permission required.`
- VoicePilot opens the Accessibility privacy pane so you can enable it manually.
- VoicePilot shows a draggable `VoicePilot Mac.app` helper card, plus Reveal in Finder and Copy App Path.
- Click `Refresh Permissions` after enabling it.
- Start Listening does not need Accessibility.

Screen Recording cannot be granted automatically by any macOS app:

- VoicePilot checks Screen Recording / Screen & System Audio Recording status.
- It opens the correct System Settings pane.
- You must turn ON VoicePilot Mac manually.
- Screen Recording is not required for Phase 1 voice commands.
- VoicePilot shows the same draggable app helper card for manual setup.

- Microphone: required for live voice input.
- Speech Recognition: required for Apple speech-to-text.
- Accessibility: required for Phase 1 keyboard, scroll, typing, and search actions that post `CGEvent`s.
- Screen Recording: only needed later for OCR and screen understanding.
- Ollama/AI is not required for Phase 1.
- Start Listening only needs Microphone and Speech Recognition.
- Start Listening does not need Accessibility or Screen Recording.
- `open Safari` does not require Accessibility or Screen Recording.
Use the stable installed app only:

```bash
open "$HOME/Applications/VoicePilot Mac.app"
```

After changing permissions in System Settings, restart VoicePilot Mac if macOS does not apply the change immediately.

## Why Permissions Disappear After Rebuilding

macOS TCC privacy permissions are tied to app identity, code signature, and app path. Temporary `.build` apps may lose permission after rebuilding or re-signing.

- Use the stable installed app path: `~/Applications/VoicePilot Mac.app`.
- Use a local signing identity if possible: `SIGN_IDENTITY="VoicePilot Dev" Scripts/install_dev_app.sh`.
- `reset_permissions.sh` removes macOS privacy permissions. Use it only when troubleshooting.
- Do not grant permission to the raw SwiftPM executable at `.build/debug/VoicePilotMac`.
- Do not grant permission to `.build/VoicePilotMac.app`.
- Do not test Accessibility through direct `swift run` if permission was granted to the installed app.
- Screen Recording is not required for Phase 1 open-app/manual-command workflows.
- Start Listening only requires Microphone and Speech Recognition.
- `open Safari` does not require Accessibility.
- `scroll`, `type`, `copy`, `paste`, and `search` require Accessibility.

If Accessibility or Screen shows Denied after a rebuild, open the correct System Settings pane, toggle VoicePilot Mac ON, then click `Refresh Permissions`.

## Permission Manual Test

1. Install and open the stable app:
   ```bash
   Scripts/install_dev_app.sh
   open "$HOME/Applications/VoicePilot Mac.app"
   ```
2. Click `Check Permissions` in the menu bar.
3. Click `Start Listening` with no permissions granted.
4. Confirm the Microphone request appears.
5. Confirm the Speech Recognition request appears after Microphone is granted.
6. Deny or allow and confirm Settings, Diagnostics, and HUD update.
7. Try `scroll down` or `type hello world` without Accessibility.
8. Confirm the action is blocked and HUD explains Accessibility is required.
9. Click `Open Accessibility Settings`.
10. Enable VoicePilot Mac in System Settings at `~/Applications/VoicePilot Mac.app`.
11. Click `Refresh Permissions`.
12. Try `scroll down` or `type hello world` again.

## Permission Assistant

Settings -> Permissions includes a HeyClicky-style assistant:

1. Open the correct System Settings pane.
2. Drag the `VoicePilot Mac.app` card into the permission list, or use `+` / the manual toggle.
3. Click `Refresh Permissions`.

The app cannot auto-enable Accessibility or Screen Recording. Drag support is provided, but macOS may still require using `+` or the toggle manually. Use `Reveal in Finder` or `Copy App Path` if drag-and-drop is not accepted.

### Why Drag And Drop?

The app provides a draggable installed app card for `~/Applications/VoicePilot Mac.app`. On some macOS versions, System Settings may not accept direct drag from VoicePilot. If that happens, click `Reveal in Finder` and drag the app from Finder, or use the `+` button in System Settings.

### Why Start Listening Does Not Need Accessibility Or Screen

Start Listening only needs Microphone and Speech Recognition. Accessibility is for keyboard, mouse, scroll, type, search, and future click control. Screen Recording is for future OCR and screen understanding.

### Ollama And AI

Ollama and AI are not required for Phase 1. VoicePilot must listen and execute basic rule-based commands without AI.

## Manual Command Input Testing

Open the menu bar item or Settings -> Diagnostics, then type commands such as:

- `open Safari`
- `Safari och`
- `scroll down`
- `pastga scroll`
- `copy`
- `paste`
- `new tab`
- `type hello world`
- `search artificial intelligence`
- `stop`

Manual commands use the same `CommandParser` and `CommandRouter` pipeline as speech commands. Results appear in the HUD and command history.

## Speech Testing

1. Open the stable installed app.
2. Open Settings -> Permissions.
3. Request Microphone and Speech Recognition permissions.
4. Click Start Listening in the menu bar.
5. Confirm the HUD shows listening state and live transcript.
6. Say `open Safari` or `Safari och`.
7. Stop listening from the menu bar or say `stop`.

## Speech Capture Diagnostics

Use this when Start Listening stops immediately or no transcript appears:

1. Open Settings -> Diagnostics.
2. Click `Test Speech Capture`.
3. Speak for 8 seconds.
4. Check these Diagnostics fields:
   - `isListening`
   - `Audio engine running`
   - `Recognition task active`
   - `Last speech error`
   - `Last audio engine error`
   - `Recognizer availability`
   - `Speech capture test`
5. Click `Copy Full Diagnostic Report` if speech still fails.

The menu popover may close after clicking `Start Listening`; listening should continue in the background and the notch HUD should remain visible. If the HUD changes to an error state, copy the exact error from Diagnostics.

## HUD Testing

1. Open Settings -> Diagnostics.
2. Click `Run HUD Preview`.
3. Confirm the top-center notch HUD cycles through idle, listening, processing, success, error, permission needed, and stopped states.
4. Use the menu bar or Controls tab to show/hide the HUD.

## Cursor Assistant Testing

1. Open Settings -> Diagnostics.
2. Click `Show Cursor Assistant`.
3. Move the mouse and confirm the small ring/glow follows near the pointer.
4. Click around normal apps to confirm it does not block clicks.
5. Click `Hide Cursor Assistant`.

Current cursor assistant behavior is main-workspace oriented and timer-based. Multi-display behavior should be manually checked before Phase 2.

## Supported Commands

English:

- `open Safari`
- `open Chrome`
- `open Finder`
- `open Terminal`
- `scroll down`
- `scroll up`
- `copy`
- `paste`
- `save`
- `undo`
- `new tab`
- `close tab`
- `type hello world`
- `search artificial intelligence`
- `stop`
- `cancel`

Uzbek-style:

- `Safari och`
- `Chrome och`
- `Finder och`
- `Terminal och`
- `pastga scroll`
- `tepaga scroll`
- `copy qil`
- `paste qil`
- `saqla`
- `orqaga qaytar`
- `new tab och`
- `tabni yop`
- `yoz hello world`
- `qidir artificial intelligence`
- `to'xta`
- `bekor qil`

## Troubleshooting

Open Safari does not work:

1. Test macOS directly from Terminal:
   ```bash
   open -a Safari
   open -b com.apple.Safari
   ```
2. If Terminal works but VoicePilot does not, open Settings -> Diagnostics and click `Test Open Safari`.
3. Check these Diagnostics fields:
   - `Last app launch target`
   - `Last app launch bundle ID`
   - `Last app launch URL/path`
   - `Last app launch fallback path`
   - `Last app launch result`
   - `Last app launch activation`
   - `Last app running after launch`
   - `Last app launch error`
4. Open app commands do not require Accessibility.
5. Open app commands do not require Screen Recording.
6. Ollama is not required.

Clean Accessibility reset:

1. Quit VoicePilotMac.
2. Run:
   ```bash
   tccutil reset Accessibility com.voicepilot.mac
   ```
3. Install the stable app:
   ```bash
   Scripts/install_dev_app.sh
   ```
4. Open:
   ```bash
   open "$HOME/Applications/VoicePilot Mac.app"
   ```
5. Open Accessibility Settings from the app.
6. Add/enable exactly:
   ```text
   ~/Applications/VoicePilot Mac.app
   ```
7. Quit and reopen:
   ```bash
   pkill VoicePilotMac
   open "$HOME/Applications/VoicePilot Mac.app"
   ```
8. Click `Check Permissions`.

Do not grant Accessibility permission to the raw `.build/debug/VoicePilotMac` executable or `.build/VoicePilotMac.app`. Do not test Accessibility from direct `swift run` if permission is granted to `~/Applications/VoicePilot Mac.app`.

Use the helper to print reset commands or run a targeted reset:

```bash
Scripts/reset_permissions.sh
Scripts/reset_permissions.sh --run --reset-accessibility-only
Scripts/reset_permissions.sh --run --reset-screen-only
Scripts/reset_permissions.sh --run --reset-all
```

The helper is dry-run by default. It will not reset anything unless you pass `--run` and a reset option. TCC service names can vary by macOS version. If `SpeechRecognition` or `ScreenCapture` reset fails, reset that permission from System Settings manually.

Microphone not prompting:

- Run the stable installed app with `open "$HOME/Applications/VoicePilot Mac.app"`.
- Open System Settings -> Privacy & Security -> Microphone.
- Enable VoicePilot Mac, then restart the app.

Speech recognition denied:

- Open System Settings -> Privacy & Security -> Speech Recognition.
- Enable VoicePilot Mac.
- If the app does not appear, start listening once from the installed app to trigger the prompt.

Keyboard/scroll/type not working:

- Open System Settings -> Privacy & Security -> Accessibility.
- Enable VoicePilot Mac.
- Restart the app after granting permission.

Accessibility permission not enabled:

- Phase 1 blocks keyboard, scroll, type, and search actions with a readable warning until Accessibility is granted.
- App launching still works without Accessibility.

App needs restart after permission change:

- Quit VoicePilot Mac from the menu bar.
- Reopen with `open "$HOME/Applications/VoicePilot Mac.app"`.
- Click `Refresh Permissions` in Settings.

Start Listening disappears or stops immediately:

- Use the stable installed app, not direct `swift run`.
- Confirm Microphone and Speech Recognition are granted.
- Accessibility and Screen Recording do not block Start Listening.
- Open Settings -> Diagnostics and click `Test Start Listening Flow`.
- Open Settings -> Diagnostics and click `Test Speech Capture`.
- Click `Test Microphone Level` to verify raw microphone capture without Apple Speech.
- Click `Copy Speech Log` and inspect `~/Library/Logs/VoicePilotMac/speech.log`.
- If `Audio engine running` is `false`, copy `Last audio engine error`.
- If `Recognition task active` is `false`, copy `Last speech error`.
- Check `wantsListening`, `startListeningStep`, `startListeningBlockedBy`, `speechRecognizerStartResult`, `lastStartListeningFailureReason`, `Selected locale`, `Recognizer available`, and `Last stop reason`.
- Confirm `Recognizer availability` is `Available`.
- Click `Copy Start Listening Debug Report` for the focused lifecycle/audio/speech report.
- Copy Full Diagnostic Report and include the speech fields when reporting the issue.

No transcript appears:

- Confirm the selected microphone works in another app.
- Run `Test Microphone Level` first. If no buffers are received, the problem is microphone capture.
- Try `Test Speech Capture`.
- Speak clearly for the full 8 seconds.
- Check `Last speech error`, `Selected locale`, and `Recognizer availability`.

Speech log:

- VoicePilot writes speech lifecycle events to `~/Library/Logs/VoicePilotMac/speech.log`.
- Diagnostics includes `Open Speech Log`, `Copy Speech Log`, and `Clear Speech Log`.
- If speech fails, copy the speech log plus these fields:
  - `wantsListening`
  - `Audio engine running`
  - `Recognition task active`
  - `Selected locale`
  - `Recognizer available`
  - `Last speech error`
  - `Last audio engine error`
  - `Last stop reason`

## Known Limitations

- Real microphone behavior must be tested on the target Mac.
- `SFSpeechRecognizer` final transcript timing depends on Apple Speech behavior and user pauses.
- `search` assumes the frontmost app supports `Command+L`.
- Screen recording is status-only in Phase 1.
- Future AI files are inert stubs only.

## Future AI

See [FutureAI/README_AI_INTEGRATION.md](FutureAI/README_AI_INTEGRATION.md). The current app does not invoke these interfaces.

# aka-vioce
