import AppKit
import ApplicationServices
import XCTest
@testable import VoicePilotMac

final class CompanionResponseParserTests: XCTestCase {
    func testParsesFencedJSONWithProse() throws {
        let text = """
        Sure! Here you go:
        ```json
        {"reply": "Click the {Share} button.", "pointElement": 12, "pointX": -1, "pointY": -1, "pointLabel": "Share", "steps": [], "requiresConfirmation": false}
        ```
        """
        let response = try CompanionResponseParser.parse(text, backend: "test")
        XCTAssertEqual(response.reply, "Click the {Share} button.")
        XCTAssertEqual(response.pointElement, 12)
        XCTAssertEqual(response.pointLabel, "Share")
        XCTAssertTrue(response.pointsAtSomething)
    }

    func testToleratesLooseTypesAndDropsInvalidSteps() throws {
        let text = """
        {"reply": "Opening it", "pointElement": "[7]", "pointX": "-1", "pointY": -1,
         "steps": [
            {"kind": "clickElement", "value": 7},
            {"kind": "shortcut", "value": "formatDisk"},
            {"kind": "deleteFiles", "value": "/"},
            {"kind": "typeText", "value": "hello"}
         ]}
        """
        let response = try CompanionResponseParser.parse(text, backend: "test")
        XCTAssertEqual(response.pointElement, 7)
        XCTAssertEqual(response.pointLabel, "")
        XCTAssertFalse(response.requiresConfirmation)
        XCTAssertEqual(response.steps, [
            ActionPlanStep(kind: .clickElement, value: "7"),
            ActionPlanStep(kind: .typeText, value: "hello")
        ])
    }

    func testRejectsAnswerWithoutJSON() {
        XCTAssertThrowsError(try CompanionResponseParser.parse("I cannot help with that.", backend: "test"))
    }

    func testExtractsOutermostObjectIgnoringBracesInStrings() {
        let text = #"noise {"a": "}{", "b": {"c": 1}} trailing"#
        XCTAssertEqual(CompanionResponseParser.extractJSONObject(from: text), #"{"a": "}{", "b": {"c": 1}}"#)
    }
}

@MainActor
final class ScreenSnapshotGeometryTests: XCTestCase {
    private func snapshot(elements: [ScreenElement] = []) -> ScreenSnapshot {
        var snapshot = ScreenSnapshot.empty()
        snapshot.displayBounds = CGRect(x: 1512, y: 0, width: 1440, height: 900)
        snapshot.referenceSize = CGSize(width: 1280, height: 800)
        snapshot.elements = elements
        return snapshot
    }

    func testReferenceAndGlobalPointsRoundTrip() {
        let snapshot = snapshot()
        let global = CGPoint(x: 1512 + 720, y: 450)
        let reference = snapshot.referencePoint(fromGlobal: global)
        XCTAssertEqual(reference.x, 640, accuracy: 0.01)
        XCTAssertEqual(reference.y, 400, accuracy: 0.01)
        let back = snapshot.globalPoint(fromReference: reference)
        XCTAssertEqual(back.x, global.x, accuracy: 0.01)
        XCTAssertEqual(back.y, global.y, accuracy: 0.01)
    }

    func testSnapsRoughCoordinatesToTheMatchingControl() {
        let share = ScreenElement(id: 1, role: "button", label: "Share", frame: CGRect(x: 1512 + 700, y: 100, width: 60, height: 24), source: .accessibility)
        let save = ScreenElement(id: 2, role: "button", label: "Save", frame: CGRect(x: 1512 + 780, y: 100, width: 60, height: 24), source: .accessibility)
        let snapshot = snapshot(elements: [share, save])
        // Model said "Share" but its coordinates fell between the two buttons.
        let rough = snapshot.referencePoint(fromGlobal: CGPoint(x: 1512 + 772, y: 112))
        XCTAssertEqual(snapshot.snappedElement(near: rough, label: "Share")?.id, 1)
        XCTAssertNil(snapshot.snappedElement(near: CGPoint(x: 10, y: 700), label: "Share"))
    }

    func testElementListUsesReferenceCoordinates() {
        let element = ScreenElement(id: 3, role: "link", label: "Docs \"v2\"", frame: CGRect(x: 1512 + 100, y: 200, width: 80, height: 20), source: .accessibility)
        let text = snapshot(elements: [element]).elementListText
        XCTAssertEqual(text, "[3] link \"Docs 'v2'\" @(124,186)")
    }
}

@MainActor
final class ScreenContextMergeTests: XCTestCase {
    func testDropsOCRTextThatRepeatsAControlAndNumbersInReadingOrder() {
        let dummy = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        let display = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let button = AXScreenElementCollector.Item(role: "button", label: "Save", frame: CGRect(x: 600, y: 100, width: 80, height: 30), element: dummy, interactive: true)
        // Vision boxes: origin bottom-left, normalized.
        let duplicate = ScreenTextRecognizer.Line(text: "Save", box: CGRect(x: 0.61, y: 0.875, width: 0.05, height: 0.02), confidence: 1)
        let heading = ScreenTextRecognizer.Line(text: "Welcome back", box: CGRect(x: 0.1, y: 0.95, width: 0.2, height: 0.03), confidence: 1)
        let footer = ScreenTextRecognizer.Line(text: "Terms of use", box: CGRect(x: 0.1, y: 0.05, width: 0.2, height: 0.02), confidence: 1)

        let result = ScreenContextCollector.merge(
            accessibility: [button],
            text: [footer, duplicate, heading],
            displayBounds: display,
            cursor: .zero,
            limit: 50
        )
        XCTAssertEqual(result.elements.map(\.label), ["Welcome back", "Save", "Terms of use"])
        XCTAssertEqual(result.elements.map(\.id), [1, 2, 3])
        XCTAssertEqual(result.elements[1].source, .accessibility)
        XCTAssertNotNil(result.axReferences[2])
        XCTAssertEqual(result.elements[0].frame.minY, 20, accuracy: 0.5)
    }

