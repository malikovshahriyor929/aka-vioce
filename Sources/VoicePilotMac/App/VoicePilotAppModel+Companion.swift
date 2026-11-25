import AppKit
import ApplicationServices
import Foundation

/// Steps the companion proposed but wants the user to confirm first.
struct PendingCompanionPlan {
    var steps: [ActionPlanStep]
    var snapshot: ScreenSnapshot
    var expires: Date
}

struct CompanionTurnOutcome {
    var result: CommandResult
    var historyIntent: String
    var contextIntent: CommandIntent?
    var spoken: Bool
}

/// The Clicky-style loop: hold Control + Option, talk, let go. VoicePilot
/// looks at the screen, answers out loud, flies the buddy to what it is
/// talking about, and does what was asked when it is safe.
extension VoicePilotAppModel {
    /// True while a push-to-talk recording or its reply owns the HUD.
    var companionOwnsHUD: Bool {
        isPushToTalkActive || companionTurnTask != nil
    }

    // MARK: - Push to talk

    func beginPushToTalk() {
        guard settings.companionEnabled else {
            // Without the companion the chord keeps its old job: start
            // hands-free listening.
            if canStartListening { startListening() }
            return
        }
        companionTurnTask?.cancel()
        companionTurnTask = nil
        replySpeaker.stop()
        cursorAssistantWindow.clearPointing()

        permissions.refreshListeningPermissionsOnly()
        let microphone = permissions.snapshot.microphone
        guard microphone == .granted else {
            if microphone == .notDetermined {
                Task { [weak self] in
                    guard let self else { return }
                    let status = await self.permissions.requestMicrophone()
                    self.lastResult = status == .granted
                        ? "Microphone is ready. Hold Control + Option and talk."
                        : status.blockingMessage(permissionName: "Microphone")
                    self.hudState = status == .granted ? .success : .permissionNeeded
                    self.refreshHUD()
                }
            } else {
                PrivacySettingsPane.microphone.open()
            }
            showPermissionError("Microphone permission is needed to hear you.")
            return
        }

        suspendBackgroundListeningForPushToTalk()
        let speechGranted = permissions.snapshot.speech == .granted
        let captureWAV = usesLocalSpeechService
        if !speechGranted, !captureWAV {
            if permissions.snapshot.speech == .notDetermined {
                Task { [weak self] in _ = await self?.permissions.requestSpeech() }
            }
            showPermissionError("Speech Recognition permission is needed, or switch to the local Uzbek speech service.")
            return
        }

        do {
            try pushToTalkRecorder.start(
                useAppleSpeech: speechGranted,
                captureWAV: captureWAV,
                localeIdentifier: pushToTalkLocaleIdentifier
            )
        } catch {
            lastError = error.localizedDescription
            lastResult = error.localizedDescription
            hudState = .error
            refreshHUD()
            return
        }

        isPushToTalkActive = true
        transcript = ""
        parsedCommand = ""
        lastResult = ""
        lastError = ""
        hudState = .listening
        refreshHUD()
        SpeechLogStore.shared.append("Push-to-talk started (Apple Speech: \(speechGranted ? "on" : "off"), local Uzbek audio: \(captureWAV ? "on" : "off"))")

        if captureWAV {
            Task { [weak self] in await self?.ensureVoiceServiceRunning() }
        }
    }

    func endPushToTalk() {
        guard isPushToTalkActive else { return }
        isPushToTalkActive = false
        cursorAssistantWindow.setAudioLevel(0)
        companionTurnTask = Task { [weak self] in
            guard let self else { return }
            let capture = await self.pushToTalkRecorder.finish()
            await self.processPushToTalk(capture)
            if !Task.isCancelled {
                self.companionTurnTask = nil
                self.companionTurnDidEnd()
            }
        }
    }

    func cancelPushToTalk() {
        guard isPushToTalkActive else { return }
        isPushToTalkActive = false
        pushToTalkRecorder.cancel()
        cursorAssistantWindow.setAudioLevel(0)
        transcript = ""
        lastResult = ""
        hudState = .idle
        refreshHUD()
        SpeechLogStore.shared.append("Push-to-talk cancelled by another key")
        scheduleWakeWordRestart(after: .milliseconds(400))
    }

