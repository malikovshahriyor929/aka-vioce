import AppKit
import ApplicationServices
import Foundation
import ImageIO
import ScreenCaptureKit

/// A message VoicePilot types for the user. Sending always waits for the
/// user's own "yes".
struct MessageDraft: Equatable, Sendable {
    var app: MessagingApp
    var recipient: String
    var text: String

    /// "Telegram|Ali|I'll be late".
    static func parse(_ value: String) -> MessageDraft? {
        let parts = value.components(separatedBy: "|")
        guard parts.count >= 3, let app = MessagingApp(name: parts[0]) else { return nil }
        let recipient = parts[1].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let text = parts[2...].joined(separator: "|").trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(recipient.count), !text.isEmpty, text.count <= 1_000 else { return nil }
        return MessageDraft(app: app, recipient: recipient, text: text)
    }

    var stepValue: String { "\(app.displayName)|\(recipient)|\(text)" }
}

enum MessagingApp: String, Sendable {
    case telegram

    init?(name: String) {
        let letters = PhoneticMatch.letters(name)
        if ["telegram", "telegramm", "tiligram", "telegramda", "tg"].contains(letters) || letters.hasPrefix("telegram") {
            self = .telegram
        } else {
            return nil
        }
    }

    var displayName: String { "Telegram" }
    /// The native macOS Telegram; Telegram Desktop has other shortcuts.
    var bundleIdentifier: String { "ru.keepcoder.Telegram" }
}

/// Opens the right chat in a messaging app and types a message into it,
/// then sends it only when the user says so.
///
/// Telegram for macOS shows nothing to Accessibility except the focused
/// text box, so the chat is found with its Quick Search (⌘K) and the
/// results are read off the screen.
@MainActor
final class MessageSender {
    static let shared = MessageSender()

    struct Typed: Equatable {
        var draft: MessageDraft
        /// The chat as Telegram names it ("Ali Karimov").
        var chat: String
        var at: Date
    }

    enum Failure: Error, Equatable {
        case notInstalled
        case noPermission
        case noWindow
        case noSearch
        case notFound(String)
        case chatDidNotOpen(String)
        case existingDraft(String)
        case typingFailed
        case nothingToSend
        case draftChanged
    }

    /// The draft waiting for the user's "send it".
    private(set) var typed: Typed?
    private let keyboard = KeyboardController()

