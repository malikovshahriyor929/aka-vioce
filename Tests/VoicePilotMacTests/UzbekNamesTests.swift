import XCTest
@testable import VoicePilotMac

@MainActor
final class UzbekNamesTests: XCTestCase {
    private let names = UzbekNames.all

    func testMisheardNamesAreFixed() {
        let cases = [
            ("Send a message to Dylan Oza", "Send a message to Dilnoza"),
            ("Call Shah Rio", "Call Shahriyor"),
            ("Open the chat with Jum Sheed", "Open the chat with Jamshid"),
            ("Message Neil Ufar", "Message Nilufar")
        ]
        for (heard, expected) in cases {
            let fixed = NameCorrector.correct(heard, names: names)
            print("NAMES \(heard) → \(fixed.text) \(fixed.fixes)")
            XCTAssertEqual(fixed.text, expected, heard)
        }
    }

    func testOrdinaryEnglishIsLeftAlone() {
        for sentence in ["Open Safari and search for flights to Tashkent", "Play Back in Black", "Where is the share button?",
                         "Set a timer for ten minutes", "Turn the volume down", "Play Yulduz Usmonova"] {
            XCTAssertEqual(NameCorrector.correct(sentence, names: names).text, sentence)
        }
    }

    func testManyEverydayCommandsStayUntouched() {
        let commands = [
            "Open Telegram and tell Ali I'll be late", "What does this button do?", "How do I export this as a PDF?",
            "Can you open the camera so I can see myself?", "Turn it down a little", "Pause the music", "Skip this song",
            "Play some jazz", "Close this tab", "Open a new tab", "Scroll down", "Go back", "Click Sign in",
            "Search for cheap flights to Istanbul", "What's on my calendar tomorrow?", "Remind me to buy milk at 6 pm",
            "Wake me up at seven", "How much time is left?", "Find the invoice I downloaded last week", "Open Finder",
            "Show me where the downloads folder is", "Make this text bold", "Copy that", "Paste it here", "Save the file",
            "Undo that", "Open System Settings", "Turn on dark mode", "Where are the Bluetooth settings?",
            "Write an email to my boss", "Reply to this message", "Translate this page", "Mute the sound",
            "Open Spotify and play Thunderstruck", "What time is it?", "Read the first headline", "Zoom in", "Minimize this window",
            "Take a screenshot", "Open YouTube"
        ]
        var changed: [String] = []
        for command in commands {
            let fixed = NameCorrector.correct(command, names: names)
            if fixed.text != command { changed.append("\(command) → \(fixed.text)") }
        }
        XCTAssertEqual(changed, [], "names must not change ordinary commands")
    }

    func testNamesTunedHearingWins() {
        let fixed = NameCorrector.correct("message deal Nosa please", names: names, hint: "message Dilnoza please")
        XCTAssertEqual(fixed.text, "message Dilnoza please")
    }

    func testPronunciationAndScreenNames() {
        XCTAssertEqual(UzbekNames.pronunciation("Shahriyor"), "S A h r i j O r")
        XCTAssertEqual(UzbekNames.pronunciation("Jo'rayev"), "dZ oU r A j E v")
        XCTAssertTrue(NameLexicon.looksLikePersonName("Dilnoza Karimova"))
        XCTAssertFalse(NameLexicon.looksLikePersonName("Send message"))
        XCTAssertFalse(NameLexicon.looksLikePersonName("Settings"))
    }
}
