import AVFoundation
import XCTest
@testable import VoicePilotMac

/// The microphone tap runs on a realtime audio thread. When its block was
/// MainActor-isolated the app trapped in `swift_task_isCurrentExecutor` as
/// soon as listening started, so these tests drive the block off the main
/// thread on purpose.
final class UtteranceTapHandlerTests: XCTestCase {
    private func makeBuffer(sampleRate: Double, frames: AVAudioFrameCount, value: Float) throws -> (AVAudioPCMBuffer, AVAudioFormat) {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let channel = try XCTUnwrap(buffer.floatChannelData)
        for index in 0..<Int(frames) { channel[0][index] = value }
        return (buffer, format)
    }

    func testTapHandlerRunsOffTheMainThreadWithoutTrapping() throws {
        let (buffer, inputFormat) = try makeBuffer(sampleRate: 48_000, frames: 2048, value: 0.25)
        let targetFormat = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        let converter = try XCTUnwrap(AVAudioConverter(from: inputFormat, to: targetFormat))

        let received = XCTestExpectation(description: "samples delivered from a background thread")
        let box = SampleBox()
        let handler = UtteranceRecorder.makeTapHandler(converter: converter, targetFormat: targetFormat) { samples in
            box.store(samples)
            received.fulfill()
        }

        DispatchQueue.global(qos: .userInitiated).async {
            XCTAssertFalse(Thread.isMainThread, "the tap must be exercised off the main thread")
            handler(buffer, AVAudioTime(sampleTime: 0, atRate: 48_000))
        }

        wait(for: [received], timeout: 5)
        let samples = box.samples
        XCTAssertFalse(samples.isEmpty, "conversion produced no audio")
        // 48 kHz downsampled to 16 kHz is roughly a third of the frames.
        XCTAssertGreaterThan(samples.count, 400)
        XCTAssertLessThan(samples.count, 1_200)
        XCTAssertTrue(samples.contains { $0 != 0 }, "converted audio should not be silent")
    }

    func testSilentInputStillConvertsToSilentSamplesRatherThanFailing() throws {
        let (buffer, inputFormat) = try makeBuffer(sampleRate: 44_100, frames: 1024, value: 0)
        let targetFormat = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        let converter = try XCTUnwrap(AVAudioConverter(from: inputFormat, to: targetFormat))

        let received = XCTestExpectation(description: "silent samples delivered")
        let box = SampleBox()
        let handler = UtteranceRecorder.makeTapHandler(converter: converter, targetFormat: targetFormat) { samples in
            box.store(samples)
            received.fulfill()
        }
        DispatchQueue.global().async { handler(buffer, AVAudioTime(sampleTime: 0, atRate: 44_100)) }

        wait(for: [received], timeout: 5)
        XCTAssertFalse(box.samples.isEmpty)
        XCTAssertTrue(box.samples.allSatisfy { $0 == 0 })
    }
}

/// Collects samples across threads without tripping concurrency checking.
private final class SampleBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Int16] = []

    var samples: [Int16] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func store(_ values: [Int16]) {
        lock.lock()
        stored = values
        lock.unlock()
    }
}
