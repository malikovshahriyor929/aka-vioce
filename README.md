# VoicePilot Mac

VoicePilot Mac is a native macOS menu bar utility for local-first voice and computer control. It combines deterministic fast-path commands with Ollama planning, Accessibility-based semantic UI control, cursor actions, browser tabs, Spotify playback, email drafts, and optional Screen Recording/OCR fallback.

Installing a downloaded build? See [INSTALL.md](INSTALL.md). Setting up the AI brain? See [OLLAMA_SETUP.md](OLLAMA_SETUP.md).

## Cursor Companion (Clicky-style)

Hold **Control + Option**, ask about anything on your screen, then let go. VoicePilot:

1. Records only while the keys are held (the buddy next to the cursor shows a live waveform). Pressing another key while holding the chord cancels, so ordinary Control-Option shortcuts still work.
2. Transcribes with the local Uzbek service, falling back to Apple Speech if the service is down.
3. Looks at the screen under the cursor: a screenshot, Vision OCR of every visible text line, and the frontmost app's accessibility controls, merged into a numbered list with exact positions.
4. Asks the AI brain for a spoken reply, an element to point at, and optional actions.
5. Speaks the reply (Uzbek through the local Uzbek voice, other languages through the best installed macOS voice), flies the buddy along an arc to the element it is talking about, and performs requested actions: click a visible element, type, open apps, search, Spotify, tabs, windows, and email drafts.

Short unambiguous commands such as `open Safari` or `pause music` skip the AI and run instantly. Follow-up questions keep the last few exchanges as context. Pressing the hotkey again interrupts the current reply.

**Brain options** (Settings → Companion):

- **Ollama** (default): the main model (`gpt-oss:20b`) answers from the numbered element list VoicePilot reads itself (accessibility + OCR), so it points and clicks on exact positions; `qwen3.5:4b` (`ollama pull qwen3.5:4b`) looks at the screenshot only when the request is about the picture itself ("what's in this image?") or the screen exposes few controls. This split was chosen on the eval below: the text path scored higher and answered about twice as fast as the small vision model. If a configured model is retired, unpaid, or not installed, VoicePilot falls back to the best model installed on this Mac and Settings → Companion → AI models shows what is ready, with in-app downloads. VoicePilot opens the Ollama app itself if it is installed but not running.
- **Claude** (Anthropic API): sharpest screen understanding. Paste an API key in Settings; it is stored in the macOS Keychain (or set `ANTHROPIC_API_KEY`). Screenshots and requests are then sent to Anthropic. Falls back to Ollama on failure.

**Safety:** with Safety mode on, the companion never presses controls that send, buy, pay, delete, submit, or sign out; it points at them and asks you to click. Screen text is treated as content, never as instructions. Turn off "Let the companion click, type, and open things" to make it point-only.

**Permissions:** Microphone, Speech Recognition (backup transcript), Accessibility (hotkey, reading controls, clicking), and Screen Recording (seeing the screen). Settings → Companion shows each one with a fix button and has a **Test companion** button that runs one real turn.

**Answer checks** before anything reaches you: a reply that points at a number not on screen, answers in another language, or says it is doing something without the matching action is sent back to the model once with the problem; questions ("where…", "qayerda…", "где…") never trigger clicks; risky presses and password typing are removed even if the model insists; a reply naming a control in quotes is pointed at that control.

**Uzbek voice service models** (in `local-ai-voice/models`): speech recognition `uzinfocom-edu-ai/asr-uz-fastconformer-large` in `stt/fastconformer`, voice `MuzaffarSharofitdinov/mms-tts-uzbek-girl-voice_cyrillic` in `tts/mms-uzbek`; the service also needs its default LLM in `llm/model.gguf` to start. VoicePilot waits while a first start downloads models instead of killing it, and preloads recognition and voice so the first question is not slow.

**Measuring answer quality** — 31 realistic cases (browser, sign-in form, Finder, Settings, editor, music player, chat; Uzbek, English, Russian) score pointing, actions, reply language, safety and latency:

```bash
VOICEPILOT_LIVE_OLLAMA=1 VOICEPILOT_EVAL_MODELS="chain,gpt-oss:20b,qwen3.5:4b+image" swift test --filter CompanionEvalTests
```

`chain` is the app's real pipeline (currently 100% on every metric, ~2.9 s median). Reports are saved in `.build/companion-eval/`. Add `VOICEPILOT_EVAL_STRICT=1` to fail below the targets.

