import XCTest
@testable import VoicePilotMac

final class UtteranceRecorderTests: XCTestCase {
    func testWavHeaderDescribes16BitMonoPCMAtTheGivenRate() {
        let samples: [Int16] = [0, 1000, -1000, 32767, -32768]
        let data = UtteranceRecorder.wavData(from: samples, sampleRate: 16_000)

        XCTAssertEqual(data.count, 44 + samples.count * 2)
        XCTAssertEqual(String(data: data[0..<4], encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: data[8..<12], encoding: .ascii), "WAVE")
        XCTAssertEqual(String(data: data[12..<16], encoding: .ascii), "fmt ")
        XCTAssertEqual(String(data: data[36..<40], encoding: .ascii), "data")

        func uint32(at offset: Int) -> UInt32 {
            data[offset..<(offset + 4)].reversed().reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        func uint16(at offset: Int) -> UInt16 {
            data[offset..<(offset + 2)].reversed().reduce(UInt16(0)) { ($0 << 8) | UInt16($1) }
        }

        XCTAssertEqual(uint16(at: 20), 1, "PCM format")
        XCTAssertEqual(uint16(at: 22), 1, "mono")
        XCTAssertEqual(uint32(at: 24), 16_000, "sample rate")
        XCTAssertEqual(uint32(at: 28), 32_000, "byte rate = rate * 2 bytes")
        XCTAssertEqual(uint16(at: 34), 16, "bits per sample")
        XCTAssertEqual(uint32(at: 40), UInt32(samples.count * 2), "data chunk size")
        XCTAssertEqual(uint32(at: 4), UInt32(36 + samples.count * 2), "RIFF chunk size")
    }

    func testSamplesAreWrittenLittleEndianSoTheServiceReadsTheSameValues() {
        let data = UtteranceRecorder.wavData(from: [258], sampleRate: 16_000)
        XCTAssertEqual(data[44], 0x02)
        XCTAssertEqual(data[45], 0x01)
    }

    func testEmptyUtteranceStillProducesAValidEmptyWav() {
        let data = UtteranceRecorder.wavData(from: [], sampleRate: 16_000)
        XCTAssertEqual(data.count, 44)
        XCTAssertEqual(String(data: data[0..<4], encoding: .ascii), "RIFF")
    }
}
