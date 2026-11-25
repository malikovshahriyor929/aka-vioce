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