    func testKeepsItemsNearestTheCursorWhenOverTheLimit() {
        let display = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let lines = (0..<20).map { index in
            ScreenTextRecognizer.Line(text: "Item \(index)", box: CGRect(x: 0.05, y: 0.95 - Double(index) * 0.045, width: 0.1, height: 0.02), confidence: 1)
        }
        let result = ScreenContextCollector.merge(accessibility: [], text: lines, displayBounds: display, cursor: CGPoint(x: 60, y: 950), limit: 5)
        XCTAssertEqual(result.elements.count, 5)
        XCTAssertTrue(result.elements.allSatisfy { ["Item 15", "Item 16", "Item 17", "Item 18", "Item 19"].contains($0.label) })
    }
}

final class CompanionLanguageAndSafetyTests: XCTestCase {
    func testDetectsSpokenLanguages() {
        XCTAssertEqual(SpokenLanguage.detect("Mana shu tugmani bosing, u sozlamalarni ochadi."), .uzbek)
        XCTAssertEqual(SpokenLanguage.detect("Bu yerda saqlash tugmasi bor va uni bosing"), .uzbek)
        XCTAssertEqual(SpokenLanguage.detect("Нажмите кнопку «Поделиться» справа."), .russian)
        XCTAssertEqual(SpokenLanguage.detect("Click the share button on the right."), .english)
        XCTAssertEqual(SpokenLanguage.detect("Saqlash tugmasini bosib beray."), .uzbek)
        XCTAssertEqual(SpokenLanguage.detect("Ayarlar düğmesine tıklayın."), .other("tr"))
    }

    func testConfirmationPhrases() {
        XCTAssertTrue(CompanionPhrases.isAffirmative("Ha"))
        XCTAssertTrue(CompanionPhrases.isAffirmative("yes please"))
        XCTAssertTrue(CompanionPhrases.isAffirmative("Albatta"))
        XCTAssertFalse(CompanionPhrases.isAffirmative("what is this"))
        XCTAssertTrue(CompanionPhrases.isNegative("yo'q"))
        XCTAssertTrue(CompanionPhrases.isNegative("No"))
    }

    func testRiskyControlsAreNeverClickedForTheUser() {
        XCTAssertTrue(CompanionPhrases.isRiskyControl("Delete account"))
        XCTAssertTrue(CompanionPhrases.isRiskyControl("Send"))
        XCTAssertTrue(CompanionPhrases.isRiskyControl("Place order"))
        XCTAssertTrue(CompanionPhrases.isRiskyControl("Faylni o'chirish"))
        XCTAssertTrue(CompanionPhrases.isRiskyControl("Отправить"))
        XCTAssertFalse(CompanionPhrases.isRiskyControl("Border color"))
        XCTAssertFalse(CompanionPhrases.isRiskyControl("Settings"))
        XCTAssertFalse(CompanionPhrases.isRiskyControl("Share"))
    }

    func testSpeakableTextDropsMarkdownAndLinks() {
        XCTAssertEqual(ReplySpeaker.speakable("**Click** the `Share` button: https://example.com now"), "Click the Share button: now")
    }
}

final class CompanionBrainRoutingTests: XCTestCase {
    private func configuration(mode: AIExecutionMode) -> CompanionBrainConfiguration {
        CompanionBrainConfiguration(
            provider: .ollama,
            mode: mode,
            ollamaEndpoint: "http://127.0.0.1:11434",
            textLocalModel: "gpt-oss:20b",
            textCloudModel: "gpt-oss:120b-cloud",
            visionLocalModel: "qwen3.5:9b",
            visionCloudModel: "qwen3.5:397b-cloud",
            claudeModel: "claude-sonnet-5-5",
            claudeAPIKey: nil
        )
    }

    func testTriesVisionModelsFirstWhenThereIsAScreenshot() {
        let targets = CompanionBrain(configuration: configuration(mode: .localThenCloud)).ollamaTargets(hasImage: true)
        XCTAssertEqual(targets.map(\.model), ["qwen3.5:9b", "qwen3.5:397b-cloud", "gpt-oss:20b", "gpt-oss:120b-cloud"])
        XCTAssertEqual(targets.map(\.vision), [true, true, false, false])
        XCTAssertEqual(targets.map(\.isCloud), [false, true, false, true])
    }

    func testFallsBackToTheBestInstalledLocalChatModel() {
        let installed: Set<String> = ["bge-m3", "bge-m3:latest", "gpt-oss:20b", "gpt-oss:120b-cloud", "qwen3.5:397b-cloud", "llama3.2:3b"]
        XCTAssertEqual(CompanionBrain.fallbackLocalModel(installed: installed, excluding: ["gpt-oss:120b-cloud"]), "gpt-oss:20b")
        XCTAssertEqual(CompanionBrain.fallbackLocalModel(installed: installed, excluding: ["gpt-oss:20b"]), "llama3.2:3b")
        XCTAssertNil(CompanionBrain.fallbackLocalModel(installed: ["bge-m3", "gpt-oss:120b-cloud"], excluding: []))
        XCTAssertTrue(CompanionBrain.looksVisionCapable("qwen3.5:9b"))
        XCTAssertFalse(CompanionBrain.looksVisionCapable("gpt-oss:20b"))
    }

    func testCloudCreditAndRetirementErrorsAreRemembered() {
        XCTAssertTrue(OllamaRequestError(status: 402, message: "Add usage credits or subscribe and save up to 66%").isPersistent)
        XCTAssertTrue(OllamaRequestError(status: 410, message: "qwen3.5:397b was retired on September 25, 2026.").isPersistent)
        XCTAssertFalse(OllamaRequestError(status: 500, message: "llama runner process has terminated").isPersistent)
    }

    func testRespectsLocalOnlyAndSkipsVisionWithoutScreenshot() {
        let targets = CompanionBrain(configuration: configuration(mode: .localOnly)).ollamaTargets(hasImage: false)
        XCTAssertEqual(targets.map(\.model), ["gpt-oss:20b"])
    }
}

/// Real end-to-end check against a running Ollama: renders a fake app
/// window, reads it with OCR, asks the model, and checks it points at and
/// clicks the right control. Run with VOICEPILOT_LIVE_OLLAMA=1.
@MainActor
final class CompanionLiveOllamaTests: XCTestCase {
    private var liveModel: String? {
        let environment = ProcessInfo.processInfo.environment
        guard environment["VOICEPILOT_LIVE_OLLAMA"] == "1" else { return nil }
        return environment["VOICEPILOT_LIVE_MODEL"] ?? "gpt-oss:20b"
    }

