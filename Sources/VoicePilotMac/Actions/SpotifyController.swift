import AppKit
import Foundation

@MainActor
struct SpotifyController {
    private let semanticClicker = ClickController()
    private let screenClicker = ScreenTextClickController()

    func control(_ command: MediaCommand) -> CommandResult {
        let bundleID = "com.spotify.client"
        guard NSWorkspace.shared.runningApplications.contains(where: {
            $0.bundleIdentifier == bundleID && !$0.isTerminated
        }) else {
            return .failed("Spotify is not running.")
        }
        if let automationResult = controlWithSpotifyAutomation(command) {
            return automationResult
        }

        guard AXIsProcessTrusted() else {
            return .failed("Spotify automation failed and Accessibility permission is required for the visible-control fallback.")
        }

        let target: String
        switch command {
        case .pause:
            target = "pause"
        case .resume:
            target = "play"
        case .toggle:
            target = semanticClicker.hasExactTarget("pause", preferredBundleIdentifier: bundleID)
                ? "pause"
                : "play"
        case .next:
            target = "next"
        case .previous:
            target = "previous"
        }

        let result = semanticClicker.click(
            target: target,
            moveCursor: true,
            preferredBundleIdentifier: bundleID
        )
        if result.success {
            return .ok("Spotify: \(command.rawValue).")
        }
        if command == .pause,
           semanticClicker.hasExactTarget("play", preferredBundleIdentifier: bundleID) {
            return .ok("Spotify is already paused.")
        }
        if command == .resume,
           semanticClicker.hasExactTarget("pause", preferredBundleIdentifier: bundleID) {
            return .ok("Spotify is already playing.")
        }
        return result
    }

    func play(query rawQuery: String, appLauncher: AppLauncher) async -> CommandResult {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return .failed("Tell me which song to play.") }

        let opened = await appLauncher.open("Spotify")
        guard opened.success else { return opened }

        // Spotify exposes library and playlist actions as named Accessibility
        // controls (for example “Play no speach” and “Play The Weeknd Mix”).
        // Prefer those real controls before opening a broad search page.
        try? await Task.sleep(for: .milliseconds(350))
        if AXIsProcessTrusted() {
            let libraryResult = semanticClicker.click(
                target: "play \(query)",
                moveCursor: true,
                preferredBundleIdentifier: "com.spotify.client"
            )
            if libraryResult.success {
                return .ok("Playing \(query) from the current Spotify context.")
            }
        }

        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? query
        guard let searchURL = URL(string: "spotify:search:\(encoded)"),
              NSWorkspace.shared.open(searchURL) else {
            return .failed("Could not open Spotify search for \(query).")
        }

        try? await Task.sleep(for: .milliseconds(1_250))
        var lastFailure = ""
        for attempt in 0..<4 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(650)) }
            if AXIsProcessTrusted() {
                let semanticResult = semanticClicker.click(
                    target: "play \(query)",
                    moveCursor: true,
                    preferredBundleIdentifier: "com.spotify.client"
                )
                if semanticResult.success {
                    return .ok("Playing \(query) in Spotify.")
                }
                lastFailure = semanticResult.message
            }
            let result = await screenClicker.click(
                target: query,
                preferredBundleIdentifier: "com.spotify.client",
                doubleClick: true
            )
            if result.success {
                return .ok("Playing \(query) in Spotify.")
            }
            lastFailure = result.message
            if result.message.contains("permission") { break }
        }

        return .failed("Opened \(query) in Spotify, but automatic Play needs visible-screen and cursor access. \(lastFailure)")
    }

    private func controlWithSpotifyAutomation(_ command: MediaCommand) -> CommandResult? {
        let statement: String
        switch command {
        case .pause:
            statement = "pause"
        case .resume:
            statement = "play"
        case .toggle:
            statement = "playpause"
        case .next:
            statement = "next track"
        case .previous:
            statement = "previous track"
        }

        let source = "tell application id \"com.spotify.client\" to \(statement)"
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        _ = script.executeAndReturnError(&error)
        guard error == nil else { return nil }
        return .ok("Spotify: \(command.rawValue).")
    }
}
