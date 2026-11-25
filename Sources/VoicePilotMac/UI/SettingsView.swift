import SwiftUI

struct MainSettingsView: View {
    @EnvironmentObject private var model: VoicePilotAppModel
    @State private var selectedTab: SettingsTab = .companion

    private enum SettingsTab: Hashable {
        case companion
        case permissions
        case controls
        case history
        case diagnostics
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            CompanionSettingsView(settings: model.settings, permissions: model.permissions, modelHealth: model.modelHealth)
                .tag(SettingsTab.companion)
                .tabItem {
                    Label("Companion", systemImage: "cursorarrow.rays")
                }

            PermissionView()
                .tag(SettingsTab.permissions)
                .tabItem {
                    Label("Permission Assistant", systemImage: "checkmark.shield")
                }

            ControlsSettingsView(settings: model.settings)
                .tag(SettingsTab.controls)
                .tabItem {
                    Label("Controls", systemImage: "slider.horizontal.3")
                }

            CommandHistoryView(history: model.history)
                .tag(SettingsTab.history)
                .tabItem {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }

            DiagnosticsView()
                .tag(SettingsTab.diagnostics)
                .tabItem {
                    Label("Diagnostics", systemImage: "stethoscope")
                }
        }
        .frame(width: 760, height: 540)
        .onAppear {
            model.refreshPermissions()
        }
    }
}

