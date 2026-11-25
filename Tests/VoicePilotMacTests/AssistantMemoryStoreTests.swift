import Foundation
import XCTest
@testable import VoicePilotMac

final class AssistantMemoryStoreTests: XCTestCase {
    @MainActor
    func testSpotifyContextSurvivesFollowUpAndReload() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("voicepilot-memory-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = AssistantMemoryStore(storageURL: url)
        store.record(
            command: "play the weeknd",
            intent: .playMedia("the weeknd"),
            result: .ok("Playing The Weeknd Mix."),
            activeApplication: "Spotify"
        )
        store.record(
            command: "second one",
            intent: .mediaControl(.next),
            result: .ok("Spotify: next."),
            activeApplication: "Spotify"
        )

        XCTAssertEqual(store.snapshot.currentDomain, .spotify)
        XCTAssertEqual(store.snapshot.currentSubject, "the weeknd")
        XCTAssertEqual(store.parsingContext().lastSuccessfulIntent, .mediaControl(.next))
        XCTAssertTrue(store.recallMessage.contains("the weeknd"))

        let reloaded = AssistantMemoryStore(storageURL: url)
        XCTAssertEqual(reloaded.snapshot.currentDomain, .spotify)
        XCTAssertEqual(reloaded.snapshot.currentSubject, "the weeknd")
        XCTAssertEqual(reloaded.snapshot.recentTurns.count, 2)
        XCTAssertTrue(reloaded.contextSummary.contains("second one"))
    }

    @MainActor
    func testPrivateTypedAndEmailContentIsNotPersisted() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("voicepilot-memory-private-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = AssistantMemoryStore(storageURL: url)
        store.record(
            command: "type my private secret",
            intent: .typeText(text: "my private secret"),
            result: .ok("Typed text."),
            activeApplication: "Notes"
        )
        store.record(
            command: "email private@example.com subject secret message hidden",
            intent: .composeEmail(
                EmailDraft(recipient: "private@example.com", subject: "secret", body: "hidden")
            ),
            result: .ok("Draft created."),
            activeApplication: "Mail"
        )

        let data = try Data(contentsOf: url)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("my private secret"))
        XCTAssertFalse(text.contains("private@example.com"))
        XCTAssertFalse(text.contains("hidden"))
        XCTAssertTrue(text.contains("compose email draft"))
    }
}
