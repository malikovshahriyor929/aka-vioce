import XCTest
@testable import VoicePilotMac

@MainActor
final class MessageSenderTests: XCTestCase {
    func testParsesAndValidatesMessageSteps() {
        let draft = MessageDraft.parse("Telegram|Ali|I'll be late")
        XCTAssertEqual(draft, MessageDraft(app: .telegram, recipient: "Ali", text: "I'll be late"))
        XCTAssertEqual(MessageDraft.parse("telegramda | Dilnoza. | Soat 5 | bo'ladi")?.text, "Soat 5 | bo'ladi")
        XCTAssertEqual(MessageDraft.parse("telegramda | Dilnoza. | x")?.recipient, "Dilnoza")
        XCTAssertNil(MessageDraft.parse("WhatsApp|Ali|hi"), "only Telegram has a driver")
        XCTAssertNil(MessageDraft.parse("Telegram|Ali|"))
        XCTAssertNil(MessageDraft.parse("Telegram||hello"))
        XCTAssertNil(MessageDraft.parse("Telegram Ali hello"))

        XCTAssertEqual(ActionPlanStepValidator.validated(ActionPlanStep(kind: .sendMessage, value: " Telegram|Ali|on my way ")),
                       ActionPlanStep(kind: .sendMessage, value: "Telegram|Ali|on my way"))
        XCTAssertNil(ActionPlanStepValidator.validated(ActionPlanStep(kind: .sendMessage, value: "Ali|on my way")))
        XCTAssertTrue(ActionPlanStepValidator.companionKinds.contains(.sendMessage))
    }

    func testFindsTheRightChatAmongSearchResults() {
        func line(_ text: String, _ y: CGFloat) -> ScreenLine {
            ScreenLine(text: text, frame: CGRect(x: 300, y: y, width: 200, height: 18))
        }
        let results = [line("Chats", 120), line("Alisher Navoiy", 150), line("Ali Karimov", 190), line("Ali group chat", 230), line("Messages", 260)]
        XCTAssertEqual(MessageSender.bestChat(for: "Ali", in: results)?.line.text, "Ali Karimov")
        XCTAssertEqual(MessageSender.bestChat(for: "Ali Karimov", in: results)?.line.text, "Ali Karimov")
        XCTAssertNil(MessageSender.bestChat(for: "Bobur", in: results))

        // Misheard and Cyrillic names.
        XCTAssertEqual(MessageSender.bestChat(for: "Dylan Oza", in: [line("Dilnoza", 150), line("Dilshod", 190)])?.line.text, "Dilnoza")
        XCTAssertEqual(MessageSender.bestChat(for: "Shahriyor", in: [line("Шахриёр", 150), line("Шерзод", 190)])?.line.text, "Шахриёр")
        XCTAssertEqual(MessageSender.bestChat(for: "Saved Messages", in: [line("Saved Messages", 150), line("Messages", 190)])?.line.text, "Saved Messages")
        // Equal scores: the higher row wins.
        XCTAssertEqual(MessageSender.bestChat(for: "Mom", in: [line("Mom", 190), line("Mom", 150)])?.line.frame.minY, 150)
    }

    func testNameScoresIgnoreUnrelatedWords() {
        XCTAssertGreaterThan(MessageSender.nameScore("Ali", "Ali Karimov"), 0.9)
        XCTAssertLessThan(MessageSender.nameScore("Ali", "Global search"), 0.8)
        XCTAssertLessThan(MessageSender.nameScore("Mom", "Messages"), 0.8)
        XCTAssertLessThan(MessageSender.nameScore("Ali", "12:30"), 0.8)
    }

    func testSearchQueriesFallBackToTheFirstName() {
        XCTAssertEqual(MessageSender.searchQueries(for: "Dilnoza Karimova"), ["Dilnoza Karimova", "Dilnoza", "Dil", "Дилноза Каримова"])
        XCTAssertEqual(MessageSender.searchQueries(for: "Ali"), ["Ali", "Али"])
        XCTAssertEqual(MessageSender.searchQueries(for: "Шахриёр").first, "Шахриёр")
    }

    func testTransliteratesUzbekNames() {
        XCTAssertEqual(Transliteration.toLatin("Шахриёр"), "Shaxriyor")
        XCTAssertEqual(Transliteration.toLatin("Ўткир"), "O'tkir")
        XCTAssertEqual(Transliteration.toLatin("Ali"), "Ali")
        XCTAssertEqual(Transliteration.toCyrillic("Shahriyor"), "Шаҳриёр")
        XCTAssertEqual(Transliteration.toCyrillic("G'ulom"), "Ғулом")
    }

    func testChatNamesAndTypedTextChecks() {
        XCTAssertEqual(MessageSender.chatName(from: "Ali Karimov 12:30", recipient: "Ali"), "Ali Karimov")
        XCTAssertEqual(MessageSender.chatName(from: "Work group 3", recipient: "work"), "Work group")
        XCTAssertTrue(MessageSender.sameText("I'll be  late\n", "I'll be late"))
        XCTAssertFalse(MessageSender.sameText("hello", "I'll be late"))
    }

    func testSendConfirmations() {
        for word in ["yes", "send it", "send", "ha", "yubor", "yuboring", "jo'nat", "да", "отправь", "yes send it"] {
            XCTAssertTrue(CompanionPhrases.isAffirmative(word), word)
        }
        XCTAssertTrue(CompanionPhrases.isNegative("no"))
        XCTAssertFalse(CompanionPhrases.isAffirmative("send a message to Ali"), "a new request is not a yes")
    }
}

@MainActor
final class QuickSearchRowsTests: XCTestCase {
    /// Telegram's ⌘K box sits over the chat list; only its rows count.
    func testKeepsOnlyTheQuickSearchRows() {
        let search = CGRect(x: 656, y: 304, width: 200, height: 17)
        let lines = [
            ScreenLine(text: "Saved Messages", frame: CGRect(x: 358, y: 285, width: 100, height: 14)), // chat list behind
            ScreenLine(text: "Saved Messages", frame: CGRect(x: 656, y: 304, width: 90, height: 14)), // the query itself
            ScreenLine(text: "saved messages.", frame: CGRect(x: 660, y: 380, width: 90, height: 14)),
            ScreenLine(text: "Saved Messages", frame: CGRect(x: 660, y: 344, width: 90, height: 14)),
            ScreenLine(text: "TAB or ↑↓ to navigate, ↵ to select, ESC to dismiss", frame: CGRect(x: 620, y: 600, width: 260, height: 14)),
            ScreenLine(text: "a chat to start messaging", frame: CGRect(x: 920, y: 440, width: 150, height: 14))
        ]
        let rows = MessageSender.resultRows(in: lines, below: search)
        XCTAssertEqual(rows.map(\.frame.minY), [344, 380])
        XCTAssertEqual(MessageSender.bestChat(for: "Saved Messages", in: rows)?.line, rows.first)
    }
}
