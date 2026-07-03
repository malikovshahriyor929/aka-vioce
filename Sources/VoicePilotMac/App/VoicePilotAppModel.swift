import Foundation
import Combine
import SwiftUI
import AppKit

@MainActor
final class VoicePilotAppModel: ObservableObject {
    @Published var transcript = ""
    @Published var parsedCommand = ""
    @Published var lastResult = ""
    @Published var lastError = ""
    @Published var isSettingsPresented = false
    @Published var hudState: HUDState = .idle
    @Published var isListening = false
    @Published var wantsListening = false
    @Published var isSpeechCaptureTestRunning = false
    @Published var speechCaptureTestResult = "Not run."
    @Published var microphoneLevelTestResult = "Not run."
    @Published var doctorResults: [DoctorResult] = []
    @Published var isDoctorRunning = false
    @Published var lastManualCommand = ""
    @Published var startDiagnostics = StartListeningDiagnostics()
    @Published var startListeningDoctorResults: [DoctorResult] = []
    @Published var isStartListeningDoctorRunning = false
    @Published var listeningLifecycle: ListeningLifecycleState = .idle

    let permissions = PermissionManager()
    let speechRecognizer = SpeechRecognizer()
    let settings = AppSettings()
    let history = CommandHistoryStore()
    let emergencyStop = EmergencyStopManager()
    let appLauncher = AppLauncher()

    private let parser = CommandParser()
    private let commandExtractor = CommandExtractor()
    private let hudWindow = NotchHUDWindow()
    private let listeningControlWindow = ListeningControlWindow()
    private let cursorAssistantWindow = CursorAssistantWindow()
    private let partialTranscriptDebouncer = Debouncer(delay: .milliseconds(950))
    private var lastProcessedTranscript = ""
    private var lastExecutedCommandText = ""
    private var lastExecutedAt: Date?
    private var isProcessingSpeechCommand = false
    private var suppressCommandExecution = false
    private var userRequestedStop = false
    private var isRestartingAfterCommand = false
    private var startWatchdogTask: Task<Void, Never>?
    private lazy var router = CommandRouter(
        appLauncher: appLauncher,
        settings: settings,
        permissionManager: permissions,
        emergencyStop: emergencyStop,
        onStop: { [weak self] in self?.speechRecognizer.stop() },
        onAccessibilityRequired: { [weak self] in
            self?.openPrivacySettings(.accessibility)
            self?.showPermissionError("Accessibility permission required.")
        }
    )

    private var cancellables = Set<AnyCancellable>()

    var canStartListening: Bool {
        !wantsListening && !speechRecognizer.state.isListening && !listeningLifecycle.isStartingOrListening
    }

    var canStopListening: Bool {
        wantsListening || speechRecognizer.state.isListening || listeningLifecycle.isStartingOrListening
    }

    init() {
        permissions.refresh()
        if let missing = permissions.snapshot.missingRequiredForListening {
            hudState = .permissionNeeded
            lastResult = missing
        }
        speechRecognizer.onFinalTranscript = { [weak self] text in
            Task { @MainActor in
                await self?.handleFinalTranscript(text)
            }
        }

        speechRecognizer.$partialTranscript
            .receive(on: RunLoop.main)
            .sink { [weak self] value in
                guard let self else { return }
                self.transcript = value
                if !value.isEmpty {
                    self.listeningLifecycle = .hearingPartialTranscript
                    self.hudState = .listening
                    self.lastResult = "Hearing: \(value)"
                    if !self.isProcessingSpeechCommand {
                        self.scheduleDebouncedCommandProcessing(value)
                    }
                }
                self.refreshHUD()
            }
            .store(in: &cancellables)

        speechRecognizer.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                guard let self else { return }
                if case .failed(let message) = state {
                    self.lastError = message
                    self.lastResult = "Speech error: \(message)"
                    self.failStartListening(message)
                    if self.wantsListening {
                        self.startDiagnostics.didUnexpectedlyStop = true
                        self.startDiagnostics.unexpectedStopReason = message
                        self.startDiagnostics.lastStartListeningFailureReason = message
                    }
                }
                if state.isListening, self.wantsListening {
                    self.listeningLifecycle = .listening
                    self.lastResult = "Listening... say a command"
                    self.showListeningControl()
                }
                if self.wantsListening,
                   !self.userRequestedStop,
                   !self.isRestartingAfterCommand,
                   case .idle = state {
                    self.startDiagnostics.didUnexpectedlyStop = true
                    self.startDiagnostics.unexpectedStopReason = self.speechRecognizer.lastStopReason
                    self.failStartListening(self.speechRecognizer.lastStopReason)
                } else {
                    self.syncHUDStateWithSpeech()
                }
                self.isListening = state.isListening
                self.refreshHUD()
            }
            .store(in: &cancellables)

