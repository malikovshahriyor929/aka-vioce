import Foundation

struct ActionPlan: Codable, Equatable, Sendable {
    var summary: String
    var steps: [ActionPlanStep]
    var requiresConfirmation: Bool
}

struct ActionPlanStep: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case openApp
        case shortcut
        case typeText
        case search
        case click
        /// Click a numbered element from the companion's screen snapshot.
        case clickElement
        case composeEmail
        case playMedia
        case mediaControl
        /// The Mac's sound: "up", "down", "mute", "unmute" or 0-100.
        case volume
        /// Seconds, "at 07:30" for an alarm, "cancel" or "status".
        case timer
        /// "title|2026-11-27T17:00".
        case reminder
        /// "list|2026-11-27" or "add|title|2026-11-27T15:00|60".
        case calendar
        /// "name|type|when|folder", opens the newest match.
        case findFile
        /// Reads the page, document or PDF on screen and explains it; value
        /// is the user's question (or empty).
        case explain
        /// Looks something up on the web and answers with sources.
        case research
        /// "Telegram|Ali|I'll be late": opens the chat and types the
        /// message; sending waits for the user's yes.
        case sendMessage
        case browserTabs
        case windowControl
        case scroll
        case stop
        case respond
        case unsupported
    }

    var kind: Kind
    var value: String
}
