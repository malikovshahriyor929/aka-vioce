import Foundation

enum StringNormalizer {
    static func normalize(_ text: String) -> String {
        text
            .lowercased()
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
            .replacingOccurrences(of: #"[\p{P}\p{S}&&[^']]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        let a = Array(normalize(lhs))
        let b = Array(normalize(rhs))
        guard !a.isEmpty, !b.isEmpty else { return 0 }

        var previous = Array(0...b.count)
        for (i, left) in a.enumerated() {
            var current = [i + 1]
            for (j, right) in b.enumerated() {
                let substitution = previous[j] + (left == right ? 0 : 1)
                current.append(min(previous[j + 1] + 1, current[j] + 1, substitution))
            }
            previous = current
        }

        let distance = previous[b.count]
        let maxLength = max(a.count, b.count)
        return 1.0 - (Double(distance) / Double(maxLength))
    }
}
