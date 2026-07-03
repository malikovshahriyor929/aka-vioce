import Foundation

@MainActor
final class TranscriptProcessor {
    private let parser: CommandParser
    private let router: CommandRouter

    init(parser: CommandParser, router: CommandRouter) {
        self.parser = parser
        self.router = router
    }

    func process(_ transcript: String) async -> CommandResult {
        let intent = parser.parse(transcript)
        return await router.route(intent, rawText: transcript)
    }
}