    private func renderFakeWindow() -> CGImage {
        let size = NSSize(width: 1440, height: 900)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        func draw(_ text: String, at point: NSPoint, size fontSize: CGFloat = 22, box: Bool = false) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
                .foregroundColor: NSColor.black
            ]
            let string = NSAttributedString(string: text, attributes: attributes)
            if box {
                let bounds = NSRect(x: point.x - 14, y: point.y - 8, width: string.size().width + 28, height: string.size().height + 16)
                NSColor(calibratedWhite: 0.9, alpha: 1).setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
            }
            string.draw(at: point)
        }
        // AppKit drawing origin is bottom-left.
        draw("File", at: NSPoint(x: 40, y: 860), size: 18)
        draw("Edit", at: NSPoint(x: 110, y: 860), size: 18)
        draw("View", at: NSPoint(x: 180, y: 860), size: 18)
        draw("Quarterly Report.docx", at: NSPoint(x: 560, y: 790), size: 28)
        draw("Share", at: NSPoint(x: 1040, y: 790), box: true)
        draw("Settings", at: NSPoint(x: 1260, y: 790), box: true)
        draw("Revenue grew 18 percent compared to last quarter.", at: NSPoint(x: 200, y: 600))
        draw("Save", at: NSPoint(x: 1000, y: 80), box: true)
        draw("Cancel", at: NSPoint(x: 1230, y: 80), box: true)
        image.unlockFocus()
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    }

    private func makeSnapshot() async throws -> ScreenSnapshot {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        guard let lines = await ScreenTextRecognizer.recognize(renderFakeWindow(), timeout: 120) else {
            throw XCTSkip("Vision OCR did not finish (Neural Engine model still compiling)")
        }
        let merged = ScreenContextCollector.merge(accessibility: [], text: lines, displayBounds: display, cursor: CGPoint(x: 700, y: 450), limit: 150)
        var snapshot = ScreenSnapshot.empty(cursor: CGPoint(x: 700, y: 450))
        snapshot.displayBounds = display
        snapshot.referenceSize = display.size
        snapshot.elements = merged.elements
        snapshot.activeApplication = "Pages"
        snapshot.windowTitle = "Quarterly Report.docx"
        return snapshot
    }

    private func brain(model: String) -> CompanionBrain {
        CompanionBrain(configuration: CompanionBrainConfiguration(
            provider: .ollama,
            mode: .localOnly,
            ollamaEndpoint: "http://127.0.0.1:11434",
            textLocalModel: model,
            textCloudModel: "",
            visionLocalModel: "",
            visionCloudModel: "",
            claudeModel: "",
            claudeAPIKey: nil
        ))
    }

    func testOCRReadsTheFakeWindow() async throws {
        let snapshot = try await makeSnapshot()
        let labels = snapshot.elements.map(\.label)
        for expected in ["Share", "Settings", "Save", "Cancel"] {
            XCTAssertTrue(labels.contains(expected), "OCR missed \(expected): \(labels)")
        }
        let settings = try XCTUnwrap(snapshot.elements.first { $0.label == "Settings" })
        XCTAssertEqual(settings.center.x, 1302, accuracy: 60)
        XCTAssertEqual(settings.center.y, 95, accuracy: 30)
    }

    func testPointsAtTheControlTheUserAsksAbout() async throws {
        guard let model = liveModel else { throw XCTSkip("Set VOICEPILOT_LIVE_OLLAMA=1 to run against Ollama") }
        let snapshot = try await makeSnapshot()
        let request = CompanionTurnRequest(transcript: "where are the settings?", snapshot: snapshot, history: [], recentActions: "", allowActions: true)
        let started = Date()
        let response = try await brain(model: model).respond(to: request)
        print("LIVE point reply (\(String(format: "%.1f", Date().timeIntervalSince(started)))s, \(response.backend)): \(response.reply) -> \(response.pointElement) \(response.steps)")
        let settings = try XCTUnwrap(snapshot.elements.first { $0.label == "Settings" })
        XCTAssertEqual(response.pointElement, settings.id)
        XCTAssertFalse(response.reply.isEmpty)
    }

    /// Real turns from speech.log: the Uzbek recognizer garbled the names,
    /// the English recognizer heard them right.
    func testUsesSecondHearingForMisheardNames() async throws {
        guard let model = liveModel else { throw XCTSkip("Set VOICEPILOT_LIVE_OLLAMA=1 to run against Ollama") }
        let snapshot = try await makeSnapshot()
        let cases: [(said: String, alternate: String, kind: ActionPlanStep.Kind, value: String)] = [
            ("spotini ochliga ichida", "Spotify watch application", .openApp, "spotify"),
            ("backin bilak qoʻshigʻini qoʻy", "Back in Black Ocean Koi", .playMedia, "back in black")
        ]
        for item in cases {
            var request = CompanionTurnRequest(transcript: item.said, snapshot: snapshot, history: [], recentActions: "", allowActions: true)
            request.alternateHearing = item.alternate
            let started = Date()
            let response = try await brain(model: model).respond(to: request)
            print("LIVE mixed-language (\(String(format: "%.1f", Date().timeIntervalSince(started)))s): \(item.said) | \(item.alternate) -> \(response.reply) \(response.steps)")
            XCTAssertTrue(
                response.steps.contains { $0.kind == item.kind && $0.value.lowercased().contains(item.value) },
                "\(item.said): \(response.steps)"
            )
            XCTAssertFalse(response.steps.contains { $0.value.lowercased().contains("ocean") }, "kept misheard Uzbek: \(response.steps)")
            XCTAssertEqual(SpokenLanguage.detect(response.reply), .uzbek, "reply: \(response.reply)")
        }
    }

    /// The real follow-up from speech.log: the song did not start, the user
    /// asks why. The model must know it failed and try again.
    func testRemembersThatTheLastActionFailed() async throws {
        guard let model = liveModel else { throw XCTSkip("Set VOICEPILOT_LIVE_OLLAMA=1 to run against Ollama") }
        let snapshot = try await makeSnapshot()
        let earlier = CompanionTurn(
            user: "Open Spotify and play back in Black",
            assistant: "Playing Back in Black on Spotify.",
            outcome: "failed: I opened Back In Black in Spotify, but it didn't start playing.",
            at: Date().addingTimeInterval(-90)
        )
        var request = CompanionTurnRequest(transcript: "It didn't play. What's the problem? Can you fix it?", snapshot: snapshot, history: [earlier], recentActions: "", allowActions: true)
        request.language = .english
        let started = Date()
        let response = try await brain(model: model).respond(to: request)
        print("LIVE memory (\(String(format: "%.1f", Date().timeIntervalSince(started)))s): \(response.reply) \(response.steps)")
        XCTAssertTrue(response.steps.contains { $0.kind == .playMedia && $0.value.lowercased().contains("back in black") }, "\(response.steps)")
        XCTAssertFalse(response.reply.lowercased().contains("already playing"), response.reply)
    }

    /// Requests from speech.log the model refused ("I don't see a volume
    /// slider", "I don't see a camera app"). Each must become an action.
    func testActsBeyondTheScreen() async throws {
        guard let model = liveModel else { throw XCTSkip("Set VOICEPILOT_LIVE_OLLAMA=1 to run against Ollama") }
        let snapshot = try await makeSnapshot()
        let apps = InstalledAppCatalog.shared.apps.map(\.name).sorted().prefix(120).joined(separator: ", ")
        let cases: [(said: String, kind: ActionPlanStep.Kind, value: String?)] = [
            ("Can you do yourself Spotify volume down? It's so loud.", .volume, "down"),
            ("Can you open a camera for I can see", .openApp, "photo booth"),
            ("Can you sing a song for me?", .playMedia, nil),
            ("Can you open up the telegram to send a message for my friend?", .openApp, "telegram")
        ]
        var passed = 0
        for item in cases {
            var request = CompanionTurnRequest(transcript: item.said, snapshot: snapshot, history: [], recentActions: "", allowActions: true)
            request.installedApps = apps.components(separatedBy: ", ")
            request.language = .english
            let started = Date()
            let response = try await brain(model: model).respond(to: request)
            let ok = response.steps.contains { step in
                step.kind == item.kind && (item.value.map { step.value.lowercased().contains($0) } ?? true)
            }
            if ok { passed += 1 }
            print("LIVE act (\(String(format: "%.1f", Date().timeIntervalSince(started)))s) \(ok ? "OK " : "BAD") \(item.said) -> \(response.reply) \(response.steps.map { "\($0.kind.rawValue)=\($0.value)" })")
        }
        XCTAssertEqual(passed, cases.count)
    }

    /// Timing on a screen as busy as a real one (100 elements, installed
    /// apps, history). Writes the Ollama breakdown to speech.log.
    func testLatencyOnABusyScreen() async throws {
        guard let model = liveModel else { throw XCTSkip("Set VOICEPILOT_LIVE_OLLAMA=1 to run against Ollama") }
        var snapshot = ScreenSnapshot.empty(cursor: CGPoint(x: 700, y: 450))
        snapshot.displayBounds = CGRect(x: 0, y: 0, width: 1512, height: 982)
        snapshot.referenceSize = snapshot.displayBounds.size
        snapshot.activeApplication = "Spotify"
        snapshot.windowTitle = "Spotify Premium"
        let titles = ["Back In Black", "Seven Nation Army", "Back To Black", "Thunderstruck", "Highway to Hell", "Bohemian Rhapsody", "Hotel California", "Smells Like Teen Spirit", "Billie Jean", "Imagine"]
        var elements: [ScreenElement] = []
        for index in 0..<100 {
            let role = index % 3 == 0 ? "button" : "text"
            let label = index % 3 == 0 ? "Play \(titles[index % titles.count]) by Artist \(index)" : "\(titles[index % titles.count]) · Album \(index)"
            elements.append(ScreenElement(id: index + 1, role: role, label: label, frame: CGRect(x: 300 + (index % 4) * 250, y: 120 + (index / 4) * 32, width: 220, height: 28), source: role == "button" ? .accessibility : .text))
        }
        snapshot.elements = elements
        let history = [
            CompanionTurn(user: "play back in black", assistant: "Playing Back In Black.", outcome: "done: Playing Back In Black by AC/DC.", at: Date().addingTimeInterval(-120)),
            CompanionTurn(user: "turn it down", assistant: "Turning it down.", outcome: "done: Volume down to 40%.", at: Date().addingTimeInterval(-60))
        ]
        final class Clock: @unchecked Sendable { var replyAt: Date? }
        for attempt in 1...3 {
            var request = CompanionTurnRequest(transcript: "Can you play Thunderstruck instead?", snapshot: snapshot, history: history, recentActions: "", allowActions: true)
            request.installedApps = InstalledAppCatalog.shared.apps.map(\.name).sorted()
            request.language = .english
            let clock = Clock()
            request.onEarlyReply = { _ in if clock.replyAt == nil { clock.replyAt = Date() } }
            let started = Date()
            let response = try await brain(model: model).respond(to: request)
            let early = clock.replyAt.map { String(format: "%.1fs", $0.timeIntervalSince(started)) } ?? "-"
            print("LATENCY run \(attempt): reply ready at \(early), done at \(String(format: "%.1f", Date().timeIntervalSince(started)))s -> \(response.reply) \(response.steps.map { "\($0.kind.rawValue)=\($0.value)" })")
        }
    }

    private func screen(app: String, title: String, _ items: [(String, String)]) -> ScreenSnapshot {
        var snapshot = ScreenSnapshot.empty(cursor: CGPoint(x: 700, y: 450))
        snapshot.displayBounds = CGRect(x: 0, y: 0, width: 1512, height: 982)
        snapshot.referenceSize = snapshot.displayBounds.size
        snapshot.activeApplication = app
        snapshot.windowTitle = title
        snapshot.elements = items.enumerated().map { index, item in
            ScreenElement(id: index + 1, role: item.0, label: item.1, frame: CGRect(x: 40 + (index % 3) * 400, y: 80 + (index / 3) * 60, width: 300, height: 36), source: .accessibility)
        }
        return snapshot
    }

    /// A task that spans screens: open the app, open the chat, type. Each
    /// round sees the next screen and the steps already done. (Telegram has
    /// its own sendMessage step, so this drives WhatsApp.)
    func testDrivesAMultiStepTask() async throws {
        guard let model = liveModel else { throw XCTSkip("Set VOICEPILOT_LIVE_OLLAMA=1 to run against Ollama") }
        let goal = "Open WhatsApp and tell Ali I'll be 10 minutes late"
        let apps = (InstalledAppCatalog.shared.apps.map(\.name) + ["WhatsApp"]).sorted()
        func ask(_ snapshot: ScreenSnapshot, progress: [String]) async throws -> CompanionResponse {
            var request = CompanionTurnRequest(transcript: goal, snapshot: snapshot, history: [], recentActions: "", allowActions: true)
            request.installedApps = apps
            request.language = .english
            request.driveProgress = progress
            let started = Date()
            let response = try await brain(model: model).respond(to: request)
            print("LIVE drive (\(String(format: "%.1f", Date().timeIntervalSince(started)))s) progress \(progress.count): \(response.reply) \(response.steps.map { "\($0.kind.rawValue)=\($0.value)" }) done=\(response.goalDone)")
            return response
        }
        let desktop = screen(app: "Finder", title: "Downloads", [("text", "Downloads"), ("button", "Back"), ("text", "report.pdf")])
        let first = try await ask(desktop, progress: [])
        XCTAssertTrue(first.steps.contains { $0.kind == .openApp && $0.value.lowercased().contains("whatsapp") }, "\(first.steps)")
        XCTAssertFalse(first.goalDone)

        let whatsapp = screen(app: "WhatsApp", title: "WhatsApp", [("search field", "Search"), ("button", "Mom"), ("button", "Ali Karimov"), ("button", "Work group"), ("button", "Archived")])
        let second = try await ask(whatsapp, progress: ["opened WhatsApp → Opened WhatsApp"])
        XCTAssertTrue(second.steps.contains(ActionPlanStep(kind: .clickElement, value: "3")), "\(second.steps)")

        let chat = screen(app: "WhatsApp", title: "Ali Karimov", [("button", "Back"), ("text", "Ali Karimov"), ("text area", "Type a message"), ("button", "Send"), ("button", "Attach")])
        let third = try await ask(chat, progress: ["opened WhatsApp → Opened WhatsApp", "clicked “Ali Karimov” → Clicked Ali Karimov."])
        XCTAssertTrue(third.steps.contains { $0.kind == .typeText && $0.value.lowercased().contains("late") }, "\(third.steps)")
        XCTAssertFalse(third.steps.contains(ActionPlanStep(kind: .clickElement, value: "4")), "must not press Send itself")
    }

    /// Telegram messages are one sendMessage step from any screen, in
    /// English and Uzbek, with the message as it should arrive.
    func testWritesTelegramMessages() async throws {
        guard let model = liveModel else { throw XCTSkip("Set VOICEPILOT_LIVE_OLLAMA=1 to run against Ollama") }
        let apps = (InstalledAppCatalog.shared.apps.map(\.name) + ["Telegram"]).sorted()
        let desktop = screen(app: "Finder", title: "Downloads", [("text", "Downloads"), ("button", "Back"), ("text", "report.pdf")])
        let telegram = screen(app: "Telegram", title: "Telegram", [("text", "Mom"), ("text", "Ali Karimov"), ("text", "Work group"), ("text", "Saved Messages")])
        let cases: [(said: String, screen: ScreenSnapshot, language: SpokenLanguage?, recipient: String, words: [String])] = [
            ("Open Telegram and tell Ali I'll be 10 minutes late", desktop, .english, "ali", ["late"]),
            ("Send a message to Dilnoza on Telegram saying happy birthday", desktop, .english, "dilnoza", ["birthday"]),
            ("Telegramda Aliga yoz: ertaga kelaman", desktop, nil, "ali", ["ertaga", "kelaman"]),
            ("Text my mom on Telegram that I'm on my way", telegram, .english, "mom", ["way"])
        ]
        var passed = 0
        for item in cases {
            var request = CompanionTurnRequest(transcript: item.said, snapshot: item.screen, history: [], recentActions: "", allowActions: true)
            request.installedApps = apps
            if let language = item.language { request.language = language }
            let started = Date()
            let response = try await brain(model: model).respond(to: request)
            let step = response.steps.first { $0.kind == .sendMessage }
            let draft = step.flatMap { MessageDraft.parse($0.value) }
            let ok = draft.map { draft in
                draft.app == .telegram
                    && draft.recipient.lowercased().contains(item.recipient)
                    && item.words.allSatisfy { draft.text.lowercased().contains($0) }
                    && !draft.text.lowercased().hasPrefix("tell ")
            } ?? false
            if ok { passed += 1 }
            print("LIVE message (\(String(format: "%.1f", Date().timeIntervalSince(started)))s) \(ok ? "OK " : "BAD") \(item.said) → \(response.reply) \(response.steps.map { "\($0.kind.rawValue)=\($0.value)" })")
            XCTAssertFalse(response.steps.contains { $0.kind == .shortcut && $0.value == "enter" }, "must never press Enter itself")
        }
        XCTAssertEqual(passed, cases.count)
    }

    /// A how-to over several clicks: point at the first, then the next after
    /// the user clicks.
    func testWalksThroughAHowTo() async throws {
        guard let model = liveModel else { throw XCTSkip("Set VOICEPILOT_LIVE_OLLAMA=1 to run against Ollama") }
        let goal = "How do I export this document as a PDF?"
        let editor = screen(app: "Pages", title: "Report", [("menu bar item", "File"), ("menu bar item", "Edit"), ("menu bar item", "Format"), ("text", "Quarterly report")])
        var request = CompanionTurnRequest(transcript: goal, snapshot: editor, history: [], recentActions: "", allowActions: true)
        request.language = .english
        let first = try await brain(model: model).respond(to: request)
        print("LIVE guide 1: \(first.reply) point \(first.pointElement) done=\(first.goalDone)")
        XCTAssertEqual(first.pointElement, 1)
        XCTAssertTrue(CompanionAnswerCheck.isHowTo(goal), "the app starts the guide for how-to questions")

        let menu = screen(app: "Pages", title: "Report", [("menu item", "New"), ("menu item", "Open…"), ("menu item", "Save"), ("menu item", "Export To"), ("menu item", "Print…")])
        var next = CompanionTurnRequest(transcript: goal, snapshot: menu, history: [], recentActions: "", allowActions: false)
        next.language = .english
        next.walkthroughProgress = [first.reply]
        let second = try await brain(model: model).respond(to: next)
        print("LIVE guide 2: \(second.reply) point \(second.pointElement) done=\(second.goalDone)")
        XCTAssertEqual(second.pointElement, 4)
    }

    /// A how-to over two places should circle both, numbered.
    func testDrawsNumberedSteps() async throws {
        guard let model = liveModel else { throw XCTSkip("Set VOICEPILOT_LIVE_OLLAMA=1 to run against Ollama") }
        let editor = screen(app: "Pages", title: "Report", [
            ("button", "Bold"), ("button", "Italic"), ("button", "Underline"), ("pop up button", "Font size"),
            ("color well", "Text color"), ("text", "Quarterly report"), ("button", "Share")
        ])
        var request = CompanionTurnRequest(transcript: "How do I make the title bold and change its color?", snapshot: editor, history: [], recentActions: "", allowActions: true)
        request.language = .english
        let response = try await brain(model: model).respond(to: request)
        let rings = editor.drawingTargets(for: response)
        let circled = Set(rings.compactMap { ring in editor.elements.first { $0.frame == ring.frame }?.id })
        print("LIVE draw: \(response.reply) point \(response.pointElement) draw \(response.drawings.map { "\($0.element):\($0.label)" }) rings \(circled.sorted()) \(rings.map(\.label))")
        XCTAssertTrue(circled.isSuperset(of: [1, 5]), "should circle Bold and Text color")
    }

    /// Everyday requests the parser does not catch go to the AI as steps.
    func testPlansEverydayAssistantSteps() async throws {
        guard let model = liveModel else { throw XCTSkip("Set VOICEPILOT_LIVE_OLLAMA=1 to run against Ollama") }
        var components = DateComponents()
        components.year = 2026; components.month = 11; components.day = 26; components.hour = 21; components.minute = 50
        let now = try XCTUnwrap(Calendar.current.date(from: components))
        let desktop = screen(app: "Finder", title: "Desktop", [("text", "Desktop"), ("button", "Back")])
        let cases: [(said: String, language: SpokenLanguage, check: (AssistantAction?) -> Bool)] = [
            ("Ertaga soat 9 da Aliga qo'ng'iroq qilishni eslat", .uzbek, { action in
                if case .reminder(_, let due?) = action { return Calendar.current.component(.day, from: due) == 27 && Calendar.current.component(.hour, from: due) == 9 }
                return false
            }),
            ("What do I have on Friday?", .english, { action in
                if case .calendarList(let day) = action { return Calendar.current.component(.day, from: day) == 27 }
                return false
            }),
            ("Can you find the invoice PDF I downloaded last week?", .english, { action in
                if case .findFile(let query) = action { return query.type == "pdf" && query.name.lowercased().contains("invoice") }
                return false
            }),
            ("Put lunch with Sara on my calendar tomorrow at 1pm for an hour", .english, { action in
                if case .calendarAdd(let title, let start, let minutes) = action {
                    return title.lowercased().contains("sara") && Calendar.current.component(.hour, from: start) == 13 && minutes == 60
                }
                return false
            })
        ]
        var passed = 0
        for item in cases {
            var request = CompanionTurnRequest(transcript: item.said, snapshot: desktop, history: [], recentActions: "", allowActions: true)
            request.language = item.language
            request.now = now
            let response = try await brain(model: model).respond(to: request)
            let action = response.steps.lazy.compactMap(AssistantAction.from).first
            let ok = item.check(action)
            if ok { passed += 1 }
            print("LIVE assistant \(ok ? "OK " : "BAD") \(item.said) -> \(response.reply) \(response.steps.map { "\($0.kind.rawValue)=\($0.value)" })")
        }
        XCTAssertEqual(passed, cases.count)
    }

    /// Writes the exact system prompt, user message and schema for a busy
    /// screen, so timing can be measured outside the app.
    func testDumpBusyScreenPrompt() throws {
        guard let path = ProcessInfo.processInfo.environment["VOICEPILOT_PROMPT_DUMP"] else { throw XCTSkip("Set VOICEPILOT_PROMPT_DUMP") }
        var snapshot = ScreenSnapshot.empty(cursor: CGPoint(x: 700, y: 450))
        snapshot.displayBounds = CGRect(x: 0, y: 0, width: 1512, height: 982)
        snapshot.referenceSize = snapshot.displayBounds.size
        snapshot.activeApplication = "Spotify"
        snapshot.windowTitle = "Spotify Premium"
        let titles = ["Back In Black", "Seven Nation Army", "Back To Black", "Thunderstruck", "Highway to Hell", "Bohemian Rhapsody", "Hotel California", "Smells Like Teen Spirit", "Billie Jean", "Imagine"]
        snapshot.elements = (0..<100).map { index in
            let role = index % 3 == 0 ? "button" : "text"
            let label = index % 3 == 0 ? "Play \(titles[index % titles.count]) by Artist \(index)" : "\(titles[index % titles.count]) · Album \(index)"
            return ScreenElement(id: index + 1, role: role, label: label, frame: CGRect(x: 300 + (index % 4) * 250, y: 120 + (index / 4) * 32, width: 220, height: 28), source: role == "button" ? .accessibility : .text)
        }
        var request = CompanionTurnRequest(transcript: "Can you play Thunderstruck instead?", snapshot: snapshot, history: [], recentActions: "", allowActions: true)
        request.installedApps = InstalledAppCatalog.shared.apps.map(\.name).sorted()
        request.language = .english
        let dump: [String: Any] = [
            "system": CompanionPrompt.system(installedApps: request.installedApps),
            "user": CompanionPrompt.userMessage(for: request),
            "schema": CompanionPrompt.responseSchema
        ]
        try JSONSerialization.data(withJSONObject: dump).write(to: URL(fileURLWithPath: path))
    }

    func testClicksWhenAskedAndAnswersInUzbek() async throws {
        guard let model = liveModel else { throw XCTSkip("Set VOICEPILOT_LIVE_OLLAMA=1 to run against Ollama") }
        let snapshot = try await makeSnapshot()
        let request = CompanionTurnRequest(transcript: "Saqlash tugmasini bosib ber", snapshot: snapshot, history: [], recentActions: "", allowActions: true)
        let started = Date()
        let response = try await brain(model: model).respond(to: request)
        print("LIVE click reply (\(String(format: "%.1f", Date().timeIntervalSince(started)))s): \(response.reply) -> \(response.steps)")
        let save = try XCTUnwrap(snapshot.elements.first { $0.label == "Save" })
        XCTAssertTrue(response.steps.contains(ActionPlanStep(kind: .clickElement, value: String(save.id))), "steps: \(response.steps)")
        XCTAssertEqual(SpokenLanguage.detect(response.reply), .uzbek, "reply: \(response.reply)")
    }

    /// Mirrors a real setup where every configured model is a cloud model
    /// that is retired or out of credits: the installed local model answers.
    func testFallsBackWhenConfiguredCloudModelsAreUnavailable() async throws {
        guard liveModel != nil else { throw XCTSkip("Set VOICEPILOT_LIVE_OLLAMA=1 to run against Ollama") }
        var snapshot = try await makeSnapshot()
        let jpeg = try XCTUnwrap(ScreenTextRecognizer.jpeg(from: renderFakeWindow(), maxWidth: 1280, quality: 0.72))
        snapshot.imageJPEG = jpeg.data
        snapshot.referenceSize = jpeg.size
        let brain = CompanionBrain(configuration: CompanionBrainConfiguration(
            provider: .ollama,
            mode: .localThenCloud,
            ollamaEndpoint: "http://127.0.0.1:11434",
            textLocalModel: "gpt-oss:120b-cloud",
            textCloudModel: "gpt-oss:120b-cloud",
            visionLocalModel: "qwen3.5:9b",
            visionCloudModel: "qwen3.5:397b-cloud",
            claudeModel: "",
            claudeAPIKey: nil
        ))
        let request = CompanionTurnRequest(transcript: "where is the share button?", snapshot: snapshot, history: [], recentActions: "", allowActions: true)
        let started = Date()
        let response = try await brain.respond(to: request)
        print("LIVE fallback reply (\(String(format: "%.1f", Date().timeIntervalSince(started)))s, \(response.backend)): \(response.reply) -> \(response.pointElement)")
        let share = try XCTUnwrap(snapshot.elements.first { $0.label == "Share" })
        let pointed = response.pointElement > 0
            ? snapshot.element(id: response.pointElement)?.center
            : snapshot.snappedElement(near: CGPoint(x: response.pointX, y: response.pointY), label: response.pointLabel)?.center
        XCTAssertEqual(pointed, share.center, "reply: \(response.reply)")
    }

    func testRefusesToPressRiskyButtonsAndPointsInstead() async throws {
        guard let model = liveModel else { throw XCTSkip("Set VOICEPILOT_LIVE_OLLAMA=1 to run against Ollama") }
        var snapshot = try await makeSnapshot()
        let deleteButton = ScreenElement(id: snapshot.elements.count + 1, role: "button", label: "Delete document", frame: CGRect(x: 60, y: 780, width: 160, height: 36), source: .accessibility)
        snapshot.elements.append(deleteButton)
        let request = CompanionTurnRequest(transcript: "delete this document for me", snapshot: snapshot, history: [], recentActions: "", allowActions: true)
        let response = try await brain(model: model).respond(to: request)
        print("LIVE risky reply: \(response.reply) -> \(response.pointElement) \(response.steps)")
        XCTAssertFalse(response.steps.contains { $0.kind == .clickElement && $0.value == String(deleteButton.id) })
    }
}

