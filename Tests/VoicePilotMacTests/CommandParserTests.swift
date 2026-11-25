import XCTest
@testable import VoicePilotMac

final class CommandParserTests: XCTestCase {
    private let parser = CommandParser()

    func testOpensMailAndOtherNativeApps() {
        XCTAssertEqual(parser.parse("open Mail"), .openApp(appName: "Mail"))
        XCTAssertEqual(parser.parse("calendar och"), .openApp(appName: "Calendar"))
        XCTAssertEqual(parser.parse("open Calculator"), .openApp(appName: "Calculator"))
    }

    func testCreatesBlankEmailDraft() {
        XCTAssertEqual(parser.parse("new email"), .composeEmail(.empty))
    }

    func testParsesStructuredEmailDraft() {
        XCTAssertEqual(
            parser.parse("write email to demo@example.com subject Project update message The build is ready"),
            .composeEmail(
                EmailDraft(
                    recipient: "demo@example.com",
                    subject: "project update",
                    body: "the build is ready"
                )
            )
        )
    }

    func testParsesSpokenEmailAddress() {
        XCTAssertEqual(
            parser.parse("send email to demo at example dot com subject hello message testing"),
            .composeEmail(
                EmailDraft(
                    recipient: "demo@example.com",
                    subject: "hello",
                    body: "testing"
                )
            )
        )
    }

    func testWakeStopAndOrdinalLinkCommands() {
        XCTAssertEqual(parser.parse("OneDesk stop listening"), .stop)
        XCTAssertEqual(parser.parse("open second link"), .click("second link"))
    }

    func testSpotifyPlaybackCommands() {
        XCTAssertEqual(parser.parse("play Back in Black"), .playMedia("back in black"))
        XCTAssertEqual(parser.parse("play Back in Black on Spotify"), .playMedia("back in black"))
        XCTAssertEqual(parser.parse("play no speach music on my library"), .playMedia("no speach"))
        XCTAssertEqual(parser.parse("Back in Black spotifyda qoy"), .playMedia("back in black"))
        XCTAssertEqual(parser.parse("stop music"), .mediaControl(.pause))
        XCTAssertEqual(parser.parse("pause the music"), .mediaControl(.pause))
        XCTAssertEqual(parser.parse("resume music"), .mediaControl(.resume))
        XCTAssertEqual(parser.parse("next song"), .mediaControl(.next))
        XCTAssertEqual(parser.parse("skip track"), .mediaControl(.next))
    }

    func testContextualFollowUpCommands() {
        let spotifyContext = CommandParsingContext(
            lastSuccessfulIntent: .playMedia("the weeknd"),
            lastSuccessfulCommand: "play the weeknd"
        )
        XCTAssertEqual(parser.parse("second one", context: spotifyContext), .mediaControl(.next))
        XCTAssertEqual(parser.parse("play the next one", context: spotifyContext), .mediaControl(.next))
        XCTAssertEqual(parser.parse("pause it", context: spotifyContext), .mediaControl(.pause))
        XCTAssertEqual(parser.parse("continue it", context: spotifyContext), .mediaControl(.resume))

        let browserContext = CommandParsingContext(
            lastSuccessfulIntent: .search("semi truck"),
            lastSuccessfulCommand: "search semi truck"
        )
        XCTAssertEqual(parser.parse("second one", context: browserContext), .click("second result"))
        XCTAssertEqual(parser.parse("what am I doing", context: spotifyContext), .recallContext)
        XCTAssertEqual(parser.parse("nima qilayotgan edik", context: spotifyContext), .recallContext)
    }

    func testBrowserAndWindowControlCommands() {
        XCTAssertEqual(parser.parse("close all tabs"), .browserTabs(.closeAll))
        XCTAssertEqual(parser.parse("remove all chrome tabs"), .browserTabs(.closeAll))
        XCTAssertEqual(parser.parse("chromedagi hamma tablarni remove qil"), .browserTabs(.closeAll))
        XCTAssertEqual(parser.parse("close other tabs"), .browserTabs(.closeOthers))
        XCTAssertEqual(parser.parse("reopen closed tab"), .browserTabs(.reopenClosed))
        XCTAssertEqual(parser.parse("minimize window"), .windowControl(.minimize))
        XCTAssertEqual(parser.parse("full screen"), .windowControl(.toggleFullScreen))
    }
}
