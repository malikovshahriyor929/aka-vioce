import Foundation
import AVFoundation

/// Captures microphone audio and emits one WAV per spoken utterance.
///
/// The local STT service transcribes whole utterances rather than a live
/// stream, so speech has to be segmented here: audio is buffered while the
/// user talks and flushed once they stop.
@MainActor
final class UtteranceRecorder {
    struct Tuning {
        /// RMS above this counts as speech. Chosen well above room tone but
        /// below normal speaking level at a typical laptop mic distance.
        var speechThreshold: Float = 0.012
        /// Silence needed to consider an utterance finished.
        var trailingSilence: TimeInterval = 0.9
        /// Utterances shorter than this are noise, not commands.
        var minimumSpeech: TimeInterval = 0.35
        /// Hard cap so a stuck microphone cannot buffer forever.
        var maximumUtterance: TimeInterval = 15
    }

    enum RecorderError: LocalizedError {
        case engineFailed(String)
        case converterUnavailable

        var errorDescription: String? {
            switch self {
            case .engineFailed(let detail): "Audio engine error: \(detail)"
            case .converterUnavailable: "Could not convert microphone audio to 16 kHz mono."
            }
        }
    }

    /// Sample rate the STT model expects.
    private static let targetSampleRate: Double = 16_000

    var tuning = Tuning()
    var onUtterance: ((Data) -> Void)?
    private(set) var isRunning = false

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var samples: [Int16] = []
    private var speechSamples = 0
    private var silenceSamples = 0
    private var hasSpeech = false

    func start() throws {
        guard !isRunning else { return }
        reset()

        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard let targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.targetSampleRate, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw RecorderError.converterUnavailable
        }
        self.converter = converter

        input.removeTap(onBus: 0)
        // The tap runs on a realtime audio thread, so its block must not be
        // MainActor-isolated: touching actor state there traps at runtime.
        // Conversion happens off-actor and only the samples hop to the actor.
        input.installTap(
            onBus: 0,
            bufferSize: 2048,
            format: inputFormat,
            block: Self.makeTapHandler(converter: converter, targetFormat: targetFormat) { [weak self] samples in
                Task { @MainActor in self?.consume(samples) }
            }
        )

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw RecorderError.engineFailed(error.localizedDescription)
        }
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        converter = nil
        isRunning = false
        reset()
    }

    private func reset() {
        samples.removeAll(keepingCapacity: true)
        speechSamples = 0
        silenceSamples = 0
        hasSpeech = false
    }

    /// Not private so a test can invoke it off the main thread, which is the
    /// condition that previously trapped.
    nonisolated static func makeTapHandler(
        converter: AVAudioConverter,
        targetFormat: AVAudioFormat,
        onSamples: @escaping @Sendable ([Int16]) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let converted = convert(buffer: buffer, using: converter, to: targetFormat) else { return }
            onSamples(converted)
        }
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

    private func consume(_ chunk: [Int16]) {
        guard isRunning, !chunk.isEmpty else { return }
        samples.append(contentsOf: chunk)

        let rms = Self.rms(chunk)
        let isSpeech = rms >= tuning.speechThreshold
        if isSpeech {
            hasSpeech = true
            speechSamples += chunk.count
            silenceSamples = 0
        } else if hasSpeech {
            silenceSamples += chunk.count
        } else {
            // Drop leading room tone so the utterance starts at the voice.
            samples.removeAll(keepingCapacity: true)
        }

        let seconds = { (count: Int) in Double(count) / Self.targetSampleRate }
        let silenceReached = hasSpeech && seconds(silenceSamples) >= tuning.trailingSilence
        let tooLong = seconds(samples.count) >= tuning.maximumUtterance
        guard silenceReached || tooLong else { return }

        let speechDuration = seconds(speechSamples)
        let payload = samples
        reset()
        guard speechDuration >= tuning.minimumSpeech else { return }
        onUtterance?(Self.wavData(from: payload, sampleRate: Int(Self.targetSampleRate)))
    }

    private nonisolated static func rms(_ chunk: [Int16]) -> Float {
        guard !chunk.isEmpty else { return 0 }
        var sum: Double = 0
        for sample in chunk {
            let value = Double(sample) / 32768
            sum += value * value
        }
        return Float((sum / Double(chunk.count)).squareRoot())
    }

    /// Minimal 16-bit PCM WAV container; the service reads this directly.
    nonisolated static func wavData(from samples: [Int16], sampleRate: Int) -> Data {
        let bytesPerSample = 2
        let dataBytes = samples.count * bytesPerSample
        var data = Data(capacity: 44 + dataBytes)

        func appendASCII(_ text: String) { data.append(contentsOf: Array(text.utf8)) }
        func appendUInt32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func appendUInt16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }

        appendASCII("RIFF")
        appendUInt32(UInt32(36 + dataBytes))
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendUInt32(16)
        appendUInt16(1)  // PCM
        appendUInt16(1)  // mono
        appendUInt32(UInt32(sampleRate))
        appendUInt32(UInt32(sampleRate * bytesPerSample))
        appendUInt16(UInt16(bytesPerSample))
        appendUInt16(16)
        appendASCII("data")
        appendUInt32(UInt32(dataBytes))
        for sample in samples {
            withUnsafeBytes(of: sample.littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }
}
