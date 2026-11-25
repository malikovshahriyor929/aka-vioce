# Installing VoicePilot Mac

VoicePilot Mac is a menu bar utility that controls your Mac with voice commands in English and Uzbek. This guide is for people installing a downloaded build.

## Requirements

- macOS 14.0 (Sonoma) or newer.
- Apple Silicon or Intel Mac (the app ships as a universal binary).
- A working microphone.
- Optional: [Ollama](https://ollama.com) for the AI brain. Without it, the built-in fast commands still work. See [OLLAMA_SETUP.md](OLLAMA_SETUP.md).
- Optional but recommended for Uzbek: the local voice backend (see below). Without it, switch Settings -> Speech recognition to `Apple Speech`.

## Uzbek Speech Setup (one time)

Apple Speech mishears Uzbek. VoicePilot can instead use a Uzbek speech model that runs on this Mac and answers in an Uzbek voice. VoicePilot starts and stops that service itself — you never run a server by hand — but the models have to be installed once.

```bash
brew install uv ffmpeg
git clone <local-ai-voice repository> ~/Desktop/local-ai-voice
~/Desktop/local-ai-voice/scripts/setup_voice_backend.sh
```

This installs the Python environment and downloads about 0.7 GB of speech models. Then in VoicePilot: Settings -> Speech recognition -> set `Engine` to `Local Uzbek service`, confirm `Voice service project folder` points at the folder above, and click `Test voice service`.

The first launch after that takes a minute or two while the speech models load; later launches are quick. Quitting VoicePilot also stops the service.

## Install From The DMG

1. Download `VoicePilot-Mac-<version>.dmg`.
2. Open the DMG.
3. Drag `VoicePilot Mac.app` onto the `Applications` shortcut.
4. Eject the DMG.

If you downloaded the ZIP instead, unzip it and move `VoicePilot Mac.app` to `/Applications` yourself.

## First Launch On An Unsigned Build

Current builds are not notarized by Apple, so macOS blocks the first launch. This is expected. Approve it once:

macOS 15 (Sequoia) and newer:

1. Double-click `VoicePilot Mac.app`. macOS shows "VoicePilot Mac was blocked". Click `Done`.
2. Open System Settings -> Privacy & Security.
3. Scroll down to the message about VoicePilot Mac and click `Open Anyway`.
4. Confirm with `Open`.

macOS 14 (Sonoma):

1. In Finder, Control-click (right-click) `VoicePilot Mac.app`.
2. Choose `Open`, then click `Open` in the dialog.

Terminal alternative (advanced users):

```bash
xattr -dr com.apple.quarantine "/Applications/VoicePilot Mac.app"
```

After the first successful launch, the app opens normally.

## Grant Permissions

VoicePilot Mac appears in the menu bar (there is no Dock icon). Click the menu bar icon and follow the permission assistant:

- **Microphone** and **Speech Recognition**: the app requests these itself; click `Allow` when macOS asks. Required for voice input.
- **Accessibility**: macOS requires you to enable this manually in System Settings -> Privacy & Security -> Accessibility. Required for keyboard, scroll, typing, clicking, and window control actions.
- **Screen Recording**: optional; only needed for on-screen text recognition features.

After changing permissions, click `Refresh Permissions` in the app, and restart the app if macOS does not apply the change immediately.

## Try It

Click `Start Listening` in the menu bar and say:

- `open Safari`
- `Safari och`
- `scroll down` / `pastga scroll`
- `stop` / `to'xta`

For free-form commands beyond these, set up the AI brain: see [OLLAMA_SETUP.md](OLLAMA_SETUP.md).

## Updating

Quit VoicePilot Mac, replace the app in `/Applications` with the new version, and launch it again (the Gatekeeper approval may repeat). Because current builds are not notarized, macOS may also reset the Accessibility and Screen Recording approvals after an update — re-enable them in System Settings if actions stop working.

## Uninstall

1. Quit VoicePilot Mac from the menu bar.
2. Delete `/Applications/VoicePilot Mac.app`.
3. Optional cleanup:

```bash
defaults delete com.voicepilot.mac
tccutil reset Accessibility com.voicepilot.mac
tccutil reset Microphone com.voicepilot.mac
```