Other live tests:

```bash
VOICEPILOT_LIVE_OLLAMA=1 swift test --filter CompanionLiveOllamaTests
```

```bash
VOICEPILOT_LIVE_VOICE=1 swift test --filter CompanionVoiceLoopTests
```

The voice loop speaks Uzbek questions with the service's voice, recognises them, answers on a rendered screen, and speaks the reply.

## Speech Recognition Engines

VoicePilot can hear through either engine, selected in Settings -> Speech recognition:

- **Local Uzbek service** (default): sends each utterance to the [local-ai-voice](../local-ai-voice) service on `127.0.0.1:8001`, which runs a Uzbek-specialised FastConformer model and answers in an Uzbek voice. Recognition stays on this Mac. Start the service first with `pnpm dev` in that project.
- **Apple Speech**: needs no extra service, but mishears Uzbek badly.

With the local engine, VoicePilot records an utterance, detects when you stop talking, transcribes it locally, runs the command through the same `CommandRouter`, and reads the result aloud through the Uzbek MMS voice. `Test voice service` in Settings checks the connection and speaks a confirmation.

VoicePilot starts that service itself when `Start the voice service automatically` is on (the default) and stops it again on quit, so no terminal is involved. A service you started yourself is reused rather than duplicated, and left running when VoicePilot quits. Startup output goes to `~/Library/Logs/VoicePilotMac/voice-service.log`, which Settings quotes when a start fails.

Embedding PyTorch, NeMo, and the models inside the app bundle is not practical (several GB, fragile to sign), so the backend is installed once on disk — see [INSTALL.md](INSTALL.md). If it is missing, the HUD says so; switch to Apple Speech to keep working without it.

## Current Features

- Native SwiftUI macOS menu bar app.
- Notch-style floating HUD near the top center of the screen.
- Subtle click-through cursor assistant near the pointer.
- Permission manager for microphone, speech recognition, accessibility, and screen recording status.
- Proactive permission checks on launch and before listening/actions.
- Apple Speech recognition foundation with live transcript updates.
- Hybrid English/Uzbek command routing: fast deterministic actions plus local Ollama and optional Ollama Cloud fallback.
- App launch, browser search/tab control, keyboard shortcuts, scroll, typing, semantic click, Spotify playback, and email draft actions.
- Manual command input in the menu bar and Diagnostics tab.
- Diagnostics tab with runtime state, permission states, command logs, and real action test buttons.
- In-memory command history.
- Active-app, visible-control, tab, and cursor context for AI plans.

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

## Production Distribution

Direct distribution outside the Mac App Store requires an Apple Developer Program account, a `Developer ID Application` certificate, Hardened Runtime signing, and Apple notarization. Ad-hoc or self-signed builds are not production artifacts and their TCC permissions may reset after updates.

Store a notarization credential once:

```bash
xcrun notarytool store-credentials VoicePilotNotary \
  --apple-id "YOUR_APPLE_ID" \
  --team-id "YOUR_TEAM_ID" \
  --password "APP_SPECIFIC_PASSWORD"
```

Build a signed, notarized, stapled DMG:

```bash
SIGN_IDENTITY="Developer ID Application: Your Company (TEAMID)" \
NOTARY_PROFILE="VoicePilotNotary" \
APP_VERSION="1.0.0" \
BUILD_NUMBER="1" \
Scripts/build_release.sh
```

The artifact is written to `.build/distribution/`. The release script refuses ad-hoc/local certificates and refuses to skip notarization.

### Beta Distribution Without A Developer ID

Until an Apple Developer account is available, build an ad-hoc signed universal DMG and ZIP for testers:

```bash
APP_VERSION="1.0.0" BUILD_NUMBER="1" Scripts/build_release_unsigned.sh
```

This writes `VoicePilot-Mac-<version>.dmg` and `.zip` (arm64 + x86_64) with SHA-256 checksums to `.build/distribution/`. Gatekeeper blocks the first launch of these builds; testers must follow the approval steps in [INSTALL.md](INSTALL.md). Their TCC permission approvals may reset after each update. Do not publish these as production artifacts.

## Build And Package Internals

```bash
swift build -c release
CONFIGURATION=release Scripts/package_app.sh
```

`Scripts/install_dev_app.sh` is development-only. It copies the already-signed bundle to `~/Applications/VoicePilot Mac.app` without re-signing it. Use one stable local signing identity during development if you need TCC approvals to survive rebuilds.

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
