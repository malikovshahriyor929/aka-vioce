import XCTest
@testable import VoicePilotMac

final class LanguageProbeTests: XCTestCase {
    func testEnglishRepliesAreEnglish() {
        let replies = [
            "I don’t see a lyrics button here. It’s usually in the right‑click menu or under the song’s options.",
            "I don't see a lyrics button here. It's usually in the right-click menu or under the song's options."
        ]
        for reply in replies {
            print("PROBE \(SpokenLanguage.detect(reply)) uzbekLatin=\(SpokenLanguage.looksUzbekLatin(reply))")
            XCTAssertEqual(SpokenLanguage.detect(reply), .english)
        }
        XCTAssertEqual(SpokenLanguage.detect("Sozlamalar ko'rsatilgan joyda, chap tomonda."), .uzbek)
        XCTAssertEqual(SpokenLanguage.detect("To'g'ri, bo'limni oching."), .uzbek)
    }
}
