import XCTest
@testable import VoicePilotMac

/// Mixed Uzbek + English speech, using hearings taken from real
/// push-to-talk turns in speech.log.
final class SpeechFusionTests: XCTestCase {
    private let names = ["Spotify", "Telegram", "Safari", "Google Chrome", "Music", "Notes", "YouTube"]

    func testSpotifyNameIsBorrowedFromEnglishHearing() {
        let fused = SpeechFusion.fuse(local: "spotfayni och", apple: "Spotify notch", appleConfidence: 0.42, knownNames: names)
        XCTAssertEqual(fused.text, "Spotify'ni och")
        XCTAssertEqual(fused.source, "uzbek+english")
        XCTAssertEqual(fused.alternate, "Spotify notch")
    }

    func testLooserUzbekSpellingsStillFindSpotify() {
        for (local, apple) in [("spotayni och", "Spotify launch"), ("spotini ochliga ichida", "Spotify watch application")] {
            let fused = SpeechFusion.fuse(local: local, apple: apple, appleConfidence: 0.4, knownNames: names)
            XCTAssertTrue(fused.text.hasPrefix("Spotify'"), "\(local) → \(fused.text)")
        }
    }

    func testSongTitleIsBorrowedAndUzbekKept() {
        let fused = SpeechFusion.fuse(
            local: "backin bilak qoʻshigʻini qoʻy",
            apple: "Back in Black Ocean Koi",
            appleConfidence: 0.35,
            knownNames: names
        )
        XCTAssertEqual(fused.text, "Back in Black qoʻshigʻini qoʻy")
    }

    func testEnglishSpeechUsesEnglishHearing() {
        let confident = SpeechFusion.fuse(local: "opanis bot", apple: "Open Spotify", appleConfidence: 0.91, knownNames: names)
        XCTAssertEqual(confident.text, "Open Spotify")
        XCTAssertEqual(confident.source, "english")
        XCTAssertEqual(confident.alternate, "opanis bot")

        // Confidence is sometimes missing; an English command still wins.
        let noConfidence = SpeechFusion.fuse(local: "open sport", apple: "Open Spotify", appleConfidence: 0, knownNames: names)
        XCTAssertEqual(noConfidence.text, "Open Spotify")
    }

    func testPlainUzbekIsLeftAlone() {
        let fused = SpeechFusion.fuse(local: "sozlamalarni och", apple: "So's I'm a lot on each", appleConfidence: 0.3, knownNames: names)
        XCTAssertEqual(fused.text, "sozlamalarni och")
        XCTAssertEqual(fused.source, "uzbek")

        let question = SpeechFusion.fuse(local: "telegramga kir", apple: "Telegram a cure", appleConfidence: 0.7, knownNames: names)
        XCTAssertEqual(question.text, "Telegram'ga kir")
    }

    func testReplyUsesTheStepSpelling() {
        let fixed = SpeechFusion.borrowNames(into: "Spotini ochyapman.", from: "Spotify", knownNames: ["Spotify"]).text
        XCTAssertEqual(fixed, "Spotify'ni ochyapman.")
        let untouched = SpeechFusion.borrowNames(into: "Back in Black qo'yyapman.", from: "Back in Black", knownNames: ["Back in Black"]).text
        XCTAssertEqual(untouched, "Back in Black qo'yyapman.")
    }

    func testOneHearingAlone() {
        XCTAssertEqual(SpeechFusion.fuse(local: nil, apple: "Open Safari", appleConfidence: 0.9, knownNames: names).text, "Open Safari")
        XCTAssertEqual(SpeechFusion.fuse(local: "safarini och", apple: "", appleConfidence: 0, knownNames: names).text, "safarini och")
    }

