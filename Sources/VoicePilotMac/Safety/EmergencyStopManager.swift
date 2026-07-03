import Foundation
import Combine

@MainActor
final class EmergencyStopManager: ObservableObject {
    @Published private(set) var isStopped = false

    func trigger() {
        isStopped = true
    }

    func reset() {
        isStopped = false
    }
}