    /// Opens the chat and types the message. Never presses Enter.
    func prepare(_ draft: MessageDraft) async -> Result<Typed, Failure> {
        typed = nil
        guard AXIsProcessTrusted() else { return .failure(.noPermission) }
        guard let window = await activate(draft.app) else {
            return .failure(NSWorkspace.shared.urlForApplication(withBundleIdentifier: draft.app.bundleIdentifier) == nil ? .notInstalled : .noWindow)
        }
        log("Message: opening \(draft.recipient) in \(draft.app.displayName)")

        // Quick Search: ⌘K focuses a search box above the chat list.
        keyboard.keyCombo(keyCode: 40, flags: .maskCommand)
        try? await Task.sleep(for: .milliseconds(450))
        guard let search = focusedTextBox(in: window.pid) else {
            log("Message: Quick Search did not take focus")
            return .failure(.noSearch)
        }

        var match: (line: ScreenLine, score: Double)?
        var rows: [ScreenLine] = []
        for query in Self.searchQueries(for: draft.recipient) {
            replaceText(with: query)
            try? await Task.sleep(for: .milliseconds(900))
            rows = Self.resultRows(in: await readWindow(window.frame), below: search.frame)
            match = Self.bestChat(for: draft.recipient, in: rows)
            log("Message: searched \"\(query)\", \(rows.count) results (\(rows.prefix(4).map(\.text).joined(separator: " · "))), best: \(match.map { "\($0.line.text) \(String(format: "%.2f", $0.score))" } ?? "none")")
            if match != nil { break }
        }
        guard let match else {
            keyboard.keyPress(keyCode: 53)
            return .failure(.notFound(draft.recipient))
        }

        if match.line == rows.first {
            // The top result is already highlighted: Enter opens it.
            log("Message: opening the top result \"\(match.line.text)\" with Enter")
            keyboard.keyPress(keyCode: 36)
        } else {
            let target = CGPoint(x: match.line.frame.midX, y: match.line.frame.midY)
            log("Message: clicking result \"\(match.line.text)\" at \(Int(target.x)),\(Int(target.y))")
            click(at: target)
        }
        var opened: TextBox?
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(150))
            if let box = focusedTextBox(in: window.pid), box.frame.midY > window.frame.midY { opened = box; break }
        }
        guard var input = opened else {
            let focused = focusedTextBox(in: window.pid).map { "\(Int($0.frame.minX)),\(Int($0.frame.minY)) \"\($0.value.prefix(40))\"" } ?? "none"
            log("Message: the chat with \(match.line.text) did not open a message box (focused text box: \(focused))")
            if focusedTextBox(in: window.pid)?.frame == search.frame { keyboard.keyPress(keyCode: 53) }
            return .failure(.chatDidNotOpen(match.line.text))
        }
        let chat = Self.chatName(from: match.line.text, recipient: draft.recipient)
        if !input.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            log("Message: \(chat) already has unsent text; leaving it alone")
            return .failure(.existingDraft(chat))
        }

        guard TextTyper().type(draft.text).success else { return .failure(.typingFailed) }
        try? await Task.sleep(for: .milliseconds(300))
        input = focusedTextBox(in: window.pid) ?? input
        if !input.value.isEmpty, !Self.sameText(input.value, draft.text) {
            log("Message: the box shows \"\(input.value.prefix(80))\" after typing")
            return .failure(.typingFailed)
        }
        let result = Typed(draft: draft, chat: chat, at: Date())
        typed = result
        log("Message: typed into \(chat); waiting for the user to say send")
        return .success(result)
    }

    /// Presses Enter in the chat the draft was typed into, after checking
    /// the text is still there.
    func sendTyped() async -> Result<Typed, Failure> {
        guard let typed, Date().timeIntervalSince(typed.at) < 300 else { return .failure(.nothingToSend) }
        self.typed = nil
        guard let window = await activate(typed.draft.app) else { return .failure(.noWindow) }
        guard let input = focusedTextBox(in: window.pid), input.frame.midY > window.frame.midY,
              input.value.isEmpty || Self.sameText(input.value, typed.draft.text) else {
            log("Message: the draft for \(typed.chat) is no longer in the message box; not sending")
            return .failure(.draftChanged)
        }
        keyboard.keyPress(keyCode: 36)
        try? await Task.sleep(for: .milliseconds(600))
        let after = focusedTextBox(in: window.pid)?.value ?? ""
        log("Message: pressed Enter for \(typed.chat); box now \(after.isEmpty ? "empty (sent)" : "still has text")")
        return after.isEmpty || !Self.sameText(after, typed.draft.text) ? .success(typed) : .failure(.draftChanged)
    }

    func discard() { typed = nil }

    // MARK: - Matching (pure, tested)

    /// What to type into search: the name as said, then the first name, then
    /// its first letters (a misheard name still finds "Dil…" for Dilnoza).
    nonisolated static func searchQueries(for recipient: String) -> [String] {
        let words = recipient.split(separator: " ").map(String.init)
        var queries = [recipient]
        if words.count > 1, let first = words.first, first.count >= 3 { queries.append(first) }
        if let first = words.first, first.count >= 5 { queries.append(String(first.prefix(3))) }
        let cyrillic = Transliteration.toCyrillic(recipient)
        if cyrillic != recipient { queries.append(cyrillic) }
        var seen = Set<String>()
        return queries.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Rows of Telegram's Quick Search list: the titles under the search
    /// box, in its column, top to bottom (not the chat list behind it).
    nonisolated static func resultRows(in lines: [ScreenLine], below search: CGRect) -> [ScreenLine] {
        lines
            .filter { line in
                line.frame.minY >= search.maxY + 4
                    && line.frame.minX >= search.minX - 40 && line.frame.minX <= search.minX + 160
                    && !line.text.lowercased().contains("to navigate")
            }
            .sorted { $0.frame.minY < $1.frame.minY }
    }

    /// The result row that names the recipient best, if any is close enough.
    nonisolated static func bestChat(for recipient: String, in lines: [ScreenLine]) -> (line: ScreenLine, score: Double)? {
        var best: (line: ScreenLine, score: Double)?
        for line in lines {
            let score = nameScore(recipient, line.text)
            // Ties go to the higher row (Telegram lists the best result first).
            if score >= 0.8, score > (best?.score ?? 0) + 0.001 || (abs(score - (best?.score ?? 0)) < 0.001 && line.frame.minY < (best?.line.frame.minY ?? .infinity)) {
                best = (line, score)
            }
        }
        return best
    }

    /// How well a chat title ("Ali Karimov", "Али", "Dilnoza 🌸") names the
    /// person the user said ("Ali", "Dilnoza Karimova", "Dylan Oza").
    nonisolated static func nameScore(_ recipient: String, _ title: String) -> Double {
        let said = recipient.lowercased().split(separator: " ").map(String.init)
        let latinTitle = Transliteration.toLatin(title)
        let words = latinTitle.lowercased()
            .split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" })
            .map(String.init)
        guard !said.isEmpty, !words.isEmpty, words.count <= 8, PhoneticMatch.letters(latinTitle).count >= 2 else { return 0 }
        if PhoneticMatch.letters(latinTitle) == PhoneticMatch.letters(recipient) { return 1 }
        // Every word the user said should be in the title, in sound or spelling.
        var total = 0.0
        for word in said {
            let bestWord = words.map { candidate -> Double in
                if PhoneticMatch.letters(candidate) == PhoneticMatch.letters(word) { return 1 }
                return PhoneticMatch.similarity(word, candidate)
            }.max() ?? 0
            total += bestWord
        }
        var score = total / Double(said.count)
        // "Dylan Oza" heard for "Dilnoza": compare the names run together.
        let joinedSaid = said.joined()
        let joinedTitle = words.prefix(max(1, said.count)).joined()
        score = max(score, PhoneticMatch.similarity(joinedSaid, joinedTitle), PhoneticMatch.similarity(joinedSaid, words[0]))
        // A long title with extra words ("Ali Karimov", "Ali's group") is
        // still a match, but slightly weaker than an exact one.
        if words.count > said.count { score -= 0.02 * Double(min(3, words.count - said.count)) }
        return score
    }

    /// The row's text without unread counts and times ("Ali Karimov 12:30 3").
    nonisolated static func chatName(from row: String, recipient: String) -> String {
        let cleaned = row.replacingOccurrences(of: #"\s+\d{1,2}:\d{2}.*$|\s+\d+$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? recipient : String(cleaned.prefix(40))
    }

    nonisolated static func sameText(_ shown: String, _ typed: String) -> Bool {
        func squash(_ text: String) -> String {
            text.lowercased().replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let a = squash(shown)
        let b = squash(typed)
        return a == b || (!b.isEmpty && a.contains(b))
    }

    // MARK: - Driving the app

    private struct TextBox {
        let frame: CGRect
        let value: String
    }

    private func activate(_ app: MessagingApp) async -> (pid: pid_t, frame: CGRect)? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier) else { return nil }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        for _ in 0..<30 {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier).first,
               NSWorkspace.shared.frontmostApplication?.processIdentifier == running.processIdentifier {
                let axApp = AXUIElementCreateApplication(running.processIdentifier)
                AXUIElementSetMessagingTimeout(axApp, 0.5)
                if let window = AXRead.element(axApp, kAXFocusedWindowAttribute) ?? AXRead.element(axApp, kAXMainWindowAttribute),
                   let frame = AXRead.frame(window), frame.width > 200 {
                    return (running.processIdentifier, frame)
                }
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return nil
    }

    private func focusedTextBox(in pid: pid_t) -> TextBox? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let focused = AXRead.element(app, kAXFocusedUIElementAttribute),
              ["AXTextArea", "AXTextField", "AXComboBox"].contains(AXRead.string(focused, kAXRoleAttribute)),
              AXRead.string(focused, kAXSubroleAttribute) != "AXSecureTextField",
              let frame = AXRead.frame(focused) else { return nil }
        return TextBox(frame: frame, value: AXRead.string(focused, kAXValueAttribute))
    }

    private func replaceText(with text: String) {
        keyboard.keyCombo(keyCode: 0, flags: .maskCommand) // select all
        keyboard.keyPress(keyCode: 51) // delete
        _ = TextTyper().type(text)
    }

    private func click(at point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(60_000)
        guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else { return }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        down.post(tap: .cghidEventTap)
        usleep(40_000)
        up.post(tap: .cghidEventTap)
    }

    /// OCR of the window's part of the screen, in global Quartz points.
    private func readWindow(_ frame: CGRect) async -> [ScreenLine] {
        guard CGPreflightScreenCaptureAccess(),
              let screen = NSScreen.screens.first(where: { screen in
                  guard let id = ScreenGeometry.displayID(of: screen) else { return false }
                  return CGDisplayBounds(id).contains(CGPoint(x: frame.midX, y: frame.midY))
              }) ?? NSScreen.main,
              let displayID = ScreenGeometry.displayID(of: screen) else { return [] }
        let bounds = CGDisplayBounds(displayID)
        let region = frame.intersection(bounds)
        guard !region.isEmpty else { return [] }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else { return [] }
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let filter = SCContentFilter(display: display, excludingApplications: content.applications.filter { $0.processID == ownPID }, exceptingWindows: [])
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = region.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
            let scale = screen.backingScaleFactor
            configuration.width = Int(region.width * scale)
            configuration.height = Int(region.height * scale)
            configuration.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            if DebugBridge.isEnabled, let destination = CGImageDestinationCreateWithURL(
                DebugBridge.folder.appendingPathComponent("message-search.png") as CFURL, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, image, nil)
                CGImageDestinationFinalize(destination)
            }
            let wrapped = UncheckedImage(image: image)
            let lines = await Task.detached(priority: .userInitiated) { ScreenTextRecognizer.recognize(wrapped.image) }.value
            return lines.map { Self.screenLine($0, in: region) }
        } catch {
            log("Message: screen read failed: \(error.localizedDescription)")
            return []
        }
    }

    /// Vision's normalized box (origin bottom-left) → global Quartz rect.
    nonisolated static func screenLine(_ line: ScreenTextRecognizer.Line, in region: CGRect) -> ScreenLine {
        let x: CGFloat = region.minX + line.box.minX * region.width
        let y: CGFloat = region.minY + (1 - line.box.maxY) * region.height
        let width: CGFloat = line.box.width * region.width
        let height: CGFloat = line.box.height * region.height
        return ScreenLine(text: line.text, frame: CGRect(x: x, y: y, width: width, height: height))
    }

    private func log(_ text: String) {
        SpeechLogStore.shared.append(text)
    }
}

