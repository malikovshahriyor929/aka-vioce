import Foundation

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

enum CommandIntent: Equatable, Sendable {
    case openApp(appName: String)
    case scrollDown
    case scrollUp
    case shortcut(ShortcutType)
    case typeText(text: String)
    case search(String)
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
        case .stop: "stop"
        case .unknown(let rawText): "unknown: \(rawText)"
        }
    }
}
