import AVFoundation
import XCTest
@testable import VoicePilotMac

@MainActor
final class VoicePrintTests: XCTestCase {
    func testCombineAndSimilarity() throws {
        let a: [Float] = [1, 0, 0]
        let b: [Float] = [0.8, 0.6, 0]
        XCTAssertEqual(VoicePrint.similarity(a, a), 1, accuracy: 1e-6)
        XCTAssertEqual(VoicePrint.similarity(a, b), 0.8, accuracy: 1e-6)
        XCTAssertEqual(VoicePrint.similarity(a, [0, 1, 0]), 0, accuracy: 1e-6)
        let combined = try XCTUnwrap(VoicePrint.combine([a, b]))
        XCTAssertEqual(combined.embedding.reduce(0) { $0 + $1 * $1 }, 1, accuracy: 1e-5)
        XCTAssertEqual(combined.consistency, 0.8, accuracy: 1e-6)
        XCTAssertNil(VoicePrint.combine([a, [1, 0]]))
    }

    func testThresholdFollowsConsistencyWithinBounds() {
        XCTAssertEqual(VoicePrint.threshold(consistency: 0.9, strictness: .normal), 0.55, accuracy: 1e-9)
        XCTAssertEqual(VoicePrint.threshold(consistency: 0.68, strictness: .normal), 0.53, accuracy: 1e-9)
        XCTAssertEqual(VoicePrint.threshold(consistency: 0.4, strictness: .normal), 0.35, accuracy: 1e-9)
        XCTAssertLessThan(VoicePrint.threshold(consistency: 0.9, strictness: .relaxed), VoicePrint.threshold(consistency: 0.9, strictness: .strict))
    }

    func testNoPrintNeverBlocks() async {
        let print = VoicePrint(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("vp-\(UUID().uuidString).json"))
        let verdict = await print.verify(wav: Data(count: 64_000), duration: 2, strictness: .strict)
        XCTAssertTrue(verdict.allows)
        XCTAssertFalse(print.isEnrolled)
    }

    /// Real fingerprints from the local engine. Run with VOICEPILOT_LIVE_NATURAL=1;
    /// set VOICEPILOT_VOICE_SAMPLE to a recording of a real person for the
    /// human-vs-synthetic comparison.
    func testLiveFingerprints() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["VOICEPILOT_LIVE_NATURAL"] == "1" else { throw XCTSkip("Set VOICEPILOT_LIVE_NATURAL=1") }
        let service = NaturalVoiceService.shared
        guard service.isInstalled, NaturalVoiceService.hasSpeakerModel else { throw XCTSkip("Voice engine or speaker model missing") }

        let heart = try await service.synthesize("Open Spotify and play Back in Black, please.", voice: "af_heart", speed: 1)
        let started = Date()
        let heartPrint = try await service.embed(wav: heart)
        print("PRINT embed took \(String(format: "%.0f", Date().timeIntervalSince(started) * 1000)) ms, \(heartPrint.count) numbers")
        XCTAssertEqual(heartPrint.count, 256)
        let again = try await service.embed(wav: heart)
        XCTAssertEqual(VoicePrint.similarity(heartPrint, again), 1, accuracy: 1e-3)

        guard let path = environment["VOICEPILOT_VOICE_SAMPLE"] else { return }
        let halves = try Self.halves(of: URL(fileURLWithPath: path))
        let first = try await service.embed(wav: halves.0)
        let second = try await service.embed(wav: halves.1)
        let same = VoicePrint.similarity(first, second)
        let other = max(VoicePrint.similarity(first, heartPrint), VoicePrint.similarity(second, heartPrint))
        print("PRINT human same-speaker: \(String(format: "%.2f", same)) · human vs synthetic: \(String(format: "%.2f", other)) · threshold for that consistency \(String(format: "%.2f", VoicePrint.threshold(consistency: same, strictness: .normal)))")
        XCTAssertGreaterThan(same, VoicePrint.threshold(consistency: same, strictness: .normal))
        XCTAssertLessThan(other, VoicePrint.threshold(consistency: same, strictness: .normal))
        XCTAssertGreaterThan(same, other)
    }

    /// Splits a recording into two 16 kHz mono WAV halves.
    private static func halves(of url: URL) throws -> (Data, Data) {
        let file = try AVAudioFile(forReading: url)
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: file.fileFormat.sampleRate, channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try XCTUnwrap(buffer.floatChannelData)[0]
        let rate = format.sampleRate
        var samples: [Int16] = []
        let step = rate / 16_000
        var position = 0.0
        while Int(position) < Int(buffer.frameLength) {
            samples.append(Int16(max(-1, min(1, channel[Int(position)])) * 32_767))
            position += step
        }
        let middle = samples.count / 2
        return (UtteranceRecorder.wavData(from: Array(samples[..<middle]), sampleRate: 16_000),
                UtteranceRecorder.wavData(from: Array(samples[middle...]), sampleRate: 16_000))
    }
}
