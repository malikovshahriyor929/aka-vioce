import Foundation

struct CommandParser {
    private let extractor = CommandExtractor()

    /// "can you open telegram please" → "open telegram", so polite requests
    /// run as instantly as bare commands.
    static func strippingPoliteness(_ text: String) -> String {
        var value = text
        let prefixes = [
            "can you please ", "could you please ", "would you please ", "can you ", "could you ", "would you ", "will you ",
            "please ", "hey ", "ok ", "okay ", "iltimos ", "можешь ", "пожалуйста "
        ]
        var changed = true
        while changed {
            changed = false
            for prefix in prefixes where value.hasPrefix(prefix) {
                value = String(value.dropFirst(prefix.count))
                changed = true
            }
        }
        for suffix in [" please", " for me", " iltimos", " пожалуйста"] where value.hasSuffix(suffix) {
            value = String(value.dropLast(suffix.count))
        }
        return value.trimmingCharacters(in: .whitespaces)
    }

    func parse(_ rawText: String, context: CommandParsingContext? = nil) -> CommandIntent {
        let extracted = extractor.extractLatestCommand(from: rawText)
        var text = StringNormalizer.normalize(extracted.isEmpty ? rawText : extracted)
        text = removingWakeWordPrefix(from: text)
        text = Self.strippingPoliteness(text)
        guard !text.isEmpty else { return .unknown(rawText) }

        if [
            "what am i doing", "what are we doing", "what was i doing", "where were we",
            "what is the current context", "remember what i am doing",
            "nima qilyapman", "nima qilayapman", "nima qilayotgan edik", "qayerda qolgan edik",
            "hozir nima qilyapman", "contextni ayt", "kontekstni ayt"
        ].contains(text) {
            return .recallContext
        }

        if [
            "stop", "cancel", "stop listen", "stop listening", "stop listen please",
            "toxta", "to'xta", "tuxta", "tinglashni toxta", "tinglashni to'xta", "eshitishni toxta", "bekor qil"
        ].contains(text) {
            return .stop
        }

        if let email = parseEmail(rawText, normalized: text) {
            return .composeEmail(email)
        }

        if let mediaCommand = parseMediaControl(text) {
            return .mediaControl(mediaCommand)
        }

        if let contextualIntent = parseContextualFollowUp(text, context: context) {
            return contextualIntent
        }

        if let browserCommand = parseBrowserTabControl(text) {
            return .browserTabs(browserCommand)
        }

        if let windowCommand = parseWindowControl(text) {
            return .windowControl(windowCommand)
        }

        if let query = parseSpotifyPlay(text) {
            return .playMedia(query)
        }

        if let ordinalTarget = ordinalClickTarget(text) {
            return .click(ordinalTarget)
        }

        if let action = AssistantParser.parse(rawText) {
            return .assistant(action)
        }

        if let volume = VolumeController.parse(text) {
            return .volume(volume)
        }

        if let appName = parseOpenApp(text) {
            return .openApp(appName: appName)
        }

        if text == "scroll down" || text == "pastga scroll" || text == "pastga skroll" {
            return .scrollDown
        }

        if text == "scroll up" || text == "tepaga scroll" || text == "tepaga skroll" {
            return .scrollUp
        }

        if let shortcut = parseShortcut(text) {
            return .shortcut(shortcut)
        }

        if let typed = text.removingPrefix("type "), !typed.isEmpty {
            return .typeText(text: typed)
        }

        if let typed = text.removingPrefix("yoz "), !typed.isEmpty {
            return .typeText(text: typed)
        }

        if let query = text.removingPrefix("search "), !query.isEmpty {
            return .search(query)
        }

        if let query = text.removingPrefix("qidir "), !query.isEmpty {
            return .search(query)
        }

        if let target = parseClick(text) {
            return .click(target)
        }

        return .unknown(rawText)
    }

    private func parseOpenApp(_ text: String) -> String? {
        if AppAliasResolver.knownAliases.contains(text),
           let appName = AppAliasResolver.resolve(text) {
            return appName
        }

        if let target = text.removingPrefix("open ") {
            return AppAliasResolver.resolve(target)
        }

        if let target = text.removingSuffix(" och") {
            return AppAliasResolver.resolve(target)
        }

        // Other ways to say "open" in Uzbek: "spotifyni ochib ber", "telegramni ishga tushir".
        for ending in [" ochib ber", " ochib bering", " ochibber", " ochgin", " oching", " ochchi", " ochvor", " ni ishga tushir", " ishga tushir"] {
            if let target = text.removingSuffix(ending), !target.isEmpty {
                return AppAliasResolver.resolve(target)
            }
        }

        return nil
    }