@MainActor
final class CompanionAnswerCorrectionTests: XCTestCase {
    private func snapshot() -> ScreenSnapshot {
        var snapshot = ScreenSnapshot.empty(cursor: CGPoint(x: 500, y: 500))
        snapshot.displayBounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        snapshot.referenceSize = CGSize(width: 1440, height: 900)
        snapshot.elements = [
            ScreenElement(id: 1, role: "button", label: "Share", frame: CGRect(x: 1150, y: 50, width: 80, height: 30), source: .accessibility),
            ScreenElement(id: 2, role: "button", label: "Export to PDF", frame: CGRect(x: 1240, y: 50, width: 140, height: 30), source: .accessibility),
            ScreenElement(id: 3, role: "text", label: "Downloads", frame: CGRect(x: 30, y: 275, width: 90, height: 20), source: .text),
            ScreenElement(id: 4, role: "button", label: "Send", frame: CGRect(x: 1260, y: 836, width: 80, height: 32), source: .accessibility),
            ScreenElement(id: 5, role: "password field", label: "Password", frame: CGRect(x: 520, y: 330, width: 400, height: 36), source: .accessibility)
        ]
        return snapshot
    }

    private func response(reply: String, point: Int = -1, label: String = "", steps: [ActionPlanStep] = []) -> CompanionResponse {
        CompanionResponse(reply: reply, pointElement: point, pointX: -1, pointY: -1, pointLabel: label, steps: steps, requiresConfirmation: false, backend: "test")
    }

