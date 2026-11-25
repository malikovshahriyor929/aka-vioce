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
                    Text("Hold Control + Option, ask about anything on your screen, then let go. VoicePilot looks at the screen, answers out loud, flies the cursor buddy to what it is talking about, and can click, type, and open things for you.")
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
                    detail: settings.speechEngine == .localService
                        ? "Backup transcript when the local Uzbek service is down."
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
                HStack(alignment: .top) {
                    Text("Apple's free Premium voices (Ava, Zoe, Evan, Nathan…) sound far more natural than the built-in ones. Download them under Accessibility → Spoken Content → System voice → Manage Voices, then pick them here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Get more voices…") { openSpokenContentSettings() }
                        .controlSize(.small)
                }
            }
            .onAppear(perform: reloadVoices)
            .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in
                reloadVoices()
            }

            Section("Behaviour") {
                Toggle("Send a screenshot to the AI", isOn: $settings.companionSendsScreenshot)
                Toggle("Let the companion click, type, and open things when asked", isOn: $settings.companionAllowsActions)
                Toggle("Speak replies out loud", isOn: $settings.spokenRepliesEnabled)
                Toggle("Show the cursor buddy", isOn: $settings.cursorAssistantEnabled)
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
                Text("Try: “What does this button do?”, “Where do I change the font?”, “Bu nima?”, “Open Safari and search for flights to Tashkent”, or “Click Sign in”.")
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

    private func reloadVoices() {
        englishVoices = ReplySpeaker.voiceOptions(languagePrefix: "en", preferredRegion: "en-US")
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