    private func parseShortcut(_ text: String) -> ShortcutType? {
        switch text {
        case "copy", "copy qil", "nusxa ol":
            .copy
        case "paste", "paste qil", "joyla":
            .paste
        case "save", "saqla":
            .save
        case "undo", "orqaga qaytar":
            .undo
        case "new tab", "new tab och", "yangi tab", "yangi tab och":
            .newTab
        case "close tab", "tabni yop", "tab yop":
            .closeTab
        case "focus address bar", "address bar", "search bar":
            .focusAddressBar
        case "press enter", "enter", "return":
            .enter
        default:
            nil
        }
    }

    private func parseClick(_ text: String) -> String? {
        if ["click", "bos", "buni bos", "shuni bos", "click it"].contains(text) {
            return "cursor"
        }

        for prefix in ["click ", "press ", "bos "] {
            if let target = text.removingPrefix(prefix), !target.isEmpty {
                return target
            }
        }

        for suffix in [
            " linkini bos", " havolasini bos", " tugmasini bos", " saytini och", " saytiga kir",
            " ni bos", "ni bos", " ni och", "ni och", " ga kir", "ga kir"
        ] {
            if let target = text.removingSuffix(suffix), !target.isEmpty {
                return target
            }
        }

        return nil
    }

    private func ordinalClickTarget(_ text: String) -> String? {
        let phrases = [
            "birinchi natijani och": "birinchi natija",
            "ikkinchi natijani och": "ikkinchi natija",
            "uchinchi natijani och": "uchinchi natija",
            "birinchi linkni bos": "birinchi link",
            "ikkinchi linkni bos": "ikkinchi link",
            "uchinchi linkni bos": "uchinchi link",
            "open first result": "first result",
            "open second result": "second result",
            "open third result": "third result",
            "open first link": "first link",
            "open second link": "second link",
            "open third link": "third link",
            "click first link": "first link",
            "click second link": "second link",
            "click third link": "third link"
        ]
        return phrases[text]
    }

    private func parseEmail(_ rawText: String, normalized text: String) -> EmailDraft? {
        let emailKeywords = ["email", "e mail", "mail yoz", "xat yoz"]
        let actionKeywords = ["compose", "write", "send", "new", "yoz", "yubor", "tayyorla"]
        guard emailKeywords.contains(where: text.contains),
              actionKeywords.contains(where: text.contains) else { return nil }

        let raw = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedRaw = StringNormalizer.normalize(raw)
        let subject = section(
            in: normalizedRaw,
            after: ["subject", "mavzu"],
            before: ["message", "body", "xabar", "matn"]
        )
        let body = section(
            in: normalizedRaw,
            after: ["message", "body", "xabar", "matn"],
            before: []
        )
        let recipient = explicitEmailAddress(in: raw)
            ?? spokenEmailAddress(in: normalizedRaw)
            ?? ""

        return EmailDraft(recipient: recipient, subject: subject, body: body)
    }

    private func parseSpotifyPlay(_ text: String) -> String? {
        if let query = text.removingPrefix("play "), !query.isEmpty {
            return stripSpotifyQualifier(from: query)
        }
        if let query = text.removingPrefix("spotify play "), !query.isEmpty {
            return stripSpotifyQualifier(from: query)
        }
        for suffix in [" spotifyda qoy", " spotifydan qoy", " spotifyda qo'y", " spotifydan qo'y"] {
            if let query = text.removingSuffix(suffix), !query.isEmpty {
                return query.removingSuffix("ni") ?? query
            }
        }
        return nil
    }

    private func parseMediaControl(_ text: String) -> MediaCommand? {
        switch text {
        case "stop music", "pause music", "stop the music", "pause the music",
             "musicni toxta", "musicni to'xta", "musiqani toxta", "musiqani to'xta":
            .pause
        case "resume music", "continue music", "play music", "musicni davom ettir", "musiqani davom ettir":
            .resume
        case "next song", "next track", "next music", "skip song", "skip track", "play next",
             "keyingi qoshiq", "keyingi qo'shiq", "keyingi musiqa", "keyingisini qoy", "keyingisini qo'y":
            .next
        case "previous song", "previous track", "previous music", "go back one",
             "oldingi qoshiq", "oldingi qo'shiq", "oldingi musiqa", "oldingisini qoy", "oldingisini qo'y":
            .previous
        case "play pause", "toggle music":
            .toggle
        default:
            nil
        }
    }

