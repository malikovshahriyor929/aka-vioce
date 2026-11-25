import Foundation

enum CommandParserExamples {
    static func results() -> [(input: String, parsed: CommandIntent)] {
        let parser = CommandParser()
        return [
            ("open Safari", parser.parse("open Safari")),
            ("Open Spotify open Spotify open Safari open Safari", parser.parse("Open Spotify open Spotify open Safari open Safari")),
            ("Spotify och", parser.parse("Spotify och")),
            ("open Google Chrome", parser.parse("open Google Chrome")),
            ("Safari och Safari och", parser.parse("Safari och Safari och")),
            ("Google linkini bos", parser.parse("Google linkini bos")),
            ("birinchi natijani och", parser.parse("birinchi natijani och")),
            ("open second link", parser.parse("open second link")),
            ("OneDesk stop listening", parser.parse("OneDesk stop listening")),
            ("open Mail", parser.parse("open Mail")),
            ("play Back in Black", parser.parse("play Back in Black")),
            ("stop music", parser.parse("stop music")),
            ("close all tabs", parser.parse("close all tabs")),
            ("chromedagi hamma tablarni remove qil", parser.parse("chromedagi hamma tablarni remove qil")),
            ("reopen closed tab", parser.parse("reopen closed tab")),
            ("minimize window", parser.parse("minimize window")),
            ("new email", parser.parse("new email")),
            ("write email to demo@example.com subject hello message how are you", parser.parse("write email to demo@example.com subject hello message how are you")),
            ("click About Google", parser.parse("click About Google"))
        ]
    }
}
