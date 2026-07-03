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
        case scroll
        case stop
        case unsupported
    }

    var kind: Kind
    var value: String
}