    func testPhoneticSimilarity() {
        XCTAssertGreaterThan(PhoneticMatch.similarity("spotfay", "Spotify"), 0.9)
        XCTAssertGreaterThan(PhoneticMatch.similarity("tiligram", "Telegram"), 0.86)
        XCTAssertGreaterThan(PhoneticMatch.similarity("backin bilak", "Back in Black"), 0.86)
        XCTAssertLessThan(PhoneticMatch.similarity("sport", "Spotify"), 0.8)
        XCTAssertLessThan(PhoneticMatch.similarity("gmail", "Mail"), 0.8)
        XCTAssertEqual(PhoneticMatch.key("Spotify"), PhoneticMatch.key("spotfay"))
    }

    func testCatalogMatchesInflectedAndMisheardNames() {
        let catalog = InstalledAppCatalog(apps: names.map { .init(name: $0, url: URL(fileURLWithPath: "/Applications/\($0).app")) })
        XCTAssertEqual(catalog.bestMatch(for: "spotfayni")?.app.name, "Spotify")
        XCTAssertEqual(catalog.bestMatch(for: "spotini")?.app.name, "Spotify")
        XCTAssertEqual(catalog.bestMatch(for: "telegramga")?.app.name, "Telegram")
        XCTAssertEqual(catalog.bestMatch(for: "chrome")?.app.name, "Google Chrome")
        XCTAssertNil(catalog.bestMatch(for: "sport"))
        XCTAssertNil(catalog.bestMatch(for: "kitob"))
        XCTAssertEqual(catalog.mentionedApp(in: "Spotifi ochib beraman.")?.name, "Spotify")
        XCTAssertNil(catalog.mentionedApp(in: "Nima qilishni xohlaysiz?"))
    }

    func testParserOpensAppsFromFusedUzbek() {
        let parser = CommandParser()
        XCTAssertEqual(parser.parse("Spotify'ni och"), .openApp(appName: "Spotify"))
        XCTAssertEqual(parser.parse("spotifyni ochib ber"), .openApp(appName: "Spotify"))
        XCTAssertEqual(parser.parse("Open Spotify"), .openApp(appName: "Spotify"))
        // Raw Uzbek-recognizer hearings from speech.log, with no English help.
        XCTAssertEqual(parser.parse("spotfayni och"), .openApp(appName: "Spotify"))
        XCTAssertEqual(parser.parse("spotayni och"), .openApp(appName: "Spotify"))
        XCTAssertEqual(parser.parse("xromni och"), .openApp(appName: "Google Chrome"))
    }

    func testCompanionSeesTheSecondHearing() {
        var request = CompanionTurnRequest(transcript: "spotini ochliga ichida", context: "", imageJPEG: nil, history: [])
        request.alternateHearing = "Spotify watch application"
        let message = CompanionPrompt.userMessage(for: request)
        XCTAssertTrue(message.contains("Spotify watch application"))
        request.alternateHearing = nil
        XCTAssertFalse(CompanionPrompt.userMessage(for: request).contains("second"))
    }
}


@MainActor
final class SpotifyMatchingTests: XCTestCase {
    func testPlayButtonMatchesTheRequestedSongOnly() {
        XCTAssertEqual(SpotifyController.playButtonScore(label: "Play Back In Black by AC/DC", query: "Back in Black"), 1)
        XCTAssertNotNil(SpotifyController.playButtonScore(label: "Play Back In Black by AC/DC", query: "back in black AC/DC"))
        XCTAssertNil(SpotifyController.playButtonScore(label: "Play", query: "Back in Black"))
        XCTAssertNil(SpotifyController.playButtonScore(label: "Play Daily Mix 1", query: "Back in Black"))
        XCTAssertNil(SpotifyController.playButtonScore(label: "Pause", query: "Back in Black"))
    }

