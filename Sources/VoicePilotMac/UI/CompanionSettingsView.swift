import AppKit
import AVFoundation
import SwiftUI

/// Settings for the Clicky-style companion: what it needs, which brain it
/// uses, and a one-click end-to-end test.
struct CompanionSettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var modelHealth: ModelHealthMonitor
    @EnvironmentObject private var model: VoicePilotAppModel
    @ObservedObject private var naturalVoices = NaturalVoiceService.shared
    @ObservedObject private var voicePrint = VoicePrint.shared
    @State private var apiKeyDraft = ""
    @State private var apiKeyMessage = ""
    @State private var englishVoices: [ReplySpeaker.VoiceOption] = []
    @State private var russianVoices: [ReplySpeaker.VoiceOption] = []

    private let claudeModels = ["claude-sonnet-5-5", "claude-opus-5-5", "claude-haiku-5-5"]

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ClickyTriangle()
                            .fill(Color(red: 0.12, green: 0.67, blue: 1))
                            .frame(width: 14, height: 14)
                            .rotationEffect(.degrees(-35))
                        Text("Cursor companion")
                            .font(.title3.weight(.semibold))
                    }
                    Text("Hold Control + Option, ask about anything on your screen, then let go. VoicePilot looks at the screen, answers out loud and flies the cursor buddy to what it is talking about. Ask it to do something (\"open Telegram and tell Ali I'm late\") and it works through every screen until it is done; press Esc to stop it. Ask how to do something and it shows one step at a time, the next one after each click. Add Shift (Control + Option + Shift) to dictate: what you say is typed where your text cursor is.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Companion enabled (push-to-talk on Control + Option)", isOn: $settings.companionEnabled)
            }

            Section("What it needs") {
                requirementRow(
                    "Microphone",
                    detail: "Hears you while the keys are held.",
                    status: permissions.snapshot.microphone,
                    action: ("Request", { model.requestMicrophonePermission() })
                )
                requirementRow(
                    "Speech Recognition",
                    detail: settings.companionLanguage == .uzbekAndEnglish && settings.speechEngine == .localService
                        ? "Hears English names and backs up the local Uzbek service."
                        : "Turns your voice into text.",
                    status: permissions.snapshot.speech,
                    action: ("Request", { model.requestSpeechPermission() })
                )
                requirementRow(
                    "Accessibility",
                    detail: "Needed for the Control + Option hotkey, reading controls, and clicking.",
                    status: permissions.snapshot.accessibility,
                    action: ("Open Settings", { model.openPrivacySettings(.accessibility) })
                )
                requirementRow(
                    "Screen Recording",
                    detail: "Lets the companion actually see your screen.",
                    status: permissions.snapshot.screenRecording,
                    action: ("Open Settings", { model.requestScreenRecordingStatusPrompt() })
                )
                Button("Refresh Permissions") { model.refreshPermissions() }
            }

            Section("Language") {
                Picker("Listen and answer in", selection: $settings.companionLanguage) {
                    ForEach(CompanionLanguage.allCases) { language in
                        Text(language.rawValue).tag(language)
                    }
                }
                Text(settings.companionLanguage == .english
                     ? "Apple Speech hears you in English and replies use the natural English voice."
                     : "Uses the local Uzbek speech service and mixes in English names. Still rough; English is more reliable.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Brain") {
                Picker("Use", selection: $settings.companionProvider) {
                    ForEach(CompanionProvider.allCases) { provider in
                        Text(provider.rawValue).tag(provider)
                    }
                }

                if settings.companionProvider == .claude {
                    Picker("Claude model", selection: $settings.claudeModel) {
                        ForEach(claudeModels, id: \.self) { name in
                            Text(name).tag(name)
                        }
                        if !claudeModels.contains(settings.claudeModel) {
                            Text(settings.claudeModel).tag(settings.claudeModel)
                        }
                    }
                    HStack {
                        SecureField(settings.hasClaudeAPIKey ? "API key saved — paste a new one to replace it" : "Anthropic API key", text: $apiKeyDraft)
                            .textFieldStyle(.roundedBorder)
                        Button("Save") {
                            let saved = settings.saveClaudeAPIKey(apiKeyDraft)
                            apiKeyDraft = ""
                            apiKeyMessage = saved ? "Saved in your Keychain." : "Could not save to the Keychain."
                        }
                        .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if settings.hasClaudeAPIKey {
                            Button("Remove", role: .destructive) {
                                settings.clearClaudeAPIKey()
                                apiKeyMessage = "Removed."
                            }
                        }
                    }
                    Text(apiKeyMessage.isEmpty
                         ? "Claude gives the sharpest screen understanding. Screenshots and your request are sent to Anthropic. If Claude fails, VoicePilot falls back to Ollama."
                         : apiKeyMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Picker("Ollama mode", selection: $settings.aiMode) {
                    ForEach(AIExecutionMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                TextField("Local vision model", text: $settings.ollamaVisionLocalModel)
                    .textFieldStyle(.roundedBorder)
                    .disabled(settings.aiMode == .cloudOnly)
                TextField("Cloud vision model", text: $settings.ollamaVisionCloudModel)
                    .textFieldStyle(.roundedBorder)
                    .disabled(settings.aiMode == .localOnly)
                LabeledContent("Text fallback models", value: "\(settings.ollamaLocalModel) · \(settings.ollamaCloudModel)")
                HStack {
                    Text("Install the local vision model once:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("ollama pull \(settings.ollamaVisionLocalModel)")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("ollama pull \(settings.ollamaVisionLocalModel)", forType: .string)
                    }
                    .controlSize(.small)
                }
                Text("Order tried: vision model with the screenshot, then the text model with the list of on-screen controls VoicePilot reads itself. Without a vision model the companion still points and clicks accurately; it just cannot see pictures.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("AI models") {
                if modelHealth.statuses.isEmpty {
                    Text(modelHealth.isChecking ? "Checking models..." : "Models not checked yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(modelHealth.statuses) { status in
                    modelRow(status)
                }
                if !modelHealth.note.isEmpty {
                    Text(modelHealth.note)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button(modelHealth.isChecking ? "Checking..." : "Check models") {
                        Task { await modelHealth.check(settings: settings) }
                    }
                    .disabled(modelHealth.isChecking)
                    Button("Use recommended setup") {
                        Task { await modelHealth.applyRecommendedSetup(settings) }
                    }
                }
            }

            Section("Voice") {
                voicePicker("English voice", selection: $settings.englishVoiceID, options: englishVoices, language: .english)
                voicePicker("Russian voice", selection: $settings.russianVoiceID, options: russianVoices, language: .russian)
                HStack {
                    LabeledContent("Uzbek voice", value: "Muzaffar (local Uzbek service)")
                    Button("Listen") { model.previewVoice(.uzbek) }
                        .controlSize(.small)
                }
                HStack {
                    Text("Speed")
                    Slider(value: $settings.voiceRate, in: 0.8...1.3, step: 0.05)
                    Text(String(format: "%.2f×", settings.voiceRate))
                        .font(.caption.monospacedDigit())
                        .frame(width: 44)
                }
                naturalVoicesRow
                HStack(alignment: .top) {
                    Text("Apple's free Premium voices (Ava, Zoe, Evan, Nathan…) also sound natural. Download them under Accessibility → Spoken Content → System voice → Manage Voices, then pick them here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Get more voices…") { openSpokenContentSettings() }
                        .controlSize(.small)
                }
            }
            .onAppear(perform: reloadVoices)
            .onChange(of: naturalVoices.isInstalled) { _, _ in reloadVoices() }
            .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in
                reloadVoices()
            }

            Section("Only hear me") {
                Text("While you hold Control + Option, VoicePilot turns the Mac's sound down like Siri, ignores its own replies, and with a voice print answers only you. For other people talking nearby, switch the Mic Mode to Voice Isolation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    LabeledContent("Mic mode", value: micModeName)
                    Button("Choose Voice Isolation…") { AVCaptureDevice.showSystemUserInterface(.microphoneModes) }
                        .controlSize(.small)
                }
                voicePrintRows
            }

            Section("Names") {
                Toggle("Learn names from my Contacts", isOn: $settings.learnContactNames)
                    .onChange(of: settings.learnContactNames) { _, enabled in
                        guard enabled else { return }
                        Task {
                            _ = await NameLexicon.shared.loadContacts()
                            await SpeechNamesModel.shared.build(names: NameLexicon.shared.names)
                        }
                    }
                Text("VoicePilot already knows common Uzbek names, artists and places, and the names it sees on your screen. With Contacts it also hears your friends' names right (“message Dilnoza”). Names stay on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Behaviour") {
                Toggle("Send a screenshot to the AI", isOn: $settings.companionSendsScreenshot)
                Toggle("Let the companion click, type, and open things when asked", isOn: $settings.companionAllowsActions)
                Toggle("Speak replies out loud", isOn: $settings.spokenRepliesEnabled)
                Toggle("Show the cursor buddy", isOn: $settings.cursorAssistantEnabled)
                BuddyColorPicker(selection: $settings.buddyColor)
                Toggle("Safety mode (never press send, buy, delete, sign-out buttons)", isOn: $settings.safetyModeEnabled)
            }

            Section("Try it") {
                HStack {
                    Button(model.isCompanionTestRunning ? "Testing..." : "Test companion") {
                        model.testCompanion()
                    }
                    .disabled(model.isCompanionTestRunning)
                    Button("Clear conversation") {
                        model.clearCompanionConversation()
                    }
                }
                LabeledContent("Status") {
                    Text(model.companionStatus)
                        .foregroundStyle(model.companionStatus.hasPrefix("Connected") || model.companionStatus.hasPrefix("Answered") ? Color.green : Color.secondary)
                        .lineLimit(4)
                        .textSelection(.enabled)
                }
                LabeledContent("Last screen read", value: model.lastCompanionSnapshotSummary)
                Text("Try: “What does this button do?”, “How do I export this as a PDF?”, “Open Telegram and tell Ali I'll be late”, “Open Safari and search for flights to Tashkent”, “Play Back in Black”, “Turn it down”, or “Open the camera”.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func voicePicker(_ title: String, selection: Binding<String>, options: [ReplySpeaker.VoiceOption], language: SpokenLanguage) -> some View {
        HStack {
            Picker(title, selection: selection) {
                Text(options.first.map { "Automatic — \($0.name)" } ?? "Automatic").tag("")
                ForEach(options) { option in
                    Text(option.label).tag(option.id)
                }
                if !selection.wrappedValue.isEmpty, !options.contains(where: { $0.id == selection.wrappedValue }) {
                    Text("Not installed").tag(selection.wrappedValue)
                }
            }
            Button("Listen") { model.previewVoice(language) }
                .controlSize(.small)
        }
    }

    @ViewBuilder
    private var naturalVoicesRow: some View {
        if naturalVoices.isInstalled {
            Text("Natural English voices (Kokoro) run on this Mac, offline. Pick one above; Apple voices are the backup.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if let progress = naturalVoices.installProgress {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: progress)
                Text(naturalVoices.installStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Natural English voices")
                    Text(naturalVoices.installStatus.isEmpty
                         ? "Apple's built-in English voices sound robotic. Kokoro is a small neural voice that runs offline on this Mac (about 400 MB download)."
                         : naturalVoices.installStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Download") { Task { await naturalVoices.install() } }
                    .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var voicePrintRows: some View {
        Toggle("Answer only my voice (voice print)", isOn: $settings.voicePrintEnabled)
        if !voicePrint.isAvailable {
            Text("The voice print uses the local voice engine: download the natural voices in the Voice section first.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if voicePrint.isEnrolled, voicePrint.samples.isEmpty {
            HStack {
                Text("Your voice print is saved on this Mac.")
                Spacer()
                Button(voicePrint.isRecording ? "Listening…" : "Test") {
                    Task { await voicePrint.test(strictness: settings.voicePrintStrictness) }
                }
                .disabled(voicePrint.isRecording)
                Button("Re-record") { voicePrint.delete(); voicePrint.restartEnrollment() }
                Button("Delete") { voicePrint.delete() }
            }
            .controlSize(.small)
            Picker("Strictness", selection: $settings.voicePrintStrictness) {
                ForEach(VoicePrintStrictness.allCases) { level in
                    Text(level.rawValue).tag(level)
                }
            }
            Text("Needs a \(Int((voicePrint.threshold(strictness: settings.voicePrintStrictness) * 100).rounded()))% match. Use Relaxed if it ignores you, Strict if others get through.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            let index = min(voicePrint.samples.count, VoicePrint.samplesNeeded - 1)
            Text("Record your voice print: read each sentence out loud in your normal voice (\(index + 1) of \(VoicePrint.samplesNeeded)).")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("“\(VoicePrint.phrases[index])”")
                .italic()
            HStack {
                Button(voicePrint.isRecording ? "Recording…" : "Record sentence \(index + 1)") {
                    Task { await voicePrint.recordSample() }
                }
                .disabled(voicePrint.isRecording)
                if voicePrint.isRecording {
                    ProgressView(value: Double(voicePrint.level))
                        .frame(width: 140)
                }
            }
        }
        if !voicePrint.status.isEmpty {
            Text(voicePrint.status)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var micModeName: String {
        switch AVCaptureDevice.preferredMicrophoneMode {
        case .voiceIsolation: "Voice Isolation"
        case .wideSpectrum: "Wide Spectrum"
        default: "Standard"
        }
    }

    private func reloadVoices() {
        englishVoices = ReplySpeaker.naturalVoiceOptions() + ReplySpeaker.voiceOptions(languagePrefix: "en", preferredRegion: "en-US")
        russianVoices = ReplySpeaker.voiceOptions(languagePrefix: "ru", preferredRegion: "ru-RU")
    }

    private func openSpokenContentSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent",
            "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent"
        ]
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) { return }
        }
    }

    private func modelRow(_ status: ModelHealthMonitor.Status) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: status.state == .ready ? "checkmark.circle.fill" : (status.state == .notChecked ? "circle.dashed" : "exclamationmark.circle.fill"))
                .foregroundStyle(status.state == .ready ? Color.green : (status.state == .notChecked ? Color.secondary : Color.orange))
            VStack(alignment: .leading, spacing: 2) {
                Text(status.role)
                Text(status.model)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                if case .unavailable(let reason) = status.state {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
                if let error = modelHealth.downloadErrors[status.model] {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
            Spacer()
            if let progress = modelHealth.downloads[status.model] {
                ProgressView(value: progress)
                    .frame(width: 120)
                Text("\(Int(progress * 100))%")
                    .font(.caption.monospacedDigit())
            } else if status.state == .notInstalled {
                Button("Download") {
                    Task { await modelHealth.download(status.model, settings: settings) }
                }
                .controlSize(.small)
            } else {
                Text(status.state == .ready ? "Ready" : (status.state == .notChecked ? "Cloud" : "Unavailable"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func requirementRow(
        _ title: String,
        detail: String,
        status: PermissionStatus,
        action: (String, () -> Void)
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: status == .granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(status == .granted ? Color.green : Color.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if status != .granted {
                Button(action.0, action: action.1)
                    .controlSize(.small)
            } else {
                Text("Granted")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Swatches for the cursor buddy's colour (also used by the notch).
private struct BuddyColorPicker: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 10) {
            Text("Buddy colour")
            Spacer()
            ForEach(BuddyColor.allCases) { option in
                Button {
                    selection = option.rawValue
                } label: {
                    ClickyTriangle()
                        .fill(option.color)
                        .frame(width: 14, height: 14)
                        .rotationEffect(.degrees(-35))
                        .frame(width: 26, height: 26)
                        .background(
                            Circle().fill(option.color.opacity(selection == option.rawValue ? 0.22 : 0.08))
                        )
                        .overlay(
                            Circle().stroke(option.color, lineWidth: selection == option.rawValue ? 1.5 : 0)
                        )
                }
                .buttonStyle(.plain)
                .help(option.title)
            }
        }
    }
}
