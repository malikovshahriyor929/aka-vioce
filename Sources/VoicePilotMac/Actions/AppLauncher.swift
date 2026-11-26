import AppKit
import Combine
import Foundation

struct AppLaunchDiagnostics: Sendable {
    var requestedAppName: String
    var normalizedAppName: String
    var displayName: String
    var bundleIdentifier: String
    var urlForApplicationResult: String
    var fallbackPathUsed: String
    var launchResult: String
    var activationResult: String
    var isRunningAfterLaunch: Bool
    var error: String
    var timestamp: Date?

    static let empty = AppLaunchDiagnostics(
        requestedAppName: "-",
        normalizedAppName: "-",
        displayName: "-",
        bundleIdentifier: "-",
        urlForApplicationResult: "-",
        fallbackPathUsed: "-",
        launchResult: "No launch attempted.",
        activationResult: "-",
        isRunningAfterLaunch: false,
        error: "-",
        timestamp: nil
    )

    var reportText: String {
        """
        Last app launch requested app: \(requestedAppName)
        Last app launch normalized app: \(normalizedAppName)
        Last app launch target: \(displayName)
        Last app launch bundle ID: \(bundleIdentifier)
        Last app launch URL/path: \(urlForApplicationResult)
        Last app launch fallback path: \(fallbackPathUsed)
        Last app launch result: \(launchResult)
        Last app launch activation: \(activationResult)
        Last app launch running after launch: \(isRunningAfterLaunch)
        Last app launch error: \(error)
        Last app launch time: \(timestamp?.description ?? "never")
        """
    }
}

private struct AppLaunchTarget {
    let displayName: String
    let bundleIdentifier: String
    let fallbackPaths: [String]
}

@MainActor
final class AppLauncher: ObservableObject {
    @Published private(set) var lastDiagnostics = AppLaunchDiagnostics.empty

    private let appAliases: [String: String] = [
        "safari": "safari",
        "chrome": "google chrome",
        "google chrome": "google chrome",
        "chromeni": "google chrome",
        "chromni": "google chrome",
        "crome": "google chrome",
        "chrom": "google chrome",
        "krom": "google chrome",
        "kromni": "google chrome",
        "xrom": "google chrome",
        "xromni": "google chrome",
        "spotify": "spotify",
        "finder": "finder",
        "terminal": "terminal",
        "system settings": "system settings",
        "settings": "system settings",
        "sozlamalar": "system settings",
        "sozlamalarni": "system settings",
        "notes": "notes",
        "textedit": "textedit",
        "text edit": "textedit",
        "mail": "mail",
        "email": "mail",
        "messages": "messages",
        "message": "messages",
        "calendar": "calendar",
        "kalendar": "calendar",
        "reminders": "reminders",
        "eslatmalar": "reminders",
        "calculator": "calculator",
        "kalkulyator": "calculator",
        "music": "music",
        "photos": "photos",
        "rasmlar": "photos",
        "preview": "preview",
        "vscode": "visual studio code",
        "vs code": "visual studio code",
        "visual studio code": "visual studio code",
        "onedesk": "onedesk",
        "one desk": "onedesk",
        "onedeskni": "onedesk",
        "one deskni": "onedesk",
        "xcode": "xcode"
    ]

