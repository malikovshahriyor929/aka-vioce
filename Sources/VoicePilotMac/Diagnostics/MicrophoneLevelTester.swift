import AVFoundation
import Foundation

struct MicrophoneLevelTestResult: Sendable {
    let buffersReceived: Bool
    let averageLevel: Double
    let audioEngineStartError: String

    var displayText: String {
        """
        Microphone buffers received: \(buffersReceived ? "YES" : "NO")
        Average level: \(String(format: "%.5f", averageLevel))
        Audio engine start error: \(audioEngineStartError.isEmpty ? "none" : audioEngineStartError)
        """
    }
}

final class MicrophoneLevelAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var bufferCount = 0
    private var levelTotal = 0.0

    func record(buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return }

        var sum = 0.0
        for index in 0..<frameLength {
            sum += Double(abs(channelData[index]))
        }

        lock.lock()
        bufferCount += 1
        levelTotal += sum / Double(frameLength)
        lock.unlock()
    }

    func result(error: String = "") -> MicrophoneLevelTestResult {
        lock.lock()
        let count = bufferCount
        let total = levelTotal
        lock.unlock()

        return MicrophoneLevelTestResult(
            buffersReceived: count > 0,
            averageLevel: count > 0 ? total / Double(count) : 0,
            audioEngineStartError: error
        )
    }
}

enum MicrophoneLevelTester {
    static func run(seconds: Int = 5) async -> MicrophoneLevelTestResult {
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let accumulator = MicrophoneLevelAccumulator()
        let format = inputNode.outputFormat(forBus: 0)

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            accumulator.record(buffer: buffer)
        }

        do {
            engine.prepare()
            try engine.start()
            SpeechLogStore.shared.append("Microphone level test audio engine started")
        } catch {
            inputNode.removeTap(onBus: 0)
            let described = "\(String(describing: type(of: error))) \(error.localizedDescription)"
            SpeechLogStore.shared.append("Microphone level test audio engine error: \(described)")
            return accumulator.result(error: described)
        }

        try? await Task.sleep(for: .seconds(seconds))
        engine.stop()
        inputNode.removeTap(onBus: 0)

        let result = accumulator.result()
        SpeechLogStore.shared.append("Microphone level test complete: \(result.displayText.replacingOccurrences(of: "\n", with: " | "))")
        return result
    }
}
