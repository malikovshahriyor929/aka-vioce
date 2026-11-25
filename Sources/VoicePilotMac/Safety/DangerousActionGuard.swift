import Foundation

struct DangerousActionGuard {
    var safetyModeEnabled = true

    func validate(_ intent: CommandIntent) -> CommandResult? {
        guard safetyModeEnabled else { return nil }

        if case .typeText(let text) = intent, looksSensitive(text) {
            return .failed("Blocked text that looks sensitive.")
        }

        let dangerousWords = [
            "delete", "remove", "pay", "payment", "purchase", "buy now", "checkout",
            "send email", "submit", "confirm order", "rm -rf"
        ]
        let normalized = StringNormalizer.normalize(intent.displayName)
        if dangerousWords.contains(where: normalized.contains) {
            return .failed("Blocked potentially destructive command.")
        }

        return nil
    }

    private func looksSensitive(_ text: String) -> Bool {
        let normalized = StringNormalizer.normalize(text)
        return normalized.contains("password") || normalized.contains("credit card") || normalized.contains("ssn")
    }
}
