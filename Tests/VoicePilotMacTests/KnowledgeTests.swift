import SwiftUI
import XCTest
@testable import VoicePilotMac

@MainActor
final class KnowledgeTests: XCTestCase {
    func testSearchResultsAreParsed() {
        let html = """
        <div class="result"><a rel="nofollow" class="result__a" href="https://docs.swift.org/concurrency/">Swift <b>Concurrency</b></a>
        <a class="result__snippet" href="x">Use <b>task groups</b> &amp; async let.</a></div>
        <div class="result"><a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fpage&rut=1">Example</a>
        <a class="result__snippet" href="y">Second result</a></div>
        """
        let results = WebResearch.parseDuckDuckGo(html, limit: 5)
        XCTAssertEqual(results.map(\.url.absoluteString), ["https://docs.swift.org/concurrency/", "https://example.com/page"])
        XCTAssertEqual(results.first?.title, "Swift Concurrency")
        XCTAssertEqual(results.first?.snippet, "Use task groups & async let.")
    }

    func testPageTextKeepsContentDropsChrome() {
        let html = "<html><head><style>.a{}</style><script>var x=1</script></head><body><nav>Home About Contact</nav><h1>Title</h1><p>Tashkent is the capital and largest city of Uzbekistan, home to about three million people.</p><footer>Copyright</footer></body></html>"
        let text = WebResearch.htmlToText(html)
        XCTAssertTrue(text.contains("Tashkent is the capital"))
        XCTAssertFalse(text.contains("var x"))
        XCTAssertFalse(text.contains("Home About"))
        XCTAssertEqual(WebResearch.decodeEntities("caf&#233; &#x41; &amp;"), "café A &")
    }

    func testTriggersAndQueries() {
        XCTAssertEqual(CompanionPhrases.knowledgeStep(for: "Can you research the best laptops for students?")?.kind, .research)
        XCTAssertEqual(CompanionPhrases.knowledgeStep(for: "Summarize this page")?.kind, .explain)
        XCTAssertEqual(CompanionPhrases.knowledgeStep(for: "bu sahifa nima haqida")?.kind, .explain)
        XCTAssertNil(CompanionPhrases.knowledgeStep(for: "Where is the share button?"))
        XCTAssertNil(CompanionPhrases.knowledgeStep(for: "Explain what this button does"))
        XCTAssertEqual(KnowledgeAssistant.searchQuery(from: "Can you research the best laptops for students?"), "the best laptops for students")
        let parts = KnowledgeAssistant.split("Tashkent has about 3 million people [1].\n\n- **Population**: 3.1 million [1]\n- Capital since 1930 [2]")
        XCTAssertEqual(parts.spoken, "Tashkent has about 3 million people .")
        XCTAssertTrue(parts.body.hasPrefix("- **Population**"))
        let cited = KnowledgeAssistant.split("About 3.2 million.\n\n- **3,164,030** residents【1】 and growing【2†source】")
        XCTAssertEqual(cited.body, "- **3,164,030** residents[1] and growing[2]")
        let labelled = KnowledgeAssistant.split("About 3.2 million.\n\n---\n\n**Reading card**\n- Fact one [1]")
        XCTAssertEqual(labelled.body, "- Fact one [1]")
    }

    /// Live web research and an explanation. Run with VOICEPILOT_LIVE_RESEARCH=1
    /// (uses the internet and the local Ollama model).
    func testLiveResearchAndExplain() async throws {
        guard ProcessInfo.processInfo.environment["VOICEPILOT_LIVE_RESEARCH"] == "1" else { throw XCTSkip("Set VOICEPILOT_LIVE_RESEARCH=1") }
        let configuration = CompanionBrainConfiguration(
            provider: .ollama, mode: .localOnly, ollamaEndpoint: "http://127.0.0.1:11434", textLocalModel: "gpt-oss:20b",
            textCloudModel: "", visionLocalModel: "", visionCloudModel: "", claudeModel: "", claudeAPIKey: nil
        )
        var started = Date()
        let researched = await KnowledgeAssistant.research(query: "What is the population of Tashkent?", language: .english, configuration: configuration)
        let research = try XCTUnwrap(researched)
        print("LIVE research (\(String(format: "%.1f", Date().timeIntervalSince(started)))s): \(research.spoken)\n\(research.body)\nSOURCES \(research.sources.map { $0.url.host ?? "" })")
        XCTAssertFalse(research.spoken.isEmpty)
        XCTAssertFalse(research.sources.isEmpty)

        var snapshot = ScreenSnapshot.empty()
        snapshot.activeApplication = "Safari"
        snapshot.windowTitle = "URLSession | Apple Developer Documentation"
        snapshot.screenText = """
        URLSession
        An object that coordinates a group of related, network data transfer tasks.
        Overview
        The URLSession class and related classes provide an API for downloading data from and uploading data to endpoints indicated by URLs. Your app can also use this API to perform background downloads when your app isn't running or, in iOS, while your app is suspended.
        Within that session, you create tasks that optionally upload data to a server and then retrieve data from the server as a Data object or a file on disk.
        The URLSession API provides shared singleton session objects for basic requests. You can also create custom sessions with a configuration object.
        """
        started = Date()
        let explained = await KnowledgeAssistant.explain(question: "Explain this documentation simply", snapshot: snapshot, language: .english, configuration: configuration)
        let explanation = try XCTUnwrap(explained)
        print("LIVE explain (\(String(format: "%.1f", Date().timeIntervalSince(started)))s): \(explanation.spoken)\n\(explanation.body)")
        XCTAssertTrue(explanation.body.lowercased().contains("session") || explanation.spoken.lowercased().contains("session"))

        if let output = ProcessInfo.processInfo.environment["VOICEPILOT_CARD_OUTPUT"] {
            let renderer = ImageRenderer(content: AnswerCardContent(answer: research).padding(18).frame(width: 440).background(Color(white: 0.95)))
            renderer.scale = 2
            if let tiff = renderer.nsImage?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: output))
            }
        }
    }
}
