import Foundation

struct HUDViewModel: Equatable {
    var state: HUDState
    var isListening: Bool
    var isWakeWordListening: Bool
    var transcript: String
    var parsedCommand: String
    var lastResult: String

    static let idle = HUDViewModel(
        state: .idle,
        isListening: false,
        isWakeWordListening: false,
        transcript: "",
        parsedCommand: "",
        lastResult: "Ready"
    )
}
