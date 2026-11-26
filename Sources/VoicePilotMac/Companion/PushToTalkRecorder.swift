import AVFoundation
import Foundation
import Speech

/// Records while the push-to-talk keys are held.
///
/// One microphone tap feeds three consumers at once: a live level for the
/// cursor waveform, Apple Speech for an instant transcript, and 16 kHz PCM
/// for the local Uzbek recogniser. Whichever transcript is better wins on
/// release, so a missing voice service never leaves the user unheard.
@MainActor
final class PushToTalkRecorder {
    struct Capture: Sendable {
        var wav: Data?
        var appleTranscript: String
        /// Apple's average word confidence (0 when unknown). Low when the
        /// user spoke Uzbek to the English recognizer.
        var appleConfidence: Float = 0
        /// What the on-device recognizer taught Uzbek names heard.
        var namesTranscript = ""
        var duration: TimeInterval
        var peakLevel: Float

        static let empty = Capture(wav: nil, appleTranscript: "", duration: 0, peakLevel: 0)
    }

    enum RecorderError: LocalizedError {
        case noInput
        case converterUnavailable
        case engineFailed(String)

        var errorDescription: String? {
            switch self {
            case .noInput: "No microphone input is available."
            case .converterUnavailable: "Could not convert microphone audio to 16 kHz mono."
            case .engineFailed(let detail): "Microphone could not start: \(detail)"
            }
        }
    }

    private static let targetSampleRate: Double = 16_000
    private static let maximumSamples = Int(targetSampleRate * 90)

    var onLevel: ((Float) -> Void)?
    var onPartialTranscript: ((String) -> Void)?
    private(set) var isRecording = false

    private var engine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var samples: [Int16] = []
    private var latestTranscript = ""
    private var finalTranscript: String?
    private var finalConfidence: Float = 0
    private var namesRequest: SFSpeechAudioBufferRecognitionRequest?
    private var namesTask: SFSpeechRecognitionTask?
    private var namesTranscript = ""
    private var namesFinal = false
    private var finalWaiter: CheckedContinuation<Void, Never>?
    private var startedAt = Date()
    private var peak: Float = 0
    private var session = 0
    private var capturesWAV = false
    private var usesVoiceProcessing = false
    private var configurationObserver: NSObjectProtocol?

    func start(
        useAppleSpeech: Bool,
        captureWAV: Bool,
        localeIdentifier: String,
        contextualStrings: [String] = [],
        namesModel: SFSpeechLanguageModel.Configuration? = nil
    ) throws {
        cancel()
        session &+= 1
        let session = session
        capturesWAV = captureWAV

        // One engine is kept between turns: setting up voice processing takes
        // most of a second, which would clip the first words.
        let engine = self.engine ?? AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        let setupStarted = Date()
        // Echo cancellation + noise suppression + Siri-style ducking, so only
        // the user's voice is heard, not music, videos or our own replies.
        usesVoiceProcessing = MicrophoneCleanup.enable(on: input, duckOthers: true)
        let nativeFormat = input.outputFormat(forBus: 0)
        guard nativeFormat.sampleRate > 0, nativeFormat.channelCount > 0 else { throw RecorderError.noInput }
        // Voice processing can expose several mic channels; the first one
        // carries the cleaned voice.
        guard let inputFormat = AVAudioFormat(standardFormatWithSampleRate: nativeFormat.sampleRate, channels: 1) else {
            throw RecorderError.noInput
        }

        var converter: AVAudioConverter?
        var targetFormat: AVAudioFormat?
        if captureWAV {
            guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.targetSampleRate, channels: 1, interleaved: true),
                  let made = AVAudioConverter(from: inputFormat, to: format) else {
                throw RecorderError.converterUnavailable
            }
            converter = made
            targetFormat = format
        }

