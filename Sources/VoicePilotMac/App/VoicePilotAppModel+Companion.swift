import AppKit
import ApplicationServices
import Foundation

/// Steps the companion proposed but wants the user to confirm first.
struct PendingCompanionPlan {
    var steps: [ActionPlanStep]
    var snapshot: ScreenSnapshot
    var expires: Date
    /// A message is typed and waits for "send it" (MessageSender).
    var sendsMessage = false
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
        cursorAssistantWindow.clearDrawings()
        endWalkthrough()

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
        // The voice print needs the recording too.
        let captureWAV = usesLocalSpeechService || voicePrintActive
        if !speechGranted, captureWAV, permissions.snapshot.speech == .notDetermined {
            // Apple's English hearing fixes names in mixed Uzbek/English speech;
            // ask once so the next turn has it.
            Task { [weak self] in _ = await self?.permissions.requestSpeech() }
        }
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
                localeIdentifier: pushToTalkLocaleIdentifier,
                // Uzbek names and app names the English recognizer would mangle.
                contextualStrings: Array(NameLexicon.shared.names.prefix(70)) + InstalledAppCatalog.shared.spokenNames,
                namesModel: SpeechNamesModel.shared.configuration
            )
        } catch {
            lastError = error.localizedDescription
            lastResult = error.localizedDescription
            hudState = .error
            refreshHUD()
            return
        }

        isPushToTalkActive = true
        // Read the screen now, while the user talks.
        let collector = screenCollector
        let includeImage = settings.companionSendsScreenshot
        prefetchedSnapshot = (Task { await collector.collect(includeImage: includeImage) }, Date(), NSEvent.mouseLocation)
        // Like Siri: turn the Mac's sound down while the user talks.
        AudioDucker.duck()
        // If the model was unloaded, start loading it while the user talks.
        modelHealth.keepWarm(settings: settings)
        transcript = ""
        parsedCommand = ""
        lastResult = ""
        lastError = ""
        hudTask = nil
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
        let dictation = listeningHotkey.lastChordWasDictation
        turnReleasedAt = Date()
        companionTurnTask = Task { [weak self] in
            guard let self else { return }
            let capture = await self.pushToTalkRecorder.finish(finalWait: self.usesLocalSpeechService ? 1.6 : 0.6)
            AudioDucker.restore()
            await self.processPushToTalk(capture, dictation: dictation)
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
        AudioDucker.restore()
        prefetchedSnapshot?.task.cancel()
        prefetchedSnapshot = nil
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

    private func processPushToTalk(_ capture: PushToTalkRecorder.Capture, dictation: Bool = false) async {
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

        guard await soundsLikeUser(capture.wav, duration: capture.duration, source: "push-to-talk") else {
            transcript = ""
            lastResult = "That didn't sound like you, so I ignored it. Re-record your voice print in Settings if this is wrong."
            hudState = .warning
            refreshHUD()
            return
        }

        var localText: String?
        var localServiceStarting = false
        if usesLocalSpeechService, let wav = capture.wav {
            do {
                let heard = try await localVoiceService.transcribe(wav: wav)
                localText = heard
                SpeechLogStore.shared.append("Push-to-talk local transcript: \(heard)")
            } catch {
                localServiceStarting = voiceServiceLauncher.isStarting
                let detail = error.localizedDescription
                // In hybrid mode an empty Uzbek result falls through to Whisper,
                // which may not be installed: that still means "no words".
                var heardNothing = detail.contains("EMPTY_TRANSCRIPTION")
                    || (detail.contains("STT_MODEL_NOT_FOUND") && detail.contains("Whisper"))
                if case LocalVoiceService.ServiceError.emptyTranscript = error { heardNothing = true }
                SpeechLogStore.shared.append(heardNothing
                    ? "Push-to-talk: the Uzbek recognizer heard no words"
                    : "Push-to-talk local STT failed, using Apple transcript: \(detail)")
            }
        }
        guard !Task.isCancelled else { return }

        // Mixed Uzbek/English speech: keep the Uzbek sentence, borrow the
        // English spelling of names ("spotfayni och" → "Spotify'ni och").
        let fused = SpeechFusion.fuse(local: localText, apple: capture.appleTranscript, appleConfidence: capture.appleConfidence)
        if let localText, !capture.appleTranscript.isEmpty {
            let fixes = fused.corrections.isEmpty ? "" : " · fixed " + fused.corrections.joined(separator: ", ")
            SpeechLogStore.shared.append("Push-to-talk heard: uzbek \"\(localText)\" · english \"\(capture.appleTranscript)\" (confidence \(String(format: "%.2f", capture.appleConfidence))) → \(fused.source): \"\(fused.text)\"\(fixes)")
        }
        var text = fused.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Uzbek names the English recognizer misheard ("Dylan Oza" → "Dilnoza").
        let named = NameCorrector.correct(text, names: NameLexicon.shared.names, hint: capture.namesTranscript)
        if !named.fixes.isEmpty || !capture.namesTranscript.isEmpty {
            SpeechLogStore.shared.append("Names: heard \"\(text)\" · names model \"\(capture.namesTranscript)\"\(named.fixes.isEmpty ? "" : " · fixed " + named.fixes.joined(separator: ", "))")
        }
        text = named.text
        companionAlternateHearing = fused.alternate.map { (text: text, alternate: $0) }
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
        if dictation {
            // Control + Option + Shift: type what was said, no AI involved.
            SpeechLogStore.shared.append("Dictation: typing \(text.count) characters")
            let result = await router.route(.typeText(text: text), rawText: text)
            transcript = ""
            lastResult = result.success ? "Typed: \(text)" : result.message
            hudState = result.success ? .success : .error
            refreshHUD()
            return
        }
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
        hudTask = nil
        if let pending = pendingCompanionPlan {
            pendingCompanionPlan = nil
            if Date() < pending.expires, pending.sendsMessage {
                if CompanionPhrases.isAffirmative(text) {
                    hudState = .processing
                    lastResult = "Sending..."
                    refreshHUD()
                    let sent = await MessageSender.shared.sendTyped()
                    let said = CompanionPhrases.messageSent(sent, language: messageLanguage(for: text))
                    appendCompanionConversation(user: text, assistant: said)
                    let result: CommandResult
                    if case .success(let typed) = sent {
                        recordCompanionOutcome(.ok("sent the message to \(typed.chat)"))
                        result = .ok(said)
                    } else {
                        recordCompanionOutcome(.failed(said))
                        result = .failed(said)
                    }
                    return CompanionTurnOutcome(result: result, historyIntent: "Companion: send message", contextIntent: nil, spoken: false)
                }
                if CompanionPhrases.isNegative(text) {
                    MessageSender.shared.discard()
                    let said = CompanionPhrases.messageKept(language: messageLanguage(for: text))
                    appendCompanionConversation(user: text, assistant: said)
                    recordCompanionOutcome(.ok("did not send; the text is still typed"))
                    return CompanionTurnOutcome(result: .ok(said), historyIntent: "Companion: kept message unsent", contextIntent: nil, spoken: false)
                }
            } else if Date() < pending.expires {
                if CompanionPhrases.isAffirmative(text) {
                    hudState = .processing
                    lastResult = "On it..."
                    refreshHUD()
                    let execution = await executeCompanionSteps(pending.steps, snapshot: pending.snapshot)
                    appendCompanionConversation(user: text, assistant: "Confirmed.")
                    recordCompanionOutcome(execution.result)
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

        let turnStarted = Date()
        hudState = .processing
        lastResult = "Looking at your screen..."
        refreshHUD()
        permissions.refresh()
        let snapshot = await currentSnapshot()
        let screenSeconds = Date().timeIntervalSince(turnStarted)
        NameLexicon.shared.noteScreen(snapshot)
        DebugBridge.saveSnapshot(snapshot, request: text)
        lastCompanionSnapshotSummary = "\(snapshot.elements.count) elements · screenshot \(snapshot.imageJPEG == nil ? "no" : "yes") · \(snapshot.activeApplication.isEmpty ? "unknown app" : snapshot.activeApplication)"
        guard !Task.isCancelled else { return cancelledOutcome() }

        var request = CompanionTurnRequest(
            transcript: text,
            snapshot: snapshot,
            history: activeCompanionConversation(),
            recentActions: memory.contextSummary,
            allowActions: settings.companionAllowsActions
        )
        if let hearing = companionAlternateHearing,
           StringNormalizer.normalize(hearing.text) == StringNormalizer.normalize(text) {
            request.alternateHearing = hearing.alternate
        }
        companionAlternateHearing = nil
        request.installedApps = CompanionPrompt.installedAppNames()
        if settings.spokenRepliesEnabled {
            // Start making the voice as soon as the reply is written.
            request.onEarlyReply = { [weak self] reply in
                Task { @MainActor in self?.replySpeaker.prepare(reply) }
            }
        }
        if settings.companionLanguage == .english {
            request.language = .english
        }
        lastResult = "Thinking..."
        refreshHUD()

        let brain = CompanionBrain(configuration: settings.companionConfiguration(includeClaudeKey: true))
        let response: CompanionResponse
        do {
            if let knowledge = CompanionPhrases.knowledgeStep(for: text) {
                // "Research …", "summarize this page": no planning needed.
                response = CompanionResponse(
                    reply: CompanionPhrases.knowledgeFiller(for: text, research: knowledge.kind == .research),
                    pointElement: -1, pointX: -1, pointY: -1, pointLabel: "",
                    steps: [knowledge], requiresConfirmation: false, backend: "direct"
                )
            } else {
                response = try await brain.respond(to: request)
            }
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
        let timing = String(format: "%.1fs, screen %.1fs", Date().timeIntervalSince(turnStarted), screenSeconds)
        SpeechLogStore.shared.append("Companion [\(response.backend)] (\(timing)) reply: \(response.reply) point: \(response.pointElement) (\(response.pointX),\(response.pointY)) steps: \(response.steps.map { "\($0.kind.rawValue)=\($0.value)" })")

        var reply = response.reply.isEmpty ? CompanionPhrases.done(for: text) : response.reply
        if snapshot.elements.isEmpty, snapshot.imageJPEG == nil, !screenBlindNoticeGiven {
            // After an update macOS can drop Screen Recording and Accessibility.
            screenBlindNoticeGiven = true
            SpeechLogStore.shared.append("Companion could not see the screen: Screen Recording / Accessibility missing")
            reply += " I can't see your screen right now: allow Screen Recording and Accessibility for VoicePilot in System Settings."
        }
        // Say the name the way the step spells it: "Spotini ochyapman" →
        // "Spotify'ni ochyapman".
        let namedValues = response.steps.filter { $0.kind == .openApp || $0.kind == .playMedia }.map(\.value)
        if !namedValues.isEmpty {
            reply = SpeechFusion.borrowNames(into: reply, from: namedValues.joined(separator: " , "), knownNames: namedValues).text
        }
        // "It didn't play, fix it": repeat what failed in the last few
        // minutes instead of telling the user to do it by hand.
        var retrySteps: [ActionPlanStep] = []
        if response.steps.isEmpty, settings.companionAllowsActions, CompanionPhrases.asksToRetry(text),
           let failed = lastFailedSteps, Date().timeIntervalSince(failed.at) < 300 {
            retrySteps = failed.steps
            reply = CompanionPhrases.retrying(for: text)
            SpeechLogStore.shared.append("Retrying the steps that failed: \(retrySteps.map { "\($0.kind.rawValue)=\($0.value)" })")
        }
        // Typing a message is fine; sending it is the user's call.
        let sendCheck = CompanionPhrases.holdBackSend(response.steps, app: snapshot.activeApplication, request: text, safetyMode: settings.safetyModeEnabled)
        if sendCheck.held != nil, retrySteps.isEmpty {
            reply = CompanionPhrases.typedAskToSend(for: text)
        }
        transcript = ""
        lastResult = reply
        hudState = .success
        refreshHUD()
        let pointed = pointBuddy(for: response, snapshot: snapshot, reply: reply)
        // Timers, reminders, the calendar and files answer with real data
        // ("You have 3 events today: …"), so that result is what gets said.
        let assistantSteps = response.steps.contains { [.timer, .reminder, .calendar, .findFile, .sendMessage].contains($0.kind) }
        let messageSteps = response.steps.contains { $0.kind == .sendMessage }
        // Explaining and researching take a few seconds: say the short
        // reply now, the real answer when it is ready.
        let knowledgeSteps = response.steps.contains { $0.kind == .explain || $0.kind == .research }
        if !assistantSteps {
            speakReply(reply)
        }
        appendCompanionConversation(user: text, assistant: reply)

        var steps = settings.companionAllowsActions ? (retrySteps.isEmpty ? sendCheck.now : retrySteps) : []
        if steps.isEmpty, settings.companionAllowsActions, !request.isInformationQuestion,
           CompanionAnswerCheck.claimsAction(reply), CompanionPhrases.mentionsOpening(reply),
           let app = InstalledAppCatalog.shared.mentionedApp(in: reply)
            ?? InstalledAppCatalog.shared.mentionedApp(in: text + " " + (request.alternateHearing ?? "")) {
            // The model said it would open an app but forgot the step.
            steps = [ActionPlanStep(kind: .openApp, value: app.name)]
            SpeechLogStore.shared.append("Companion promised to open \(app.name) without a step; opening it")
        }
        guard !steps.isEmpty else {
            if request.isInformationQuestion, pointed, !response.goalDone || CompanionAnswerCheck.isHowTo(text) {
                // A how-to with more clicks to come: show the next one after
                // the user clicks this one.
                startWalkthrough(goal: text, firstStep: reply, language: request.language)
            }
            return CompanionTurnOutcome(result: .ok(reply), historyIntent: "Companion: \(reply)", contextIntent: nil, spoken: true)
        }
        if response.requiresConfirmation {
            recordCompanionOutcome(.ok("waiting for the user to confirm"))
            pendingCompanionPlan = PendingCompanionPlan(steps: steps, snapshot: snapshot, expires: Date().addingTimeInterval(90))
            return CompanionTurnOutcome(result: .ok(reply), historyIntent: "Companion: waiting for confirmation", contextIntent: nil, spoken: true)
        }

        if pointed {
            // Let the buddy land before the real pointer moves.
            try? await Task.sleep(for: .milliseconds(650))
        }
        let execution = await executeCompanionSteps(steps, snapshot: snapshot)
        recordCompanionOutcome(execution.result)
        lastFailedSteps = execution.result.success ? nil : (steps, Date())
        if execution.result.success, assistantSteps || knowledgeSteps {
            let said = execution.result.message
            lastResult = said
            refreshHUD()
            speakReply(said)
            if messageSteps {
                pendingCompanionPlan = PendingCompanionPlan(steps: [], snapshot: snapshot, expires: Date().addingTimeInterval(120), sendsMessage: true)
                recordCompanionOutcome(.ok("typed the message; waiting for the user to say send"))
            }
            return CompanionTurnOutcome(result: .ok(said), historyIntent: "Companion: \(steps.map(\.kind.rawValue).joined(separator: ", "))", contextIntent: execution.contextIntent, spoken: true)
        }
        if execution.result.success, let held = sendCheck.held, retrySteps.isEmpty {
            pendingCompanionPlan = PendingCompanionPlan(steps: held, snapshot: snapshot, expires: Date().addingTimeInterval(90))
            recordCompanionOutcome(.ok("typed the message; waiting for the user to say send"))
            return CompanionTurnOutcome(result: .ok(reply), historyIntent: "Companion: typed, asked to send", contextIntent: execution.contextIntent, spoken: true)
        }
        if execution.result.success, !response.goalDone, retrySteps.isEmpty {
            // More to do on a screen the model has not seen yet: keep going.
            let done = steps.map { Self.describe($0, in: snapshot) + " → " + execution.result.message }
            return await drive(goal: text, language: request.language, progress: done, firstContext: execution.contextIntent)
        }
        if execution.result.success {
            return CompanionTurnOutcome(result: .ok(reply), historyIntent: "Companion: \(steps.map(\.kind.rawValue).joined(separator: ", "))", contextIntent: execution.contextIntent, spoken: true)
        }
        return CompanionTurnOutcome(result: execution.result, historyIntent: "Companion: action failed", contextIntent: nil, spoken: false)
    }

    /// The screen as read while the user talked, if it still fits: recent,
    /// and the pointer has not moved to something else ("what is this?").
    private func currentSnapshot() async -> ScreenSnapshot {
        if let prefetched = prefetchedSnapshot {
            prefetchedSnapshot = nil
            let mouse = NSEvent.mouseLocation
            let moved = hypot(mouse.x - prefetched.cursor.x, mouse.y - prefetched.cursor.y)
            if Date().timeIntervalSince(prefetched.at) < 20, moved < 60 {
                return await prefetched.task.value
            }
            prefetched.task.cancel()
        }
        return await screenCollector.collect(includeImage: settings.companionSendsScreenshot)
    }

    // MARK: - Explain and research

    func messageLanguage(for text: String) -> SpokenLanguage {
        settings.companionLanguage == .english ? .english : SpokenLanguage.detect(text)
    }

    private var knowledgeLanguage: (String) -> SpokenLanguage {
        { [settings] text in settings.companionLanguage == .english ? .english : SpokenLanguage.detect(text) }
    }

    private func explainScreen(question: String, snapshot: ScreenSnapshot) async -> CommandResult {
        hudState = .processing
        lastResult = "Reading what's on your screen…"
        refreshHUD()
        let asked = question.isEmpty ? "Explain what is on my screen." : question
        guard let answer = await KnowledgeAssistant.explain(
            question: asked, snapshot: snapshot, language: knowledgeLanguage(asked),
            configuration: settings.companionConfiguration(includeClaudeKey: false)
        ) else {
            return .failed("I couldn't read enough on the screen to explain it.")
        }
        answerCard.show(answer)
        recordKnowledge(answer)
        return .ok(answer.spoken)
    }

    private func research(_ query: String) async -> CommandResult {
        hudState = .processing
        lastResult = "Researching…"
        refreshHUD()
        guard let answer = await KnowledgeAssistant.research(
            query: query, language: knowledgeLanguage(query),
            configuration: settings.companionConfiguration(includeClaudeKey: false)
        ) else {
            return .failed("I couldn't find anything useful on the web about that.")
        }
        SpeechLogStore.shared.append("Research \"\(query)\": \(answer.sources.count) sources (\(answer.sources.map { $0.url.host ?? "" }.joined(separator: ", ")))")
        answerCard.show(answer)
        recordKnowledge(answer)
        return .ok(answer.spoken)
    }

    /// Follow-ups ("what about the price?") need what was found.
    private func recordKnowledge(_ answer: KnowledgeAnswer) {
        guard !companionConversation.isEmpty else { return }
        let summary = String(answer.body.prefix(500))
        companionConversation[companionConversation.count - 1].assistant += "\n" + summary
    }

    // MARK: - Drive: multi-step tasks

    /// Keeps working on a task across screens: look, act, look again, until
    /// the model says it is done (or 7 rounds, or the user presses Escape).
    private func drive(goal: String, language: SpokenLanguage?, progress initial: [String], firstContext: CommandIntent?) async -> CompanionTurnOutcome {
        var progress = initial
        var contextIntent = firstContext
        driveCancelled = false
        startDriveEscapeMonitor()
        defer { stopDriveEscapeMonitor() }
        let brain = CompanionBrain(configuration: settings.companionConfiguration(includeClaudeKey: true))
        SpeechLogStore.shared.append("Drive started: \(goal)")
        hudTask = HUDTask(title: Self.taskTitle(goal), step: lastResult.isEmpty ? "Getting started…" : lastResult, round: 1, maxRounds: 7, status: .running)
        defer {
            if hudTask?.status == .running { hudTask?.status = .stopped }
            refreshHUD()
        }

        for round in 2...7 {
            if Task.isCancelled { return cancelledOutcome() }
            guard !driveCancelled else {
                hudTask?.status = .stopped
                hudTask?.step = "Stopped. Ask again to carry on."
                SpeechLogStore.shared.append("Drive stopped by the user")
                speakReply(CompanionPhrases.stopped(for: goal))
                return CompanionTurnOutcome(result: .ok("Stopped."), historyIntent: "Companion: drive stopped", contextIntent: contextIntent, spoken: true)
            }
            hudState = .processing
            lastResult = "Working on it… (step \(round), Esc to stop)"
            hudTask?.round = round
            if round == 2 { hudTask?.step = "Looking at the screen…" }
            refreshHUD()
            // Let the app open or the page load before looking again.
            try? await Task.sleep(for: .milliseconds(round == 2 ? 1_300 : 800))
            let snapshot = await screenCollector.collect(includeImage: settings.companionSendsScreenshot)
            DebugBridge.saveSnapshot(snapshot, request: "drive round \(round): \(goal)")
            var request = CompanionTurnRequest(
                transcript: goal,
                snapshot: snapshot,
                history: activeCompanionConversation(),
                recentActions: memory.contextSummary,
                allowActions: true
            )
            request.installedApps = CompanionPrompt.installedAppNames()
            if let language { request.language = language }
            request.driveProgress = progress

            let response: CompanionResponse
            do {
                response = try await brain.respond(to: request)
            } catch {
                guard !Task.isCancelled else { return cancelledOutcome() }
                SpeechLogStore.shared.append("Drive: brain failed: \(error.localizedDescription)")
                return CompanionTurnOutcome(result: .failed("I got partway and lost the AI: \(error.localizedDescription)"), historyIntent: "Companion: drive failed", contextIntent: contextIntent, spoken: false)
            }
            SpeechLogStore.shared.append("Drive round \(round) [\(response.backend)]: \(response.reply) steps: \(response.steps.map { "\($0.kind.rawValue)=\($0.value)" }) done: \(response.goalDone)")
            guard !Task.isCancelled, !driveCancelled else { continue }
            if !response.reply.isEmpty {
                hudTask?.step = response.reply
                refreshHUD()
            }

            let sendCheck = CompanionPhrases.holdBackSend(response.steps, app: snapshot.activeApplication, request: goal, safetyMode: settings.safetyModeEnabled)
            let steps = settings.companionAllowsActions ? sendCheck.now : []
            if steps.isEmpty || response.requiresConfirmation {
                if response.requiresConfirmation, !steps.isEmpty {
                    pendingCompanionPlan = PendingCompanionPlan(steps: steps, snapshot: snapshot, expires: Date().addingTimeInterval(90))
                }
                return finishDrive(reply: response.reply, goal: goal, progress: progress, contextIntent: contextIntent)
            }
            if pointBuddy(for: response, snapshot: snapshot, reply: response.reply) {
                try? await Task.sleep(for: .milliseconds(500))
            }
            let execution = await executeCompanionSteps(steps, snapshot: snapshot)
            progress += steps.map { Self.describe($0, in: snapshot) + " → " + execution.result.message }
            if let intent = execution.contextIntent { contextIntent = intent }
            guard execution.result.success else {
                hudTask?.status = .failed
                hudTask?.step = execution.result.message
                recordCompanionOutcome(execution.result)
                lastFailedSteps = (steps, Date())
                return CompanionTurnOutcome(result: execution.result, historyIntent: "Companion: drive step failed", contextIntent: contextIntent, spoken: false)
            }
            if steps.contains(where: { $0.kind == .sendMessage }) {
                pendingCompanionPlan = PendingCompanionPlan(steps: [], snapshot: snapshot, expires: Date().addingTimeInterval(120), sendsMessage: true)
                return finishDrive(reply: execution.result.message, goal: goal, progress: progress, contextIntent: contextIntent)
            }
            if let held = sendCheck.held {
                pendingCompanionPlan = PendingCompanionPlan(steps: held, snapshot: snapshot, expires: Date().addingTimeInterval(90))
                return finishDrive(reply: CompanionPhrases.typedAskToSend(for: goal), goal: goal, progress: progress, contextIntent: contextIntent)
            }
            if response.goalDone {
                return finishDrive(reply: response.reply, goal: goal, progress: progress, contextIntent: contextIntent)
            }
        }
        return finishDrive(reply: CompanionPhrases.tooManySteps(for: goal), goal: goal, progress: progress, contextIntent: contextIntent)
    }

    /// A short title for the task card: the request without "can you" and
    /// the like, first letter capitalised.
    static func taskTitle(_ goal: String) -> String {
        var text = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        for lead in ["can you please ", "could you please ", "can you ", "could you ", "please ", "hey ", "i want you to ", "i need you to "] {
            if text.lowercased().hasPrefix(lead) { text = String(text.dropFirst(lead.count)) }
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " ?.!"))
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private func finishDrive(reply: String, goal: String, progress: [String], contextIntent: CommandIntent?) -> CompanionTurnOutcome {
        let text = reply.isEmpty ? CompanionPhrases.done(for: goal) : reply
        SpeechLogStore.shared.append("Drive finished after \(progress.count) steps: \(text)")
        recordCompanionOutcome(.ok("done: " + progress.joined(separator: "; ")))
        hudTask?.status = pendingCompanionPlan == nil ? .done : .waiting
        hudTask?.step = text
        transcript = ""
        lastResult = text
        hudState = .success
        refreshHUD()
        speakReply(text)
        return CompanionTurnOutcome(result: .ok(text), historyIntent: "Companion: \(progress.count) steps", contextIntent: contextIntent, spoken: true)
    }

    /// "clickElement 12" → "clicked “Send message”" for the model's notes.
    static func describe(_ step: ActionPlanStep, in snapshot: ScreenSnapshot) -> String {
        switch step.kind {
        case .clickElement:
            let label = Int(step.value).flatMap { id in snapshot.elements.first { $0.id == id }?.label } ?? step.value
            return "clicked “\(label)”"
        case .typeText: return "typed “\(step.value)”"
        case .openApp: return "opened \(step.value)"
        case .shortcut: return "pressed \(step.value)"
        case .sendMessage:
            let draft = MessageDraft.parse(step.value)
            return "typed a \(draft?.app.displayName ?? "") message to \(draft?.recipient ?? "")"
        default: return "\(step.kind.rawValue) \(step.value)"
        }
    }

    private func startDriveEscapeMonitor() {
        stopDriveEscapeMonitor()
        driveEscapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return }
            MainActor.assumeIsolated { self?.driveCancelled = true }
        }
    }

    private func stopDriveEscapeMonitor() {
        if let monitor = driveEscapeMonitor { NSEvent.removeMonitor(monitor) }
        driveEscapeMonitor = nil
    }

    // MARK: - Walkthrough: one step per click

    func startWalkthrough(goal: String, firstStep: String, language: SpokenLanguage?) {
        endWalkthrough()
        let guide = CompanionWalkthrough(goal: goal, language: language, shown: [firstStep])
        guide.clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.walkthroughClicked() }
        }
        walkthrough = guide
        restartWalkthroughTimeout()
        SpeechLogStore.shared.append("Walkthrough started: \(goal)")
    }

    func endWalkthrough() {
        guard let guide = walkthrough else { return }
        if let monitor = guide.clickMonitor { NSEvent.removeMonitor(monitor) }
        guide.timeout?.cancel()
        walkthrough = nil
    }

    private func restartWalkthroughTimeout() {
        walkthrough?.timeout?.cancel()
        walkthrough?.timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(90))
            guard !Task.isCancelled else { return }
            self?.endWalkthrough()
        }
    }

    private func walkthroughClicked() {
        guard let guide = walkthrough, !guide.isBusy, !isPushToTalkActive, companionTurnTask == nil else { return }
        guide.isBusy = true
        restartWalkthroughTimeout()
        Task { [weak self] in
            guard let self else { return }
            defer { self.walkthrough?.isBusy = false }
            // Let the click take effect (a menu opens, a page changes).
            try? await Task.sleep(for: .milliseconds(900))
            guard self.walkthrough === guide else { return }
            let snapshot = await self.screenCollector.collect(includeImage: self.settings.companionSendsScreenshot)
            var request = CompanionTurnRequest(
                transcript: guide.goal,
                snapshot: snapshot,
                history: self.activeCompanionConversation(),
                recentActions: "",
                allowActions: false
            )
            if let language = guide.language { request.language = language }
            request.walkthroughProgress = guide.shown
            let brain = CompanionBrain(configuration: self.settings.companionConfiguration(includeClaudeKey: true))
            guard let response = try? await brain.respond(to: request), self.walkthrough === guide else { return }
            SpeechLogStore.shared.append("Walkthrough step \(guide.shown.count + 1): \(response.reply) point: \(response.pointElement) done: \(response.goalDone)")
            guide.shown.append(response.reply)
            self.lastResult = response.reply
            self.hudState = .success
            self.refreshHUD()
            self.pointBuddy(for: response, snapshot: snapshot, reply: response.reply)
            self.speakReply(response.reply)
            // Still pointing at something to click: keep guiding, even if
            // the model already calls it done; it ends on a pointless answer.
            if (response.goalDone && !response.pointsAtSomething) || guide.shown.count >= 8 {
                self.endWalkthrough()
            }
        }
    }

    private func cancelledOutcome() -> CompanionTurnOutcome {
        CompanionTurnOutcome(result: .ok(""), historyIntent: "Companion: interrupted", contextIntent: nil, spoken: true)
    }

    // MARK: - Pointing

    @discardableResult
    private func pointBuddy(for response: CompanionResponse, snapshot: ScreenSnapshot, reply: String) -> Bool {
        let duration = min(14, 4.5 + Double(reply.count) / 14)
        drawOnScreen(for: response, snapshot: snapshot, duration: duration + 2)
        guard settings.cursorAssistantEnabled, let target = snapshot.pointTarget(for: response) else { return false }

        let label = String(target.label.prefix(40))
        refreshHUD()
        cursorAssistantWindow.point(
            at: ScreenGeometry.appKitPoint(fromQuartz: target.point),
            label: label,
            duration: duration
        )
        return true
    }

    /// Circles what the answer is about: the controls the model listed in
    /// `draw` (numbered steps), or else the one it points at.
    private func drawOnScreen(for response: CompanionResponse, snapshot: ScreenSnapshot, duration: TimeInterval) {
        guard settings.cursorAssistantEnabled else { return }
        let rings = snapshot.drawingTargets(for: response).map { ScreenDrawing(frame: Self.appKitRect($0.frame), label: $0.label) }
        guard !rings.isEmpty else { return }
        cursorAssistantWindow.draw(rings, duration: duration)
    }

    /// Quartz (top-left origin) rect → AppKit (bottom-left origin) rect.
    static func appKitRect(_ quartz: CGRect) -> CGRect {
        CGRect(origin: ScreenGeometry.appKitPoint(fromQuartz: CGPoint(x: quartz.minX, y: quartz.maxY)), size: quartz.size)
    }

    // MARK: - Actions

    func executeCompanionSteps(_ steps: [ActionPlanStep], snapshot: ScreenSnapshot) async -> (result: CommandResult, contextIntent: CommandIntent?) {
        var last = CommandResult.ok("")
        var contextIntent: CommandIntent?
        for (index, step) in steps.enumerated() {
            if index > 0 { try? await Task.sleep(for: .milliseconds(220)) }
            if Task.isCancelled { return (.failed("Stopped."), contextIntent) }
            switch step.kind {
            case .explain:
                last = await explainScreen(question: step.value, snapshot: snapshot)
            case .research:
                last = await research(step.value)
            case .sendMessage:
                guard let draft = MessageDraft.parse(step.value) else {
                    return (.failed("I couldn't tell who the message is for."), contextIntent)
                }
                hudState = .processing
                lastResult = "Opening \(draft.recipient) in \(draft.app.displayName)…"
                refreshHUD()
                let language = messageLanguage(for: draft.text)
                switch await MessageSender.shared.prepare(draft) {
                case .success(let typed):
                    last = .ok(CompanionPhrases.typedAskToSend(chat: typed.chat, language: language))
                case .failure(let failure):
                    last = .failed(CompanionPhrases.messageProblem(failure, draft: draft, language: language))
                }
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
        let uzbek = settings.companionLanguage == .uzbekAndEnglish && SpokenLanguage.detect(spoken) == .uzbek
        replySpeaker.speak(spoken, localService: (usesLocalSpeechService || uzbek) ? localVoiceService : nil)
    }

    func previewVoice(_ language: SpokenLanguage) {
        replySpeaker.preview(language: language, localService: localVoiceService)
    }

    // MARK: - Voice print

    var voicePrintActive: Bool {
        settings.voicePrintEnabled && VoicePrint.shared.isEnrolled && VoicePrint.shared.isAvailable
    }

    /// False only when the voice print is on and this audio is someone else.
    func soundsLikeUser(_ wav: Data?, duration: TimeInterval, source: String) async -> Bool {
        guard voicePrintActive else { return true }
        let verdict = await VoicePrint.shared.verify(wav: wav, duration: duration, strictness: settings.voicePrintStrictness)
        switch verdict {
        case .accepted(let score):
            SpeechLogStore.shared.append("Voice print (\(source)): you, \(Int((score * 100).rounded()))%")
        case .rejected(let score):
            SpeechLogStore.shared.append("Voice print (\(source)): not you, \(Int((score * 100).rounded()))% — ignored")
        case .skipped(let reason):
            SpeechLogStore.shared.append("Voice print (\(source)) skipped: \(reason)")
        }
        return verdict.allows
    }

    /// Checks the last few seconds the hands-free recognizer heard.
    func recentSpeechSoundsLikeUser(source: String) async -> Bool {
        guard voicePrintActive else { return true }
        let recent = speechRecognizer.recentAudio.wav(lastSeconds: 4)
        return await soundsLikeUser(recent?.data, duration: recent?.duration ?? 0, source: source)
    }

    /// Hands-free listening hears the room, including VoicePilot's own reply.
    /// True when `text` is most likely that reply coming back.
    func isEchoOfOwnReply(_ text: String) -> Bool {
        if replySpeaker.isSpeaking { return true }
        let sinceReply = Date().timeIntervalSince(replySpeaker.lastFinishedAt)
        if sinceReply < 1.0 { return true }
        guard sinceReply < 30 else { return false }
        let heard = Set(StringNormalizer.normalize(text).split(separator: " "))
        let said = Set(StringNormalizer.normalize(replySpeaker.lastSpokenText).split(separator: " "))
        guard heard.count >= 2, !said.isEmpty else { return false }
        return Double(heard.intersection(said).count) / Double(heard.count) >= 0.7
    }

    // MARK: - Conversation memory

    /// The last 10 minutes of conversation (up to 10 turns), so follow-ups
    /// like "why didn't it play?" or "do that again" have context.
    func activeCompanionConversation() -> [CompanionTurn] {
        companionConversation.removeAll { Date().timeIntervalSince($0.at) > 600 }
        return companionConversation
    }

    func appendCompanionConversation(user: String, assistant: String, outcome: String = "") {
        companionConversation.append(CompanionTurn(user: user, assistant: assistant, outcome: outcome))
        if companionConversation.count > 10 {
            companionConversation.removeFirst(companionConversation.count - 10)
        }
        companionConversationUpdatedAt = Date()
    }

    /// Records what the last turn's actions really did.
    func recordCompanionOutcome(_ result: CommandResult) {
        guard !companionConversation.isEmpty else { return }
        let message = result.message.trimmingCharacters(in: .whitespacesAndNewlines)
        companionConversation[companionConversation.count - 1].outcome = result.success
            ? (message.isEmpty ? "done" : "done: \(message)")
            : "failed: \(message)"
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
    /// Splits off the Enter that would send a typed message, so the user
    /// confirms sending ("yes" / "ha") instead of VoicePilot sending it.
    static func holdBackSend(_ steps: [ActionPlanStep], app: String, request: String, safetyMode: Bool) -> (now: [ActionPlanStep], held: [ActionPlanStep]?) {
        guard safetyMode, let typed = steps.firstIndex(where: { $0.kind == .typeText }) else { return (steps, nil) }
        let sends = steps.indices.filter { $0 > typed && steps[$0].kind == .shortcut && steps[$0].value == "enter" }
        guard !sends.isEmpty else { return (steps, nil) }
        let messagingApps = ["telegram", "whatsapp", "messages", "slack", "discord", "mail", "outlook", "signal", "teams", "messenger", "gmail"]
        let lowered = (app + " " + request).lowercased()
        let messageWords = ["message", "send", "tell ", "reply", "text ", "email", "xabar", "yubor", "yoz", "ayt", "напиши", "отправь", "сообщ"]
        guard messagingApps.contains(where: lowered.contains) || messageWords.contains(where: lowered.contains) else { return (steps, nil) }
        let now = steps.enumerated().filter { !sends.contains($0.offset) }.map(\.element)
        return (now, sends.map { steps[$0] })
    }

    static func typedAskToSend(chat: String, language: SpokenLanguage) -> String {
        switch language {
        case .uzbek: "\(chat) uchun xabarni yozdim. Yuboraymi?"
        case .russian: "Я написал сообщение для \(chat). Отправить?"
        default: "I've typed it to \(chat). Should I send it?"
        }
    }

    static func messageSent(_ result: Result<MessageSender.Typed, MessageSender.Failure>, language: SpokenLanguage) -> String {
        switch result {
        case .success(let typed):
            switch language {
            case .uzbek: return "Yubordim, \(typed.chat)ga."
            case .russian: return "Отправил, \(typed.chat)."
            default: return "Sent to \(typed.chat)."
            }
        case .failure(let failure):
            switch (failure, language) {
            case (.nothingToSend, .uzbek): return "Yuboradigan xabar yo'q, avval yozib olaylik."
            case (.nothingToSend, .russian): return "Нет сообщения для отправки."
            case (.nothingToSend, _): return "There's no message waiting to send."
            case (_, .uzbek): return "Xabar o'zgargan ko'rinadi, shuning uchun yubormadim."
            case (_, .russian): return "Текст сообщения изменился, поэтому я его не отправил."
            default: return "The message box changed, so I didn't send anything."
            }
        }
    }

    static func messageKept(language: SpokenLanguage) -> String {
        switch language {
        case .uzbek: "Mayli, yubormadim. Matn yozilgan holda turibdi."
        case .russian: "Хорошо, не отправляю. Текст остался в поле."
        default: "Okay, I won't send it. The text is still there if you want to change it."
        }
    }

    static func messageProblem(_ failure: MessageSender.Failure, draft: MessageDraft, language: SpokenLanguage) -> String {
        let app = draft.app.displayName
        switch (failure, language) {
        case (.notFound(let name), .uzbek): return "\(app)da \(name) degan chatni topa olmadim. Ismini boshqacha aytib ko'ring."
        case (.notFound(let name), .russian): return "Не нашёл чат \(name) в \(app). Попробуйте назвать иначе."
        case (.notFound(let name), _): return "I couldn't find a chat called \(name) in \(app). Try saying the name the way it's saved."
        case (.existingDraft(let chat), .uzbek): return "\(chat) chatida yuborilmagan matn bor, unga tegmadim."
        case (.existingDraft(let chat), .russian): return "В чате \(chat) уже есть неотправленный текст, я его не трогал."
        case (.existingDraft(let chat), _): return "There's already unsent text in the chat with \(chat), so I left it alone."
        case (.notInstalled, _): return "\(app) isn't installed on this Mac."
        case (.noPermission, _): return "I need Accessibility permission to type messages for you."
        case (.chatDidNotOpen(let chat), _): return "I found \(chat) but the chat didn't open. Please open it and ask me again."
        default: return "I couldn't get \(app) ready to type the message."
        }
    }

    static func typedAskToSend(for request: String) -> String {
        switch SpokenLanguage.detect(request) {
        case .uzbek: "Xabarni yozdim. Yuboraymi?"
        case .russian: "Я написал сообщение. Отправить?"
        default: "I've typed it. Should I send it?"
        }
    }

    /// "Research …", "summarize this page" and the like, recognised without
    /// the planner so the answer starts sooner.
    static func knowledgeStep(for request: String) -> ActionPlanStep? {
        let text = " " + request.lowercased().replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: #"[?.!,]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) + " "
        let research = [" research ", " look up ", " search the web", " search the internet", " find out ", " google ",
                        " internetdan qidir", " internetdan top", " internetdan izla", " найди в интернете", " поищи в интернете"]
        if research.contains(where: text.contains) {
            return ActionPlanStep(kind: .research, value: request.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let explain = [
            " explain this page", " explain this document", " explain this article", " explain this documentation",
            " explain the documentation", " explain what's on my screen", " explain my screen", " explain this code",
            " explain this error", " explain this pdf", " explain this email", " summarize this", " summarise this",
            " summarize the page", " summarize the article", " what is this page about", " what's this page about",
            " what is this article about", " what is this document about", " what's this article about", " tl dr ", " tldr ",
            " read this for me", " bu sahifa nima haqida", " buni tushuntir", " ekranni tushuntir", " hujjatni tushuntir",
            " qisqacha aytib ber", " объясни эту страницу", " о чём эта страница", " кратко перескажи"
        ]
        if explain.contains(where: text.contains) {
            return ActionPlanStep(kind: .explain, value: request.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    static func knowledgeFiller(for request: String, research: Bool) -> String {
        switch SpokenLanguage.detect(request) {
        case .uzbek: research ? "Hozir qidirib ko'raman." : "Hozir o'qib chiqaman."
        case .russian: research ? "Сейчас поищу." : "Сейчас прочитаю."
        default: research ? "Let me look that up." : "Let me read it."
        }
    }

    static func stopped(for request: String) -> String {
        switch SpokenLanguage.detect(request) {
        case .uzbek: "To'xtatdim."
        case .russian: "Остановился."
        default: "Okay, I stopped."
        }
    }

    static func tooManySteps(for request: String) -> String {
        switch SpokenLanguage.detect(request) {
        case .uzbek: "Bir nechta qadam qildim, lekin oxiriga yetmadi. Qolganini ayting."
        case .russian: "Я сделал несколько шагов, но не закончил. Скажите, что дальше."
        default: "I did several steps but couldn't finish. Tell me what's left."
        }
    }

    static func retrying(for request: String) -> String {
        switch SpokenLanguage.detect(request) {
        case .uzbek: "Kechirasiz, ishlamadi. Yana urinib ko'raman."
        case .russian: "Извините, не получилось. Пробую ещё раз."
        default: "Sorry, that didn't work. Let me try again."
        }
    }

    /// "It didn't play", "try again", "fix it", "qayta", "ishlamadi"…
    static func asksToRetry(_ text: String) -> Bool {
        let lowered = " " + text.lowercased().replacingOccurrences(of: "’", with: "'") + " "
        let phrases = [
            "try again", "again", "fix it", "fix that", "fix this", "didn't play", "did not play", "didn't work", "did not work",
            "not working", "doesn't work", "isn't playing", "not playing", "still not", "redo",
            "qayta", "yana bir", "ishlamadi", "o'ynamadi", "qo'ymading", "chalmadi", "chiqmadi", "to'g'irla",
            "еще раз", "ещё раз", "снова", "не работает", "не играет", "исправь"
        ]
        return phrases.contains { lowered.contains($0) }
    }

    /// The reply talks about opening or launching something.
    static func mentionsOpening(_ reply: String) -> Bool {
        let lowered = reply.lowercased()
        return ["open", "launch", "ochib", "ochaman", "ochyapman", "ishga tushir", "открыва", "запуска"].contains { lowered.contains($0) }
    }

    static func isAffirmative(_ text: String) -> Bool {
        let normalized = StringNormalizer.normalize(text)
        let words: Set<String> = ["yes", "yeah", "yep", "sure", "ok", "okay", "do it", "go ahead", "please do", "send it",
                                  "ha", "xa", "xo'p", "xop", "albatta", "mayli", "qil", "bajar", "da", "давай", "да"]
        // "Send" alone is a yes; "send a message to Bobur" is a new request.
        let alone: Set<String> = ["send", "yubor", "yuboring", "yuborgin", "yuboraver", "jo'nat", "jonat", "отправь", "отправляй"]
        let polite = normalized.replacingOccurrences(of: #"\s+(please|iltimos|пожалуйста)$"#, with: "", options: .regularExpression)
        return words.contains(normalized) || alone.contains(polite) || words.contains(where: { normalized.hasPrefix($0 + " ") })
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

/// A step-by-step guide that shows the next click after each click.
@MainActor
final class CompanionWalkthrough {
    let goal: String
    let language: SpokenLanguage?
    var shown: [String]
    var isBusy = false
    var clickMonitor: Any?
    var timeout: Task<Void, Never>?

    init(goal: String, language: SpokenLanguage?, shown: [String]) {
        self.goal = goal
        self.language = language
        self.shown = shown
    }
}
