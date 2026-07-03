import AppKit
import ApplicationServices
import Foundation

struct AppIdentityDiagnostics {
    let bundleIdentifier: String
    let bundlePath: String
    let executablePath: String
    let processName: String
    let runtimeMode: String
    let stableInstalledAppPath: String
    let isStableInstalledPath: Bool
    let isBuildTemporaryPath: Bool
    let isPackagedBuildPath: Bool
    let isRawSwiftPMExecutable: Bool
    let isLikelyXcodeDevMode: Bool
    let axTrusted: Bool
    let axTrustedWithOptionsNoPrompt: Bool
    let packageBuildInfo: String
    let resetWarningDocumented: Bool
    let signingInfo: String

    static func current() -> AppIdentityDiagnostics {
        let bundle = Bundle.main
        let bundlePath = bundle.bundlePath
        let executablePath = bundle.executablePath ?? ""
        let isAppBundle = bundle.bundleURL.pathExtension == "app"
        let stablePath = PermissionManager.stableInstalledAppPath
        let isStableInstalledPath = bundlePath == stablePath
        let isBuildTemporaryPath = bundlePath.contains("/.build/")
        let isBuildApp = bundlePath.hasSuffix(".build/VoicePilotMac.app")
        let isRawExecutable = executablePath.contains("/.build/debug/VoicePilotMac") || executablePath.contains("/.build/release/VoicePilotMac")
        let isXcode = ProcessInfo.processInfo.environment["__XCODE_BUILT_PRODUCTS_DIR_PATHS"] != nil ||
            executablePath.contains("/DerivedData/")
        let runtimeMode: String
        if isStableInstalledPath {
            runtimeMode = "Stable installed app"
        } else if isAppBundle {
            runtimeMode = "Packaged app"
        } else {
            runtimeMode = isXcode ? "Xcode/dev mode" : "Raw SwiftPM executable"
        }

        return AppIdentityDiagnostics(
            bundleIdentifier: bundle.bundleIdentifier ?? "nil",
            bundlePath: bundlePath,
            executablePath: executablePath,
            processName: ProcessInfo.processInfo.processName,
            runtimeMode: runtimeMode,
            stableInstalledAppPath: stablePath,
            isStableInstalledPath: isStableInstalledPath,
            isBuildTemporaryPath: isBuildTemporaryPath,
            isPackagedBuildPath: isBuildApp,
            isRawSwiftPMExecutable: isRawExecutable,
            isLikelyXcodeDevMode: isXcode,
            axTrusted: AXIsProcessTrusted(),
            axTrustedWithOptionsNoPrompt: AXIsProcessTrustedWithOptions([:] as CFDictionary),
            packageBuildInfo: Self.packageBuildInfo(in: bundle),
            resetWarningDocumented: true,
            signingInfo: Self.codesignInfo(for: bundlePath)
        )
    }

    var accessibilityMismatchWarning: String {
        guard !axTrusted else { return "" }
        if !isStableInstalledPath {
            return "Accessibility should be granted to \(PermissionManager.stableInstalledAppDisplayPath). Run Scripts/install_dev_app.sh and open the installed app."
        }
        return "If Accessibility is ON in System Settings but this remains false, click Refresh Permissions or restart the installed app."
    }

    var accessibilityNextAction: String {
        guard !axTrusted else { return "Accessibility trusted. No action needed." }
        if isStableInstalledPath {
            return "Turn ON VoicePilot Mac manually in Accessibility, then click Refresh Permissions."
        }
        return "Run Scripts/install_dev_app.sh, open \(PermissionManager.stableInstalledAppDisplayPath), then enable that app in Accessibility."
    }

    var accessibilityDeniedButPathCorrect: Bool {
        isStableInstalledPath && !axTrusted
    }

    @MainActor
    func text(
        permissionSnapshot: PermissionSnapshot,
        appVersion: String,
        buildMode: String,
        speechRecognizer: SpeechRecognizer,
        isListening: Bool,
        wantsListening: Bool,
        speechCaptureTestResult: String,
        microphoneLevelTestResult: String
    ) -> String {
        """
        VoicePilot Mac Diagnostics
        App version: \(appVersion.isEmpty ? "SwiftPM build" : appVersion)
        Build mode: \(buildMode)
        Bundle ID: \(bundleIdentifier)
        Bundle path: \(bundlePath)
        Executable path: \(executablePath)
        Process name: \(processName)
        Runtime mode: \(runtimeMode)
        Is .build app path: \(isPackagedBuildPath)
        Is raw SwiftPM executable: \(isRawSwiftPMExecutable)
        Is likely Xcode/dev mode: \(isLikelyXcodeDevMode)
        AXIsProcessTrusted: \(axTrusted)
        AXIsProcessTrustedWithOptions(no prompt): \(axTrustedWithOptionsNoPrompt)
        Last package/build info: \(packageBuildInfo)
        README reset warning documented: \(resetWarningDocumented)
        Accessibility denied but app path correct: \(accessibilityDeniedButPathCorrect)
        Suggested next action: \(accessibilityNextAction)
        Microphone: \(permissionSnapshot.microphone.rawValue)
        Speech: \(permissionSnapshot.speech.rawValue)
        Accessibility: \(permissionSnapshot.accessibility.rawValue)
        Screen Recording: \(permissionSnapshot.screenRecording.rawValue)
        wantsListening: \(wantsListening)
        isListening: \(isListening)
        Audio engine running: \(speechRecognizer.isAudioEngineRunning)
        Recognition task active: \(speechRecognizer.recognitionTaskActive)
        Last speech error: \(speechRecognizer.lastError.isEmpty ? "none" : speechRecognizer.lastError)
        Last audio engine error: \(speechRecognizer.lastAudioEngineError.isEmpty ? "none" : speechRecognizer.lastAudioEngineError)
        Last stop reason: \(speechRecognizer.lastStopReason)
        Selected locale: \(speechRecognizer.selectedLocaleIdentifier)
        Recognizer available: \(speechRecognizer.recognizerAvailable)
        Recognizer availability: \(speechRecognizer.lastRecognizerAvailability)
        Last start listening: \(speechRecognizer.lastStartListeningTimestamp?.description ?? "never")
        Last stop listening: \(speechRecognizer.lastStopListeningTimestamp?.description ?? "never")
        Speech capture test: \(speechCaptureTestResult)
        Microphone level test: \(microphoneLevelTestResult)
        Warning: \(accessibilityMismatchWarning.isEmpty ? "none" : accessibilityMismatchWarning)
        Signing info: \(signingInfo)
        """
    }

    private static func packageBuildInfo(in bundle: Bundle) -> String {
        guard let url = bundle.url(forResource: "PackageBuildInfo", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "Unavailable"
        }
        return text.replacingOccurrences(of: "\n", with: " | ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func codesignInfo(for bundlePath: String) -> String {
        guard FileManager.default.fileExists(atPath: bundlePath) else {
            return "Unavailable: bundle path does not exist"
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-dv", bundlePath]

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()
            process.waitUntilExit()
            let output = String(data: outputPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let error = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let combined = (output + error).trimmingCharacters(in: .whitespacesAndNewlines)
            if combined.isEmpty {
                return process.terminationStatus == 0 ? "Signed, no details returned" : "codesign exited \(process.terminationStatus)"
            }
            return combined.replacingOccurrences(of: "\n", with: " | ")
        } catch {
            return "Unable to run codesign: \(error.localizedDescription)"
        }
    }
}