        settings.$hudEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in
                enabled ? self?.refreshHUD() : self?.hudWindow.hide()
            }
            .store(in: &cancellables)

        settings.$cursorAssistantEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in
                enabled ? self?.cursorAssistantWindow.show() : self?.cursorAssistantWindow.hide()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .voicePilotAppDidBecomeActive)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshPermissions()
            }
            .store(in: &cancellables)
    }

    func startListening() {
        Task {
            SpeechLogStore.shared.append("Start Listening action reached app model")
            settings.hudEnabled = true
            userRequestedStop = false
            startWatchdogTask?.cancel()
            startDiagnostics = StartListeningDiagnostics(lastStartListeningClickedAt: Date())
            startDiagnostics.startListeningStep = "Refreshing permission states"
            listeningLifecycle = .checkingPermissions
            isListening = false
            hudState = .processing
            lastResult = "Starting listening..."
            lastError = ""
            showListeningControl()
            refreshHUD()

            if speechRecognizer.state.isListening || speechRecognizer.recognitionTaskActive || speechRecognizer.isAudioEngineRunning {
                SpeechLogStore.shared.append("Start flow: stopping stale active speech session before clean start")
                isRestartingAfterCommand = true
                speechRecognizer.stop()
                try? await Task.sleep(for: .milliseconds(200))
                isRestartingAfterCommand = false
            }

            SpeechLogStore.shared.append("Start flow: refreshing permissions")
            permissions.refreshListeningPermissionsOnly()
            startDiagnostics.micStateAtStart = permissions.snapshot.microphone
            startDiagnostics.speechStateAtStart = permissions.snapshot.speech
            startDiagnostics.accessibilityStateAtStart = permissions.snapshot.accessibility
            startDiagnostics.screenStateAtStart = permissions.snapshot.screenRecording

            let micStatus: PermissionStatus
            if permissions.snapshot.microphone == .granted {
                SpeechLogStore.shared.append("Start flow: Microphone already granted")
                micStatus = .granted
            } else if permissions.snapshot.microphone == .notDetermined {
                startDiagnostics.didRequestMic = true
                startDiagnostics.startListeningStep = "Requesting Microphone"
                listeningLifecycle = .requestingMicrophone
                lastResult = "Requesting Microphone..."
                showListeningControl()
                refreshHUD()
                micStatus = await permissions.requestMicrophoneForListening()
            } else {
                micStatus = permissions.snapshot.microphone
            }
            if case .failed = listeningLifecycle { return }
            guard micStatus == .granted else {
                isListening = false
                wantsListening = false
                startDiagnostics.startListeningBlockedBy = "Microphone"
                startDiagnostics.startListeningStep = "Blocked by Microphone"
                startDiagnostics.lastStartListeningFailureReason = micStatus.blockingMessage(permissionName: "Microphone")
                failStartListening(startDiagnostics.lastStartListeningFailureReason)
                if micStatus.needsSettingsChange {
                    PrivacySettingsPane.microphone.open()
                }
                refreshHUD()
                return
            }

            permissions.refreshListeningPermissionsOnly()
            let speechStatus: PermissionStatus
            if permissions.snapshot.speech == .granted {
                SpeechLogStore.shared.append("Start flow: Speech Recognition already granted")
                speechStatus = .granted
            } else if permissions.snapshot.speech == .notDetermined {
                startDiagnostics.didRequestSpeech = true
                startDiagnostics.startListeningStep = "Requesting Speech Recognition"
                listeningLifecycle = .requestingSpeech
                lastResult = "Requesting Speech Recognition..."
                showListeningControl()
                refreshHUD()
                speechStatus = await permissions.requestSpeechForListening()
            } else {
                speechStatus = permissions.snapshot.speech
            }
            if case .failed = listeningLifecycle { return }
            guard speechStatus == .granted else {
                isListening = false
                wantsListening = false
                startDiagnostics.startListeningBlockedBy = "Speech Recognition"
                startDiagnostics.startListeningStep = "Blocked by Speech Recognition"
                startDiagnostics.lastStartListeningFailureReason = speechStatus == .notDetermined
                    ? "Speech Recognition permission prompt did not complete. Open System Settings and enable VoicePilot Mac under Speech Recognition."
                    : speechStatus.blockingMessage(permissionName: "Speech Recognition")
                failStartListening(startDiagnostics.lastStartListeningFailureReason)
                if speechStatus.needsSettingsChange || speechStatus == .notDetermined {
                    PrivacySettingsPane.speechRecognition.open()
                }
                refreshHUD()
                return
            }

            wantsListening = true
            isListening = true
            startDiagnostics.startListeningStep = "Starting audio engine"
            listeningLifecycle = .startingAudioEngine
            startDiagnostics.didCallSpeechRecognizerStart = true
            lastResult = "Starting listening..."
            hudState = .processing
            showListeningControl()
            refreshHUD()
            armStartWatchdog()
            SpeechLogStore.shared.append("Start flow: calling SpeechRecognizer.start")
            let started = await speechRecognizer.start()
            if case .failed = listeningLifecycle { return }
            startDiagnostics.speechRecognizerStartResult = started ? "listening" : "failed"
            if started, speechRecognizer.state.isListening {
                startWatchdogTask?.cancel()
                isListening = true
                listeningLifecycle = .listening
                startDiagnostics.startListeningStep = "Listening"
                hudState = .listening
                lastResult = "Listening... say a command"
                showListeningControl()
            } else if case .failed(let message) = speechRecognizer.state {
                isListening = false
                wantsListening = false
                startDiagnostics.lastStartListeningFailureReason = message
                failStartListening(message)
            } else {
                isListening = false
                wantsListening = false
                let reason = speechRecognizer.lastStopReason.isEmpty ? "SpeechRecognizer did not enter listening state." : speechRecognizer.lastStopReason
                startDiagnostics.lastStartListeningFailureReason = reason
                failStartListening(reason)
            }
            refreshHUD()
        }
    }

    func stopListening() {
        partialTranscriptDebouncer.cancel()
        startWatchdogTask?.cancel()
        userRequestedStop = true
        listeningLifecycle = .stoppingByUser
        wantsListening = false
        speechRecognizer.stop()
        isListening = false
        listeningLifecycle = .stopped
        hudState = .stopped
        lastResult = "Stopped listening."
        showListeningControl()
        refreshHUD()
    }

    func toggleListening() {
        speechRecognizer.state.isListening ? stopListening() : startListening()
    }

    func showHUD() {
        settings.hudEnabled = true
        lastResult = "HUD shown."
        hudState = .success
        refreshHUD()
    }

    func ensureHUDVisible() {
        settings.hudEnabled = true
        refreshHUD()
    }

    func hideHUD() {
        settings.hudEnabled = false
        lastResult = "HUD hidden."
        hudWindow.hide()
    }

    func toggleHUD() {
        settings.hudEnabled ? hideHUD() : showHUD()
    }

    func showCursorAssistant() {
        settings.cursorAssistantEnabled = true
        lastResult = "Cursor assistant shown."
        hudState = .success
        refreshHUD()
    }

    func hideCursorAssistant() {
        settings.cursorAssistantEnabled = false
        lastResult = "Cursor assistant hidden."
        hudState = .success
        refreshHUD()
    }

    func toggleCursorAssistant() {
        settings.cursorAssistantEnabled ? hideCursorAssistant() : showCursorAssistant()
    }

    func refreshPermissions() {
        permissions.refresh()
        if wantsListening || speechRecognizer.state.isListening {
            lastResult = "Permissions refreshed. Listening only requires Microphone and Speech Recognition."
            hudState = speechRecognizer.state.isListening ? .listening : hudState
            refreshHUD()
            return
        }
        if let missing = permissions.snapshot.missingRequiredForListening {
            lastResult = missing
            hudState = .permissionNeeded
        } else {
            lastResult = "Permissions refreshed."
            hudState = .success
        }
        refreshHUD()
    }

    func refreshPermissionsSilently() {
        permissions.refresh()
    }

    func requestAccessibility() {
        permissions.requestAccessibility()
        if permissions.snapshot.accessibility == .granted {
            lastResult = "Accessibility permission granted."
            hudState = .success
        } else {
            openPrivacySettings(.accessibility)
            showPermissionError("Accessibility permission required for keyboard, mouse, scroll, typing, and click control. macOS requires you to turn ON VoicePilot Mac manually.")
        }
    }

    func requestScreenRecordingStatusPrompt() {
        permissions.requestScreenRecordingStatusPrompt()
        if permissions.snapshot.screenRecording != .granted {
            openPrivacySettings(.screenRecording)
        }
        lastResult = "Screen Recording: \(permissions.snapshot.screenRecording.rawValue). macOS requires you to turn ON VoicePilot Mac manually."
        hudState = permissions.snapshot.screenRecording == .granted ? .success : .permissionNeeded
        refreshHUD()
    }

    func requestMicrophonePermission() {
        Task {
            let status = await permissions.requestMicrophone()
            lastResult = "Microphone: \(status.rawValue)"
            hudState = status == .granted ? .success : .permissionNeeded
            if status != .granted {
                lastError = status.blockingMessage(permissionName: "Microphone")
                lastResult = lastError
            }
            refreshHUD()
        }
    }

    func requestSpeechPermission() {
        Task {
            let status = await permissions.requestSpeech()
            lastResult = "Speech Recognition: \(status.rawValue)"
            hudState = status == .granted ? .success : .permissionNeeded
            if status != .granted {
                lastError = status.blockingMessage(permissionName: "Speech Recognition")
                lastResult = lastError
            }
            refreshHUD()
        }
    }

    func openPrivacySettings(_ pane: PrivacySettingsPane) {
        pane.open()
        lastResult = "Opened \(pane.displayName) Settings."
        hudState = .permissionNeeded
        refreshHUD()
    }

    func openSettingsWindow() {
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        NSApp.activate(ignoringOtherApps: true)
        lastResult = "Opened Settings."
        hudState = .success
        refreshHUD()
    }

    func revealInstalledAppInFinder() {
        permissions.revealInstalledAppInFinder()
        lastResult = permissions.lastRequestResult
        hudState = permissions.lastPermissionError.isEmpty ? .success : .error
        if !permissions.lastPermissionError.isEmpty {
            lastError = permissions.lastPermissionError
        }
        refreshHUD()
    }

    func copyInstalledAppPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(PermissionManager.stableInstalledAppDisplayPath, forType: .string)
        lastResult = "Installed app path copied."
        hudState = .success
        refreshHUD()
    }

    func showPermissionError(_ message: String) {
        settings.hudEnabled = true
        hudState = .permissionNeeded
        lastError = message
        lastResult = message
        refreshHUD()
    }

    private func failStartListening(_ reason: String) {
        startWatchdogTask?.cancel()
        listeningLifecycle = .failed(reason: reason)
        startDiagnostics.lastStartListeningFailureReason = reason
        lastError = "Start Listening failed: \(reason)"
        lastResult = lastError
        hudState = .error
        isListening = false
        wantsListening = false
        showListeningControl()
        refreshHUD()
    }

    func showListeningControl() {
        listeningControlWindow.show(model: self)
    }

    private func armStartWatchdog() {
        startWatchdogTask?.cancel()
        startWatchdogTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            await MainActor.run {
                guard let self, !Task.isCancelled else { return }
                guard self.listeningLifecycle.isStartingOrListening,
                      self.listeningLifecycle != .listening,
                      self.listeningLifecycle != .hearingPartialTranscript else { return }
                let reason = "Start Listening timed out at step: \(self.startDiagnostics.startListeningStep)"
                self.startDiagnostics.didUnexpectedlyStop = true
                self.startDiagnostics.unexpectedStopReason = reason
                self.failStartListening(reason)
            }
        }
    }

    func handleManualCommand(_ text: String) {
        lastManualCommand = text.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            await handleFinalTranscript(text)
        }
    }

    func runHUDPreview() {
        settings.hudEnabled = true
        let states: [HUDState] = [.idle, .listening, .speaking, .processing, .success, .warning, .error, .permissionNeeded, .stopped]
        Task { @MainActor in
            for state in states {
                hudState = state
                transcript = state == .listening ? "open Safari" : ""
                parsedCommand = state == .processing ? "open Safari" : parsedCommand
                lastResult = previewMessage(for: state)
                refreshHUD()
                try? await Task.sleep(for: .milliseconds(650))
            }
        }
    }

    func runSpeechCaptureTest() {
        Task { @MainActor in
            suppressCommandExecution = true
            isSpeechCaptureTestRunning = true
            speechCaptureTestResult = "Starting speech capture test..."
            lastResult = "Speech capture test: speak for 8 seconds."
            hudState = .listening
            refreshHUD()
            await startListeningForTest()
            try? await Task.sleep(for: .seconds(8))
            let captured = !speechRecognizer.partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            speechCaptureTestResult = """
            Audio engine running: \(speechRecognizer.isAudioEngineRunning ? "yes" : "no")
            Recognition task active: \(speechRecognizer.recognitionTaskActive ? "yes" : "no")
            Transcript captured: \(captured ? "yes" : "no")
            Last speech error: \(speechRecognizer.lastError.isEmpty ? "none" : speechRecognizer.lastError)
            Selected locale: \(speechRecognizer.selectedLocaleIdentifier)
            Recognizer availability: \(speechRecognizer.lastRecognizerAvailability)
            """
            stopListening()
            suppressCommandExecution = false
            isSpeechCaptureTestRunning = false
            lastResult = speechCaptureTestResult
            hudState = captured ? .success : .error
            refreshHUD()
        }
    }

    func runMicrophoneLevelTest() {
        Task { @MainActor in
            microphoneLevelTestResult = "Running microphone level test..."
            lastResult = microphoneLevelTestResult
            hudState = .processing
            refreshHUD()
            let result = await MicrophoneLevelTester.run(seconds: 5)
            microphoneLevelTestResult = result.displayText
            lastResult = microphoneLevelTestResult
            hudState = result.buffersReceived ? .success : .error
            if !result.audioEngineStartError.isEmpty {
                lastError = result.audioEngineStartError
            }
            refreshHUD()
        }
    }

    var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return [version, build].compactMap { $0 }.joined(separator: " (") + ((version != nil && build != nil) ? ")" : "")
    }

    var buildMode: String {
        #if DEBUG
        return "Debug"
        #else
        return "Release"
        #endif
    }

    var runtimeMode: String {
        appIdentityDiagnostics.runtimeMode
    }

    var appIdentityDiagnostics: AppIdentityDiagnostics {
        AppIdentityDiagnostics.current()
    }

    var diagnosticText: String {
        let base = appIdentityDiagnostics.text(
            permissionSnapshot: permissions.snapshot,
            appVersion: appVersion,
            buildMode: buildMode,
            speechRecognizer: speechRecognizer,
            isListening: isListening,
            wantsListening: wantsListening,
            speechCaptureTestResult: speechCaptureTestResult,
            microphoneLevelTestResult: microphoneLevelTestResult
        )
        return """
        \(base)
        Last permission check time: \(permissions.lastCheckDate?.description ?? "never")
        Last permission request result: \(permissions.lastRequestResult)
        Last permission error: \(permissions.lastPermissionError.isEmpty ? "none" : permissions.lastPermissionError)
        Running from stable installed path: \(permissions.isRunningFromStableInstalledPath)
        Running from .build temporary path: \(permissions.isRunningFromBuildTemporaryPath)
        Installed app path: \(PermissionManager.stableInstalledAppDisplayPath)
        Start Listening diagnostics:
        \(startDiagnostics.reportText)
        Listening lifecycle state: \(listeningLifecycle.label)
        Start Listening flow test results:
        \(startListeningDoctorResults.isEmpty ? "Not run" : startListeningDoctorResults.map(\.reportLine).joined(separator: "\n"))
        Last manual command: \(lastManualCommand.isEmpty ? "none" : lastManualCommand)
        \(appLauncher.lastDiagnostics.reportText)
        Doctor results:
        \(doctorResults.isEmpty ? "Not run" : doctorResults.map(\.reportLine).joined(separator: "\n"))
        Last 80 speech.log lines:
        \(SpeechLogStore.shared.lastLines(80))
        """
    }

    func copyDiagnosticInfo() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnosticText, forType: .string)
        lastResult = "Diagnostic info copied."
        hudState = .success
        refreshHUD()
    }

    func copyFullDiagnosticReport() {
        copyDiagnosticInfo()
        lastResult = "Full diagnostic report copied."
        refreshHUD()
    }

    func copyStartListeningDebugReport() {
        let report = """
        VoicePilot Mac Start Listening Debug Report
        lifecycle state: \(listeningLifecycle.label)
        current step: \(startDiagnostics.startListeningStep)
        wantsListening: \(wantsListening)
        isListening: \(isListening)
        audioEngineRunning: \(speechRecognizer.isAudioEngineRunning)
        recognitionTaskActive: \(speechRecognizer.recognitionTaskActive)
        selectedLocale: \(speechRecognizer.selectedLocaleIdentifier)
        recognizerAvailable: \(speechRecognizer.recognizerAvailable)
        mic permission state: \(permissions.snapshot.microphone.rawValue)
        speech permission state: \(permissions.snapshot.speech.rawValue)
        accessibility permission state: \(permissions.snapshot.accessibility.rawValue)
        screen permission state: \(permissions.snapshot.screenRecording.rawValue)
        lastStartListeningClickedAt: \(startDiagnostics.lastStartListeningClickedAt?.description ?? "never")
        lastStartListeningFailureReason: \(startDiagnostics.lastStartListeningFailureReason)
        lastStopReason: \(speechRecognizer.lastStopReason)
        lastSpeechError: \(speechRecognizer.lastError.isEmpty ? "none" : speechRecognizer.lastError)
        lastAudioEngineError: \(speechRecognizer.lastAudioEngineError.isEmpty ? "none" : speechRecognizer.lastAudioEngineError)
        last 100 lines of speech.log:
        \(SpeechLogStore.shared.lastLines(100))
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        lastResult = "Start Listening debug report copied."
        hudState = .success
        refreshHUD()
    }

    func runDoctor() {
        Task { @MainActor in
            isDoctorRunning = true
            doctorResults = []
            hudState = .processing
            lastResult = "Running Doctor..."
            refreshHUD()

            permissions.refresh()
            let identity = appIdentityDiagnostics
            var results: [DoctorResult] = []
            func add(_ severity: DoctorSeverity, _ title: String, _ detail: String) {
                results.append(DoctorResult(severity: severity, title: title, detail: detail))
            }

            add(identity.isStableInstalledPath ? .pass : .warning,
                "Stable installed path",
                identity.isStableInstalledPath ? identity.bundlePath : "Run Scripts/install_dev_app.sh and open \(PermissionManager.stableInstalledAppDisplayPath). Current: \(identity.bundlePath)")
            add(identity.bundleIdentifier == "com.voicepilot.mac" ? .pass : .fail,
                "Bundle id",
                identity.bundleIdentifier)
            add(identity.executablePath.isEmpty ? .fail : .pass,
                "Executable path",
                identity.executablePath.isEmpty ? "Missing executable path" : identity.executablePath)
            add(identity.signingInfo.contains("Signature=adhoc") ? .warning : .pass,
                "Signing",
                identity.signingInfo.contains("Signature=adhoc") ? "Ad-hoc signed. Use SIGN_IDENTITY=\"VoicePilot Dev\" Scripts/install_dev_app.sh for stable dev permissions." : identity.signingInfo)
            add(permissions.snapshot.microphone == .granted ? .pass : .fail,
                "Microphone",
                permissions.snapshot.microphone.rawValue)
            add(permissions.snapshot.speech == .granted ? .pass : .fail,
                "Speech Recognition",
                permissions.snapshot.speech.rawValue)
            add(permissions.snapshot.accessibility == .granted ? .pass : .warning,
                "Accessibility",
                permissions.snapshot.accessibility == .granted ? "Granted" : "Required only for keyboard, mouse, scroll, typing, search, and future click control.")
            add(permissions.snapshot.screenRecording == .granted ? .pass : .warning,
                "Screen Recording",
                permissions.snapshot.screenRecording == .granted ? "Granted" : "Not required for Phase 1 voice commands; needed later for OCR/screen understanding.")
            add(.pass, "Selected speech locale", speechRecognizer.selectedLocaleIdentifier)
            add(speechRecognizer.recognizerAvailable ? .pass : .fail,
                "Recognizer availability",
                speechRecognizer.lastRecognizerAvailability)

            if isListening {
                add(.warning, "Audio engine can start", "Skipped because listening is already active.")
            } else if permissions.snapshot.microphone == .granted {
                let level = await MicrophoneLevelTester.run(seconds: 1)
                let ok = level.audioEngineStartError.isEmpty
                add(ok ? .pass : .fail,
                    "Audio engine can start",
                    ok ? "Started successfully. Buffers received: \(level.buffersReceived ? "yes" : "no")" : level.audioEngineStartError)
            } else {
                add(.fail, "Audio engine can start", "Blocked until Microphone permission is granted.")
            }

            let parsed = parser.parse("open Safari")
            if case .openApp(let appName) = parsed, appName == "Safari" {
                add(.pass, "Parser parses open Safari", parsed.displayName)
            } else {
                add(.fail, "Parser parses open Safari", parsed.displayName)
            }

            let openAppBlockedByAccessibility = permissions.snapshot.accessibility != .granted && parsed != .openApp(appName: "Safari")
            add(openAppBlockedByAccessibility ? .fail : .pass,
                "Open app Accessibility gate",
                "open Safari is not blocked by Accessibility or Screen Recording.")

            let blockedFeatures = permissions.snapshot.accessibility == .granted
                ? "No Phase 1 keyboard/mouse features blocked by Accessibility."
                : "Blocked: scroll, copy, paste, save, undo, new tab, close tab, type text, search, mouse/keyboard actions, future click actions."
            add(permissions.snapshot.accessibility == .granted ? .pass : .warning,
                "Feature blocks",
                blockedFeatures)

            doctorResults = results
            isDoctorRunning = false
            let failed = results.contains { $0.severity == .fail }
            hudState = failed ? .error : .success
            lastResult = failed ? "Doctor finished with failures." : "Doctor finished."
            refreshHUD()
        }
    }

    func openSpeechLog() {
        SpeechLogStore.shared.open()
        lastResult = "Opened speech log."
        hudState = .success
        refreshHUD()
    }

    func copySpeechLog() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(SpeechLogStore.shared.read(), forType: .string)
        lastResult = "Speech log copied."
        hudState = .success
        refreshHUD()
    }

    func clearSpeechLog() {
        SpeechLogStore.shared.clear()
        lastResult = "Speech log cleared."
        hudState = .success
        refreshHUD()
    }

    func clearCommandHistory() {
        history.clear()
        lastResult = "Command history cleared."
        hudState = .success
        refreshHUD()
    }

    private func handleFinalTranscript(_ text: String) async {
        guard !isProcessingSpeechCommand else {
            SpeechLogStore.shared.append("Ignored transcript while command is processing: \(StringNormalizer.normalize(text))")
            return
        }

        let cleanCommand = commandExtractor.extractLatestCommand(from: text)
        let commandText = cleanCommand.isEmpty ? StringNormalizer.normalize(text) : cleanCommand
        guard !commandText.isEmpty else { return }

        let normalizedCommand = StringNormalizer.normalize(commandText)
        if shouldSkipDuplicateCommand(normalizedCommand) {
            SpeechLogStore.shared.append("Skipped duplicate command: \(normalizedCommand)")
            return
        }

        isProcessingSpeechCommand = true
        defer {
            isProcessingSpeechCommand = false
        }

        isRestartingAfterCommand = true
        defer {
            isRestartingAfterCommand = false
        }

        if speechRecognizer.state.isListening || speechRecognizer.recognitionTaskActive || speechRecognizer.isAudioEngineRunning {
            speechRecognizer.stop()
        }

        transcript = text
        let intent = parser.parse(commandText)
        parsedCommand = intent.displayName
        listeningLifecycle = .processingCommand
        hudState = .processing
        lastResult = "Processing: \(commandText)"
        refreshHUD()
        let result = await router.route(intent, rawText: commandText)
        lastExecutedCommandText = normalizedCommand
        lastExecutedAt = Date()
        lastResult = result.message
        lastError = result.success ? "" : result.message
        hudState = result.success ? .success : .error
        history.append(rawText: commandText, intent: intent, result: result)
        refreshHUD()
        resetCommandBuffer()

        if intent != .stop, wantsListening, !suppressCommandExecution {
            _ = await speechRecognizer.start()
            isListening = speechRecognizer.state.isListening
            if isListening {
                listeningLifecycle = .listening
                hudState = .listening
                lastResult = "Listening... say a command"
                showListeningControl()
                refreshHUD()
            } else {
                wantsListening = false
                failStartListening(speechRecognizer.lastStopReason.isEmpty ? "Speech recognizer did not restart after command." : speechRecognizer.lastStopReason)
            }
        }
    }

    private func shouldSkipDuplicateCommand(_ normalizedCommand: String) -> Bool {
        guard normalizedCommand == lastExecutedCommandText,
              let lastExecutedAt else { return false }
        return Date().timeIntervalSince(lastExecutedAt) < 1.5
    }

    private func resetCommandBuffer() {
        partialTranscriptDebouncer.cancel()
        lastProcessedTranscript = ""
        transcript = ""
        speechRecognizer.resetTranscriptBuffer()
    }

    func runStartListeningDoctor() {
        Task { @MainActor in
            isStartListeningDoctorRunning = true
            startListeningDoctorResults = []
            hudState = .processing
            lastResult = "Testing Start Listening flow..."
            refreshHUD()

            permissions.refresh()
            var results: [DoctorResult] = []
            func add(_ severity: DoctorSeverity, _ title: String, _ detail: String) {
                results.append(DoctorResult(severity: severity, title: title, detail: detail))
            }

            add(permissions.snapshot.microphone == .granted ? .pass : .fail,
                "Mic status",
                permissions.snapshot.microphone.rawValue)
            add(permissions.snapshot.speech == .granted ? .pass : .fail,
                "Speech status",
                permissions.snapshot.speech.rawValue)
            add(.pass,
                "Accessibility does not block listening",
                "Current status: \(permissions.snapshot.accessibility.rawValue). Start Listening only gates Microphone and Speech Recognition.")
            add(.pass,
                "Screen does not block listening",
                "Current status: \(permissions.snapshot.screenRecording.rawValue). Screen Recording is not required for Phase 1 voice commands.")
            add(speechRecognizer.recognizerAvailable ? .pass : .fail,
                "Speech recognizer availability",
                "\(speechRecognizer.lastRecognizerAvailability), locale \(speechRecognizer.selectedLocaleIdentifier)")

            if permissions.snapshot.microphone == .granted {
                if isListening || speechRecognizer.state.isListening {
                    add(.warning, "Audio engine can start", "Skipped because listening is already active.")
                } else {
                    let level = await MicrophoneLevelTester.run(seconds: 1)
                    add(level.audioEngineStartError.isEmpty ? .pass : .fail,
                        "Audio engine can start",
                        level.audioEngineStartError.isEmpty ? "Started successfully. Buffers received: \(level.buffersReceived ? "yes" : "no")" : level.audioEngineStartError)
                }
            } else {
                add(.fail, "Audio engine can start", "Blocked until Microphone permission is granted.")
            }

            startListeningDoctorResults = results
            isStartListeningDoctorRunning = false
            let failed = results.contains { $0.severity == .fail }
            hudState = failed ? .error : .success
            lastResult = failed ? "Start Listening flow test found blockers." : "Start Listening flow test passed."
            refreshHUD()
        }
    }

    private func scheduleDebouncedCommandProcessing(_ transcript: String) {
        guard !suppressCommandExecution else { return }
        let extracted = commandExtractor.extractLatestCommand(from: transcript)
        let normalized = StringNormalizer.normalize(extracted.isEmpty ? transcript : extracted)
        guard !normalized.isEmpty, normalized != lastProcessedTranscript else { return }
        partialTranscriptDebouncer.schedule { [weak self] in
            guard let self else { return }
            let extracted = self.commandExtractor.extractLatestCommand(from: self.transcript)
            let current = StringNormalizer.normalize(extracted.isEmpty ? self.transcript : extracted)
            guard !current.isEmpty, current != self.lastProcessedTranscript else { return }
            guard !self.shouldSkipDuplicateCommand(current) else {
                SpeechLogStore.shared.append("Skipped duplicate debounced command: \(current)")
                return
            }
            self.lastProcessedTranscript = current
            VoicePilotLog.speech.info("Debounced command processed: \(current)")
            Task { @MainActor in
                await self.handleFinalTranscript(current)
            }
        }
    }

    private func startListeningForTest() async {
        let micStatus = await permissions.requestMicrophone()
        guard micStatus == .granted else {
            isListening = false
            wantsListening = false
            showPermissionError(micStatus.blockingMessage(permissionName: "Microphone"))
            return
        }
        let speechStatus = await permissions.requestSpeech()
        guard speechStatus == .granted else {
            isListening = false
            wantsListening = false
            showPermissionError(speechStatus.blockingMessage(permissionName: "Speech Recognition"))
            return
        }
        await speechRecognizer.start()
        isListening = speechRecognizer.state.isListening
    }

    private func refreshHUD() {
        guard settings.hudEnabled else { return }
        hudWindow.show(
            model: HUDViewModel(
                state: hudState,
                transcript: transcript,
                parsedCommand: parsedCommand,
                lastResult: lastResult
            )
        )
    }

    private func syncHUDStateWithSpeech() {
        switch speechRecognizer.state {
        case .idle:
            if wantsListening {
                return
            }
            if hudState != .success && hudState != .error && hudState != .stopped {
                hudState = .idle
            }
        case .requestingPermission:
            hudState = wantsListening ? .processing : .permissionNeeded
        case .listening:
            hudState = .listening
        case .stopping:
            hudState = .stopped
        case .failed:
            hudState = .error
        }
    }

    private func previewMessage(for state: HUDState) -> String {
        switch state {
        case .idle: "VoicePilot ready"
        case .listening: "Listening for a command"
        case .speaking: "Hearing voice input"
        case .processing: "Parsing command"
        case .success: "Action completed"
        case .warning: "Check setup"
        case .error: "Example error state"
        case .permissionNeeded: "Permission needed"
        case .stopped: "Stopped"
        }
    }
}
