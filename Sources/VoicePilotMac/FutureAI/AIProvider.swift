import Foundation

protocol AIProvider {
    func makeActionPlan(for transcript: String) async throws -> ActionPlan
}