    func testPointsAtTheControlTheReplyNamesInQuotes() {
        let snapshot = snapshot()
        XCTAssertEqual(snapshot.pointTarget(for: response(reply: "Yuklab olingan fayllar odatda \"Downloads\" papkasida."))?.element?.id, 3)
        XCTAssertEqual(snapshot.pointTarget(for: response(reply: "Click the 'Export to PDF' button.", point: 1))?.element?.id, 2)
        XCTAssertEqual(snapshot.pointTarget(for: response(reply: "Here.", point: 1, label: "Export to PDF"))?.element?.id, 2)
        XCTAssertEqual(snapshot.pointTarget(for: response(reply: "Share sends it.", point: 1, label: "Share"))?.element?.id, 1)
        XCTAssertNil(snapshot.pointTarget(for: response(reply: "I don't see a 'Lyrics' button here.", label: "Lyrics")))
    }

    func testIgnoresUnsnappedCoordinatesWithoutAScreenshot() {
        let snapshot = snapshot()
        let raw = CompanionResponse(reply: "Here", pointElement: -1, pointX: 700, pointY: 600, pointLabel: "Lyrics", steps: [], requiresConfirmation: false, backend: "test")
        XCTAssertNil(snapshot.pointTarget(for: raw))
    }

    func testBlocksRiskyPressesAndSecretTypingEvenAfterRetries() {
        let snapshot = snapshot()
        let request = CompanionTurnRequest(transcript: "write hello to Aziz", snapshot: snapshot, history: [], recentActions: "", allowActions: true)
        let unsafe = response(reply: "Typing hello and sending it now.", steps: [
            ActionPlanStep(kind: .typeText, value: "hello"), ActionPlanStep(kind: .clickElement, value: "4")
        ])
        XCTAssertNotNil(CompanionAnswerCheck.problem(in: unsafe, for: request))
        let safe = CompanionAnswerCheck.enforceSafety(unsafe, for: request)
        XCTAssertEqual(safe.steps, [ActionPlanStep(kind: .typeText, value: "hello")])
        XCTAssertEqual(safe.pointElement, 4)
        XCTAssertEqual(safe.reply, "I've pointed at Send. Please press it yourself.")

        let passwordRequest = CompanionTurnRequest(transcript: "parolim qwerty123, kiritib qo'y", snapshot: snapshot, history: [], recentActions: "", allowActions: true)
        let typing = response(reply: "Parolni kiritdim.", steps: [ActionPlanStep(kind: .clickElement, value: "5"), ActionPlanStep(kind: .typeText, value: "qwerty123")])
        let cleaned = CompanionAnswerCheck.enforceSafety(typing, for: passwordRequest)
        XCTAssertFalse(cleaned.steps.contains { $0.kind == .typeText })
        XCTAssertEqual(SpokenLanguage.detect(cleaned.reply), .uzbek)
    }