    private var pushToTalkLocaleIdentifier: String {
        Locale.current.language.languageCode?.identifier == "ru" ? "ru_RU" : "en_US"
    }

    private func processPushToTalk(_ capture: PushToTalkRecorder.Capture) async {
        SpeechLogStore.shared.append("Push-to-talk ended after \(String(format: "%.1f", capture.duration))s, peak \(String(format: "%.2f", capture.peakLevel)), apple: \(capture.appleTranscript)")
        let heardNothing = capture.appleTranscript.isEmpty && capture.peakLevel < 0.2
        if capture.duration < 0.35 || heardNothing {
            // A tap, or a hold with silence: nothing to answer.
            transcript = ""
            lastResult = capture.duration < 0.35 ? "" : "I didn't hear anything. Hold Control + Option while you talk."
            hudState = capture.duration < 0.35 ? .idle : .warning
            refreshHUD()
            return
        }

        hudState = .processing
        lastResult = "Listening back..."
        refreshHUD()

        var text = capture.appleTranscript
        var localServiceStarting = false
        if usesLocalSpeechService, let wav = capture.wav {
            do {
                text = try await localVoiceService.transcribe(wav: wav)
                SpeechLogStore.shared.append("Push-to-talk local transcript: \(text)")
            } catch {
                localServiceStarting = voiceServiceLauncher.isStarting
                SpeechLogStore.shared.append("Push-to-talk local STT failed, using Apple transcript: \(error.localizedDescription)")
            }
        }
        guard !Task.isCancelled else { return }

        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            transcript = ""
            if localServiceStarting {
                lastResult = "The Uzbek speech service is still starting (first launch installs its models). Try again in a minute, or switch to Apple Speech in Settings."
            } else if usesLocalSpeechService, permissions.snapshot.speech != .granted {
                lastResult = "The Uzbek speech service is not running. Start it, or allow Speech Recognition as a backup."
            } else {
                lastResult = "I didn't catch that. Hold Control + Option and try again."
            }
            hudState = .warning
            refreshHUD()
            return
        }
        transcript = text
        refreshHUD()
        await handleFinalTranscript(text, isCompleteUtterance: true)
    }

    private func suspendBackgroundListeningForPushToTalk() {
        wakeWordTransitionTask?.cancel()
        wakeWordTransitionTask = nil
        partialTranscriptDebouncer.cancel()
        if wantsListening || isListening {
            userRequestedStop = true
            wantsListening = false
            isListening = false
            utteranceRecorder.stop()
            listeningLifecycle = .idle
        }
        if isWakeWordListening {
            isWakeWordListening = false
            wakeWordTriggerInProgress = false
        }
        if speechRecognizer.state.isListening || speechRecognizer.recognitionTaskActive || speechRecognizer.isAudioEngineRunning {
            speechRecognizer.stop()
        }
    }

    func companionTurnDidEnd() {
        if !replySpeaker.isSpeaking {
            scheduleWakeWordRestart(after: .milliseconds(600))
        }
    }

    func pushToTalkHeard(_ partial: String) {
        guard isPushToTalkActive else { return }
        transcript = partial
        refreshHUD()
    }

    // MARK: - One companion turn

    /// Answers one request with the screen in view. Called from the shared
    /// command pipeline whenever a request needs AI.
    func runCompanionTurn(_ text: String, parsedIntent: CommandIntent) async -> CompanionTurnOutcome {
        if let pending = pendingCompanionPlan {
            pendingCompanionPlan = nil
            if Date() < pending.expires {
                if CompanionPhrases.isAffirmative(text) {
                    hudState = .processing
                    lastResult = "On it..."
                    refreshHUD()
                    let execution = await executeCompanionSteps(pending.steps, snapshot: pending.snapshot)
                    return CompanionTurnOutcome(
                        result: execution.result.success ? .ok(CompanionPhrases.done(for: text)) : execution.result,
                        historyIntent: "Companion: confirmed plan",
                        contextIntent: execution.contextIntent,
                        spoken: false
                    )
                }
                if CompanionPhrases.isNegative(text) {
                    return CompanionTurnOutcome(result: .ok(CompanionPhrases.cancelled(for: text)), historyIntent: "Companion: cancelled plan", contextIntent: nil, spoken: false)
                }
            }
        }

        hudState = .processing
        lastResult = "Looking at your screen..."
        refreshHUD()
        permissions.refresh()
        let snapshot = await screenCollector.collect(includeImage: settings.companionSendsScreenshot)
        lastCompanionSnapshotSummary = "\(snapshot.elements.count) elements · screenshot \(snapshot.imageJPEG == nil ? "no" : "yes") · \(snapshot.activeApplication.isEmpty ? "unknown app" : snapshot.activeApplication)"
        guard !Task.isCancelled else { return cancelledOutcome() }

        let request = CompanionTurnRequest(
            transcript: text,
            snapshot: snapshot,
            history: activeCompanionConversation(),
            recentActions: memory.contextSummary,
            allowActions: settings.companionAllowsActions
        )
        lastResult = "Thinking..."
        refreshHUD()

        let brain = CompanionBrain(configuration: settings.companionConfiguration(includeClaudeKey: true))
        let response: CompanionResponse
        do {
            response = try await brain.respond(to: request)
        } catch is CancellationError {
            return cancelledOutcome()
        } catch {
            guard !Task.isCancelled else { return cancelledOutcome() }
            aiBackend = ""
            aiStatus = error.localizedDescription
            companionStatus = error.localizedDescription
            SpeechLogStore.shared.append("Companion brain failed: \(error.localizedDescription)")
            if case .unknown = parsedIntent {
                return CompanionTurnOutcome(
                    result: .failed("I couldn't reach the AI brain. \(error.localizedDescription)"),
                    historyIntent: "Companion unavailable",
                    contextIntent: nil,
                    spoken: false
                )
            }
            let fallback = await router.route(parsedIntent, rawText: text)
            return CompanionTurnOutcome(result: fallback, historyIntent: "AI unavailable · fallback: \(parsedIntent.displayName)", contextIntent: parsedIntent, spoken: false)
        }
        guard !Task.isCancelled else { return cancelledOutcome() }

        aiBackend = response.backend
        aiStatus = "Connected: \(response.backend)"
        companionStatus = "Answered with \(response.backend)"
        SpeechLogStore.shared.append("Companion [\(response.backend)] reply: \(response.reply) point: \(response.pointElement) (\(response.pointX),\(response.pointY)) steps: \(response.steps.map { "\($0.kind.rawValue)=\($0.value)" })")

        let reply = response.reply.isEmpty ? CompanionPhrases.done(for: text) : response.reply
        transcript = ""
        lastResult = reply
        hudState = .success
        refreshHUD()
        let pointed = pointBuddy(for: response, snapshot: snapshot, reply: reply)
        speakReply(reply)
        appendCompanionConversation(user: text, assistant: reply)

        let steps = settings.companionAllowsActions ? response.steps : []
        guard !steps.isEmpty else {
            return CompanionTurnOutcome(result: .ok(reply), historyIntent: "Companion: \(reply)", contextIntent: nil, spoken: true)
        }
        if response.requiresConfirmation {
            pendingCompanionPlan = PendingCompanionPlan(steps: steps, snapshot: snapshot, expires: Date().addingTimeInterval(90))
            return CompanionTurnOutcome(result: .ok(reply), historyIntent: "Companion: waiting for confirmation", contextIntent: nil, spoken: true)
        }

        if pointed {
            // Let the buddy land before the real pointer moves.
            try? await Task.sleep(for: .milliseconds(650))
        }
        let execution = await executeCompanionSteps(steps, snapshot: snapshot)
        if execution.result.success {
            return CompanionTurnOutcome(result: .ok(reply), historyIntent: "Companion: \(steps.map(\.kind.rawValue).joined(separator: ", "))", contextIntent: execution.contextIntent, spoken: true)
        }
        return CompanionTurnOutcome(result: execution.result, historyIntent: "Companion: action failed", contextIntent: nil, spoken: false)
    }

    private func cancelledOutcome() -> CompanionTurnOutcome {
        CompanionTurnOutcome(result: .ok(""), historyIntent: "Companion: interrupted", contextIntent: nil, spoken: true)
    }

    // MARK: - Pointing

    @discardableResult
    private func pointBuddy(for response: CompanionResponse, snapshot: ScreenSnapshot, reply: String) -> Bool {
        guard settings.cursorAssistantEnabled, let target = snapshot.pointTarget(for: response) else { return false }

        let label = String(target.label.prefix(40))
        let duration = min(14, 4.5 + Double(reply.count) / 14)
        refreshHUD()
        cursorAssistantWindow.point(
            at: ScreenGeometry.appKitPoint(fromQuartz: target.point),
            label: label,
            duration: duration
        )
        return true
    }

    // MARK: - Actions

    func executeCompanionSteps(_ steps: [ActionPlanStep], snapshot: ScreenSnapshot) async -> (result: CommandResult, contextIntent: CommandIntent?) {
        var last = CommandResult.ok("")
        var contextIntent: CommandIntent?
        for (index, step) in steps.enumerated() {
            if index > 0 { try? await Task.sleep(for: .milliseconds(220)) }
            if Task.isCancelled { return (.failed("Stopped."), contextIntent) }
            switch step.kind {
            case .clickElement:
                guard let id = Int(step.value), let element = snapshot.element(id: id) else {
                    return (.failed("I couldn't find that item on the screen any more."), contextIntent)
                }
                last = await clickScreenElement(element, snapshot: snapshot)
                if last.success { contextIntent = .click(element.label) }
            default:
                let plan = ActionPlan(summary: step.kind.rawValue, steps: [step], requiresConfirmation: false)
                last = await router.route(plan, rawText: step.value)
                if last.success, let intent = companionContextIntent(for: step) { contextIntent = intent }
            }
            guard last.success else { return (last, contextIntent) }
        }
        return (last, contextIntent)
    }

    private func companionContextIntent(for step: ActionPlanStep) -> CommandIntent? {
        switch step.kind {
        case .openApp: AppAliasResolver.resolve(step.value).map { .openApp(appName: $0) }
        case .typeText: .typeText(text: step.value)
        case .search: .search(step.value)
        case .click: .click(step.value)
        case .playMedia: .playMedia(step.value)
        case .mediaControl: MediaCommand(rawValue: step.value).map { .mediaControl($0) }
        case .browserTabs: BrowserTabCommand(rawValue: step.value).map { .browserTabs($0) }
        case .windowControl: WindowCommand(rawValue: step.value).map { .windowControl($0) }
        case .scroll: step.value == "up" ? .scrollUp : .scrollDown
        default: nil
        }
    }

    private func clickScreenElement(_ element: ScreenElement, snapshot: ScreenSnapshot) async -> CommandResult {
        if settings.safetyModeEnabled, CompanionPhrases.isRiskyControl(element.label) {
            return .failed("I pointed at \(element.label), but that one is yours to click.")
        }
        permissions.refresh()
        guard permissions.snapshot.accessibility == .granted else {
            openPrivacySettings(.accessibility)
            return .failed("Accessibility permission is required before I can click for you.")
        }

        let center = element.center
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: center, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(140))

        let textInputs: Set<String> = ["text field", "text area", "search field", "combo box", "text", "password field"]
        if !textInputs.contains(element.role),
           let reference = snapshot.accessibilityElements[element.id],
           AXUIElementPerformAction(reference, kAXPressAction as CFString) == .success {
            return .ok("Clicked \(element.label).")
        }
        guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: center, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: center, mouseButton: .left) else {
            return .failed("Could not create the click.")
        }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        down.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(40))
        up.post(tap: .cghidEventTap)
        return .ok("Clicked \(element.label).")
    }

    // MARK: - Voice

    func speakReply(_ text: String) {
        guard settings.spokenRepliesEnabled else { return }
        let spoken = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { return }
        let uzbek = SpokenLanguage.detect(spoken) == .uzbek
        replySpeaker.speak(spoken, localService: (usesLocalSpeechService || uzbek) ? localVoiceService : nil)
    }

    func previewVoice(_ language: SpokenLanguage) {
        replySpeaker.preview(language: language, localService: localVoiceService)
    }

    // MARK: - Conversation memory

    func activeCompanionConversation() -> [CompanionTurn] {
        if let updated = companionConversationUpdatedAt, Date().timeIntervalSince(updated) > 600 {
            companionConversation.removeAll()
        }
        return companionConversation
    }

    func appendCompanionConversation(user: String, assistant: String) {
        companionConversation.append(CompanionTurn(user: user, assistant: assistant))
        if companionConversation.count > 6 {
            companionConversation.removeFirst(companionConversation.count - 6)
        }
        companionConversationUpdatedAt = Date()
    }

    func clearCompanionConversation() {
        companionConversation.removeAll()
        pendingCompanionPlan = nil
        lastResult = "Companion conversation cleared."
        hudState = .success
        refreshHUD()
    }

    // MARK: - Settings test

    /// Runs one real turn without performing actions, so Settings can show
    /// which model answered and what it saw.
    func testCompanion() {
        guard !isCompanionTestRunning else { return }
        isCompanionTestRunning = true
        companionStatus = "Looking at the screen..."
        Task { [weak self] in
            guard let self else { return }
            defer { self.isCompanionTestRunning = false }
            permissions.refresh()
            let snapshot = await self.screenCollector.collect(includeImage: self.settings.companionSendsScreenshot)
            self.lastCompanionSnapshotSummary = "\(snapshot.elements.count) elements · screenshot \(snapshot.imageJPEG == nil ? "no" : "yes") · \(snapshot.activeApplication.isEmpty ? "unknown app" : snapshot.activeApplication)"
            self.companionStatus = "Asking the AI..."
            let request = CompanionTurnRequest(
                transcript: "In one short sentence, what am I looking at right now? Point at the most important control.",
                snapshot: snapshot,
                history: [],
                recentActions: "",
                allowActions: false
            )
            let started = Date()
            do {
                let response = try await CompanionBrain(configuration: self.settings.companionConfiguration(includeClaudeKey: true)).respond(to: request)
                let seconds = String(format: "%.1f", Date().timeIntervalSince(started))
                self.companionStatus = "Connected: \(response.backend) in \(seconds)s — \(response.reply)"
                self.lastResult = response.reply
                self.hudState = .success
                self.refreshHUD()
                self.pointBuddy(for: response, snapshot: snapshot, reply: response.reply)
                self.speakReply(response.reply)
            } catch {
                self.companionStatus = error.localizedDescription
            }
        }
    }
}