    private let targets: [String: AppLaunchTarget] = [
        "safari": AppLaunchTarget(
            displayName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            fallbackPaths: ["/Applications/Safari.app"]
        ),
        "google chrome": AppLaunchTarget(
            displayName: "Google Chrome",
            bundleIdentifier: "com.google.Chrome",
            fallbackPaths: ["/Applications/Google Chrome.app"]
        ),
        "spotify": AppLaunchTarget(
            displayName: "Spotify",
            bundleIdentifier: "com.spotify.client",
            fallbackPaths: ["/Applications/Spotify.app"]
        ),
        "finder": AppLaunchTarget(
            displayName: "Finder",
            bundleIdentifier: "com.apple.finder",
            fallbackPaths: ["/System/Library/CoreServices/Finder.app"]
        ),
        "terminal": AppLaunchTarget(
            displayName: "Terminal",
            bundleIdentifier: "com.apple.Terminal",
            fallbackPaths: ["/System/Applications/Utilities/Terminal.app"]
        ),
        "system settings": AppLaunchTarget(
            displayName: "System Settings",
            bundleIdentifier: "com.apple.systempreferences",
            fallbackPaths: ["/System/Applications/System Settings.app"]
        ),
        "notes": AppLaunchTarget(
            displayName: "Notes",
            bundleIdentifier: "com.apple.Notes",
            fallbackPaths: ["/System/Applications/Notes.app", "/Applications/Notes.app"]
        ),
        "textedit": AppLaunchTarget(
            displayName: "TextEdit",
            bundleIdentifier: "com.apple.TextEdit",
            fallbackPaths: ["/System/Applications/TextEdit.app", "/Applications/TextEdit.app"]
        ),
        "mail": AppLaunchTarget(
            displayName: "Mail",
            bundleIdentifier: "com.apple.mail",
            fallbackPaths: ["/System/Applications/Mail.app", "/Applications/Mail.app"]
        ),
        "messages": AppLaunchTarget(
            displayName: "Messages",
            bundleIdentifier: "com.apple.MobileSMS",
            fallbackPaths: ["/System/Applications/Messages.app", "/Applications/Messages.app"]
        ),
        "calendar": AppLaunchTarget(
            displayName: "Calendar",
            bundleIdentifier: "com.apple.iCal",
            fallbackPaths: ["/System/Applications/Calendar.app", "/Applications/Calendar.app"]
        ),
        "reminders": AppLaunchTarget(
            displayName: "Reminders",
            bundleIdentifier: "com.apple.reminders",
            fallbackPaths: ["/System/Applications/Reminders.app", "/Applications/Reminders.app"]
        ),
        "calculator": AppLaunchTarget(
            displayName: "Calculator",
            bundleIdentifier: "com.apple.calculator",
            fallbackPaths: ["/System/Applications/Calculator.app", "/Applications/Calculator.app"]
        ),
        "music": AppLaunchTarget(
            displayName: "Music",
            bundleIdentifier: "com.apple.Music",
            fallbackPaths: ["/System/Applications/Music.app", "/Applications/Music.app"]
        ),
        "photos": AppLaunchTarget(
            displayName: "Photos",
            bundleIdentifier: "com.apple.Photos",
            fallbackPaths: ["/System/Applications/Photos.app", "/Applications/Photos.app"]
        ),
        "preview": AppLaunchTarget(
            displayName: "Preview",
            bundleIdentifier: "com.apple.Preview",
            fallbackPaths: ["/System/Applications/Preview.app", "/Applications/Preview.app"]
        ),
        "xcode": AppLaunchTarget(
            displayName: "Xcode",
            bundleIdentifier: "com.apple.dt.Xcode",
            fallbackPaths: ["/Applications/Xcode.app"]
        ),
        "visual studio code": AppLaunchTarget(
            displayName: "Visual Studio Code",
            bundleIdentifier: "com.microsoft.VSCode",
            fallbackPaths: ["/Applications/Visual Studio Code.app"]
        ),
        "onedesk": AppLaunchTarget(
            displayName: "OneDesk",
            bundleIdentifier: "com.microsoft.VSCode",
            fallbackPaths: ["/Applications/Visual Studio Code.app"]
        )
    ]

