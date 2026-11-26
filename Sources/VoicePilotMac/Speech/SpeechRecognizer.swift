import Foundation
import AVFoundation
import Speech
import Combine

@MainActor
final class SpeechRecognizer: ObservableObject {
    @Published private(set) var state: SpeechState = .idle
    @Published private(set) var partialTranscript = ""
    @Published private(set) var finalTranscript = ""
    @Published private(set) var lastError = ""
    @Published private(set) var lastAudioEngineError = ""
    @Published private(set) var lastRecognizerAvailability = "Unknown"
    @Published private(set) var lastStartListeningTimestamp: Date?
    @Published private(set) var lastStopListeningTimestamp: Date?
    @Published private(set) var isAudioEngineRunning = false
    @Published private(set) var recognitionTaskActive = false
    @Published private(set) var selectedLocaleIdentifier = "Unknown"
    @Published private(set) var recognizerAvailable = false
    @Published private(set) var lastStopReason = "Never started"

    var onFinalTranscript: ((String) -> Void)?
    /// The last few seconds the microphone heard, for the voice print.
    let recentAudio = RecentAudio()

    private var recognizer: SFSpeechRecognizer?
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var isStoppingIntentionally = false
    private var recognitionSessionID: UInt = 0

    init(locale: Locale = Locale(identifier: "en_US")) {
        let selected = Self.makeRecognizer(preferredLocale: locale)
        recognizer = selected.recognizer
        selectedLocaleIdentifier = selected.localeIdentifier
        recognizerAvailable = selected.recognizer?.isAvailable ?? false
        lastRecognizerAvailability = recognizerAvailable ? "Available" : "Unavailable"
    }

