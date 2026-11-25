import AppKit
import Foundation

struct EmailComposer {
    @MainActor
    func compose(_ draft: EmailDraft) -> CommandResult {
        let recipient = draft.recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        if !recipient.isEmpty, !isValidEmail(recipient) {
            return .failed("The email address does not look valid: \(recipient)")
        }

        var components = URLComponents()
        components.scheme = "mailto"
        components.path = recipient

        var queryItems: [URLQueryItem] = []
        let subject = draft.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = draft.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !subject.isEmpty { queryItems.append(URLQueryItem(name: "subject", value: subject)) }
        if !body.isEmpty { queryItems.append(URLQueryItem(name: "body", value: body)) }
        components.queryItems = queryItems.isEmpty ? nil : queryItems

        guard let url = components.url, NSWorkspace.shared.open(url) else {
            return .failed("Could not open a new email draft in the default Mail app.")
        }

        if recipient.isEmpty {
            return .ok("Opened a new email draft. Review it before sending.")
        }
        return .ok("Prepared an email draft to \(recipient). Review it before sending.")
    }

    static func decodeAIValue(_ value: String) -> EmailDraft? {
        let parts = value.components(separatedBy: "|||")
        guard parts.count == 3 else { return nil }
        return EmailDraft(
            recipient: parts[0].trimmingCharacters(in: .whitespacesAndNewlines),
            subject: parts[1].trimmingCharacters(in: .whitespacesAndNewlines),
            body: parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func isValidEmail(_ value: String) -> Bool {
        value.range(
            of: #"^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }
}