    /// Finds the green Play button of the top result on a real Spotify
    /// search page. Set VOICEPILOT_SPOTIFY_SCREENSHOT to a window capture of
    /// a "back in black" search.
    func testFindsGreenPlayButtonOnSearchPage() throws {
        guard let path = ProcessInfo.processInfo.environment["VOICEPILOT_SPOTIFY_SCREENSHOT"] else {
            throw XCTSkip("Set VOICEPILOT_SPOTIFY_SCREENSHOT to a Spotify search page capture")
        }
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let started = Date()
        let found = try XCTUnwrap(SpotifyController.greenPlayButton(in: image, title: "Back in Black"))
        let x = found.point.x / CGFloat(image.width)
        let y = found.point.y / CGFloat(image.height)
        print("SPOTIFY green button at \(String(format: "%.3f, %.3f", x, y)) of the window, title \"\(found.title)\", \(String(format: "%.2f", Date().timeIntervalSince(started)))s")
        XCTAssertEqual(x, 0.72, accuracy: 0.03)
        XCTAssertEqual(y, 0.19, accuracy: 0.03)
    }

    /// The colored-control detector on the same real capture: the green
    /// Play button must be found by color.
    func testColorDetectorFindsGreenPlayButton() throws {
        guard let path = ProcessInfo.processInfo.environment["VOICEPILOT_SPOTIFY_SCREENSHOT"] else {
            throw XCTSkip("Set VOICEPILOT_SPOTIFY_SCREENSHOT to a Spotify search page capture")
        }
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let bounds = CGRect(x: 0, y: 0, width: image.width / 2, height: image.height / 2)
        let started = Date()
        let controls = ColorControlDetector.detect(in: image, displayBounds: bounds)
        print("COLOR \(String(format: "%.3f", Date().timeIntervalSince(started)))s: " + controls.map { "\($0.label) @(\(Int($0.frame.midX)),\(Int($0.frame.midY))) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: " | "))
        let green = try XCTUnwrap(controls.first { $0.color == "green" && $0.isRound })
        XCTAssertEqual(green.frame.midX / bounds.width, 0.72, accuracy: 0.03)
        XCTAssertEqual(green.frame.midY / bounds.height, 0.19, accuracy: 0.03)
    }

    func testNowPlayingMatch() {
        let track = SpotifyController.NowPlaying(isPlaying: true, name: "Back In Black - Remastered", artist: "AC/DC")
        XCTAssertTrue(SpotifyController.matches(track, query: "Back in Black"))
        XCTAssertTrue(SpotifyController.matches(track, query: "back in black by AC/DC"))
        XCTAssertTrue(SpotifyController.matches(track, query: "AC/DC"))
        XCTAssertFalse(SpotifyController.matches(track, query: "Highway to Hell"))
    }
}

@MainActor
final class EchoGuardTests: XCTestCase {
    func testRetryRequestsAreRecognised() {
        XCTAssertTrue(CompanionPhrases.asksToRetry("It didn't play. What's the problem? Can you fix it?"))
        XCTAssertTrue(CompanionPhrases.asksToRetry("try again"))
        XCTAssertTrue(CompanionPhrases.asksToRetry("qo'shiq o'ynamadi, qayta qo'y"))
        XCTAssertFalse(CompanionPhrases.asksToRetry("Open Spotify and play Back in Black"))
        XCTAssertFalse(CompanionPhrases.asksToRetry("Where is the share button?"))
    }

    func testVolumeCommandsParse() {
        XCTAssertEqual(VolumeController.parse("Volume down so loud"), "down")
        XCTAssertEqual(VolumeController.parse("turn it up"), "up")
        XCTAssertEqual(VolumeController.parse("set volume to 30 percent"), "30")
        XCTAssertEqual(VolumeController.parse("ovozni pasaytir"), "down")
        XCTAssertEqual(VolumeController.parse("mute"), "mute")
        XCTAssertNil(VolumeController.parse("open Spotify"))
        XCTAssertEqual(CommandParser().parse("Volume down so loud"), .volume("down"))
        XCTAssertEqual(CommandParser().parse("open camera"), .openApp(appName: "Photo Booth"))
        XCTAssertEqual(CommandParser().parse("Can you open telegram"), .openApp(appName: "Telegram"))
        XCTAssertEqual(CommandParser.strippingPoliteness("can you please open safari for me"), "open safari")
    }

    func testRefusalsAreCaught() {
        XCTAssertTrue(CompanionAnswerCheck.refuses("I don't see a volume slider on this screen."))
        XCTAssertTrue(CompanionAnswerCheck.refuses("You can launch it from the Applications folder."))
        XCTAssertFalse(CompanionAnswerCheck.refuses("Turning it down."))
        XCTAssertTrue(CompanionAnswerCheck.asksForAction("Can you open a camera for I can see"))
        XCTAssertFalse(CompanionAnswerCheck.asksForAction("What do you see on my screen?"))
    }

    func testSendingATypedMessageWaitsForTheUser() {
        let steps = [ActionPlanStep(kind: .clickElement, value: "3"), ActionPlanStep(kind: .typeText, value: "I'll be late"), ActionPlanStep(kind: .shortcut, value: "enter")]
        let split = CompanionPhrases.holdBackSend(steps, app: "Telegram", request: "tell Ali I'll be late", safetyMode: true)
        XCTAssertEqual(split.now.map(\.kind), [.clickElement, .typeText])
        XCTAssertEqual(split.held, [ActionPlanStep(kind: .shortcut, value: "enter")])
        // Search boxes still submit with Enter.
        let search = [ActionPlanStep(kind: .clickElement, value: "1"), ActionPlanStep(kind: .typeText, value: "flights"), ActionPlanStep(kind: .shortcut, value: "enter")]
        XCTAssertNil(CompanionPhrases.holdBackSend(search, app: "Safari", request: "search for flights", safetyMode: true).held)
        XCTAssertNil(CompanionPhrases.holdBackSend(steps, app: "Telegram", request: "tell Ali", safetyMode: false).held)
    }

    func testHowToQuestionsStartAGuide() {
        XCTAssertTrue(CompanionAnswerCheck.isHowTo("How do I export this as a PDF?"))
        XCTAssertTrue(CompanionAnswerCheck.isHowTo("buni qanday qilib saqlayman"))
        XCTAssertFalse(CompanionAnswerCheck.isHowTo("Where is the share button?"))
    }

    func testReplyIsReadFromAPartialStream() {
        XCTAssertNil(OllamaCompanionBackend.completedReply(in: "{\"reply\":\"Playing Thunder"))
        XCTAssertEqual(OllamaCompanionBackend.completedReply(in: "{\"reply\": \"Playing \\\"Thunderstruck\\\" now.\",\"pointEl"), "Playing \"Thunderstruck\" now.")
        XCTAssertEqual(OllamaCompanionBackend.completedReply(in: "{\"reply\":\"Ochyapman.\""), "Ochyapman.")
    }

    func testRepliesAreSpokenSentenceBySentence() {
        XCTAssertEqual(ReplySpeaker.sentences("Opening Telegram. Then I'll type your message to Ali."), ["Opening Telegram. Then I'll type your message to Ali."])
        XCTAssertEqual(ReplySpeaker.sentences("The Share button is at the top right of the window. Click it, then choose Mail."),
                       ["The Share button is at the top right of the window.", "Click it, then choose Mail."])
    }

    func testTurnShowsAgeAndRealOutcome() {
        let turn = CompanionTurn(user: "play back in black", assistant: "Playing it.", outcome: "failed: nothing started", at: Date().addingTimeInterval(-130))
        XCTAssertEqual(turn.userMessage, "(2 min ago) play back in black")
        XCTAssertTrue(turn.assistantMessage.contains("[What actually happened: failed: nothing started]"))
    }

    func testEnglishOnlyIsTheDefaultAndSkipsUzbekService() {
        let defaults = UserDefaults.standard
        let saved = defaults.string(forKey: "companion.language")
        defaults.removeObject(forKey: "companion.language")
        defer { if let saved { defaults.set(saved, forKey: "companion.language") } }
        XCTAssertEqual(AppSettings().companionLanguage, .english)
    }
}
