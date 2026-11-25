import XCTest
@testable import VoicePilotMac

/// Voice end to end without a human: the Uzbek voice service speaks a
/// question, its recogniser hears it, and the companion answers on a fake
/// screen. Run with VOICEPILOT_LIVE_VOICE=1 while the service is up.
@MainActor
final class CompanionVoiceLoopTests: XCTestCase {
    func testSpokenUzbekQuestionIsHeardAndAnsweredWithPointing() async throws {
        guard ProcessInfo.processInfo.environment["VOICEPILOT_LIVE_VOICE"] == "1" else {
            throw XCTSkip("Set VOICEPILOT_LIVE_VOICE=1 with the local voice service running")
        }
        let service = LocalVoiceService(baseURL: "http://127.0.0.1:8001")
        guard await service.isReachable() else { throw XCTSkip("Voice service is not running") }

        let cases: [(spoken: String, scene: EvalScene, expected: String)] = [
            ("Yuklab olingan fayllar qayerda?", EvalScenes.finder, "Downloads"),
            ("Qalin qilib yozish tugmasi qayerda?", EvalScenes.editor, "Bold"),
            ("Faylni qanday biriktiraman?", EvalScenes.chat, "Attach file")
        ]
        let brain = CompanionBrain(configuration: CompanionBrainConfiguration(
            provider: .ollama, mode: .localOnly, ollamaEndpoint: "http://127.0.0.1:11434",
            textLocalModel: "gpt-oss:20b", textCloudModel: "", visionLocalModel: "qwen3.5:4b",
            visionCloudModel: "", claudeModel: "", claudeAPIKey: nil
        ))
        for item in cases {
            let started = Date()
            let audio = try await service.synthesize(item.spoken)
            let heard = try await service.transcribe(wav: audio)
            let snapshot = try await item.scene.snapshot(cursorOver: nil, includeImage: true, marks: true)
            let request = CompanionTurnRequest(transcript: heard, snapshot: snapshot, history: [], recentActions: "", allowActions: true)
            let response = try await brain.respond(to: request)
            let reply = try await service.synthesize(response.reply)
            let target = snapshot.pointTarget(for: response)?.element?.label ?? "-"
            print("VOICE \"\(item.spoken)\" → heard \"\(heard)\" → \(response.backend): \(response.reply) → points at \(target), reply audio \(reply.count) bytes, \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
            // Synthetic speech recognised by the service is imperfect; judge
            // pointing only when the question was heard clearly.
            let similarity = StringNormalizer.similarity(heard, item.spoken)
            XCTAssertGreaterThan(similarity, 0.6, "heard: \(heard)")
            if similarity >= 0.85 {
                XCTAssertEqual(target, item.expected, "reply: \(response.reply)")
            }
            XCTAssertEqual(SpokenLanguage.detect(response.reply), .uzbek, "reply: \(response.reply)")
            XCTAssertGreaterThan(reply.count, 1_000)
        }
    }
}
