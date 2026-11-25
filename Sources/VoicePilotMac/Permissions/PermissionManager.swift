import AppKit
import Foundation
import Combine

enum PermissionStatus: String, Sendable {
    case notDetermined = "Not Determined"
    case needsApproval = "Needs Approval"
    case granted = "Granted"
    case denied = "Denied"
    case restricted = "Restricted"
    case unknown = "Unknown"

    var needsSettingsChange: Bool {
        self == .needsApproval || self == .denied || self == .restricted
    }

    var isMissing: Bool {
        self != .granted
    }
}

struct PermissionSnapshot: Sendable {
    var microphone: PermissionStatus
    var speech: PermissionStatus
    var accessibility: PermissionStatus
    var screenRecording: PermissionStatus

    var missingRequiredForListening: String? {
        if microphone != .granted {
            return microphone.blockingMessage(permissionName: "Microphone")
        }
        if speech != .granted {
            return speech.blockingMessage(permissionName: "Speech Recognition")
        }
        return nil
    }
}

extension PermissionStatus {
    func blockingMessage(permissionName: String) -> String {
        switch self {
        case .notDetermined:
            return "\(permissionName) permission is not determined."
        case .needsApproval:
            return "\(permissionName) needs approval in System Settings."
        case .denied:
            return "\(permissionName) permission is denied. Open System Settings to enable it."
        case .restricted:
            return "\(permissionName) permission is restricted. Open System Settings to review it."
        case .unknown:
            return "\(permissionName) permission status is unknown."
        case .granted:
            return "\(permissionName) permission granted."
        }
    }
}

@MainActor
final class PermissionManager: ObservableObject {
    @Published private(set) var snapshot = PermissionSnapshot(
        microphone: .unknown,
        speech: .unknown,
        accessibility: .unknown,
        screenRecording: .unknown
    )
    @Published private(set) var lastCheckDate: Date?
    @Published private(set) var lastRequestResult = "No permission request yet."
    @Published private(set) var lastPermissionError = ""
    @Published private(set) var isRunningFromStableInstalledPath = false
    @Published private(set) var isRunningFromBuildTemporaryPath = false

    private let microphone = MicrophonePermissionManager()
    private let speech = SpeechPermissionManager()
    private let accessibility = AccessibilityPermissionManager()
    private let screenRecording = ScreenRecordingPermissionManager()

    nonisolated static let productionInstalledAppPath = "/Applications/VoicePilot Mac.app"
    nonisolated static let developerInstalledAppPath = "\(NSHomeDirectory())/Applications/VoicePilot Mac.app"
    nonisolated static let knownInstalledAppPaths = [productionInstalledAppPath, developerInstalledAppPath]

    nonisolated static var stableInstalledAppPath: String {
        let runningPath = Bundle.main.bundlePath
        if knownInstalledAppPaths.contains(runningPath) { return runningPath }
        if FileManager.default.fileExists(atPath: productionInstalledAppPath) {
            return productionInstalledAppPath
        }
        return developerInstalledAppPath
    }

    nonisolated static var stableInstalledAppDisplayPath: String {
        stableInstalledAppPath == developerInstalledAppPath
            ? "~/Applications/VoicePilot Mac.app"
            : productionInstalledAppPath
    }

    func refresh() {
        snapshot = PermissionSnapshot(
            microphone: microphone.status(),
            speech: speech.status(),
            accessibility: accessibility.status(),
            screenRecording: screenRecording.status()
        )
        lastCheckDate = Date()
        let bundlePath = Bundle.main.bundlePath
        isRunningFromStableInstalledPath = Self.knownInstalledAppPaths.contains(bundlePath)
        isRunningFromBuildTemporaryPath = bundlePath.contains("/.build/") || bundlePath.hasSuffix(".build/VoicePilotMac.app")
    }

    func refreshListeningPermissionsOnly() {
        snapshot.microphone = microphone.status()
        snapshot.speech = speech.status()
        lastCheckDate = Date()
        let bundlePath = Bundle.main.bundlePath
        isRunningFromStableInstalledPath = Self.knownInstalledAppPaths.contains(bundlePath)
        isRunningFromBuildTemporaryPath = bundlePath.contains("/.build/") || bundlePath.hasSuffix(".build/VoicePilotMac.app")
    }

    @discardableResult
    func requestMicrophoneForListening() async -> PermissionStatus {
        let current = microphone.status()
        let status = current == .notDetermined ? await microphone.request() : current
        snapshot.microphone = status
        lastRequestResult = "Microphone: \(status.rawValue)"
        lastPermissionError = status == .granted ? "" : status.blockingMessage(permissionName: "Microphone")
        return status
    }

    @discardableResult
    func requestSpeechForListening() async -> PermissionStatus {
        let current = speech.status()
        let status = current == .notDetermined ? await speech.request(timeoutSeconds: 8) : current
        snapshot.speech = status
        lastRequestResult = "Speech Recognition: \(status.rawValue)"
        lastPermissionError = status == .granted ? "" : status.blockingMessage(permissionName: "Speech Recognition")
        return status
    }

    @discardableResult
    func requestMicrophone() async -> PermissionStatus {
        refresh()
        let status: PermissionStatus
        if snapshot.microphone == .notDetermined {
            status = await microphone.request()
        } else {
            status = snapshot.microphone
        }
        snapshot.microphone = status
        lastRequestResult = "Microphone: \(status.rawValue)"
        lastPermissionError = status == .granted ? "" : status.blockingMessage(permissionName: "Microphone")
        refresh()
        return status
    }

    @discardableResult
    func requestSpeech() async -> PermissionStatus {
        refresh()
        let status: PermissionStatus
        if snapshot.speech == .notDetermined {
            status = await speech.request()
        } else {
            status = snapshot.speech
        }
        snapshot.speech = status
        lastRequestResult = "Speech Recognition: \(status.rawValue)"
        lastPermissionError = status == .granted ? "" : status.blockingMessage(permissionName: "Speech Recognition")
        refresh()
        return status
    }

    @discardableResult
    func requestMicrophoneAndSpeech() async -> PermissionSnapshot {
        let micStatus = await requestMicrophone()
        if micStatus == .granted {
            _ = await requestSpeech()
        }
        refresh()
        lastRequestResult = "Microphone: \(snapshot.microphone.rawValue), Speech: \(snapshot.speech.rawValue)"
        return snapshot
    }

    func requestAccessibility() {
        accessibility.promptIfNeeded()
        refresh()
        lastRequestResult = "Accessibility: \(snapshot.accessibility.rawValue). macOS requires manual approval in System Settings."
        lastPermissionError = snapshot.accessibility == .granted ? "" : "macOS requires you to turn ON VoicePilot Mac manually."
    }

    func requestScreenRecordingStatusPrompt() {
        screenRecording.request()
        refresh()
        lastRequestResult = "Screen Recording: \(snapshot.screenRecording.rawValue). macOS requires manual approval in System Settings."
        lastPermissionError = snapshot.screenRecording == .granted ? "" : "macOS requires you to turn ON VoicePilot Mac manually."
    }

    func revealInstalledAppInFinder() {
        let url = URL(fileURLWithPath: Self.stableInstalledAppPath)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            lastRequestResult = "Revealed installed app: \(Self.stableInstalledAppDisplayPath)"
            lastPermissionError = ""
        } else {
            lastRequestResult = "Installed app not found at \(Self.stableInstalledAppDisplayPath). Move VoicePilot Mac.app into Applications and reopen it."
            lastPermissionError = lastRequestResult
        }
    }
}
