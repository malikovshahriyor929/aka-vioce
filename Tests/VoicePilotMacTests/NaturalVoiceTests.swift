import AVFoundation
import XCTest
@testable import VoicePilotMac

@MainActor
final class NaturalVoiceTests: XCTestCase {
    func testEnglishUsesNaturalVoiceOnlyWhenPicked() throws {
        guard NaturalVoiceService.shared.isInstalled else { throw XCTSkip("Natural voices are not installed") }
        let speaker = ReplySpeaker()
        speaker.preferredVoices = ["en": ""]
        XCTAssertEqual(speaker.naturalVoiceName(), NaturalVoiceService.defaultVoice)
        speaker.preferredVoices = ["en": "kokoro:bm_george"]
        XCTAssertEqual(speaker.naturalVoiceName(), "bm_george")
        speaker.preferredVoices = ["en": "com.apple.voice.compact.en-US.Samantha"]
        XCTAssertNil(speaker.naturalVoiceName())
        XCTAssertEqual(ReplySpeaker.naturalVoiceOptions().first?.id, "kokoro:af_heart")
    }

    /// Starts the real Kokoro server and checks the audio it returns.
    /// Run with VOICEPILOT_LIVE_NATURAL=1.
    func testServerSpeaksNaturalEnglish() async throws {
        guard ProcessInfo.processInfo.environment["VOICEPILOT_LIVE_NATURAL"] == "1" else {
            throw XCTSkip("Set VOICEPILOT_LIVE_NATURAL=1 to start the Kokoro server")
        }
        let service = NaturalVoiceService.shared
        guard service.isInstalled else { throw XCTSkip("Natural voices are not installed") }
        let coldStart = Date()
        let ready = await service.ensureRunning()
        print("NATURAL server ready: \(ready) in \(String(format: "%.1f", Date().timeIntervalSince(coldStart)))s")
        XCTAssertTrue(ready)
        for voice in ["af_heart", "bm_george"] {
            let started = Date()
            let audio = try await service.synthesize("The Share button is at the top right. Click it, then choose how to send the file.", voice: voice, speed: 1.0)
            let player = try AVAudioPlayer(data: audio)
            print("NATURAL \(voice): \(String(format: "%.1f", player.duration))s of audio in \(String(format: "%.2f", Date().timeIntervalSince(started)))s")
            XCTAssertGreaterThan(player.duration, 3)
            XCTAssertLessThan(Date().timeIntervalSince(started), 4)
        }
    }
}