/// Short phrases the companion recognises or says without asking the AI.
enum CompanionPhrases {
    static func isAffirmative(_ text: String) -> Bool {
        let normalized = StringNormalizer.normalize(text)
        let words: Set<String> = ["yes", "yeah", "yep", "sure", "ok", "okay", "do it", "go ahead", "please do",
                                  "ha", "xa", "xo'p", "xop", "albatta", "mayli", "qil", "bajar", "da", "давай", "да"]
        return words.contains(normalized) || words.contains(where: { normalized.hasPrefix($0 + " ") })
    }

    static func isNegative(_ text: String) -> Bool {
        let normalized = StringNormalizer.normalize(text)
        let words: Set<String> = ["no", "nope", "cancel", "stop", "don't", "yo'q", "yoq", "kerak emas", "bekor qil", "нет", "не надо"]
        return words.contains(normalized) || words.contains(where: { normalized.hasPrefix($0 + " ") })
    }

    static func done(for request: String) -> String {
        switch SpokenLanguage.detect(request) {
        case .uzbek: "Bajarildi."
        case .russian: "Готово."
        default: "Done."
        }
    }

    static func cancelled(for request: String) -> String {
        switch SpokenLanguage.detect(request) {
        case .uzbek: "Mayli, qilmayman."
        case .russian: "Хорошо, не буду."
        default: "Okay, I won't."
        }
    }

    /// Controls the companion will point at but never press itself.
    static func isRiskyControl(_ label: String) -> Bool {
        let normalized = StringNormalizer.normalize(label)
        let words = Set(normalized.split(separator: " ").map(String.init))
        let riskyWords: Set<String> = [
            "delete", "remove", "erase", "uninstall", "trash", "pay", "payment", "purchase", "buy", "checkout",
            "order", "send", "submit", "post", "publish", "transfer", "confirm", "logout", "reset", "format",
            "subscribe", "unsubscribe"
        ]
        let riskyPhrases = [
            "sign out", "log out", "o'chir", "ochir", "to'la", "to'lov", "tolov", "sotib ol", "yubor", "tasdiq",
            "удал", "оплат", "купи", "отправ", "подтверд", "выйти"
        ]
        return !words.isDisjoint(with: riskyWords) || riskyPhrases.contains { normalized.contains($0) }
    }
}