    func open(_ requestedName: String) async -> CommandResult {
        let normalized = StringNormalizer.normalize(requestedName)
        var canonicalName = appAliases[normalized] ?? normalized
        if targets[canonicalName] == nil {
            // Uzbek case endings: "spotifyni", "telegram'ga".
            for stem in PhoneticMatch.uzbekForms(normalized).dropFirst() {
                if let alias = appAliases[stem] ?? (targets[stem] != nil ? stem : nil) {
                    canonicalName = alias
                    break
                }
            }
        }
        var resolvedTarget = targets[canonicalName]
        if resolvedTarget == nil, let match = InstalledAppCatalog.shared.bestMatch(for: normalized) {
            // Any installed app, even misheard ("spotfay" → Spotify).
            let key = StringNormalizer.normalize(match.app.name)
            if let known = targets[key] {
                canonicalName = key
                resolvedTarget = known
            } else {
                canonicalName = key
                resolvedTarget = AppLaunchTarget(
                    displayName: match.app.name,
                    bundleIdentifier: Bundle(url: match.app.url)?.bundleIdentifier ?? "",
                    fallbackPaths: [match.app.url.path]
                )
            }
            if key != normalized {
                log("matched \"\(requestedName)\" to installed app \(match.app.name) (score \(String(format: "%.2f", match.score)))")
            }
        }
        guard let target = resolvedTarget else {
            return failUnknownApp(requestedName: requestedName, normalizedName: normalized)
        }

        if canonicalName == "onedesk" {
            return openOneDeskProject(
                requestedName: requestedName,
                normalizedName: normalized,
                target: target
            )
        }

        log("requested app name: \(requestedName)")
        log("normalized app name: \(normalized)")
        log("target display name: \(target.displayName)")
        log("chosen bundle ID: \(target.bundleIdentifier)")

        let resolution = resolveURL(for: target)
        guard let appURL = resolution.url else {
            let message = "\(target.displayName) is not installed or cannot be opened."
            updateDiagnostics(
                requestedName: requestedName,
                normalizedName: normalized,
                target: target,
                urlResult: resolution.urlResult,
                fallbackPath: resolution.fallbackPath,
                launchResult: message,
                activationResult: "-",
                running: false,
                error: message
            )
            log(message)
            return .failed(message)
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.hides = false

        if let runningApp = runningApplication(bundleIdentifier: target.bundleIdentifier) {
            // Reopen instead of only activating, so an app whose windows are all
            // closed creates a new window, matching a Dock icon click.
            let reopen = await launchApplication(at: appURL, configuration: configuration)
            let activated = runningApp.activate(options: [.activateAllWindows])
            let reopenResult = reopen.error == nil
                ? "sent reopen"
                : "reopen failed: \(reopen.error?.localizedDescription ?? "unknown error")"
            let activationResult = "\(reopenResult); \(activated ? "activated existing app" : "existing app activation returned false")"
            updateDiagnostics(
                requestedName: requestedName,
                normalizedName: normalized,
                target: target,
                urlResult: resolution.urlResult,
                fallbackPath: resolution.fallbackPath,
                launchResult: "already running",
                activationResult: activationResult,
                running: true,
                error: ""
            )
            log("app already running; \(activationResult)")
            return .ok("Opened \(target.displayName)")
        }

        let launch = await launchApplication(at: appURL, configuration: configuration)
        if let error = launch.error {
            let message = "Failed to open \(target.displayName): \(error.localizedDescription)"
            updateDiagnostics(
                requestedName: requestedName,
                normalizedName: normalized,
                target: target,
                urlResult: resolution.urlResult,
                fallbackPath: resolution.fallbackPath,
                launchResult: "completion failed",
                activationResult: "-",
                running: false,
                error: message
            )
            log("launch completion failure: \(message)")
            return .failed(message)
        }

        let runningApp = await waitForRunningApplication(bundleIdentifier: target.bundleIdentifier)
        let isRunning = runningApp != nil
        let activationResult: String
        if let runningApp {
            let activated = runningApp.activate(options: [.activateAllWindows])
            activationResult = activated ? "activated" : "activation request returned false"
        } else if target.bundleIdentifier == "com.apple.finder" {
            NSWorkspace.shared.activateFileViewerSelecting([])
            activationResult = "Finder activation requested"
        } else {
            activationResult = "not running after launch request"
        }

        let launchResult = launch.runningApplication == nil
            ? "completion succeeded"
            : "completion succeeded: \(launch.runningApplication?.bundleIdentifier ?? target.bundleIdentifier)"
        // Without a bundle ID there is nothing to verify; a clean launch is success.
        let success = isRunning || target.bundleIdentifier == "com.apple.finder" || target.bundleIdentifier.isEmpty
        let error = success ? "" : "launch completed but \(target.displayName) was not running after verification"

        updateDiagnostics(
            requestedName: requestedName,
            normalizedName: normalized,
            target: target,
            urlResult: resolution.urlResult,
            fallbackPath: resolution.fallbackPath,
            launchResult: launchResult,
            activationResult: activationResult,
            running: isRunning,
            error: error
        )

        log("launch completion success: \(launchResult)")
        log("runningApplications verification result: \(isRunning)")
        log("activation result: \(activationResult)")

        if success {
            return .ok("Opened \(target.displayName)")
        }
        return .failed("Failed to open \(target.displayName): \(error)")
    }

    private func openOneDeskProject(
        requestedName: String,
        normalizedName: String,
        target: AppLaunchTarget
    ) -> CommandResult {
        let projectPath = UserDefaults.standard.string(forKey: "onedesk.projectPath") ?? ""
        guard !projectPath.isEmpty else {
            return .failed("OneDesk project path is not configured. Run: defaults write com.voicepilot.mac onedesk.projectPath /path/to/project")
        }
        guard FileManager.default.fileExists(atPath: projectPath) else {
            return .failed("OneDesk project was not found at \(projectPath).")
        }

        let resolution = resolveURL(for: target)
        guard resolution.url != nil else {
            return .failed("Visual Studio Code is not installed or cannot be opened.")
        }

        let codeLauncherPath = "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code"
        guard FileManager.default.isExecutableFile(atPath: codeLauncherPath) else {
            return .failed("Visual Studio Code command launcher was not found.")
        }

        let openError: Error?
        do {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: codeLauncherPath)
            process.arguments = ["--reuse-window", projectPath]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            openError = nil
        } catch {
            openError = error
        }
        let opened = openError == nil
        let message = opened
            ? "Opened OneDesk in Visual Studio Code"
            : "Failed to open OneDesk in Visual Studio Code: \(openError?.localizedDescription ?? "unknown error")"
        updateDiagnostics(
            requestedName: requestedName,
            normalizedName: normalizedName,
            target: target,
            urlResult: projectPath,
            fallbackPath: resolution.fallbackPath,
            launchResult: message,
            activationResult: opened ? "OneDesk folder opened in Visual Studio Code" : "folder open failed",
            running: opened,
            error: opened ? "" : message
        )
        log(message)
        return opened ? .ok(message) : .failed(message)
    }