    private func parseContextualFollowUp(
        _ text: String,
        context: CommandParsingContext?
    ) -> CommandIntent? {
        guard let context else { return nil }

        let nextReferences = [
            "next one", "the next one", "play next one", "play the next one",
            "second one", "the second one", "play second one", "play the second one",
            "ikkinchisi", "ikkinchisini qoy", "ikkinchisini qo'y",
            "keyingisi", "keyingisini qoy", "keyingisini qo'y"
        ]
        let previousReferences = [
            "previous one", "the previous one", "first one", "the first one",
            "oldingi", "oldingisi", "oldingisini qoy", "oldingisini qo'y"
        ]

        if context.isSpotifyContext {
            if nextReferences.contains(text) { return .mediaControl(.next) }
            if previousReferences.contains(text) { return .mediaControl(.previous) }
            if ["pause it", "stop it", "stop that", "uni toxta", "uni to'xta"].contains(text) {
                return .mediaControl(.pause)
            }
            if ["play it", "resume it", "continue it", "uni davom ettir"].contains(text) {
                return .mediaControl(.resume)
            }
        }

        if context.isBrowserResultContext {
            if ["first one", "the first one", "open first one"].contains(text) {
                return .click("first result")
            }
            if ["second one", "the second one", "open second one"].contains(text) {
                return .click("second result")
            }
            if ["third one", "the third one", "open third one"].contains(text) {
                return .click("third result")
            }
        }

        return nil
    }

    private func parseBrowserTabControl(_ text: String) -> BrowserTabCommand? {
        switch text {
        case "close all tabs", "remove all tabs", "close every tab", "close all chrome tabs",
             "remove all chrome tabs", "close all browser tabs", "barcha tablarni yop",
             "hamma tablarni yop", "barcha tablarni remove qil", "hamma tablarni remove qil",
             "chromedagi barcha tablarni yop", "chromedagi hamma tablarni yop",
             "chromedagi barcha tablarni remove qil", "chromedagi hamma tablarni remove qil":
            .closeAll
        case "close tab", "close current tab", "current tabni yop", "hozirgi tabni yop":
            .closeCurrent
        case "close other tabs", "close all other tabs", "boshqa tablarni yop", "qolgan tablarni yop":
            .closeOthers
        case "reopen closed tab", "restore closed tab", "yopilgan tabni qayta och":
            .reopenClosed
        case "next tab", "keyingi tab":
            .next
        case "previous tab", "oldingi tab":
            .previous
        default:
            nil
        }
    }

    private func parseWindowControl(_ text: String) -> WindowCommand? {
        switch text {
        case "close window", "oynani yop": .close
        case "minimize window", "oynani kichraytir": .minimize
        case "toggle full screen", "full screen", "fullscreen qil": .toggleFullScreen
        case "hide app", "ilovani yashir": .hide
        default: nil
        }
    }

    private func stripSpotifyQualifier(from query: String) -> String {
        var value = query
        for suffix in [
            " on my spotify library", " from my spotify library", " in my spotify library",
            " on my library", " from my library", " in my library",
            " on spotify", " in spotify", " from spotify", " spotifyda"
        ] {
            if let stripped = value.removingSuffix(suffix), !stripped.isEmpty {
                value = stripped
                break
            }
        }
        if let stripped = value.removingSuffix(" music"), !stripped.isEmpty {
            value = stripped
        }
        return value
    }

    private func explicitEmailAddress(in text: String) -> String? {
        let pattern = #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#
        guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else {
            return nil
        }
        return String(text[range]).lowercased()
    }

    private func spokenEmailAddress(in text: String) -> String? {
        let endMarkers = [" subject ", " mavzu ", " message ", " body ", " xabar ", " matn "]
        var candidate = text
        if let toRange = candidate.range(of: " to ") {
            candidate = String(candidate[toRange.upperBound...])
        } else if let emailRange = candidate.range(of: " email ") {
            candidate = String(candidate[emailRange.upperBound...])
        } else {
            return nil
        }
        if let end = endMarkers.compactMap({ candidate.range(of: $0)?.lowerBound }).min() {
            candidate = String(candidate[..<end])
        }
        candidate = candidate
            .replacingOccurrences(of: " at ", with: "@")
            .replacingOccurrences(of: " dot ", with: ".")
            .replacingOccurrences(of: " ", with: "")
        return candidate.contains("@") && candidate.contains(".") ? candidate : nil
    }

    private func section(in text: String, after markers: [String], before endMarkers: [String]) -> String {
        guard let start = markers.compactMap({ marker -> String.Index? in
            text.range(of: " \(marker) ")?.upperBound
                ?? (text.hasPrefix("\(marker) ") ? text.index(text.startIndex, offsetBy: marker.count + 1) : nil)
        }).min() else { return "" }

        let tail = String(text[start...])
        let end = endMarkers.compactMap { tail.range(of: " \($0) ")?.lowerBound }.min()
        let value = end.map { String(tail[..<$0]) } ?? tail
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func removingWakeWordPrefix(from text: String) -> String {
        for prefix in ["one desk ", "onedesk "] where text.hasPrefix(prefix) {
            return String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }
}

private extension String {
    func removingPrefix(_ prefix: String) -> String? {
        guard hasPrefix(prefix) else { return nil }
        return String(dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func removingSuffix(_ suffix: String) -> String? {
        guard hasSuffix(suffix) else { return nil }
        return String(dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
