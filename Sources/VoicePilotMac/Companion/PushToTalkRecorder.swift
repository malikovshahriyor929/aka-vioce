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
    private var finalWaiter: CheckedContinuation<Void, Never>?
    private var startedAt = Date()
    private var peak: Float = 0
    private var session = 0
    private var capturesWAV = false

    func start(useAppleSpeech: Bool, captureWAV: Bool, localeIdentifier: String) throws {
        cancel()
        session &+= 1
        let session = session
        capturesWAV = captureWAV

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else { throw RecorderError.noInput }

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
                request = made
                recognizer = candidate
            }
        }

        input.removeTap(onBus: 0)
        input.installTap(
            onBus: 0,
            bufferSize: 1024,
            format: inputFormat,
            block: Self.makeTap(request: request, converter: converter, targetFormat: targetFormat) { [weak self] chunk, level in
                Task { @MainActor in self?.consume(chunk, level: level, session: session) }
            }
        )
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw RecorderError.engineFailed(error.localizedDescription)
        }

        self.engine = engine
        recognitionRequest = request
        if let request, let recognizer {
            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal ?? false
                let failure = error.map { ($0 as NSError).localizedDescription }
                Task { @MainActor in
                    self?.handleRecognition(text: text, isFinal: isFinal, failure: failure, session: session)
                }
            }
        }
        startedAt = Date()
        isRecording = true
    }

    /// Stops recording and returns what was heard. Waits briefly for Apple
    /// Speech to settle its final transcript.
    func finish() async -> Capture {
        guard isRecording else { return .empty }
        isRecording = false
        let duration = Date().timeIntervalSince(startedAt)
        stopEngine()

        if let request = recognitionRequest {
            request.endAudio()
            if finalTranscript == nil {
                await waitForFinalTranscript(timeout: 1.6)
            }
        }
        let transcript = (finalTranscript ?? latestTranscript).trimmingCharacters(in: .whitespacesAndNewlines)
        let wav = capturesWAV && !samples.isEmpty
            ? UtteranceRecorder.wavData(from: samples, sampleRate: Int(Self.targetSampleRate))
            : nil
        let capture = Capture(wav: wav, appleTranscript: transcript, duration: duration, peakLevel: peak)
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
        self.engine = nil
    }

    private func teardown() {
        session &+= 1
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        samples = []
        latestTranscript = ""
        finalTranscript = nil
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

    private func handleRecognition(text: String?, isFinal: Bool, failure: String?, session: Int) {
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

    private nonisolated static func makeTap(
        request: SFSpeechAudioBufferRecognitionRequest?,
        converter: AVAudioConverter?,
        targetFormat: AVAudioFormat?,
        onChunk: @escaping @Sendable ([Int16]?, Float) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request?.append(buffer)
            let level = Self.level(of: buffer)
            var converted: [Int16]?
            if let converter, let targetFormat {
                converted = Self.convert(buffer: buffer, using: converter, to: targetFormat)
            }
            onChunk(converted, level)
        }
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
