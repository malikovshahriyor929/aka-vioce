import Foundation

enum CommandParserExamples {
    static func results() -> [(input: String, parsed: CommandIntent)] {
        let parser = CommandParser()
        return [
            ("open Safari", parser.parse("open Safari")),
            ("Open Spotify open Spotify open Safari open Safari", parser.parse("Open Spotify open Spotify open Safari open Safari")),
            ("Spotify och", parser.parse("Spotify och")),
            ("open Google Chrome", parser.parse("open Google Chrome")),
            ("Safari och Safari och", parser.parse("Safari och Safari och"))
        ]
    }
}