        var request: SFSpeechAudioBufferRecognitionRequest?
        var recognizer: SFSpeechRecognizer?
        if useAppleSpeech, SFSpeechRecognizer.authorizationStatus() == .authorized {
            let candidate = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)) ?? SFSpeechRecognizer()
            if let candidate, candidate.isAvailable {
                let made = SFSpeechAudioBufferRecognitionRequest()
                made.shouldReportPartialResults = true
                made.addsPunctuation = true
                // App and brand names said inside Uzbek sentences.
                made.contextualStrings = Array(contextualStrings.prefix(100))
                request = made
                recognizer = candidate
            }
        }

        input.removeTap(onBus: 0)
        input.installTap(
            onBus: 0,
            bufferSize: 1024,
            format: nativeFormat,
            block: Self.makeTap(request: request, namesRequest: Self.makeNamesRequest(request != nil ? namesModel : nil, names: contextualStrings), monoFormat: inputFormat, converter: converter, targetFormat: targetFormat) { [weak self] chunk, level in
                Task { @MainActor in self?.consume(chunk, level: level, session: session) }
            }
        )
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            self.engine = nil
            throw RecorderError.engineFailed(error.localizedDescription)
        }

        self.engine = engine
        recognitionRequest = request
        namesRequest = Self.pendingNamesRequest
        Self.pendingNamesRequest = nil
        if let namesRequest, let onDevice = SFSpeechRecognizer(locale: Locale(identifier: "en_US")) {
            namesTask = onDevice.recognitionTask(with: namesRequest) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let isFinal = (result?.isFinal ?? false) || error != nil
                Task { @MainActor in
                    guard let self, self.session == session else { return }
                    if let text, !text.isEmpty { self.namesTranscript = text }
                    if isFinal { self.namesFinal = true }
                }
            }
        }
        if let request, let recognizer {
            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal ?? false
                let segments = result?.bestTranscription.segments ?? []
                let confidence = isFinal && !segments.isEmpty
                    ? segments.map(\.confidence).reduce(0, +) / Float(segments.count)
                    : 0
                let failure = error.map { ($0 as NSError).localizedDescription }
                Task { @MainActor in
                    self?.handleRecognition(text: text, isFinal: isFinal, confidence: confidence, failure: failure, session: session)
                }
            }
        }
        startedAt = Date()
        isRecording = true
        let setupMilliseconds = Int(Date().timeIntervalSince(setupStarted) * 1000)
        SpeechLogStore.shared.append("Push-to-talk mic ready in \(setupMilliseconds) ms (voice processing \(usesVoiceProcessing ? "on" : "off"), \(nativeFormat.channelCount) ch)")
    }

    /// Stops recording and returns what was heard. Waits briefly for Apple
    /// Speech to settle its final transcript.
    /// `finalWait`: how long to wait for Apple's final transcript. It nearly
    /// always equals the last partial one, so a short wait is enough unless
    /// its confidence is needed.
    func finish(finalWait: TimeInterval = 0.6) async -> Capture {
        guard isRecording else { return .empty }
        isRecording = false
        let duration = Date().timeIntervalSince(startedAt)
        stopEngine()

        namesRequest?.endAudio()
        if let request = recognitionRequest {
            request.endAudio()
            if finalTranscript == nil {
                await waitForFinalTranscript(timeout: finalWait)
            }
        }
        // The names hearing usually settles at the same time; give it a beat.
        if namesRequest != nil, !namesFinal {
            try? await Task.sleep(for: .milliseconds(250))
        }
        let transcript = (finalTranscript ?? latestTranscript).trimmingCharacters(in: .whitespacesAndNewlines)
        let wav = capturesWAV && !samples.isEmpty
            ? UtteranceRecorder.wavData(from: samples, sampleRate: Int(Self.targetSampleRate))
            : nil
        var capture = Capture(wav: wav, appleTranscript: transcript, appleConfidence: finalConfidence, duration: duration, peakLevel: peak)
        capture.namesTranscript = namesTranscript
        if usesVoiceProcessing, duration > 1.5, peak < 0.02, transcript.isEmpty {
            // Some audio setups return silence with voice processing on.
            MicrophoneCleanup.disableAfterSilence()
        }
        teardown()
        return capture
    }

    func cancel() {
        isRecording = false
        stopEngine()
        teardown()
    }

    private func stopEngine() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    /// Sets the microphone up ahead of the first push-to-talk.
    func prewarm() {
        guard engine == nil, !isRecording else { return }
        let made = AVAudioEngine()
        MicrophoneCleanup.enable(on: made.inputNode, duckOthers: true)
        made.prepare()
        engine = made
        if configurationObserver == nil {
            // A new microphone or headphones means a new audio setup.
            configurationObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isRecording else { return }
                    self.engine = nil
                }
            }
        }
    }


    private func teardown() {
        session &+= 1
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        namesRequest?.endAudio()
        namesTask?.cancel()
        namesTask = nil
        namesRequest = nil
        namesTranscript = ""
        namesFinal = false
        samples = []
        latestTranscript = ""
        finalTranscript = nil
        finalConfidence = 0
        peak = 0
        resumeWaiter()
    }

    private func consume(_ chunk: [Int16]?, level: Float, session: Int) {
        guard session == self.session, isRecording else { return }
        if let chunk, samples.count < Self.maximumSamples {
            samples.append(contentsOf: chunk)
        }
        peak = max(peak, level)
        onLevel?(level)
    }

    private func handleRecognition(text: String?, isFinal: Bool, confidence: Float, failure: String?, session: Int) {
        guard session == self.session else { return }
        if let text, !text.isEmpty {
            latestTranscript = text
            if isRecording { onPartialTranscript?(text) }
        }
        if let failure, latestTranscript.isEmpty {
            SpeechLogStore.shared.append("Push-to-talk Apple Speech ended without text: \(failure)")
        }
        if isFinal || failure != nil {
            finalTranscript = latestTranscript
            if isFinal { finalConfidence = confidence }
            resumeWaiter()
        }
    }

    private func waitForFinalTranscript(timeout: TimeInterval) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            finalWaiter = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                self?.resumeWaiter()
            }
        }
    }

    private func resumeWaiter() {
        finalWaiter?.resume()
        finalWaiter = nil
    }

    // MARK: - Realtime tap (runs off the main actor)

    /// A second, on-device request tuned with VoicePilot's names model.
    private static var pendingNamesRequest: SFSpeechAudioBufferRecognitionRequest?

    private static func makeNamesRequest(_ model: SFSpeechLanguageModel.Configuration?, names: [String]) -> SFSpeechAudioBufferRecognitionRequest? {
        pendingNamesRequest = nil
        guard let model, SFSpeechRecognizer(locale: Locale(identifier: "en_US"))?.supportsOnDeviceRecognition == true else { return nil }
        let made = SFSpeechAudioBufferRecognitionRequest()
        made.requiresOnDeviceRecognition = true
        made.customizedLanguageModel = model
        made.shouldReportPartialResults = true
        made.contextualStrings = Array(names.prefix(100))
        pendingNamesRequest = made
        return made
    }

    private nonisolated static func makeTap(
        request: SFSpeechAudioBufferRecognitionRequest?,
        namesRequest: SFSpeechAudioBufferRecognitionRequest?,
        monoFormat: AVAudioFormat,
        converter: AVAudioConverter?,
        targetFormat: AVAudioFormat?,
        onChunk: @escaping @Sendable ([Int16]?, Float) -> Void
    ) -> AVAudioNodeTapBlock {
        { rawBuffer, _ in
            guard let buffer = firstChannel(of: rawBuffer, as: monoFormat) else { return }
            request?.append(buffer)
            namesRequest?.append(buffer)
            let level = Self.level(of: buffer)
            var converted: [Int16]?
            if let converter, let targetFormat {
                converted = Self.convert(buffer: buffer, using: converter, to: targetFormat)
            }
            onChunk(converted, level)
        }
    }

    /// The first channel as a mono buffer (voice processing may deliver more).
    nonisolated static func firstChannel(of buffer: AVAudioPCMBuffer, as mono: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format.channelCount == 1, buffer.format.commonFormat == .pcmFormatFloat32 { return buffer }
        guard let source = buffer.floatChannelData,
              let output = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
              let destination = output.floatChannelData else { return nil }
        output.frameLength = buffer.frameLength
        destination[0].update(from: source[0], count: Int(buffer.frameLength))
        return output
    }

    /// Loudness mapped to 0...1 on a dB scale, which tracks how loud speech
    /// feels better than raw RMS does.
    nonisolated static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let count = Int(buffer.frameLength)
        let samples = channels[0]
        var sum: Float = 0
        for index in 0..<count {
            sum += samples[index] * samples[index]
        }
        let rms = (sum / Float(count)).squareRoot()
        let decibels = 20 * log10(max(rms, 0.000_001))
        return min(1, max(0, (decibels + 55) / 45))
    }

    private nonisolated static func convert(buffer: AVAudioPCMBuffer, using converter: AVAudioConverter, to format: AVAudioFormat) -> [Int16]? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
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
        guard error == nil, let channel = output.int16ChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
    }
}