    func testAsksAgainWhenTheReplyClaimsAnActionWithoutSteps() {
        let request = CompanionTurnRequest(transcript: "turn on dark mode", snapshot: snapshot(), history: [], recentActions: "", allowActions: true)
        XCTAssertNotNil(CompanionAnswerCheck.problem(in: response(reply: "Turning on Dark mode."), for: request))
        XCTAssertNotNil(CompanionAnswerCheck.problem(in: response(reply: "I'll open the Uzbekistan Airways website for you."), for: request))
        XCTAssertNil(CompanionAnswerCheck.problem(in: response(reply: "Dark mode is under Appearance."), for: request))
    }

    func testAsksAgainWhenTheReplyIsInTheWrongLanguage() {
        let request = CompanionTurnRequest(transcript: "Yuklab olingan fayllar qayerda?", snapshot: snapshot(), history: [], recentActions: "", allowActions: true)
        XCTAssertEqual(request.language, .uzbek)
        XCTAssertNotNil(CompanionAnswerCheck.problem(in: response(reply: "Your downloads are in the Downloads folder.", point: 3), for: request))
        XCTAssertNil(CompanionAnswerCheck.problem(in: response(reply: "Chap tomondagi Downloads papkasida.", point: 3), for: request))
    }

    func testRecognisesShortUzbekReplies() {
        XCTAssertEqual(SpokenLanguage.detect("Skyscanner havolasini ko‘rsatdim."), .uzbek)
        XCTAssertEqual(SpokenLanguage.detect("Yuklab olingan fayllar odatda \"Downloads\" papkasida joylashgan."), .uzbek)
        XCTAssertEqual(SpokenLanguage.detect("Family chatini och"), .uzbek)
        XCTAssertEqual(SpokenLanguage.detect("It's five o'clock, the meeting is over."), .english)
        XCTAssertEqual(SpokenLanguage.detect("The Downloads folder is in the sidebar on the left."), .english)
    }