struct DiagnosticsView: View {
    @EnvironmentObject private var model: VoicePilotAppModel
    @State private var manualCommand = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                diagnosticsGrid
                identityWarning
                doctorSection
                manualCommandSection
                actionButtons
                commandLogSection
            }
            .padding(22)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Diagnostics")
                .font(.title2.weight(.semibold))
            Text("Use these controls to test the real command pipeline without relying on microphone input.")
                .foregroundStyle(.secondary)
        }
    }

    private var diagnosticsGrid: some View {
        let identity = model.appIdentityDiagnostics
        let launch = model.appLauncher.lastDiagnostics
        return Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 8) {
            diagnosticRow("App version", model.appVersion.isEmpty ? "SwiftPM build" : model.appVersion)
            diagnosticRow("Build mode", model.buildMode)
            diagnosticRow("Runtime", model.runtimeMode)
            diagnosticRow("Bundle ID", identity.bundleIdentifier)
            diagnosticRow("Bundle path", identity.bundlePath)
            diagnosticRow("Stable installed path", identity.stableInstalledAppPath)
            diagnosticRow("Running stable installed app", identity.isStableInstalledPath ? "true" : "false")
            diagnosticRow("Executable path", identity.executablePath)
            diagnosticRow("Process name", identity.processName)
            diagnosticRow("Running from .build app", identity.isPackagedBuildPath ? "true" : "false")
            diagnosticRow("Running from .build temp path", identity.isBuildTemporaryPath ? "true" : "false")
            diagnosticRow("Raw SwiftPM executable", identity.isRawSwiftPMExecutable ? "true" : "false")
            diagnosticRow("Xcode/dev mode", identity.isLikelyXcodeDevMode ? "true" : "false")
            diagnosticRow("Signing info", identity.signingInfo)
            diagnosticRow("AXIsProcessTrusted", identity.axTrusted ? "true" : "false")
            diagnosticRow("AXTrusted no prompt", identity.axTrustedWithOptionsNoPrompt ? "true" : "false")
            diagnosticRow("Last package/build time", identity.packageBuildInfo)
            diagnosticRow("README reset warning", identity.resetWarningDocumented ? "true" : "false")
            diagnosticRow("Current app path", identity.bundlePath)
            diagnosticRow("AX denied, path correct", identity.accessibilityDeniedButPathCorrect ? "true" : "false")
            diagnosticRow("Suggested next action", identity.accessibilityNextAction)
            diagnosticRow("Microphone", model.permissions.snapshot.microphone.rawValue)
            diagnosticRow("Speech", model.permissions.snapshot.speech.rawValue)
            diagnosticRow("Accessibility", model.permissions.snapshot.accessibility.rawValue)
            diagnosticRow("Screen Recording", model.permissions.snapshot.screenRecording.rawValue)
            diagnosticRow("Last permission check", permissionCheckText)
            diagnosticRow("Last permission request", model.permissions.lastRequestResult)
            diagnosticRow("Last permission error", model.permissions.lastPermissionError.isEmpty ? "-" : model.permissions.lastPermissionError)
            diagnosticRow("wantsListening", model.wantsListening ? "true" : "false")
            diagnosticRow("isListening", model.isListening ? "true" : "false")
            diagnosticRow("wakeWordListening", model.isWakeWordListening ? "true" : "false")
            diagnosticRow("Listening lifecycle", model.listeningLifecycle.label)
            diagnosticRow("lastStartListeningClickedAt", model.startDiagnostics.lastStartListeningClickedAt?.formatted(date: .abbreviated, time: .standard) ?? "Never")
            diagnosticRow("startListeningStep", model.startDiagnostics.startListeningStep)
            diagnosticRow("startListeningBlockedBy", model.startDiagnostics.startListeningBlockedBy)
            diagnosticRow("micStateAtStart", model.startDiagnostics.micStateAtStart.rawValue)
            diagnosticRow("speechStateAtStart", model.startDiagnostics.speechStateAtStart.rawValue)
            diagnosticRow("accessibilityStateAtStart", model.startDiagnostics.accessibilityStateAtStart.rawValue)
            diagnosticRow("screenStateAtStart", model.startDiagnostics.screenStateAtStart.rawValue)
            diagnosticRow("didRequestMic", model.startDiagnostics.didRequestMic ? "true" : "false")
            diagnosticRow("didRequestSpeech", model.startDiagnostics.didRequestSpeech ? "true" : "false")
            diagnosticRow("didCallSpeechRecognizerStart", model.startDiagnostics.didCallSpeechRecognizerStart ? "true" : "false")
            diagnosticRow("speechRecognizerStartResult", model.startDiagnostics.speechRecognizerStartResult)
            diagnosticRow("lastStartListeningFailureReason", model.startDiagnostics.lastStartListeningFailureReason)
            diagnosticRow("didUnexpectedlyStop", model.startDiagnostics.didUnexpectedlyStop ? "true" : "false")
            diagnosticRow("unexpectedStopReason", model.startDiagnostics.unexpectedStopReason)
            diagnosticRow("Audio engine running", model.speechRecognizer.isAudioEngineRunning ? "true" : "false")
            diagnosticRow("Recognition task active", model.speechRecognizer.recognitionTaskActive ? "true" : "false")
            diagnosticRow("Last speech error", model.speechRecognizer.lastError.isEmpty ? "-" : model.speechRecognizer.lastError)
            diagnosticRow("Last audio engine error", model.speechRecognizer.lastAudioEngineError.isEmpty ? "-" : model.speechRecognizer.lastAudioEngineError)
            diagnosticRow("Last stop reason", model.speechRecognizer.lastStopReason)
            diagnosticRow("Selected locale", model.speechRecognizer.selectedLocaleIdentifier)
            diagnosticRow("Recognizer available", model.speechRecognizer.recognizerAvailable ? "true" : "false")
            diagnosticRow("Recognizer availability", model.speechRecognizer.lastRecognizerAvailability)
            diagnosticRow("Last start", model.speechRecognizer.lastStartListeningTimestamp?.formatted(date: .abbreviated, time: .standard) ?? "Never")
            diagnosticRow("Last stop", model.speechRecognizer.lastStopListeningTimestamp?.formatted(date: .abbreviated, time: .standard) ?? "Never")
            diagnosticRow("Listening", model.speechRecognizer.state.label)
            diagnosticRow("Last manual command", model.lastManualCommand.isEmpty ? "-" : model.lastManualCommand)
            diagnosticRow("Last transcript", model.transcript.isEmpty ? "-" : model.transcript)
            diagnosticRow("Last parsed command", model.parsedCommand.isEmpty ? "-" : model.parsedCommand)
            diagnosticRow("AI backend", model.aiBackend.isEmpty ? "-" : model.aiBackend)
            diagnosticRow("AI status", model.aiStatus)
            diagnosticRow("Assistant memory", model.assistantMemorySummary)
            diagnosticRow("Last result", model.lastResult.isEmpty ? "-" : model.lastResult)
            diagnosticRow("Last error", model.lastError.isEmpty ? "-" : model.lastError)
            diagnosticRow("Last app launch target", launch.displayName)
            diagnosticRow("Last app launch bundle ID", launch.bundleIdentifier)
            diagnosticRow("Last app launch URL/path", launch.urlForApplicationResult)
            diagnosticRow("Last app launch fallback path", launch.fallbackPathUsed)
            diagnosticRow("Last app launch result", launch.launchResult)
            diagnosticRow("Last app launch activation", launch.activationResult)
            diagnosticRow("Last app running after launch", launch.isRunningAfterLaunch ? "true" : "false")
            diagnosticRow("Last app launch error", launch.error)
            diagnosticRow("Speech capture test", model.speechCaptureTestResult)
            diagnosticRow("Microphone level test", model.microphoneLevelTestResult)
        }
        .font(.system(size: 12))
        .padding(14)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var identityWarning: some View {
        let warning = model.appIdentityDiagnostics.accessibilityMismatchWarning
        return Group {
            if !warning.isEmpty {
                Text(warning)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var doctorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Run Doctor")
                    .font(.headline)
                Spacer()
                Button {
                    model.runStartListeningDoctor()
                } label: {
                    Label(model.isStartListeningDoctorRunning ? "Testing..." : "Test Start Listening Flow", systemImage: "waveform")
                }
                .disabled(model.isStartListeningDoctorRunning)
                Button {
                    model.runDoctor()
                } label: {
                    Label(model.isDoctorRunning ? "Running..." : "Run Doctor", systemImage: "stethoscope")
                }
                .disabled(model.isDoctorRunning)
            }

            if !model.startListeningDoctorResults.isEmpty {
                Text("Start Listening Flow")
                    .font(.system(size: 13, weight: .semibold))
                resultRows(model.startListeningDoctorResults)
            }

            if model.doctorResults.isEmpty {
                Text("Doctor has not run yet.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                resultRows(model.doctorResults)
            }
        }
        .padding(14)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func resultRows(_ results: [DoctorResult]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(results) { result in
                HStack(alignment: .top, spacing: 8) {
                    Text(result.severity.rawValue)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(color(for: result.severity))
                        .frame(width: 62, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.title)
                            .font(.system(size: 12, weight: .semibold))
                        Text(result.detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func color(for severity: DoctorSeverity) -> Color {
        switch severity {
        case .pass:
            return .green
        case .warning:
            return .orange
        case .fail:
            return .red
        }
    }

    private var permissionCheckText: String {
        guard let date = model.permissions.lastCheckDate else { return "Never" }
        return date.formatted(date: .abbreviated, time: .standard)
    }

    private func diagnosticRow(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
            Text(value)
                .textSelection(.enabled)
        }
    }

    private var manualCommandSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Manual Command")
                .font(.headline)
            HStack {
                TextField("open Safari", text: $manualCommand)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(runManualCommand)
                Button("Run", action: runManualCommand)
                    .disabled(manualCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var actionButtons: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Diagnostic Actions")
                .font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 10)], alignment: .leading, spacing: 10) {
                Button("Run HUD Preview") { model.runHUDPreview() }
                Button("Check Permissions") { model.refreshPermissions() }
                Button("Request Microphone") { model.requestMicrophonePermission() }
                Button("Request Speech Recognition") { model.requestSpeechPermission() }
                Button("Open Microphone Settings") { model.openPrivacySettings(.microphone) }
                Button("Open Speech Settings") { model.openPrivacySettings(.speechRecognition) }
                Button("Open Accessibility Settings") { model.requestAccessibility() }
                Button("Open Screen Recording Settings") { model.requestScreenRecordingStatusPrompt() }
                Button("Reveal Installed App in Finder") { model.revealInstalledAppInFinder() }
                Button("Copy Installed App Path") { model.copyInstalledAppPath() }
                Button("Refresh After Enabling") { model.refreshPermissions() }
                Button("Run Doctor") { model.runDoctor() }
                    .disabled(model.isDoctorRunning)
                Button("Test Start Listening Flow") { model.runStartListeningDoctor() }
                    .disabled(model.isStartListeningDoctorRunning)
                Button("Copy Start Listening Debug Report") { model.copyStartListeningDebugReport() }
                Button("Copy Full Diagnostic Report") { model.copyFullDiagnosticReport() }
                Button("Test Speech Capture") { model.runSpeechCaptureTest() }
                    .disabled(model.isSpeechCaptureTestRunning)
                Button("Test Microphone Level") { model.runMicrophoneLevelTest() }
                Button("Open Speech Log") { model.openSpeechLog() }
                Button("Copy Speech Log") { model.copySpeechLog() }
                Button("Clear Speech Log") { model.clearSpeechLog() }
                Button("Show Cursor Assistant") { model.showCursorAssistant() }
                Button("Hide Cursor Assistant") { model.hideCursorAssistant() }
                Button("Test Open Safari") { model.handleManualCommand("open Safari") }
                Button("Test Open Mail") { model.handleManualCommand("open Mail") }
                Button("Test Click First Result") { model.handleManualCommand("click first result") }
                Button("Test Open Second Link") { model.handleManualCommand("open second link") }
                Button("Test Open Chrome") { model.handleManualCommand("open Chrome") }
                Button("Test Open Finder") { model.handleManualCommand("open Finder") }
                Button("Test Open Terminal") { model.handleManualCommand("open Terminal") }
                Button("Test Scroll Down") { model.handleManualCommand("scroll down") }
                Button("Test Copy Shortcut") { model.handleManualCommand("copy") }
                Button("Test New Tab Shortcut") { model.handleManualCommand("new tab") }
                Button("Test Type Hello World") { model.handleManualCommand("type hello world") }
                Button("Clear Command History") { model.clearCommandHistory() }
            }
        }
    }

    private var commandLogSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Last 10 Command Logs")
                .font(.headline)
            if model.history.entries.isEmpty {
                Text("No command logs yet.")
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(model.history.entries.prefix(10))) { entry in
                        CommandHistoryRow(entry: entry)
                            .padding(8)
                            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    private func runManualCommand() {
        let command = manualCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return }
        model.handleManualCommand(command)
        manualCommand = ""
    }
}

struct ControlsSettingsView: View {
    @ObservedObject var settings: AppSettings
    @EnvironmentObject private var model: VoicePilotAppModel

    var body: some View {
        Form {
            Section("Voice control") {
                Picker("Language mode", selection: $settings.languageMode) {
                    ForEach(CommandLanguageMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }

                Toggle("HUD enabled", isOn: $settings.hudEnabled)
                Toggle("Cursor assistant enabled", isOn: $settings.cursorAssistantEnabled)
                Toggle("Safety mode", isOn: $settings.safetyModeEnabled)
                Toggle("Use local AI for every command", isOn: $settings.preferAIForCommands)
                Picker("Web searches open in", selection: $settings.preferredBrowser) {
                    ForEach(PreferredBrowser.allCases) { browser in
                        Text(browser.rawValue).tag(browser)
                    }
                }
                LabeledContent("Push to talk", value: "Hold Control + Option")
            }

            Section("Speech recognition") {
                Picker("Engine", selection: $settings.speechEngine) {
                    ForEach(SpeechEngineMode.allCases) { engine in
                        Text(engine.rawValue).tag(engine)
                    }
                }
                TextField("Local voice service", text: $settings.localVoiceEndpoint)
                    .textFieldStyle(.roundedBorder)
                    .disabled(settings.speechEngine != .localService)
                Toggle("Speak results out loud", isOn: $settings.spokenRepliesEnabled)
                Toggle("Start the voice service automatically", isOn: $settings.autoStartVoiceService)
                    .disabled(settings.speechEngine != .localService)
                TextField("Voice service project folder", text: $settings.localVoiceProjectPath)
                    .textFieldStyle(.roundedBorder)
                    .disabled(settings.speechEngine != .localService || !settings.autoStartVoiceService)

                Text("The local service recognises Uzbek far better than Apple Speech and answers in an Uzbek voice. Everything runs on this Mac. With auto-start on, VoicePilot launches and stops the service itself — the first start takes a while because speech models load. Apple Speech needs no service but mishears Uzbek.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Button(model.isLocalVoiceTestRunning ? "Testing..." : "Test voice service") {
                        model.testLocalVoiceService()
                    }
                    .disabled(settings.speechEngine != .localService || model.isLocalVoiceTestRunning)

                    Text(model.localVoiceStatus)
                        .font(.caption)
                        .foregroundStyle(model.localVoiceStatus.hasPrefix("Connected") ? Color.green : Color.secondary)
                        .lineLimit(2)
                }
            }

            Section("AI brain") {
                Toggle("Use AI for commands the fast parser does not know", isOn: $settings.aiEnabled)

                Picker("Mode", selection: $settings.aiMode) {
                    ForEach(AIExecutionMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .disabled(!settings.aiEnabled)

                TextField("Ollama endpoint", text: $settings.ollamaEndpoint)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!settings.aiEnabled)
                TextField("Local model", text: $settings.ollamaLocalModel)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!settings.aiEnabled || settings.aiMode == .cloudOnly)
                TextField("Cloud model", text: $settings.ollamaCloudModel)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!settings.aiEnabled || settings.aiMode == .localOnly)

                Text("Cloud mode uses the local Ollama app after `ollama signin`; prompts stay local when the local model succeeds.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Button(model.isAITestRunning ? "Testing..." : "Test AI connection") {
                        model.testAIProvider()
                    }
                    .disabled(!settings.aiEnabled || model.isAITestRunning)

                    Text(model.aiStatus)
                        .font(.caption)
                        .foregroundStyle(model.aiBackend.isEmpty ? Color.secondary : Color.green)
                        .lineLimit(2)
                }
            }

            Section("Local assistant memory") {
                LabeledContent("Working context", value: model.assistantMemorySummary)
                Text("VoicePilot locally remembers the active workflow, app, subject, last successful action, and a bounded list of recent outcomes. Typed text and email contents are not persisted.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Text("Stored locally in Application Support")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear Memory", role: .destructive) {
                        model.clearAssistantMemory()
                    }
                }
            }
        }
        .padding(20)
    }
}

struct CommandHistoryView: View {
    @ObservedObject var history: CommandHistoryStore
    @EnvironmentObject private var model: VoicePilotAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Command History")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Clear") {
                    model.clearCommandHistory()
                }
                .disabled(history.entries.isEmpty)
            }

            if history.entries.isEmpty {
                ContentUnavailableView("No commands yet", systemImage: "waveform", description: Text("Recognized commands and action results will appear here."))
            } else {
                List {
                    ForEach(0..<history.entries.count, id: \.self) { index in
                        CommandHistoryRow(entry: history.entries[index])
                    }
                }
            }
        }
        .padding(20)
    }
}

struct CommandHistoryRow: View {
    let entry: CommandHistoryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(entry.rawText)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(entry.timestamp, style: .time)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Text("\(entry.intent) -> \(entry.result)")
                .font(.system(size: 12))
                .foregroundStyle(entry.success ? Color.secondary : Color.red)
        }
        .padding(.vertical, 4)
    }
}