/// Apple's voice processing on a microphone: echo cancellation (what the
/// Mac itself plays, VoicePilot's replies included, is removed from what the
/// mic hears), background noise suppression, and Siri-style ducking of other
/// apps' audio while the user talks. It also lets the user pick the system
/// "Voice Isolation" mic mode, which filters out other people's voices.
enum MicrophoneCleanup {
    private static let disabledKey = "microphone.voiceProcessingDisabled"

    static var isAllowed: Bool {
        !UserDefaults.standard.bool(forKey: disabledKey)
    }

    @discardableResult
    static func enable(on input: AVAudioInputNode, duckOthers: Bool) -> Bool {
        guard isAllowed else { return false }
        do {
            if !input.isVoiceProcessingEnabled {
                try input.setVoiceProcessingEnabled(true)
            }
            input.voiceProcessingOtherAudioDuckingConfiguration = AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                enableAdvancedDucking: false,
                duckingLevel: duckOthers ? .max : .min
            )
            return true
        } catch {
            SpeechLogStore.shared.append("Microphone voice processing unavailable: \(error.localizedDescription)")
            return false
        }
    }

    static func disableAfterSilence() {
        UserDefaults.standard.set(true, forKey: disabledKey)
        SpeechLogStore.shared.append("Microphone voice processing gave silence; turned it off for this Mac")
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: disabledKey)
    }
}
