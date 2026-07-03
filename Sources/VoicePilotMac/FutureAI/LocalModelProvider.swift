import Foundation

struct LocalModelProvider: AIProvider {
    enum LocalModelProviderError: Error {
        case notImplemented
    }

    func makeActionPlan(for transcript: String) async throws -> ActionPlan {
        throw LocalModelProviderError.notImplemented
    }
}