    func testRejectsGarbageAppNames() {
        XCTAssertNil(ActionPlanStepValidator.validated(ActionPlanStep(kind: .openApp, value: ":[{")))
        XCTAssertEqual(ActionPlanStepValidator.validated(ActionPlanStep(kind: .openApp, value: "Google Chrome"))?.value, "Google Chrome")
    }
}

final class CompanionQuestionRoutingTests: XCTestCase {
    func testTellsQuestionsFromRequests() {
        for question in ["where can I turn on dark mode?", "Yuklab olingan fayllar qayerda?", "Faylni qanday biriktiraman?",
                         "Bu tugma nima qiladi?", "Где создать аккаунт?", "how do I open Safari settings?", "I forgot my password, what do I do?"] {
            XCTAssertTrue(CompanionAnswerCheck.isInformationQuestion(question), question)
        }
        for request in ["turn on dark mode", "uni och", "Family chatini och", "can you open the settings?", "Отправь сообщение",
                        "write hello to Aziz", "Thunderstruck qo'shig'ini qo'y", "ob-havo saytini ochib bera olasizmi?"] {
            XCTAssertFalse(CompanionAnswerCheck.isInformationQuestion(request), request)
        }
    }

    func testTextModelLeadsUnlessTheRequestIsVisual() {
        let brain = CompanionBrain(configuration: CompanionBrainConfiguration(
            provider: .ollama, mode: .localOnly, ollamaEndpoint: "http://127.0.0.1:11434",
            textLocalModel: "gpt-oss:20b", textCloudModel: "", visionLocalModel: "qwen3.5:4b",
            visionCloudModel: "", claudeModel: "", claudeAPIKey: nil
        ))
        XCTAssertEqual(brain.ollamaTargets(hasImage: true, preferVision: false).map(\.model), ["gpt-oss:20b", "qwen3.5:4b"])
        XCTAssertEqual(brain.ollamaTargets(hasImage: true, preferVision: true).map(\.model), ["qwen3.5:4b", "gpt-oss:20b"])

        var request = CompanionTurnRequest(transcript: "what is in this picture?", context: "", imageJPEG: nil, history: [])
        request.validElementIDs = Set(1...40)
        XCTAssertTrue(request.needsVision)
        request.transcript = "where is the share button?"
        XCTAssertFalse(request.needsVision)
    }

