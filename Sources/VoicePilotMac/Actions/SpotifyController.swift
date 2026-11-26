import AppKit
import Foundation
import ScreenCaptureKit
import Vision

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

        if let now = Self.nowPlaying(), now.isPlaying, Self.matches(now, query: query) {
            return .ok("\(now.name) by \(now.artist) is already playing.")
        }
        guard let spotify = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == Self.bundleID && !$0.isTerminated }) else {
            return .failed("Spotify did not open.")
        }
        // Spotify draws its UI with Chromium; this makes its buttons visible
        // to Accessibility.
        let appElement = AXUIElementCreateApplication(spotify.processIdentifier)
        // Spotify is built on Chromium (CEF): its web UI only shows up in
        // Accessibility once an assistive app asks for it.
        AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)

        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? query
        guard let searchURL = URL(string: "spotify:search:\(encoded)"), NSWorkspace.shared.open(searchURL) else {
            return .failed("Could not open Spotify search for \(query).")
        }

        // Press the Play button of the result that matches the request
        // ("Play Back In Black by AC/DC"), not just any Play button.
        var pressed: String?
        if AXIsProcessTrusted() {
            try? await Task.sleep(for: .milliseconds(900))
            for attempt in 0..<10 {
                if attempt > 0 { try? await Task.sleep(for: .milliseconds(450)) }
                if let button = Self.playButton(in: appElement, matching: query) {
                    if AXUIElementPerformAction(button.element, kAXPressAction as CFString) == .success {
                        pressed = button.label
                        break
                    }
                }
            }
        }
        if pressed == nil, AXIsProcessTrusted() {
            SpeechLogStore.shared.append("Spotify: no matching Play button in Accessibility; \(Self.playButtonSummary(in: appElement))")
        }
        if pressed == nil {
            // Fallback: find the result's title on screen and press the green
            // Play button on the same row.
            pressed = await Self.pressGreenPlayButton(near: query)
        }
        SpeechLogStore.shared.append("Spotify play \"\(query)\": pressed \(pressed.map { "\"\($0)\"" } ?? "nothing")")

        // Only say it is playing once Spotify says so.
        var lastSeen: NowPlaying?
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(400))
            guard let now = Self.nowPlaying() else { continue }
            lastSeen = now
            if now.isPlaying, Self.matches(now, query: query) {
                return .ok("Playing \(now.name) by \(now.artist).")
            }
        }
        if let lastSeen, lastSeen.isPlaying, pressed != nil {
            // Spotify's top result can be a cover or a remix with another title.
            return .ok("Playing \(lastSeen.name) by \(lastSeen.artist), Spotify's best match for \(query).")
        }
        if !AXIsProcessTrusted() {
            return .failed("I opened \(query) in Spotify, but pressing Play needs Accessibility permission for VoicePilot.")
        }
        return .failed("I opened \(query) in Spotify, but it didn't start playing. Press Play on the top result.")
    }

    // MARK: - Now playing

    static let bundleID = "com.spotify.client"

    struct NowPlaying: Equatable {
        var isPlaying: Bool
        var name: String
        var artist: String
    }

    /// What Spotify reports through AppleScript, or nil without permission.
    static func nowPlaying() -> NowPlaying? {
        let source = """
        tell application id "com.spotify.client"
            if it is running then
                return (player state as string) & "||" & (name of current track) & "||" & (artist of current track)
            end if
        end tell
        """
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        let output = script.executeAndReturnError(&error).stringValue ?? ""
        guard error == nil else { return nil }
        let parts = output.components(separatedBy: "||")
        guard parts.count == 3 else { return nil }
        return NowPlaying(isPlaying: parts[0] == "playing", name: parts[1], artist: parts[2])
    }

    /// Whether the playing track is what was asked for: a title, an artist,
    /// or both ("back in black", "AC/DC", "Back in Black AC/DC").
    static func matches(_ track: NowPlaying, query: String) -> Bool {
        let wanted = StringNormalizer.normalize(query)
        let name = StringNormalizer.normalize(track.name.replacingOccurrences(of: #"\s*[-(].*$"#, with: "", options: .regularExpression))
        let artist = StringNormalizer.normalize(track.artist)
        guard !wanted.isEmpty, !name.isEmpty else { return false }
        if wanted == name || wanted.contains(name) || name.contains(wanted) { return true }
        if !artist.isEmpty, wanted == artist || (wanted.contains(artist) && wanted.count > artist.count + 2) { return true }
        return [name, "\(name) \(artist)", "\(artist) \(name)"].contains { StringNormalizer.similarity($0, wanted) >= 0.75 }
    }

    // MARK: - Green Play button on screen

    /// Captures Spotify, finds the requested title, and clicks the green
    /// Play button on its row (the top result card). Returns the title text.
    static func pressGreenPlayButton(near query: String) async -> String? {
        guard CGPreflightScreenCaptureAccess(), AXIsProcessTrusted() else { return nil }
        for attempt in 0..<4 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(600)) }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                  let window = content.windows
                    .filter({ $0.owningApplication?.bundleIdentifier == bundleID && $0.frame.height > 300 })
                    .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { continue }
            let configuration = SCStreamConfiguration()
            configuration.width = Int(window.frame.width * 2)
            configuration.height = Int(window.frame.height * 2)
            configuration.showsCursor = false
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration),
                  let found = greenPlayButton(in: image, title: query) else { continue }
            let point = CGPoint(
                x: window.frame.minX + found.point.x / CGFloat(image.width) * window.frame.width,
                y: window.frame.minY + found.point.y / CGFloat(image.height) * window.frame.height
            )
            click(at: point)
            return found.title
        }
        return nil
    }

    /// In image pixels (top-left origin): the green Play button on the same
    /// row as the line that matches `title`, biggest matching line first.
    nonisolated static func greenPlayButton(in image: CGImage, title: String) -> (point: CGPoint, title: String)? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil else { return nil }
        let wanted = StringNormalizer.normalize(title)
        let matches = (request.results ?? []).compactMap { observation -> (box: CGRect, text: String)? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let value = StringNormalizer.normalize(text)
            guard value == wanted || StringNormalizer.similarity(value, wanted) >= 0.8 else { return nil }
            return (observation.boundingBox, text)
        }
        .sorted { $0.box.height > $1.box.height }
        guard !matches.isEmpty, let pixels = RGBAPixels(image) else { return nil }

        for match in matches {
            let height = CGFloat(image.height)
            let width = CGFloat(image.width)
            let midY = (1 - match.box.midY) * height
            let band = max(match.box.height * height * 2.5, 40)
            let startX = Int(match.box.maxX * width)
            let endX = min(pixels.width, startX + Int(width * 0.65))
            let startY = max(0, Int(midY - band))
            let endY = min(pixels.height, Int(midY + band))
            guard startX < endX, startY < endY else { continue }
            var count = 0
            var sumX = 0
            var sumY = 0
            for y in startY..<endY {
                for x in startX..<endX where pixels.isSpotifyGreen(x: x, y: y) {
                    count += 1
                    sumX += x
                    sumY += y
                }
            }
            // The round button is ~110 px across at 2x; ignore small green
            // marks such as the "liked" badge.
            if count >= 1_500 {
                return (CGPoint(x: CGFloat(sumX) / CGFloat(count), y: CGFloat(sumY) / CGFloat(count)), match.text)
            }
        }
        return nil
    }

    private static func click(at point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else { return }
        down.post(tap: .cghidEventTap)
        usleep(40_000)
        up.post(tap: .cghidEventTap)
    }

    /// What Play buttons Accessibility does show, for the log.
    static func playButtonSummary(in appElement: AXUIElement) -> String {
        var labels: [String] = []
        var buttons = 0
        var stack: [(AXUIElement, Int)] = [(appElement, 0)]
        var visited = 0
        while let (element, depth) = stack.popLast(), visited < 8_000 {
            visited += 1
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, ["AXRole", "AXDescription", "AXTitle", "AXChildren"] as CFArray, AXCopyMultipleAttributeOptions(), &values) == .success,
                  let list = values as? [Any], list.count == 4 else { continue }
            if (list[0] as? String) == "AXButton" {
                buttons += 1
                let label = (list[1] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (list[2] as? String ?? "")
                if label.lowercased().hasPrefix("play"), labels.count < 6 { labels.append(label) }
            }
            if depth < 60, let children = list[3] as? [AXUIElement] {
                for child in children.reversed() { stack.append((child, depth + 1)) }
            }
        }
        return "\(visited) elements, \(buttons) buttons, play buttons: \(labels)"
    }

    // MARK: - Finding the right Play button

    struct PlayButton {
        let element: AXUIElement
        let label: String
    }

    /// The first "Play <title>" button whose title matches `query`; Spotify
    /// lists the top result first.
    static func playButton(in appElement: AXUIElement, matching query: String) -> PlayButton? {
        var best: (button: PlayButton, score: Double)?
        var stack: [(AXUIElement, Int)] = [(appElement, 0)]
        var visited = 0
        while let (element, depth) = stack.popLast(), visited < 8_000 {
            visited += 1
            let attributes = ["AXRole", "AXDescription", "AXTitle", "AXChildren"] as CFArray
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, attributes, AXCopyMultipleAttributeOptions(), &values) == .success,
                  let list = values as? [Any], list.count == 4 else { continue }
            let role = list[0] as? String ?? ""
            let label = (list[1] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (list[2] as? String ?? "")
            if role == "AXButton", let score = playButtonScore(label: label, query: query), score > (best?.score ?? 0) {
                best = (PlayButton(element: element, label: label), score)
                if score >= 0.99 { break }
            }
            if depth < 60, let children = list[3] as? [AXUIElement] {
                // Reverse so the stack visits children in reading order.
                for child in children.reversed() { stack.append((child, depth + 1)) }
            }
        }
        return best?.button
    }

    /// 0...1 for a "Play <title> by <artist>" label against the request, nil
    /// for buttons that are not a matching Play button.
    static func playButtonScore(label: String, query: String) -> Double? {
        let normalized = StringNormalizer.normalize(label)
        guard normalized.hasPrefix("play ") else { return nil }
        let rest = String(normalized.dropFirst(5))
        let title = rest.components(separatedBy: " by ").first ?? rest
        let wanted = StringNormalizer.normalize(query)
        guard !wanted.isEmpty, !title.isEmpty else { return nil }
        if title == wanted || rest == wanted { return 1 }
        let score = max(
            StringNormalizer.similarity(title, wanted),
            StringNormalizer.similarity(rest, wanted),
            rest.contains(wanted) || wanted.contains(title) && title.count >= 4 ? 0.85 : 0
        )
        return score >= 0.75 ? score : nil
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

/// Raw RGBA pixels of an image, for finding colored controls.
struct RGBAPixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init?(_ image: CGImage) {
        let width = image.width
        let height = image.height
        self.width = width
        self.height = height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        bytes = buffer
    }

    /// Spotify's brand green (#1ED760 and its hover shade). Rows are
    /// top-down, matching screen coordinates.
    func isSpotifyGreen(x: Int, y: Int) -> Bool {
        let index = (y * width + x) * 4
        let red = Int(bytes[index])
        let green = Int(bytes[index + 1])
        let blue = Int(bytes[index + 2])
        return green > 160 && red < 110 && blue < 150 && green - red > 90 && green - blue > 50
    }
}
