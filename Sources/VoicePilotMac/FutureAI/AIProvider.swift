import Foundation

struct AIPlanResult: Sendable {
    let plan: ActionPlan
    let backend: String
}

struct AICommandContext: Sendable {
    var activeApplication: String
    var visibleControls: String
    var cursorElement: String
    var lastSuccessfulAction: String
    var recentCommands: String
}

protocol AIProvider: Sendable {
    func makeActionPlan(for transcript: String, context: AICommandContext?) async throws -> AIPlanResult
}
