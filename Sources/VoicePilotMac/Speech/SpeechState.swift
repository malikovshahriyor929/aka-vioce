import Foundation

enum SpeechState: Equatable, Sendable {
    case idle
    case requestingPermission
    case listening
    case stopping
    case failed(String)

    var isListening: Bool {
        if case .listening = self { return true }
        return false
    }

    var label: String {
        switch self {
        case .idle: "Idle"
        case .requestingPermission: "Requesting permission"
        case .listening: "Listening"
        case .stopping: "Stopping"
        case .failed(let message): "Failed: \(message)"
        }
    }
}