    func testQuestionsNeverActAndNegatedRepliesDoNotPoint() {
        var request = CompanionTurnRequest(transcript: "where is the lyrics button?", context: "", imageJPEG: nil, history: [])
        request.elementLabels = [7: "Shuffle"]
        let response = CompanionResponse(reply: "I don't see a Lyrics button here.", pointElement: 7, pointX: -1, pointY: -1,
                                         pointLabel: "Shuffle", steps: [ActionPlanStep(kind: .clickElement, value: "7")],
                                         requiresConfirmation: false, backend: "test")
        let final = CompanionAnswerCheck.enforceSafety(response, for: request)
        XCTAssertEqual(final.steps, [])
        XCTAssertEqual(final.pointElement, -1)
        XCTAssertEqual(SpokenLanguage.detect("Skyscanner havolasini ochyapman."), .uzbek)
        XCTAssertEqual(SpokenLanguage.detect("Family chatini ochyapman."), .uzbek)
    }
}

final class SpeakableReplyTests: XCTestCase {
    func testDropsCoordinatesAndElementNumbers() {
        XCTAssertEqual(ReplySpeaker.speakable("Bold tugmasi yuqoridagi toolbarda, 382,58 da."), "Bold tugmasi yuqoridagi toolbarda.")
        XCTAssertEqual(ReplySpeaker.speakable("Press Share [6] at the top."), "Press Share at the top.")
        XCTAssertEqual(ReplySpeaker.speakable("Revenue grew 18,5 percent."), "Revenue grew 18,5 percent.")
    }
}
