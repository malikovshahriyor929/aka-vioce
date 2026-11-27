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
    @Published var isWakeWordListening = false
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
    @Published var aiStatus = "AI has not been tested."
    @Published var aiBackend = ""
    @Published var isAITestRunning = false
    @Published var localVoiceStatus = "Voice service has not been tested."
    @Published var isLocalVoiceTestRunning = false
    @Published var companionStatus = "Hold Control + Option, ask about anything on screen, then let go."
    @Published var isCompanionTestRunning = false
    @Published var lastCompanionSnapshotSummary = "Not run yet."

    let permissions = PermissionManager()
    let speechRecognizer = SpeechRecognizer()
    let settings = AppSettings()
    let history = CommandHistoryStore()
    let memory = AssistantMemoryStore()
    let emergencyStop = EmergencyStopManager()
    let appLauncher = AppLauncher()

    private let parser = CommandParser()
    private let commandExtractor = CommandExtractor()
    private let uiContextProvider = UIContextProvider()
    let listeningHotkey = GlobalListeningHotkey()
    private let hudWindow = NotchHUDWindow()
    private let listeningControlWindow = ListeningControlWindow()
    let cursorAssistantWindow = CursorAssistantWindow()
    let partialTranscriptDebouncer = Debouncer(delay: .milliseconds(950))
    private var lastProcessedTranscript = ""
    private var lastExecutedCommandText = ""
    private var lastExecutedAt: Date?
    var isProcessingSpeechCommand = false
    private var pendingSpeechCommand = ""
    private var activeProcessingTranscript = ""
    private var suppressCommandExecution = false
    var userRequestedStop = false
    private var isRestartingAfterCommand = false
    private var startWatchdogTask: Task<Void, Never>?
    var wakeWordTransitionTask: Task<Void, Never>?
    var wakeWordTriggerInProgress = false
    let utteranceRecorder = UtteranceRecorder()
    private let voicePlayer = LocalVoicePlayer()
    let voiceServiceLauncher = LocalVoiceServiceLauncher.shared
    var localVoiceService: LocalVoiceService {
        LocalVoiceService(baseURL: settings.localVoiceEndpoint)
    }
    /// The local Uzbek recognizer is only used in Uzbek + English mode.
    var usesLocalSpeechService: Bool {
        settings.companionLanguage == .uzbekAndEnglish && settings.speechEngine == .localService
    }
    lazy var router = CommandRouter(
        appLauncher: appLauncher,
        settings: settings,
        permissionManager: permissions,
        memory: memory,
        emergencyStop: emergencyStop,
        onStop: { [weak self] in self?.stopListening() },
        onAccessibilityRequired: { [weak self] in
            self?.openPrivacySettings(.accessibility)
            self?.showPermissionError("Accessibility permission required.")
        }
    )

    private var cancellables = Set<AnyCancellable>()

    // Companion (push-to-talk, screen-aware answers, pointing).
    let pushToTalkRecorder = PushToTalkRecorder()
    let modelHealth = ModelHealthMonitor()
    let replySpeaker = ReplySpeaker()
    let screenCollector = ScreenContextCollector()
    var isPushToTalkActive = false
    var companionTurnTask: Task<Void, Never>?
    var companionConversation: [CompanionTurn] = []
    var companionConversationUpdatedAt: Date?
    var pendingCompanionPlan: PendingCompanionPlan?
    /// The other recognizer's hearing of the last push-to-talk turn, so the
    /// AI can fix names the acted-on hearing got wrong.
    var companionAlternateHearing: (text: String, alternate: String)?
    /// Said once per launch when missing permissions leave the companion blind.
    var screenBlindNoticeGiven = false
    /// Steps that failed in the last few minutes, for "try again" / "fix it".
    var lastFailedSteps: (steps: [ActionPlanStep], at: Date)?
    /// Wake-word listening takes one request, then goes back to waiting,
    /// so music and videos are not turned into commands.
    var listeningStartedByWakeWord = false
    /// Escape stops a multi-step task ("drive") the companion is doing.
    var driveCancelled = false
    /// A multi-step job shown as a task card in the notch.
    var hudTask: HUDTask?
    var driveEscapeMonitor: Any?
    /// A step-by-step guide in progress: the next step is shown after each click.
    var walkthrough: CompanionWalkthrough?
    /// Longer answers (explanations, research) with their sources.
    let answerCard = AnswerCardWindow()
    let debugBridge = DebugBridge()
    /// The screen read while the user is still talking, so the answer does
    /// not wait for it after they let go.
    var prefetchedSnapshot: (task: Task<ScreenSnapshot, Never>, at: Date, cursor: CGPoint)?
    /// When the user let go of the talk keys, to log how fast the reply came.
    var turnReleasedAt: Date?
    var wakeWordListenTimeout: Task<Void, Never>?

    var canStartListening: Bool {
        !wantsListening && !listeningLifecycle.isStartingOrListening
    }

    var canStopListening: Bool {
        wantsListening || isListening || listeningLifecycle.isStartingOrListening
    }

    init() {
        permissions.refresh()
        let granted = permissions.snapshot
        SpeechLogStore.shared.append("Permissions at launch: microphone \(granted.microphone), speech \(granted.speech), accessibility \(granted.accessibility), screen recording \(granted.screenRecording)")
        listeningHotkey.start(
            onPress: { [weak self] in self?.beginPushToTalk() },
            onRelease: { [weak self] in self?.endPushToTalk() },
            onCancel: { [weak self] in self?.cancelPushToTalk() }
        )
        pushToTalkRecorder.onLevel = { [weak self] level in
            self?.cursorAssistantWindow.setAudioLevel(level)
            self?.hudWindow.setAudioLevel(level)
        }
        pushToTalkRecorder.onPartialTranscript = { [weak self] text in
            self?.pushToTalkHeard(text)
        }
        Task { [weak self] in
            // Teach on-device speech recognition the Uzbek names (and the
            // user's contacts when allowed) so they are heard right.
            guard let self else { return }
            if self.settings.learnContactNames { _ = await NameLexicon.shared.loadContacts() }
            await SpeechNamesModel.shared.build(names: NameLexicon.shared.names)
        }
        replySpeaker.onStart = { [weak self] in
            guard let self, let released = self.turnReleasedAt else { return }
            self.turnReleasedAt = nil
            SpeechLogStore.shared.append(String(format: "Reply heard %.1fs after the talk keys were released", Date().timeIntervalSince(released)))
        }
        PersonalAssistant.shared.onAnnounce = { [weak self] text in
            guard let self else { return }
            self.lastResult = text
            self.hudState = .success
            self.refreshHUD()
            self.speakReply(text)
        }
        if permissions.snapshot.microphone == .granted {
            pushToTalkRecorder.prewarm()
        }
        debugBridge.start { [weak self] text in self?.handleManualCommand(text) }
        if settings.companionEnabled {
            ScreenTextRecognizer.warmUp()
            Task { [weak self] in
                guard let self else { return }
                await self.modelHealth.repairSettings(self.settings)
                await self.modelHealth.check(settings: self.settings)
                self.modelHealth.preload(settings: self.settings)
            }
        }
        Publishers.CombineLatest3(settings.$englishVoiceID, settings.$russianVoiceID, settings.$voiceRate)
            .receive(on: RunLoop.main)
            .sink { [weak self] english, russian, rate in
                self?.replySpeaker.preferredVoices = ["en": english, "ru": russian]
                self?.replySpeaker.rateMultiplier = Float(rate)
                // Load the natural English voice before the first reply needs it.
                if self?.replySpeaker.naturalVoiceName() != nil {
                    NaturalVoiceService.shared.warmUp()
                }
            }
            .store(in: &cancellables)
        replySpeaker.onFinish = { [weak self] in
            guard let self, self.companionTurnTask == nil, !self.isPushToTalkActive else { return }
            self.scheduleWakeWordRestart(after: .milliseconds(500))
        }
        if let missing = permissions.snapshot.missingRequiredForListening {
            hudState = .permissionNeeded
            lastResult = missing
        }
        speechRecognizer.onFinalTranscript = { [weak self] text in
            Task { @MainActor in
                guard let self else { return }
                if self.isWakeWordListening {
                    self.handleWakeWordTranscript(text)
                } else if self.isEchoOfOwnReply(text) {
                    SpeechLogStore.shared.append("Ignored own reply heard by the mic: \(text)")
                } else if await self.recentSpeechSoundsLikeUser(source: "hands-free") {
                    await self.handleFinalTranscript(text)
                }
            }
        }

        utteranceRecorder.onUtterance = { [weak self] wav in
            Task { @MainActor in await self?.handleLocalUtterance(wav) }
        }

        // Warm the voice service at launch so the first command is not the
        // thing that waits for models to load.
        if usesLocalSpeechService, settings.autoStartVoiceService {
            Task { [weak self] in await self?.ensureVoiceServiceRunning() }
        }

        speechRecognizer.$partialTranscript
            .receive(on: RunLoop.main)
            .sink { [weak self] value in
                guard let self else { return }
                if !value.isEmpty {
                    if self.isWakeWordListening {
                        self.handleWakeWordTranscript(value)
                        self.transcript = ""
                        self.refreshHUD()
                        return
                    }
                    self.transcript = value
                    self.listeningLifecycle = .hearingPartialTranscript
                    self.hudState = .listening
                    self.lastResult = "Hearing: \(value)"
                    if self.isProcessingSpeechCommand {
                        self.pendingSpeechCommand = value
                    } else {
                        self.scheduleDebouncedCommandProcessing(value)
                    }
                } else if !self.isWakeWordListening {
                    self.transcript = ""
                }
                self.refreshHUD()
            }
            .store(in: &cancellables)

        speechRecognizer.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                guard let self else { return }
                guard state == self.speechRecognizer.state else {
                    SpeechLogStore.shared.append("Ignored stale published speech state: \(state.label); current: \(self.speechRecognizer.state.label)")
                    return
                }
                if case .failed(let message) = state {
                    let wasWakeWordListening = self.isWakeWordListening
                    if wasWakeWordListening {
                        self.isWakeWordListening = false
                        self.wakeWordTriggerInProgress = false
                    }
                    self.lastError = message
                    self.lastResult = "Speech error: \(message)"
                    if !wasWakeWordListening {
                        self.failStartListening(message)
                    }
                    if self.wantsListening {
                        self.startDiagnostics.didUnexpectedlyStop = true
                        self.startDiagnostics.unexpectedStopReason = message
                        self.startDiagnostics.lastStartListeningFailureReason = message
                    }
                    if wasWakeWordListening {
                        self.scheduleWakeWordRestart(after: .seconds(1))
                    }
                }
                if state.isListening, self.wantsListening {
                    self.listeningLifecycle = .listening
                    self.lastResult = "Listening... say a command"
                    self.showListeningControl()
                }
                if state.isListening, self.isWakeWordListening, !self.wantsListening {
                    self.listeningLifecycle = .idle
                    self.hudState = .idle
                    self.lastResult = "Say “OneDesk” to start listening."
                }
                if self.wantsListening,
                   !self.userRequestedStop,
                   !self.isRestartingAfterCommand,
                   (self.listeningLifecycle == .listening || self.listeningLifecycle == .hearingPartialTranscript),
                   case .idle = state {
                    let reason = self.speechRecognizer.lastStopReason.isEmpty
                        ? "Speech recognition stopped unexpectedly."
                        : self.speechRecognizer.lastStopReason
                    self.startDiagnostics.didUnexpectedlyStop = true
                    self.startDiagnostics.unexpectedStopReason = reason
                    self.failStartListening(reason)
                } else {
                    self.syncHUDStateWithSpeech()
                }
                self.isListening = state.isListening && self.wantsListening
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
                enabled ? self?.refreshHUD() : self?.cursorAssistantWindow.hide()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .voicePilotAppDidBecomeActive)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshPermissions()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .voicePilotAppWillTerminate)
            .sink { [weak self] _ in
                self?.shutdownManagedVoiceService()
            }
            .store(in: &cancellables)

        wakeWordTransitionTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            await self?.beginWakeWordListeningIfPossible()
        }

    }

    func startListening(fromWakeWord: Bool = false) {
        listeningStartedByWakeWord = fromWakeWord && settings.companionEnabled
        wakeWordListenTimeout?.cancel()
        if listeningStartedByWakeWord {
            AudioDucker.duck()
            wakeWordListenTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(9))
                // Only give up when nothing at all was heard; a request in
                // progress is finished by the pause detector instead.
                guard let self, !Task.isCancelled, self.listeningStartedByWakeWord, !self.isProcessingSpeechCommand,
                      self.transcript.isEmpty else { return }
                SpeechLogStore.shared.append("Wake word: nothing said, back to waiting")
                self.finishWakeWordRequest()
            }
        }
        Task {
            SpeechLogStore.shared.append("Start Listening action reached app model")
            wakeWordTransitionTask?.cancel()
            wakeWordTransitionTask = nil
            wakeWordTriggerInProgress = false
            isWakeWordListening = false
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
            if usesLocalSpeechService {
                startLocalSpeechListening()
                return
            }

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

    // MARK: - Local Uzbek speech service

    /// Listens through the local Uzbek STT service instead of Apple Speech.
    /// Recognition happens on this Mac; nothing is sent to Apple or the cloud.
    private func startLocalSpeechListening() {
        startWatchdogTask?.cancel()
        do {
            try utteranceRecorder.start()
        } catch {
            isListening = false
            wantsListening = false
            startDiagnostics.lastStartListeningFailureReason = error.localizedDescription
            failStartListening(error.localizedDescription)
            refreshHUD()
            return
        }
        isListening = true
        listeningLifecycle = .listening
        startDiagnostics.speechRecognizerStartResult = "listening (local service)"
        startDiagnostics.startListeningStep = "Listening"
        hudState = .listening
        lastResult = "Listening... say a command"
        showListeningControl()
        refreshHUD()
        SpeechLogStore.shared.append("Start flow: local Uzbek service listening")

        // Surface an unreachable backend immediately instead of after the
        // user has already spoken a command.
        Task { [weak self] in
            guard let self else { return }
            if await !self.ensureVoiceServiceRunning() {
                self.lastResult = self.localVoiceStatus
                self.hudState = .error
                self.refreshHUD()
            }
        }
    }

    private func handleLocalUtterance(_ wav: Data) async {
        // Utterances recorded while VoicePilot is talking are its own voice.
        guard wantsListening, !isProcessingSpeechCommand, !replySpeaker.isSpeaking else { return }
        listeningLifecycle = .processingCommand
        hudState = .processing
        lastResult = "Recognising speech..."
        refreshHUD()
        do {
            let text = try await localVoiceService.transcribe(wav: wav)
            SpeechLogStore.shared.append("Local service transcript: \(text)")
            let seconds = Double(max(0, wav.count - 44)) / 32_000
            let someoneElse = !isEchoOfOwnReply(text) ? !(await soundsLikeUser(wav, duration: seconds, source: "hands-free")) : false
            if isEchoOfOwnReply(text) || someoneElse {
                if !someoneElse { SpeechLogStore.shared.append("Ignored own reply heard by the mic: \(text)") }
                listeningLifecycle = .listening
                hudState = .listening
                lastResult = "Listening... say a command"
                refreshHUD()
                return
            }
            transcript = text
            await handleFinalTranscript(text, isCompleteUtterance: true)
        } catch LocalVoiceService.ServiceError.emptyTranscript {
            // Background noise that passed the energy gate; keep listening.
            listeningLifecycle = .listening
            hudState = .listening
            lastResult = "Listening... say a command"
            refreshHUD()
        } catch {
            lastError = error.localizedDescription
            aiStatus = error.localizedDescription
            hudState = .error
            lastResult = error.localizedDescription
            refreshHUD()
        }
    }

    /// Brings the voice service up if it is not already serving. Reuses a
    /// service the user started themselves rather than starting a second one.
    @discardableResult
    func ensureVoiceServiceRunning() async -> Bool {
        let service = localVoiceService
        if await service.isReachable() {
            if !localVoiceStatus.hasPrefix("Connected") { warmUpVoiceModels(service) }
            localVoiceStatus = "Connected: voice service is running."
            return true
        }
        guard settings.autoStartVoiceService else {
            localVoiceStatus = "Voice service is not running and auto-start is off."
            SpeechLogStore.shared.append("Voice service: auto-start is off")
            return false
        }
        if !LocalVoiceServiceLauncher.isProject(settings.localVoiceProjectPath),
           let found = LocalVoiceServiceLauncher.locateProject() {
            SpeechLogStore.shared.append("Voice service: project moved, using \(found)")
            settings.localVoiceProjectPath = found
        }
        localVoiceStatus = "Starting voice service (first start loads models)..."
        SpeechLogStore.shared.append("Voice service: starting from \(settings.localVoiceProjectPath)")
        do {
            try await voiceServiceLauncher.startIfNeeded(
                projectPath: settings.localVoiceProjectPath,
                service: service
            )
            // startIfNeeded returns early while an earlier launch is still
            // installing or loading models; only a live endpoint is "ready".
            guard await service.isReachable() else {
                let detail = voiceServiceLauncher.startupDetail
                localVoiceStatus = detail.isEmpty
                    ? "Voice service is still starting (the first start installs and loads speech models)..."
                    : "Voice service is still starting: \(detail)"
                SpeechLogStore.shared.append("Voice service: still starting")
                return false
            }
            localVoiceStatus = "Connected: voice service started automatically."
            SpeechLogStore.shared.append("Voice service: ready")
            warmUpVoiceModels(service)
            return true
        } catch {
            localVoiceStatus = error.localizedDescription
            SpeechLogStore.shared.append("Voice service failed: \(error.localizedDescription)")
            return false
        }
    }

    /// The service loads its speech models on first use (about 20 s for
    /// recognition), so load them now instead of on the user's first question.
    private func warmUpVoiceModels(_ service: LocalVoiceService) {
        Task.detached(priority: .utility) {
            let silence = UtteranceRecorder.wavData(from: [Int16](repeating: 0, count: 8_000), sampleRate: 16_000)
            _ = try? await service.transcribe(wav: silence)
            _ = try? await service.synthesize("Salom")
        }
    }

    /// Stops only a service this app started, so quitting leaves no orphan.
    func shutdownManagedVoiceService() {
        voicePlayer.stop()
        replySpeaker.stop()
        voiceServiceLauncher.stop()
    }

    /// Confirms the service is up and that it can actually speak, since a
    /// reachable service with a broken voice still fails the user.
    func testLocalVoiceService() {
        guard !isLocalVoiceTestRunning else { return }
        isLocalVoiceTestRunning = true
        localVoiceStatus = "Testing..."
        Task { [weak self] in
            guard let self else { return }
            defer { self.isLocalVoiceTestRunning = false }
            guard await self.ensureVoiceServiceRunning() else { return }
            let service = self.localVoiceService
            do {
                let audio = try await service.synthesize("Salom, men tayyorman.")
                self.voicePlayer.play(audio)
                self.localVoiceStatus = "Connected: Uzbek speech and voice are working."
            } catch {
                self.localVoiceStatus = "Reachable, but speech failed: \(error.localizedDescription)"
            }
        }
    }

    /// Reads a short confirmation aloud through the local Uzbek voice.
    private func speakResult(_ text: String) {
        speakReply(text)
    }

    func stopListening() {
        partialTranscriptDebouncer.cancel()
        startWatchdogTask?.cancel()
        userRequestedStop = true
        listeningLifecycle = .stoppingByUser
        wantsListening = false
        isWakeWordListening = false
        speechRecognizer.stop()
        utteranceRecorder.stop()
        voicePlayer.stop()
        replySpeaker.stop()
        isListening = false
        listeningLifecycle = .stopped
        hudState = .stopped
        lastResult = "Stopped listening."
        showListeningControl()
        refreshHUD()
        scheduleWakeWordRestart(after: .milliseconds(450))
    }

    func toggleListening() {
        canStopListening ? stopListening() : startListening()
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
        if wantsListening || isListening {
            lastResult = "Permissions refreshed. Listening only requires Microphone and Speech Recognition."
            hudState = isListening ? .listening : hudState
            refreshHUD()
            return
        }
        if isWakeWordListening {
            lastResult = "Say “OneDesk” to start listening."
            hudState = .idle
            refreshHUD()
            return
        }
        if let missing = permissions.snapshot.missingRequiredForListening {
            lastResult = missing
            hudState = .permissionNeeded
        } else {
            lastResult = "Permissions refreshed."
            hudState = .success
            scheduleWakeWordRestart(after: .milliseconds(250))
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

    func requestListeningPermissions() {
        Task {
            lastResult = "Requesting listening permissions..."
            hudState = .processing
            refreshHUD()
            let snapshot = await permissions.requestMicrophoneAndSpeech()
            if snapshot.microphone == .granted, snapshot.speech == .granted {
                lastError = ""
                lastResult = "Microphone and Speech Recognition are ready."
                hudState = .success
                scheduleWakeWordRestart(after: .milliseconds(350))
            } else {
                let blocker = snapshot.missingRequiredForListening ?? "Listening permissions still need approval."
                lastError = blocker
                lastResult = blocker
                hudState = .permissionNeeded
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
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            let appMenu = NSApp.mainMenu?.items.first?.submenu
            if let settingsItem = appMenu?.items.first(where: {
                $0.keyEquivalent == "," || $0.title.hasPrefix("Settings")
            }), let action = settingsItem.action {
                NSApp.sendAction(action, to: settingsItem.target, from: settingsItem)
            } else {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        }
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
        scheduleWakeWordRestart(after: .seconds(1))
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
            await handleFinalTranscript(text, isCompleteUtterance: true)
        }
    }

    func testAIProvider() {
        guard !isAITestRunning else { return }
        Task { @MainActor in
            isAITestRunning = true
            aiStatus = "Connecting to Ollama..."
            hudState = .processing
            lastResult = aiStatus
            refreshHUD()
            defer { isAITestRunning = false }

            do {
                let provider = LocalModelProvider(configuration: settings.aiConfiguration)
                let result = try await provider.makeActionPlan(
                    for: "VoicePilot tayyorligini qisqa o‘zbekcha javob bilan bildir. Hech qanday Mac action bajarma."
                )
                aiBackend = result.backend
                aiStatus = "Connected: \(result.backend)"
                lastResult = aiStatus
                lastError = ""
                hudState = .success
            } catch {
                aiBackend = ""
                aiStatus = error.localizedDescription
                lastResult = aiStatus
                lastError = aiStatus
                hudState = .error
            }
            refreshHUD()
        }
    }

    func runHUDPreview() {
        settings.hudEnabled = true
        let states: [HUDState] = [.idle, .listening, .speaking, .processing, .success, .warning, .error, .permissionNeeded, .stopped]
        Task { @MainActor in
            for state in states {
                hudState = state
                transcript = state == .listening ? "open Safari" : ""
                parsedCommand = state == .processing ? "open Safari" : ""
                lastResult = previewMessage(for: state)
                refreshHUD()
                try? await Task.sleep(for: .milliseconds(1_100))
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
                identity.isStableInstalledPath ? identity.bundlePath : "Move VoicePilot Mac.app into /Applications and reopen it. Current: \(identity.bundlePath)")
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
                permissions.snapshot.accessibility == .granted ? "Granted" : "Required for keyboard, mouse, scroll, typing, and semantic click control.")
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
                : "Blocked: scroll, copy, paste, save, undo, new tab, close tab, type text, and semantic click actions."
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

    func clearAssistantMemory() {
        memory.clear()
        lastResult = "Local assistant memory cleared."
        hudState = .success
        refreshHUD()
    }

    var assistantMemorySummary: String {
        memory.shortSummary
    }

    private func handleWakeWordTranscript(_ rawText: String) {
        guard isWakeWordListening, !wakeWordTriggerInProgress else { return }
        let text = StringNormalizer.normalize(rawText)
        guard let remainder = wakeWordRemainder(in: text) else { return }

        let stopPhrases = [
            "stop", "stop listen", "stop listening", "cancel",
            "toxta", "to'xta", "tuxta", "tinglashni toxta", "tinglashni to'xta"
        ]
        if stopPhrases.contains(remainder) {
            resetCommandBuffer()
            transcript = ""
            hudState = .idle
            lastResult = "OneDesk is waiting. Say “OneDesk” to start."
            refreshHUD()
            return
        }

        wakeWordTriggerInProgress = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            // Videos and music say things that sound like "OneDesk". While
            // the Mac is playing sound, only the enrolled voice may wake it.
            let soundPlaying = SystemAudio.isPlaying()
            let rejected: Bool
            if soundPlaying, !self.voicePrintActive {
                SpeechLogStore.shared.append("Wake word ignored while the Mac is playing sound (\(text)); hold Control + Option, or record a voice print")
                rejected = true
            } else {
                rejected = !(await self.recentSpeechSoundsLikeUser(source: "wake word"))
            }
            guard !rejected else {
                // Start a fresh session so the same words are not checked again.
                self.wakeWordTriggerInProgress = false
                self.speechRecognizer.stop()
                self.isWakeWordListening = false
                self.scheduleWakeWordRestart(after: .milliseconds(400))
                return
            }
            SpeechLogStore.shared.append("Wake word detected: \(text)")
            self.lastResult = "OneDesk activated. Listening..."
            self.hudState = .processing
            self.refreshHUD()
            self.startListening(fromWakeWord: true)
        }
    }

    private func wakeWordRemainder(in text: String) -> String? {
        let words = text.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return nil }

        for index in words.indices.reversed() {
            if words[index] == "onedesk" {
                return words.dropFirst(index + 1).joined(separator: " ")
            }
            if words[index] == "one",
               words.indices.contains(index + 1),
               words[index + 1] == "desk" {
                return words.dropFirst(index + 2).joined(separator: " ")
            }
        }
        return nil
    }

    func scheduleWakeWordRestart(after delay: Duration) {
        wakeWordTransitionTask?.cancel()
        wakeWordTransitionTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.beginWakeWordListeningIfPossible()
        }
    }

    private func beginWakeWordListeningIfPossible() async {
        guard !wantsListening,
              !isListening,
              !isProcessingSpeechCommand,
              !companionOwnsHUD,
              !replySpeaker.isSpeaking,
              !listeningLifecycle.isStartingOrListening else { return }

        permissions.refreshListeningPermissionsOnly()
        guard permissions.snapshot.microphone == .granted,
              permissions.snapshot.speech == .granted else {
            isWakeWordListening = false
            refreshHUD()
            return
        }

        if speechRecognizer.state.isListening || speechRecognizer.recognitionTaskActive || speechRecognizer.isAudioEngineRunning {
            if isWakeWordListening { return }
            speechRecognizer.stop()
            try? await Task.sleep(for: .milliseconds(220))
        }

        guard !wantsListening, !isProcessingSpeechCommand, !companionOwnsHUD else { return }
        resetCommandBuffer()
        isWakeWordListening = true
        wakeWordTriggerInProgress = false
        userRequestedStop = false
        isListening = false
        listeningLifecycle = .idle
        hudState = .idle
        lastError = ""
        lastResult = "Say “OneDesk” to start listening."
        refreshHUD()
        SpeechLogStore.shared.append("Starting wake-word listener")

        let started = await speechRecognizer.start()
        guard isWakeWordListening else { return }
        if started, speechRecognizer.state.isListening {
            hudState = .idle
            lastResult = "Say “OneDesk” to start listening."
        } else {
            isWakeWordListening = false
            let reason = speechRecognizer.lastStopReason.isEmpty
                ? "Wake-word listener did not start."
                : speechRecognizer.lastStopReason
            lastError = reason
            lastResult = reason
            hudState = .error
            scheduleWakeWordRestart(after: .seconds(1))
        }
        refreshHUD()
    }

    /// - Parameter isCompleteUtterance: true for push-to-talk, typed, and
    ///   locally segmented speech. Those are one clean request, so the whole
    ///   sentence goes to the AI instead of the last command fragment that
    ///   continuous Apple Speech transcripts need trimming down to.
    func handleFinalTranscript(_ text: String, isCompleteUtterance: Bool = false) async {
        guard !isProcessingSpeechCommand else {
            pendingSpeechCommand = text
            SpeechLogStore.shared.append("Queued transcript while command is processing: \(StringNormalizer.normalize(text))")
            return
        }

        // The request has been heard: give the user their sound back.
        AudioDucker.restore()
        let cleanCommand = commandExtractor.extractLatestCommand(from: text)
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let commandText = isCompleteUtterance && !trimmedText.isEmpty
            ? trimmedText
            : (cleanCommand.isEmpty ? StringNormalizer.normalize(text) : cleanCommand)
        guard !commandText.isEmpty else { return }

        let normalizedCommand = StringNormalizer.normalize(commandText)
        if shouldSkipDuplicateCommand(normalizedCommand) {
            SpeechLogStore.shared.append("Skipped duplicate command: \(normalizedCommand)")
            return
        }

        isProcessingSpeechCommand = true
        activeProcessingTranscript = normalizedCommand
        pendingSpeechCommand = ""
        defer {
            isProcessingSpeechCommand = false
            let queued = queuedCommandAfterProcessing()
            activeProcessingTranscript = ""
            pendingSpeechCommand = ""
            if let queued {
                SpeechLogStore.shared.append("Processing queued speech command: \(queued)")
                Task { @MainActor [weak self] in
                    await self?.handleFinalTranscript(queued)
                }
            }
        }

        isRestartingAfterCommand = true
        defer {
            isRestartingAfterCommand = false
        }

        transcript = text
        let parsingContext = memory.parsingContext()
        let intent = parser.parse(commandText, context: parsingContext)
        parsedCommand = intent.displayName
        listeningLifecycle = .processingCommand
        hudState = .processing
        lastResult = "Processing: \(commandText)"
        refreshHUD()
        let result: CommandResult
        let historyIntent: String
        var successfulContextIntent = intent
        var alreadySpoken = false
        // "Yes" / "send it" / "no" answers the companion's question ("Should
        // I send it?"), whatever the parser makes of the words.
        let answersCompanion = settings.companionEnabled && pendingCompanionPlan.map { Date() < $0.expires } == true
            && (CompanionPhrases.isAffirmative(commandText) || CompanionPhrases.isNegative(commandText))
        let shouldUseAI = answersCompanion || (settings.aiEnabled
            && !isImmediateIntent(intent)
            && (settings.preferAIForCommands || isUnknownIntent(intent))
            && !(settings.companionEnabled && isConfidentDirectCommand(intent, text: text)))
        if shouldUseAI, settings.companionEnabled {
            // Stop hands-free recognition so it does not hear the spoken reply.
            stopSpeechForCommandExecution()
            let outcome = await runCompanionTurn(commandText, parsedIntent: intent)
            result = outcome.result
            historyIntent = outcome.historyIntent
            alreadySpoken = outcome.spoken
            if let contextIntent = outcome.contextIntent {
                successfulContextIntent = contextIntent
            } else if outcome.result.success, !isUnknownIntent(intent) {
                successfulContextIntent = .unknown(commandText)
            }
        } else if shouldUseAI {
            lastResult = settings.aiMode == .localThenCloud
                ? "Thinking locally (cloud fallback enabled)..."
                : "Thinking with \(settings.aiMode.rawValue)..."
            refreshHUD()
            do {
                let provider = LocalModelProvider(configuration: settings.aiConfiguration)
                let aiResult = try await provider.makeActionPlan(
                    for: commandText,
                    context: currentAICommandContext()
                )
                aiBackend = aiResult.backend
                aiStatus = "Connected: \(aiResult.backend)"
                parsedCommand = aiResult.plan.summary
                refreshHUD()
                stopSpeechForCommandExecution()
                let aiExecution = await router.route(aiResult.plan, rawText: commandText)
                if aiExecution.success || isUnknownIntent(intent) {
                    result = aiExecution
                    historyIntent = "AI: \(aiResult.plan.summary)"
                    if aiExecution.success,
                       let plannedIntent = contextIntent(from: aiResult.plan) {
                        successfulContextIntent = plannedIntent
                    }
                } else {
                    result = await router.route(intent, rawText: commandText)
                    historyIntent = "AI fallback: \(intent.displayName)"
                }
            } catch {
                aiBackend = ""
                aiStatus = error.localizedDescription
                stopSpeechForCommandExecution()
                if isUnknownIntent(intent) {
                    result = .failed("Local AI could not understand this command: \(error.localizedDescription)")
                    historyIntent = intent.displayName
                } else {
                    result = await router.route(intent, rawText: commandText)
                    historyIntent = "Local AI unavailable · fallback: \(intent.displayName)"
                }
            }
        } else {
            stopSpeechForCommandExecution()
            let direct = await router.route(intent, rawText: commandText)
            if !direct.success, settings.companionEnabled, settings.aiEnabled, isRetryableWithCompanion(intent) {
                // A misheard name ("open sport") fails fast; the companion sees
                // the screen and both hearings and usually gets it right.
                SpeechLogStore.shared.append("Direct command failed (\(direct.message)); asking the companion instead")
                let outcome = await runCompanionTurn(commandText, parsedIntent: .unknown(commandText))
                result = outcome.result
                historyIntent = outcome.historyIntent
                alreadySpoken = outcome.spoken
                if let contextIntent = outcome.contextIntent {
                    successfulContextIntent = contextIntent
                }
            } else {
                result = direct
                historyIntent = intent.displayName
                if !direct.success {
                    switch intent {
                    case .playMedia(let query): lastFailedSteps = ([ActionPlanStep(kind: .playMedia, value: query)], Date())
                    case .openApp(let name): lastFailedSteps = ([ActionPlanStep(kind: .openApp, value: name)], Date())
                    default: break
                    }
                }
                if settings.companionEnabled {
                    // Direct commands belong to the conversation too.
                    appendCompanionConversation(
                        user: commandText,
                        assistant: direct.message,
                        outcome: direct.success ? "done" : "failed: \(direct.message)"
                    )
                }
            }
        }
        lastExecutedCommandText = normalizedCommand
        lastExecutedAt = Date()
        if Task.isCancelled, alreadySpoken, result.message.isEmpty {
            // A newer push-to-talk turn interrupted this one.
            resetCommandBuffer()
            return
        }
        lastResult = result.message
        lastError = result.success ? "" : result.message
        hudState = result.success ? .success : .error
        history.append(rawText: commandText, intentDescription: historyIntent, result: result)
        memory.record(
            command: normalizedCommand,
            intent: successfulContextIntent,
            result: result,
            activeApplication: activeApplicationForMemory
        )
        refreshHUD()
        if !alreadySpoken {
            speakResult(result.message)
        }
        resetCommandBuffer()

        if listeningStartedByWakeWord {
            // One request per "OneDesk"; then back to waiting for the wake word.
            finishWakeWordRequest()
            return
        }
        if intent != .stop, wantsListening, !suppressCommandExecution {
            // The local recorder keeps running across commands, so there is
            // nothing to restart on that path.
            if usesLocalSpeechService {
                isListening = utteranceRecorder.isRunning
                listeningLifecycle = .listening
                hudState = .listening
                lastResult = "Listening... say a command"
                showListeningControl()
                refreshHUD()
                return
            }
            await waitForReplyToFinish()
            guard wantsListening else { return }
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
        } else if intent != .stop {
            listeningLifecycle = .idle
            refreshHUD()
        }
    }

    /// Ends a wake-word request: stops hands-free listening and waits for
    /// "OneDesk" again once the reply has been spoken.
    func finishWakeWordRequest() {
        listeningStartedByWakeWord = false
        wakeWordListenTimeout?.cancel()
        wakeWordListenTimeout = nil
        AudioDucker.restore()
        wantsListening = false
        isListening = false
        partialTranscriptDebouncer.cancel()
        if speechRecognizer.state.isListening || speechRecognizer.recognitionTaskActive || speechRecognizer.isAudioEngineRunning {
            speechRecognizer.stop()
        }
        utteranceRecorder.stop()
        listeningLifecycle = .idle
        hudState = .idle
        refreshHUD()
        if !replySpeaker.isSpeaking {
            scheduleWakeWordRestart(after: .milliseconds(700))
        }
    }

    private func waitForReplyToFinish(timeout: TimeInterval = 30) async {
        let deadline = Date().addingTimeInterval(timeout)
        while replySpeaker.isSpeaking, Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    private func shouldSkipDuplicateCommand(_ normalizedCommand: String) -> Bool {
        guard normalizedCommand == lastExecutedCommandText,
              let lastExecutedAt else { return false }
        return Date().timeIntervalSince(lastExecutedAt) < 1.5
    }

    private func isImmediateIntent(_ intent: CommandIntent) -> Bool {
        switch intent {
        case .stop, .mediaControl, .browserTabs, .recallContext, .assistant:
            true
        default:
            false
        }
    }

    /// Short, unambiguous commands run instantly instead of waiting for the
    /// AI to look at the screen, which is what makes simple requests feel
    /// faster than Siri.
    private func isConfidentDirectCommand(_ intent: CommandIntent, text: String) -> Bool {
        switch intent {
        case .openApp, .scrollUp, .scrollDown, .shortcut, .mediaControl, .volume, .browserTabs, .windowControl, .playMedia, .stop:
            break
        default:
            return false
        }
        let normalized = CommandParser.strippingPoliteness(StringNormalizer.normalize(text))
        let words = normalized.split(separator: " ")
        guard words.count <= 6 else { return false }
        let questionWords: Set<String> = [
            "how", "what", "where", "why", "which", "who", "can", "should", "explain", "show",
            "qanday", "qayer", "qayerda", "nima", "nega", "qaysi", "qanaqa", "tushuntir", "korsat", "ko'rsat",
            "как", "что", "где", "почему", "какой"
        ]
        return !words.contains { questionWords.contains(String($0)) } && !text.contains("?")
    }

    private func isRetryableWithCompanion(_ intent: CommandIntent) -> Bool {
        switch intent {
        case .openApp, .playMedia: true
        default: false
        }
    }

    private func isUnknownIntent(_ intent: CommandIntent) -> Bool {
        if case .unknown = intent { return true }
        return false
    }

    private func contextIntent(from plan: ActionPlan) -> CommandIntent? {
        for step in plan.steps.reversed() {
            switch step.kind {
            case .openApp:
                if let appName = AppAliasResolver.resolve(step.value) {
                    return .openApp(appName: appName)
                }
            case .shortcut:
                if let shortcut = ShortcutType.allCases.first(where: {
                    $0.rawValue.caseInsensitiveCompare(step.value) == .orderedSame
                }) {
                    return .shortcut(shortcut)
                }
            case .typeText:
                return .typeText(text: step.value)
            case .search:
                return .search(step.value)
            case .click:
                return .click(step.value)
            case .clickElement:
                continue
            case .composeEmail:
                if let draft = EmailComposer.decodeAIValue(step.value) {
                    return .composeEmail(draft)
                }
            case .playMedia:
                return .playMedia(step.value)
            case .mediaControl:
                if let command = MediaCommand(rawValue: step.value.lowercased()) {
                    return .mediaControl(command)
                }
            case .volume:
                return .volume(step.value)
            case .timer, .reminder, .calendar, .findFile:
                if let action = AssistantAction.from(step) { return .assistant(action) }
            case .explain, .research, .sendMessage:
                break
            case .browserTabs:
                if let command = BrowserTabCommand(rawValue: step.value) {
                    return .browserTabs(command)
                }
            case .windowControl:
                if let command = WindowCommand(rawValue: step.value) {
                    return .windowControl(command)
                }
            case .scroll:
                return step.value.lowercased() == "up" ? .scrollUp : .scrollDown
            case .stop:
                return .stop
            case .respond, .unsupported:
                continue
            }
        }
        return nil
    }

    private func stopSpeechForCommandExecution() {
        // The local recorder is utterance-based and already idle while a
        // command runs, so only Apple Speech needs stopping here.
        guard !usesLocalSpeechService else { return }
        if speechRecognizer.state.isListening
            || speechRecognizer.recognitionTaskActive
            || speechRecognizer.isAudioEngineRunning {
            speechRecognizer.stop()
        }
    }

    private func queuedCommandAfterProcessing() -> String? {
        let queued = StringNormalizer.normalize(pendingSpeechCommand)
        guard !queued.isEmpty, queued != activeProcessingTranscript else { return nil }
        let prefix = activeProcessingTranscript + " "
        let command = queued.hasPrefix(prefix)
            ? String(queued.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            : queued
        guard !command.isEmpty,
              command != activeProcessingTranscript,
              !shouldSkipDuplicateCommand(command) else { return nil }
        return command
    }

    private func currentAICommandContext() -> AICommandContext? {
        let frontmost = NSWorkspace.shared.frontmostApplication
        let bundleIdentifier: String?
        let appName: String
        if let frontmost,
           frontmost.bundleIdentifier != "com.voicepilot.mac",
           frontmost.bundleIdentifier != "com.apple.systempreferences" {
            bundleIdentifier = frontmost.bundleIdentifier
            appName = frontmost.localizedName ?? "Unknown app"
        } else {
            let lastControlledApp = appLauncher.lastDiagnostics.displayName
            if !lastControlledApp.isEmpty, lastControlledApp != "-" {
                bundleIdentifier = appLauncher.lastDiagnostics.bundleIdentifier == "-"
                    ? nil
                    : appLauncher.lastDiagnostics.bundleIdentifier
                appName = lastControlledApp
            } else if !memory.snapshot.activeApplication.isEmpty {
                appName = memory.snapshot.activeApplication
                bundleIdentifier = NSWorkspace.shared.runningApplications.first(where: {
                    $0.localizedName?.caseInsensitiveCompare(appName) == .orderedSame
                })?.bundleIdentifier
            } else {
                return nil
            }
        }

        memory.observe(activeApplication: appName)
        let ui = uiContextProvider.snapshot(preferredBundleIdentifier: bundleIdentifier)
        return AICommandContext(
            activeApplication: appName,
            visibleControls: ui.visibleControls,
            cursorElement: ui.cursorElement,
            lastSuccessfulAction: memory.snapshot.lastSuccessfulAction?.displayName ?? "none",
            recentCommands: memory.contextSummary
        )
    }

    private var activeApplicationForMemory: String {
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.bundleIdentifier != "com.voicepilot.mac",
           frontmost.bundleIdentifier != "com.apple.systempreferences" {
            return frontmost.localizedName ?? ""
        }
        let launched = appLauncher.lastDiagnostics.displayName
        if !launched.isEmpty, launched != "-" { return launched }
        return memory.snapshot.activeApplication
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
        // Wait for a real pause before acting, so a sentence is not cut in half.
        partialTranscriptDebouncer.schedule(after: settings.companionEnabled ? .milliseconds(1_600) : nil) { [weak self] in
            guard let self else { return }
            let extracted = self.commandExtractor.extractLatestCommand(from: self.transcript)
            let current = StringNormalizer.normalize(extracted.isEmpty ? self.transcript : extracted)
            guard !current.isEmpty, current != self.lastProcessedTranscript else { return }
            guard !self.shouldSkipDuplicateCommand(current) else {
                SpeechLogStore.shared.append("Skipped duplicate debounced command: \(current)")
                return
            }
            self.lastProcessedTranscript = current
            guard !self.isEchoOfOwnReply(current) else {
                SpeechLogStore.shared.append("Ignored own reply heard by the mic: \(current)")
                return
            }
            VoicePilotLog.speech.info("Debounced command processed: \(current)")
            Task { @MainActor in
                guard await self.recentSpeechSoundsLikeUser(source: "hands-free") else { return }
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

    func refreshHUD() {
        let viewModel = HUDViewModel(
            state: hudState,
            isListening: isListening,
            isWakeWordListening: isWakeWordListening,
            transcript: transcript,
            parsedCommand: parsedCommand,
            lastResult: lastResult,
            // A new question replaces the old task card.
            task: hudState == .listening || hudState == .speaking ? nil : hudTask,
            buddy: BuddyColor(rawValue: settings.buddyColor) ?? .blue
        )

        if settings.hudEnabled {
            hudWindow.show(
                model: viewModel,
                actions: NotchHUDActions(
                    onToggleListening: { [weak self] in self?.toggleListening() },
                    onOpenSettings: { [weak self] in self?.openSettingsWindow() },
                    onHideHUD: { [weak self] in self?.hideHUD() }
                )
            )
        }
        if settings.cursorAssistantEnabled {
            cursorAssistantWindow.show(model: viewModel)
        }
    }

    private func syncHUDStateWithSpeech() {
        guard !companionOwnsHUD else { return }
        if isWakeWordListening, !wantsListening {
            hudState = .idle
            return
        }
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
