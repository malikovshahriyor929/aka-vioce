import AppKit
import Foundation

enum PrivacySettingsPane {
    case microphone
    case speechRecognition
    case accessibility
    case screenRecording

    var url: URL? {
        let suffix: String
        switch self {
        case .microphone:
            suffix = "Privacy_Microphone"
        case .speechRecognition:
            suffix = "Privacy_SpeechRecognition"
        case .accessibility:
            suffix = "Privacy_Accessibility"
        case .screenRecording:
            suffix = "Privacy_ScreenCapture"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(suffix)")
    }

    var displayName: String {
        switch self {
        case .microphone:
            return "Microphone"
        case .speechRecognition:
            return "Speech Recognition"
        case .accessibility:
            return "Accessibility"
        case .screenRecording:
            return "Screen Recording"
        }
    }

    func open() {
        guard let url else { return }
        NSWorkspace.shared.open(url)
    }
}