    private func resolveURL(for target: AppLaunchTarget) -> (url: URL?, urlResult: String, fallbackPath: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.bundleIdentifier) {
            log("urlForApplication result: \(url.path)")
            return (url, url.path, "-")
        }

        log("urlForApplication result: nil")
        for path in target.fallbackPaths {
            if FileManager.default.fileExists(atPath: path) {
                log("fallback path used: \(path)")
                return (URL(fileURLWithPath: path), "nil", path)
            }
        }

        if let searchedURL = searchApplications(displayName: target.displayName) {
            log("application search path used: \(searchedURL.path)")
            return (searchedURL, "nil", searchedURL.path)
        }

        log("fallback path used: none")
        return (nil, "nil", "-")
    }

    private func searchApplications(displayName: String) -> URL? {
        let candidates = [
            "/Applications/\(displayName).app",
            "\(NSHomeDirectory())/Applications/\(displayName).app"
        ]
        return candidates
            .map { URL(fileURLWithPath: $0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func launchApplication(
        at url: URL,
        configuration: NSWorkspace.OpenConfiguration
    ) async -> (runningApplication: NSRunningApplication?, error: Error?) {
        await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { runningApplication, error in
                continuation.resume(returning: (runningApplication, error))
            }
        }
    }

    private func waitForRunningApplication(bundleIdentifier: String) async -> NSRunningApplication? {
        for _ in 0..<12 {
            if let runningApp = runningApplication(bundleIdentifier: bundleIdentifier) {
                return runningApp
            }
            try? await Task.sleep(for: .milliseconds(120))
        }
        return runningApplication(bundleIdentifier: bundleIdentifier)
    }

    private func runningApplication(bundleIdentifier: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == bundleIdentifier }
    }

    private func failUnknownApp(requestedName: String, normalizedName: String) -> CommandResult {
        let displayName = requestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = "\(displayName.isEmpty ? "App" : displayName) is not installed or cannot be opened."
        lastDiagnostics = AppLaunchDiagnostics(
            requestedAppName: requestedName,
            normalizedAppName: normalizedName,
            displayName: displayName.isEmpty ? "-" : displayName,
            bundleIdentifier: "-",
            urlForApplicationResult: "-",
            fallbackPathUsed: "-",
            launchResult: message,
            activationResult: "-",
            isRunningAfterLaunch: false,
            error: message,
            timestamp: Date()
        )
        log(message)
        return .failed(message)
    }

    private func updateDiagnostics(
        requestedName: String,
        normalizedName: String,
        target: AppLaunchTarget,
        urlResult: String,
        fallbackPath: String,
        launchResult: String,
        activationResult: String,
        running: Bool,
        error: String
    ) {
        lastDiagnostics = AppLaunchDiagnostics(
            requestedAppName: requestedName,
            normalizedAppName: normalizedName,
            displayName: target.displayName,
            bundleIdentifier: target.bundleIdentifier,
            urlForApplicationResult: urlResult,
            fallbackPathUsed: fallbackPath,
            launchResult: launchResult,
            activationResult: activationResult,
            isRunningAfterLaunch: running,
            error: error.isEmpty ? "-" : error,
            timestamp: Date()
        )
    }

    private func log(_ message: String) {
        VoicePilotLog.actions.info("AppLauncher: \(message)")
        SpeechLogStore.shared.append("AppLauncher: \(message)")
    }
}
