import Foundation

struct CommandParser {
    private let extractor = CommandExtractor()

    func parse(_ rawText: String) -> CommandIntent {
        let extracted = extractor.extractLatestCommand(from: rawText)
        let text = StringNormalizer.normalize(extracted.isEmpty ? rawText : extracted)
        guard !text.isEmpty else { return .unknown(rawText) }

        if ["stop", "cancel", "toxta", "to'xta", "tuxta", "bekor qil"].contains(text) {
            return .stop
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

        return .unknown(rawText)
    }

    private func parseOpenApp(_ text: String) -> String? {
        if let appName = AppAliasResolver.resolve(text),
           AppAliasResolver.knownAliases.contains(text) {
            return appName
        }

        if let target = text.removingPrefix("open ") {
            return AppAliasResolver.resolve(target)
        }

        if let target = text.removingSuffix(" och") {
            return AppAliasResolver.resolve(target)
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
