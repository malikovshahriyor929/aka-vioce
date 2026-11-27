import Foundation

struct HUDViewModel: Equatable {
    var state: HUDState
    var isListening: Bool
    var isWakeWordListening: Bool
    var transcript: String
    var parsedCommand: String
    var lastResult: String
    /// A multi-step job the companion is doing ("Open Telegram and tell Ali…").
    var task: HUDTask? = nil
    var buddy: BuddyColor = .blue

    static let idle = HUDViewModel(
        state: .idle,
        isListening: false,
        isWakeWordListening: false,
        transcript: "",
        parsedCommand: "",
        lastResult: "Ready"
    )
}

/// Progress of a job that takes several looks at the screen, shown as a
/// task card in the notch.
struct HUDTask: Equatable {
    enum Status: Equatable {
        case running
        /// Stopped on purpose to ask the user (for example before sending).
        case waiting
        case done
        case stopped
        case failed
    }

    var title: String
    var step: String
    var round: Int
    var maxRounds: Int
    var status: Status

    var fraction: Double {
        switch status {
        case .done: 1
        case .running: min(0.92, max(0.08, Double(round - 1) / Double(max(1, maxRounds))))
        default: min(1, max(0.08, Double(round) / Double(max(1, maxRounds))))
        }
    }
}
