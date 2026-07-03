import Foundation

enum ListeningLifecycleState: Equatable, Sendable {
    case idle
    case checkingPermissions
    case requestingMicrophone
    case requestingSpeech
    case startingAudioEngine
    case startingRecognitionTask
    case listening
    case hearingPartialTranscript
    case processingCommand
    case stoppingByUser
    case stopped
    case failed(reason: String)

    var label: String {
        switch self {
        case .idle: "Idle"
        case .checkingPermissions: "Checking permissions"
        case .requestingMicrophone: "Requesting Microphone"
        case .requestingSpeech: "Requesting Speech Recognition"
        case .startingAudioEngine: "Starting audio engine"
        case .startingRecognitionTask: "Starting recognition task"
        case .listening: "Listening"
        case .hearingPartialTranscript: "Hearing partial transcript"
        case .processingCommand: "Processing command"
        case .stoppingByUser: "Stopping by user"
        case .stopped: "Stopped"
        case .failed(let reason): "Failed: \(reason)"
        }
    }

    var isStartingOrListening: Bool {
        switch self {
        case .checkingPermissions, .requestingMicrophone, .requestingSpeech, .startingAudioEngine, .startingRecognitionTask, .listening, .hearingPartialTranscript, .processingCommand:
            return true
        case .idle, .stoppingByUser, .stopped, .failed:
            return false
        }
    }
}