/// A line of text read off the screen, in global Quartz points.
struct ScreenLine: Equatable, Sendable {
    let text: String
    let frame: CGRect
}

/// Uzbek and Russian Cyrillic ↔ Latin, enough to match and search names
/// ("Али" ↔ "Ali", "Шахриёр" ↔ "Shahriyor").
enum Transliteration {
    private static let cyrillicToLatin: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "yo", "ж": "j", "з": "z", "и": "i", "й": "y",
        "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f",
        "х": "x", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "sh", "ъ": "", "ы": "i", "ь": "", "э": "e", "ю": "yu", "я": "ya",
        "ў": "o'", "қ": "q", "ғ": "g'", "ҳ": "h"
    ]

    nonisolated static func toLatin(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) else { return text }
        var output = ""
        for character in text {
            let lower = Character(character.lowercased())
            if let latin = cyrillicToLatin[lower] {
                output += character.isUppercase ? latin.prefix(1).uppercased() + latin.dropFirst() : latin
            } else {
                output.append(character)
            }
        }
        return output
    }

    nonisolated static func toCyrillic(_ text: String) -> String {
        let pairs: [(String, String)] = [
            ("sh", "ш"), ("ch", "ч"), ("yo", "ё"), ("yu", "ю"), ("ya", "я"), ("o'", "ў"), ("o’", "ў"), ("g'", "ғ"), ("g’", "ғ"),
            ("a", "а"), ("b", "б"), ("v", "в"), ("g", "г"), ("d", "д"), ("e", "е"), ("j", "ж"), ("z", "з"), ("i", "и"),
            ("y", "й"), ("k", "к"), ("l", "л"), ("m", "м"), ("n", "н"), ("o", "о"), ("p", "п"), ("r", "р"), ("s", "с"),
            ("t", "т"), ("u", "у"), ("f", "ф"), ("x", "х"), ("q", "қ"), ("h", "ҳ")
        ]
        var output = ""
        var rest = Substring(text)
        outer: while let first = rest.first {
            let lowered = rest.lowercased()
            for (latin, cyrillic) in pairs where lowered.hasPrefix(latin) {
                output += first.isUppercase ? cyrillic.uppercased() : cyrillic
                rest = rest.dropFirst(latin.count)
                continue outer
            }
            output.append(first)
            rest = rest.dropFirst()
        }
        return output
    }
}
