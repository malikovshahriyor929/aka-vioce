import Foundation

struct CommandExtractor {
    func extractLatestCommand(from transcript: String) -> String {
        let original = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = StringNormalizer.normalize(transcript)
        guard !text.isEmpty else { return "" }

        if looksLikeEmailCommand(text) {
            return original
        }

        if let command = firstOpenCommand(in: text) {
            return command
        }

        if let command = firstUzbekOpenCommand(in: text) {
            return command
        }

        return collapseRepeatedTokens(text)
    }

    private func looksLikeEmailCommand(_ text: String) -> Bool {
        let emailWords = ["email", "e mail", "mail yoz", "xat yoz"]
        let actionWords = ["compose", "write", "send", "new", "yoz", "yubor", "tayyorla"]
        return emailWords.contains(where: text.contains) && actionWords.contains(where: text.contains)
    }

    private func firstOpenCommand(in text: String) -> String? {
        for alias in AppAliasResolver.knownAliases {
            let pattern = "\\bopen\\s+\(NSRegularExpression.escapedPattern(for: alias))\\b"
            if text.range(of: pattern, options: .regularExpression) != nil {
                return "open \(alias)"
            }
        }
        return nil
    }

    private func firstUzbekOpenCommand(in text: String) -> String? {
        for alias in AppAliasResolver.knownAliases {
            let pattern = "\\b\(NSRegularExpression.escapedPattern(for: alias))\\s+och\\b"
            if text.range(of: pattern, options: .regularExpression) != nil {
                return "\(alias) och"
            }
        }
        return nil
    }

    private func collapseRepeatedTokens(_ text: String) -> String {
        let words = text.split(separator: " ").map(String.init)
        guard words.count > 1 else { return text }

        for length in 1...(words.count / 2) {
            let first = Array(words[0..<length])
            let second = Array(words[length..<min(words.count, length * 2)])
            if first == second {
                return first.joined(separator: " ")
            }
        }

        return text
    }
}
