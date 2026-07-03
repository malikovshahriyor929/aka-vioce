import Foundation

struct StartListeningDiagnostics: Sendable {
    var lastStartListeningClickedAt: Date?
    var startListeningStep: String = "Not started."
    var startListeningBlockedBy: String = "-"
    var micStateAtStart: PermissionStatus = .unknown
    var speechStateAtStart: PermissionStatus = .unknown
    var accessibilityStateAtStart: PermissionStatus = .unknown
    var screenStateAtStart: PermissionStatus = .unknown
    var didRequestMic = false
    var didRequestSpeech = false
    var didCallSpeechRecognizerStart = false
    var speechRecognizerStartResult = "-"
    var lastStartListeningFailureReason = "-"
    var didUnexpectedlyStop = false
    var unexpectedStopReason = "-"

    var reportText: String {
        """
        lastStartListeningClickedAt: \(lastStartListeningClickedAt?.description ?? "never")
        startListeningStep: \(startListeningStep)
        startListeningBlockedBy: \(startListeningBlockedBy)
        micStateAtStart: \(micStateAtStart.rawValue)
        speechStateAtStart: \(speechStateAtStart.rawValue)
        accessibilityStateAtStart: \(accessibilityStateAtStart.rawValue)
        screenStateAtStart: \(screenStateAtStart.rawValue)
        didRequestMic: \(didRequestMic)
        didRequestSpeech: \(didRequestSpeech)
        didCallSpeechRecognizerStart: \(didCallSpeechRecognizerStart)
        speechRecognizerStartResult: \(speechRecognizerStartResult)
        lastStartListeningFailureReason: \(lastStartListeningFailureReason)
        didUnexpectedlyStop: \(didUnexpectedlyStop)
        unexpectedStopReason: \(unexpectedStopReason)
        """
    }
}