    @discardableResult
    func start() async -> Bool {
        log("Start Listening requested")
        guard !state.isListening, audioEngine == nil, recognitionTask == nil else {
            log("Start ignored because recognizer is already active")
            return state.isListening
        }
        recognitionSessionID &+= 1
        let sessionID = recognitionSessionID
        isStoppingIntentionally = false
        lastError = ""
        lastAudioEngineError = ""
        lastStopReason = ""
        lastStartListeningTimestamp = Date()
        state = .requestingPermission

        log("Permission states at start - Speech auth: \(SFSpeechRecognizer.authorizationStatus().rawValue), Mic auth: \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)")

        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            fail("Speech recognition permission is required. Enable it in System Settings -> Privacy & Security -> Speech Recognition.")
            return false
        }

        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            fail("Microphone permission is required. Enable it in System Settings -> Privacy & Security -> Microphone.")
            return false
        }

        if recognizer == nil {
            let selected = Self.makeRecognizer(preferredLocale: Locale(identifier: "en_US"))
            recognizer = selected.recognizer
            selectedLocaleIdentifier = selected.localeIdentifier
        }

        guard let recognizer else {
            fail("Speech recognizer is unavailable.")
            return false
        }

        recognizerAvailable = recognizer.isAvailable
        lastRecognizerAvailability = recognizerAvailable ? "Available" : "Unavailable"
        log("Selected locale: \(selectedLocaleIdentifier)")
        log("Recognizer availability: \(self.lastRecognizerAvailability)")
        guard recognizerAvailable else {
            fail("Speech recognizer unavailable for locale \(selectedLocaleIdentifier)")
            return false
        }

        let engine = AVAudioEngine()
        log("AVAudioEngine created")
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = false
        request.contextualStrings = Self.commandVocabulary

        let inputNode = engine.inputNode
        log("Input node acquired")
        let format = inputNode.outputFormat(forBus: 0)
        log("Input format: \(format)")
        inputNode.removeTap(onBus: 0)
        log("Old input tap removed")
        recentAudio.prepare(for: format)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.makeAudioTapHandler(request: request, recentAudio: recentAudio))
        log("New input tap installed")

        engine.prepare()
        log("audioEngine.prepare()")

        do {
            try engine.start()
            isAudioEngineRunning = engine.isRunning
            log("audioEngine.start() succeeded. Running: \(engine.isRunning)")
        } catch {
            inputNode.removeTap(onBus: 0)
            lastAudioEngineError = error.localizedDescription
            log("Audio engine error: \(Self.describe(error))")
            fail("Audio engine error: \(Self.describe(error))")
            return false
        }

        audioEngine = engine
        recognitionRequest = request
        partialTranscript = ""
        finalTranscript = ""
        state = .listening

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                guard self.recognitionSessionID == sessionID else {
                    self.log("Ignored callback from stale recognition session \(sessionID)")
                    return
                }
                self.log("Recognition callback invoked. result: \(result == nil ? "nil" : "present"), error: \(error == nil ? "nil" : "present")")
                if let result {
                    let transcript = result.bestTranscription.formattedString
                    self.log("Transcript received: \(transcript). isFinal: \(result.isFinal)")
                    self.partialTranscript = transcript
                    if result.isFinal {
                        self.log("Final transcript received: \(transcript)")
                        self.finalTranscript = transcript
                        self.onFinalTranscript?(transcript)
                    }
                }

                if let error {
                    if self.isStoppingIntentionally {
                        return
                    }
                    let described = Self.describe(error)
                    VoicePilotLog.speech.error("Speech recognition failed: \(described)")
                    self.log("Recognition task error: \(described)")
                    self.fail("Speech error: \(described)")
                    self.stop(resetToIdle: false)
                }
            }
        }
        recognitionTaskActive = recognitionTask != nil
        log("Recognition task created: \(self.recognitionTaskActive)")
        return state.isListening
    }

    func stop() {
        stop(resetToIdle: true)
    }

    func resetTranscriptBuffer() {
        partialTranscript = ""
        finalTranscript = ""
    }

    private func stop(resetToIdle: Bool) {
        log("Stop requested. resetToIdle: \(resetToIdle)")
        recognitionSessionID &+= 1
        isStoppingIntentionally = true
        lastStopListeningTimestamp = Date()
        lastStopReason = resetToIdle ? "User requested stop or restart" : "Unexpected stop after error"
        if state.isListening {
            state = .stopping
        }
        recognitionRequest?.endAudio()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        isAudioEngineRunning = audioEngine?.isRunning ?? false
        recognitionTask?.cancel()
        recognitionTaskActive = false
        recognitionTask = nil
        recognitionRequest = nil
        audioEngine = nil
        if resetToIdle, case .stopping = state {
            state = .idle
        }
        log("Stop completed. Reason: \(lastStopReason)")
    }

    func restart() async {
        stop()
        try? await Task.sleep(for: .milliseconds(250))
        await start()
    }

    private func fail(_ message: String) {
        lastError = message
        state = .failed(message)
        isAudioEngineRunning = audioEngine?.isRunning ?? false
        recognitionTaskActive = recognitionTask != nil
        log(message)
    }

    private func log(_ message: String) {
        VoicePilotLog.speech.info("\(message)")
        SpeechLogStore.shared.append(message)
    }

    private nonisolated static func makeAudioTapHandler(request: SFSpeechAudioBufferRecognitionRequest, recentAudio: RecentAudio) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request.append(buffer)
            recentAudio.append(buffer)
        }
    }

    private static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code) \(nsError.localizedDescription)"
    }

    // Biases en_US recognition toward the command vocabulary, including app
    // names and Uzbek command words the recognizer would otherwise mangle.
    private static let commandVocabulary: [String] = [
        "Safari", "Google Chrome", "Chrome", "Finder", "Terminal", "Spotify",
        "Visual Studio Code", "VS Code", "Xcode", "Notes", "TextEdit", "Mail",
        "Messages", "Calendar", "Reminders", "Calculator", "Music", "Photos",
        "Preview", "System Settings", "OneDesk",
        "open", "close", "scroll down", "scroll up", "new tab", "close tab",
        "copy", "paste", "save", "undo", "type", "search", "click",
        "play", "pause", "resume", "next", "previous", "stop listening",
        "full screen", "minimize",
        "och", "yop", "ochib ber", "pastga", "tepaga", "pastga scroll",
        "tepaga scroll", "yoz", "qidir", "to'xta", "bekor qil", "saqla",
        "orqaga qaytar", "sozlamalar", "keyingisi", "ikkinchisi", "birinchisi",
        "qo'shiq", "musiqa"
    ]

    private static func makeRecognizer(preferredLocale: Locale) -> (recognizer: SFSpeechRecognizer?, localeIdentifier: String) {
        let enUS = Locale(identifier: "en_US")
        if let recognizer = SFSpeechRecognizer(locale: enUS), recognizer.isAvailable {
            return (recognizer, enUS.identifier)
        }

        if let recognizer = SFSpeechRecognizer(locale: preferredLocale), recognizer.isAvailable {
            return (recognizer, preferredLocale.identifier)
        }

        let current = Locale.current
        if let recognizer = SFSpeechRecognizer(locale: current) {
            return (recognizer, current.identifier)
        }

        let fallback = SFSpeechRecognizer()
        return (fallback, fallback?.locale.identifier ?? "system-default")
    }
}

/// A rolling window of what the microphone heard, kept as 16 kHz mono PCM so
/// the voice print can check who said the last thing. Written from the
/// realtime audio thread, read from the main actor.
final class RecentAudio: @unchecked Sendable {
    private static let sampleRate = 16_000
    private static let capacity = sampleRate * 8

    private let lock = NSLock()
    private var samples: [Int16] = []
    private var converter: AVAudioConverter?
    private var targetFormat: AVAudioFormat?

    func prepare(for format: AVAudioFormat) {
        lock.lock()
        defer { lock.unlock() }
        samples.removeAll(keepingCapacity: true)
        targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Self.sampleRate), channels: 1, interleaved: true)
        converter = targetFormat.flatMap { AVAudioConverter(from: format, to: $0) }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard let converter, let targetFormat else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * targetFormat.sampleRate / buffer.format.sampleRate) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = output.int16ChannelData else { return }
        samples.append(contentsOf: UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
        if samples.count > Self.capacity {
            samples.removeFirst(samples.count - Self.capacity)
        }
    }

    /// The last `seconds` as a WAV file, or nil when there is too little.
    func wav(lastSeconds seconds: Double) -> (data: Data, duration: TimeInterval)? {
        lock.lock()
        let count = min(samples.count, Int(seconds * Double(Self.sampleRate)))
        let slice = Array(samples.suffix(count))
        lock.unlock()
        guard count >= Self.sampleRate / 2 else { return nil }
        return (UtteranceRecorder.wavData(from: slice, sampleRate: Self.sampleRate), Double(count) / Double(Self.sampleRate))
    }
}
