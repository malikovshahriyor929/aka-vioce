import Combine
import Foundation

enum AssistantMemoryDomain: String, Codable, Sendable {
    case spotify
    case browser
    case email
    case application
    case system
    case general

    var displayName: String {
        switch self {
        case .spotify: "Spotify"
        case .browser: "Browser"
        case .email: "Email"
        case .application: "Application"
        case .system: "System"
        case .general: "General"
        }
    }
}

struct RememberedAction: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case openApp
        case scrollDown
        case scrollUp
        case shortcut
        case typeText
        case search
        case click
        case playMedia
        case mediaControl
        case volume
        case assistant
        case browserTabs
        case windowControl
        case composeEmail
        case recallContext
        case stop
        case unknown
    }

    var kind: Kind
    var value: String

    init(intent: CommandIntent) {
        switch intent {
        case .openApp(let appName):
            self.init(kind: .openApp, value: appName)
        case .scrollDown:
            self.init(kind: .scrollDown, value: "down")
        case .scrollUp:
            self.init(kind: .scrollUp, value: "up")
        case .shortcut(let shortcut):
            self.init(kind: .shortcut, value: shortcut.rawValue)
        case .typeText:
            // Do not persist typed text; it may contain private content.
            self.init(kind: .typeText, value: "text")
        case .search(let query):
            self.init(kind: .search, value: query)
        case .click(let target):
            self.init(kind: .click, value: target)
        case .playMedia(let query):
            self.init(kind: .playMedia, value: query)
        case .mediaControl(let command):
            self.init(kind: .mediaControl, value: command.rawValue)
        case .volume(let value):
            self.init(kind: .volume, value: value)
        case .assistant(let action):
            self.init(kind: .assistant, value: action.summary)
        case .browserTabs(let command):
            self.init(kind: .browserTabs, value: command.rawValue)
        case .windowControl(let command):
            self.init(kind: .windowControl, value: command.rawValue)
        case .composeEmail:
            // Remember the workflow without storing recipient, subject, or body.
            self.init(kind: .composeEmail, value: "draft")
        case .recallContext:
            self.init(kind: .recallContext, value: "")
        case .stop:
            self.init(kind: .stop, value: "")
        case .unknown(let raw):
            self.init(kind: .unknown, value: String(raw.prefix(180)))
        }
    }

    init(kind: Kind, value: String) {
        self.kind = kind
        self.value = String(value.prefix(500))
    }

    var intent: CommandIntent? {
        switch kind {
        case .openApp:
            .openApp(appName: value)
        case .scrollDown:
            .scrollDown
        case .scrollUp:
            .scrollUp
        case .shortcut:
            ShortcutType(rawValue: value).map(CommandIntent.shortcut)
        case .typeText:
            nil
        case .search:
            .search(value)
        case .click:
            .click(value)
        case .playMedia:
            .playMedia(value)
        case .mediaControl:
            MediaCommand(rawValue: value).map(CommandIntent.mediaControl)
        case .volume:
            .volume(value)
        case .assistant:
            nil
        case .browserTabs:
            BrowserTabCommand(rawValue: value).map(CommandIntent.browserTabs)
        case .windowControl:
            WindowCommand(rawValue: value).map(CommandIntent.windowControl)
        case .composeEmail:
            .composeEmail(.empty)
        case .recallContext:
            .recallContext
        case .stop:
            .stop
        case .unknown:
            nil
        }
    }

    func domain(activeApplication: String) -> AssistantMemoryDomain {
        switch kind {
        case .playMedia, .mediaControl, .volume:
            return .spotify
        case .assistant:
            return .general
        case .search, .browserTabs:
            return .browser
        case .composeEmail:
            return .email
        case .openApp:
            if value.localizedCaseInsensitiveContains("spotify") { return .spotify }
            if value.localizedCaseInsensitiveContains("safari")
                || value.localizedCaseInsensitiveContains("chrome") { return .browser }
            return .application
        case .click:
            if activeApplication.localizedCaseInsensitiveContains("spotify") { return .spotify }
            if activeApplication.localizedCaseInsensitiveContains("safari")
                || activeApplication.localizedCaseInsensitiveContains("chrome") { return .browser }
            return .general
        case .scrollDown, .scrollUp, .shortcut, .typeText, .windowControl:
            return .system
        case .stop, .unknown:
            return .general
        case .recallContext:
            return .general
        }
    }

    var subject: String? {
        switch kind {
        case .openApp, .search, .click, .playMedia:
            value.isEmpty ? nil : value
        default:
            nil
        }
    }

    var displayName: String {
        value.isEmpty ? kind.rawValue : "\(kind.rawValue): \(value)"
    }
}

struct AssistantMemoryTurn: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var timestamp: Date
    var command: String
    var action: RememberedAction
    var result: String
    var success: Bool
    var application: String
}

struct AssistantMemorySnapshot: Codable, Equatable, Sendable {
    var currentDomain: AssistantMemoryDomain
    var activeApplication: String
    var currentSubject: String
    var lastSuccessfulAction: RememberedAction?
    var lastSuccessfulCommand: String
    var lastSuccessfulResult: String
    var lastSuccessfulAt: Date?
    var recentTurns: [AssistantMemoryTurn]

    static let empty = AssistantMemorySnapshot(
        currentDomain: .general,
        activeApplication: "",
        currentSubject: "",
        lastSuccessfulAction: nil,
        lastSuccessfulCommand: "",
        lastSuccessfulResult: "",
        lastSuccessfulAt: nil,
        recentTurns: []
    )
}

@MainActor
final class AssistantMemoryStore: ObservableObject {
    @Published private(set) var snapshot: AssistantMemorySnapshot

