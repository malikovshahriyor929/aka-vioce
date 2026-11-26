import Foundation

struct EmailDraft: Codable, Equatable, Sendable {
    var recipient: String
    var subject: String
    var body: String

    static let empty = EmailDraft(recipient: "", subject: "", body: "")
}

enum ScrollDirection: String, Sendable {
    case up
    case down
}

enum ShortcutType: String, CaseIterable, Sendable {
    case copy
    case paste
    case save
    case undo
    case newTab
    case closeTab
    case focusAddressBar
    case enter

    var displayName: String {
        switch self {
        case .newTab: "new tab"
        case .closeTab: "close tab"
        case .focusAddressBar: "focus address bar"
        default: rawValue
        }
    }
}

enum MediaCommand: String, Codable, CaseIterable, Sendable {
    case pause
    case resume
    case toggle
    case next
    case previous
}

enum BrowserTabCommand: String, Codable, CaseIterable, Sendable {
    case closeAll
    case closeCurrent
    case closeOthers
    case reopenClosed
    case next
    case previous
}

enum WindowCommand: String, Codable, CaseIterable, Sendable {
    case close
    case minimize
    case toggleFullScreen
    case hide
}

enum CommandIntent: Equatable, Sendable {
    case openApp(appName: String)
    case scrollDown
    case scrollUp
    case shortcut(ShortcutType)
    case typeText(text: String)
    case search(String)
    case click(String)
    case playMedia(String)
    case mediaControl(MediaCommand)
    case volume(String)
    case assistant(AssistantAction)
    case browserTabs(BrowserTabCommand)
    case windowControl(WindowCommand)
    case composeEmail(EmailDraft)
    case recallContext
    case stop
    case unknown(String)

    var displayName: String {
        switch self {
        case .openApp(let appName): "open \(appName)"
        case .scrollDown: "scroll down"
        case .scrollUp: "scroll up"
        case .shortcut(let shortcut): shortcut.displayName
        case .typeText(let text): "type \(text)"
        case .search(let text): "search \(text)"
        case .click(let target): "click \(target)"
        case .playMedia(let query): "play \(query) in Spotify"
        case .mediaControl(let command): "\(command.rawValue) music"
        case .volume(let value): "volume \(value)"
        case .assistant(let action): action.summary
        case .browserTabs(let command):
            switch command {
            case .closeAll: "close all browser tabs"
            case .closeCurrent: "close current browser tab"
            case .closeOthers: "close other browser tabs"
            case .reopenClosed: "reopen closed browser tab"
            case .next: "next browser tab"
            case .previous: "previous browser tab"
            }
        case .windowControl(let command): "\(command.rawValue) current window"
        case .composeEmail(let draft):
            draft.recipient.isEmpty ? "compose email draft" : "compose email draft to \(draft.recipient)"
        case .recallContext: "recall current context"
        case .stop: "stop"
        case .unknown(let rawText): "unknown: \(rawText)"
        }
    }
}

struct CommandParsingContext: Sendable {
    var lastSuccessfulIntent: CommandIntent?
    var lastSuccessfulCommand: String
    var activeApplication: String = ""
    var workflowDomain: String = ""

    static let empty = CommandParsingContext(
        lastSuccessfulIntent: nil,
        lastSuccessfulCommand: ""
    )

    var isSpotifyContext: Bool {
        if workflowDomain == "spotify"
            || activeApplication.localizedCaseInsensitiveContains("spotify") {
            return true
        }
        return switch lastSuccessfulIntent {
        case .playMedia, .mediaControl:
            true
        default:
            false
        }
    }

    var isBrowserResultContext: Bool {
        if workflowDomain == "browser"
            || activeApplication.localizedCaseInsensitiveContains("safari")
            || activeApplication.localizedCaseInsensitiveContains("chrome") {
            return true
        }
        return switch lastSuccessfulIntent {
        case .search, .click:
            true
        default:
            false
        }
    }
}
