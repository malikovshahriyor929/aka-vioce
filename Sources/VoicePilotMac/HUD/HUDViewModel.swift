import Foundation

struct HUDViewModel: Equatable {
    var state: HUDState
    var transcript: String
    var parsedCommand: String
    var lastResult: String

    static let idle = HUDViewModel(
        state: .idle,
        transcript: "",
        parsedCommand: "",
        lastResult: "Ready"
    )
}