    private let storageURL: URL
    private let maximumTurns = 24
    private let contextualFreshness: TimeInterval = 45 * 60

    init(storageURL: URL? = nil) {
        let resolvedURL = storageURL ?? Self.defaultStorageURL
        self.storageURL = resolvedURL
        snapshot = Self.load(from: resolvedURL) ?? .empty
    }

    func record(
        command rawCommand: String,
        intent: CommandIntent,
        result: CommandResult,
        activeApplication: String
    ) {
        let action = RememberedAction(intent: intent)
        let command = sanitizedCommand(rawCommand, action: action)
        let application = String(activeApplication.prefix(120))
        let now = Date()
        let turn = AssistantMemoryTurn(
            id: UUID(),
            timestamp: now,
            command: command,
            action: action,
            result: String(result.message.prefix(500)),
            success: result.success,
            application: application
        )

        snapshot.recentTurns.insert(turn, at: 0)
        if snapshot.recentTurns.count > maximumTurns {
            snapshot.recentTurns.removeLast(snapshot.recentTurns.count - maximumTurns)
        }

        if result.success,
           action.kind != .stop,
           action.kind != .unknown,
           action.kind != .recallContext {
            let nextDomain = action.domain(activeApplication: application)
            if nextDomain != snapshot.currentDomain {
                snapshot.currentSubject = ""
            }
            snapshot.currentDomain = nextDomain
            if !application.isEmpty { snapshot.activeApplication = application }
            if let subject = action.subject { snapshot.currentSubject = subject }
            snapshot.lastSuccessfulAction = action
            snapshot.lastSuccessfulCommand = command
            snapshot.lastSuccessfulResult = String(result.message.prefix(500))
            snapshot.lastSuccessfulAt = now
        }

        persist()
    }

    func observe(activeApplication: String) {
        let application = activeApplication.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !application.isEmpty,
              application != "VoicePilot Mac",
              application != "System Settings" else { return }
        snapshot.activeApplication = String(application.prefix(120))
    }

    func parsingContext(now: Date = Date()) -> CommandParsingContext {
        let isFresh = snapshot.lastSuccessfulAt.map {
            now.timeIntervalSince($0) <= contextualFreshness
        } ?? false
        return CommandParsingContext(
            lastSuccessfulIntent: isFresh ? snapshot.lastSuccessfulAction?.intent : nil,
            lastSuccessfulCommand: isFresh ? snapshot.lastSuccessfulCommand : "",
            activeApplication: isFresh ? snapshot.activeApplication : "",
            workflowDomain: isFresh ? snapshot.currentDomain.rawValue : ""
        )
    }

    var contextSummary: String {
        var lines = [
            "Current workflow domain: \(snapshot.currentDomain.displayName)",
            "Active or last controlled app: \(snapshot.activeApplication.isEmpty ? "unknown" : snapshot.activeApplication)",
            "Current subject: \(snapshot.currentSubject.isEmpty ? "none" : snapshot.currentSubject)",
            "Last successful action: \(snapshot.lastSuccessfulAction?.displayName ?? "none")",
            "Last successful result: \(snapshot.lastSuccessfulResult.isEmpty ? "none" : snapshot.lastSuccessfulResult)",
            "Recent turns:"
        ]
        if snapshot.recentTurns.isEmpty {
            lines.append("- none")
        } else {
            lines.append(contentsOf: snapshot.recentTurns.prefix(8).map { turn in
                "- \(turn.command) -> \(turn.action.displayName) -> \(turn.success ? "success" : "failed") in \(turn.application.isEmpty ? "unknown app" : turn.application)"
            })
        }
        return lines.joined(separator: "\n")
    }

    var shortSummary: String {
        let action = snapshot.lastSuccessfulAction?.displayName ?? "none"
        let app = snapshot.activeApplication.isEmpty ? "unknown" : snapshot.activeApplication
        let subject = snapshot.currentSubject.isEmpty ? "none" : snapshot.currentSubject
        return "\(snapshot.currentDomain.displayName) · \(app) · subject: \(subject) · last: \(action)"
    }

    var recallMessage: String {
        guard let action = snapshot.lastSuccessfulAction else {
            return "Hali eslab qolingan ish konteksti yo‘q."
        }
        let app = snapshot.activeApplication.isEmpty ? "noma’lum ilova" : snapshot.activeApplication
        let subject = snapshot.currentSubject.isEmpty ? "aniq obyekt yo‘q" : snapshot.currentSubject
        return "Hozirgi kontekst: \(snapshot.currentDomain.displayName), \(app). Obyekt: \(subject). Oxirgi muvaffaqiyatli amal: \(action.displayName). Natija: \(snapshot.lastSuccessfulResult)."
    }

    func clear() {
        snapshot = .empty
        persist()
    }

    private func sanitizedCommand(_ rawCommand: String, action: RememberedAction) -> String {
        switch action.kind {
        case .composeEmail:
            return "compose email draft"
        case .typeText:
            return "type text"
        default:
            let normalized = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            return String(normalized.prefix(500))
        }
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: storageURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder.voicePilotMemory.encode(snapshot)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            VoicePilotLog.actions.error("Assistant memory could not be saved: \(error.localizedDescription)")
        }
    }

    private static func load(from url: URL) -> AssistantMemorySnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.voicePilotMemory.decode(AssistantMemorySnapshot.self, from: data)
    }

    private static var defaultStorageURL: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return root
            .appendingPathComponent("VoicePilot Mac", isDirectory: true)
            .appendingPathComponent("assistant-memory.json")
    }
}

private extension JSONEncoder {
    static var voicePilotMemory: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var voicePilotMemory: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
