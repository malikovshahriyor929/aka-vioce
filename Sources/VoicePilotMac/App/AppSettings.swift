import Foundation
import Combine

enum CommandLanguageMode: String, CaseIterable, Identifiable {
    case english = "English"
    case uzbek = "Uzbek commands"
    case mixed = "Mixed"

    var id: String { rawValue }
}

enum SpeechEngineMode: String, CaseIterable, Identifiable {
    case apple = "Apple Speech"
    case localService = "Local Uzbek service"

    var id: String { rawValue }
}

/// Which language the companion listens and answers in.
enum CompanionLanguage: String, CaseIterable, Identifiable {
    /// Apple Speech hears English; replies are English with a natural voice.
    case english = "English"
    /// The local Uzbek recognizer plus English names; replies follow the user.
    case uzbekAndEnglish = "Uzbek + English (beta)"

    var id: String { rawValue }
}

enum PreferredBrowser: String, CaseIterable, Identifiable {
    case safari = "Safari"
    case chrome = "Google Chrome"

    var id: String { rawValue }

    var bundleIdentifier: String {
        switch self {
        case .safari: "com.apple.Safari"
        case .chrome: "com.google.Chrome"
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    @Published var languageMode: CommandLanguageMode = .mixed
    @Published var hudEnabled = true
    @Published var cursorAssistantEnabled = true
    @Published var safetyModeEnabled = true
    @Published var preferredBrowser: PreferredBrowser {
        didSet { defaults.set(preferredBrowser.rawValue, forKey: Keys.preferredBrowser) }
    }
    @Published var aiEnabled: Bool {
        didSet { defaults.set(aiEnabled, forKey: Keys.aiEnabled) }
    }
    @Published var preferAIForCommands: Bool {
        didSet { defaults.set(preferAIForCommands, forKey: Keys.preferAIForCommands) }
    }
    @Published var aiMode: AIExecutionMode {
        didSet { defaults.set(aiMode.rawValue, forKey: Keys.aiMode) }
    }
    @Published var ollamaEndpoint: String {
        didSet { defaults.set(ollamaEndpoint, forKey: Keys.ollamaEndpoint) }
    }
    @Published var ollamaLocalModel: String {
        didSet { defaults.set(ollamaLocalModel, forKey: Keys.ollamaLocalModel) }
    }
    @Published var ollamaCloudModel: String {
        didSet { defaults.set(ollamaCloudModel, forKey: Keys.ollamaCloudModel) }
    }
    /// Apple Speech mishears Uzbek; the local service runs a Uzbek-specialised
    /// model on this same Mac.
    @Published var speechEngine: SpeechEngineMode {
        didSet { defaults.set(speechEngine.rawValue, forKey: Keys.speechEngine) }
    }
    @Published var localVoiceEndpoint: String {
        didSet { defaults.set(localVoiceEndpoint, forKey: Keys.localVoiceEndpoint) }
    }
    @Published var spokenRepliesEnabled: Bool {
        didSet { defaults.set(spokenRepliesEnabled, forKey: Keys.spokenRepliesEnabled) }
    }
    /// Starts the voice service automatically so the user never runs it by hand.
    @Published var autoStartVoiceService: Bool {
        didSet { defaults.set(autoStartVoiceService, forKey: Keys.autoStartVoiceService) }
    }
    @Published var localVoiceProjectPath: String {
        didSet { defaults.set(localVoiceProjectPath, forKey: Keys.localVoiceProjectPath) }
    }
    /// Clicky-style companion: hold Control + Option, ask about anything on
    /// screen, and get a spoken answer with the buddy pointing at it.
    @Published var companionEnabled: Bool {
        didSet { defaults.set(companionEnabled, forKey: Keys.companionEnabled) }
    }
    @Published var companionProvider: CompanionProvider {
        didSet { defaults.set(companionProvider.rawValue, forKey: Keys.companionProvider) }
    }
    @Published var companionSendsScreenshot: Bool {
        didSet { defaults.set(companionSendsScreenshot, forKey: Keys.companionSendsScreenshot) }
    }
    @Published var companionAllowsActions: Bool {
        didSet { defaults.set(companionAllowsActions, forKey: Keys.companionAllowsActions) }
    }
    @Published var ollamaVisionLocalModel: String {
        didSet { defaults.set(ollamaVisionLocalModel, forKey: Keys.ollamaVisionLocalModel) }
    }
    @Published var ollamaVisionCloudModel: String {
        didSet { defaults.set(ollamaVisionCloudModel, forKey: Keys.ollamaVisionCloudModel) }
    }
    @Published var claudeModel: String {
        didSet { defaults.set(claudeModel, forKey: Keys.claudeModel) }
    }
    @Published private(set) var hasClaudeAPIKey: Bool
    /// Chosen macOS voices; empty means the best installed voice.
    /// The cursor buddy's colour (BuddyColor raw value).
    @Published var buddyColor: String {
        didSet { defaults.set(buddyColor, forKey: Keys.buddyColor) }
    }
    @Published var englishVoiceID: String {
        didSet { defaults.set(englishVoiceID, forKey: Keys.englishVoiceID) }
    }
    @Published var russianVoiceID: String {
        didSet { defaults.set(russianVoiceID, forKey: Keys.russianVoiceID) }
    }
    /// Teach speech recognition the names in Contacts.
    @Published var learnContactNames: Bool {
        didSet { defaults.set(learnContactNames, forKey: Keys.learnContactNames) }
    }
    /// Act only on requests in the enrolled user's voice.
    @Published var voicePrintEnabled: Bool {
        didSet { defaults.set(voicePrintEnabled, forKey: Keys.voicePrintEnabled) }
    }
    @Published var voicePrintStrictness: VoicePrintStrictness {
        didSet { defaults.set(voicePrintStrictness.rawValue, forKey: Keys.voicePrintStrictness) }
    }
    @Published var companionLanguage: CompanionLanguage {
        didSet { defaults.set(companionLanguage.rawValue, forKey: Keys.companionLanguage) }
    }
    @Published var voiceRate: Double {
        didSet { defaults.set(voiceRate, forKey: Keys.voiceRate) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preferredBrowser = PreferredBrowser(
            rawValue: defaults.string(forKey: Keys.preferredBrowser) ?? ""
        ) ?? .safari
        aiEnabled = defaults.object(forKey: Keys.aiEnabled) as? Bool ?? true
        preferAIForCommands = defaults.object(forKey: Keys.preferAIForCommands) as? Bool ?? true
        aiMode = AIExecutionMode(rawValue: defaults.string(forKey: Keys.aiMode) ?? "") ?? .localThenCloud
        ollamaEndpoint = defaults.string(forKey: Keys.ollamaEndpoint) ?? "http://127.0.0.1:11434"
        ollamaLocalModel = defaults.string(forKey: Keys.ollamaLocalModel) ?? "gpt-oss:20b"
        ollamaCloudModel = defaults.string(forKey: Keys.ollamaCloudModel) ?? "gpt-oss:120b-cloud"
        speechEngine = SpeechEngineMode(rawValue: defaults.string(forKey: Keys.speechEngine) ?? "") ?? .localService
        localVoiceEndpoint = defaults.string(forKey: Keys.localVoiceEndpoint) ?? "http://127.0.0.1:8001"
        spokenRepliesEnabled = defaults.object(forKey: Keys.spokenRepliesEnabled) as? Bool ?? true
        autoStartVoiceService = defaults.object(forKey: Keys.autoStartVoiceService) as? Bool ?? true
        localVoiceProjectPath = defaults.string(forKey: Keys.localVoiceProjectPath)
            ?? LocalVoiceServiceLauncher.defaultProjectPath()
        companionEnabled = defaults.object(forKey: Keys.companionEnabled) as? Bool ?? true
        companionProvider = CompanionProvider(rawValue: defaults.string(forKey: Keys.companionProvider) ?? "") ?? .ollama
        companionSendsScreenshot = defaults.object(forKey: Keys.companionSendsScreenshot) as? Bool ?? true
        companionAllowsActions = defaults.object(forKey: Keys.companionAllowsActions) as? Bool ?? true
        ollamaVisionLocalModel = defaults.string(forKey: Keys.ollamaVisionLocalModel) ?? "qwen3.5:4b"
        // Empty by default: qwen3.5:397b-cloud was retired and cloud vision
        // needs paid credits. Users can name a current cloud vision model.
        ollamaVisionCloudModel = defaults.string(forKey: Keys.ollamaVisionCloudModel) ?? ""
        claudeModel = defaults.string(forKey: Keys.claudeModel) ?? "claude-sonnet-5-5"
        hasClaudeAPIKey = KeychainStore.exists(account: Keys.claudeAPIKeyAccount)
            || !(ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] ?? "").isEmpty
        englishVoiceID = defaults.string(forKey: Keys.englishVoiceID) ?? ""
        buddyColor = defaults.string(forKey: Keys.buddyColor) ?? BuddyColor.blue.rawValue
        russianVoiceID = defaults.string(forKey: Keys.russianVoiceID) ?? ""
        voiceRate = defaults.object(forKey: Keys.voiceRate) as? Double ?? 1.0
        companionLanguage = CompanionLanguage(rawValue: defaults.string(forKey: Keys.companionLanguage) ?? "") ?? .english
        voicePrintEnabled = defaults.object(forKey: Keys.voicePrintEnabled) as? Bool ?? true
        learnContactNames = defaults.bool(forKey: Keys.learnContactNames)
        voicePrintStrictness = VoicePrintStrictness(rawValue: defaults.string(forKey: Keys.voicePrintStrictness) ?? "") ?? .normal
    }

    /// Read only when a Claude request is made, so launching never triggers
    /// a Keychain prompt.
    var claudeAPIKey: String? {
        if let stored = KeychainStore.string(account: Keys.claudeAPIKeyAccount), !stored.isEmpty {
            return stored
        }
        let environment = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] ?? ""
        return environment.isEmpty ? nil : environment
    }

    @discardableResult
    func saveClaudeAPIKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = KeychainStore.set(trimmed, account: Keys.claudeAPIKeyAccount)
        hasClaudeAPIKey = KeychainStore.exists(account: Keys.claudeAPIKeyAccount)
            || !(ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] ?? "").isEmpty
        return saved
    }

    func clearClaudeAPIKey() {
        saveClaudeAPIKey("")
    }

    func companionConfiguration(includeClaudeKey: Bool) -> CompanionBrainConfiguration {
        CompanionBrainConfiguration(
            provider: companionProvider,
            mode: aiMode,
            ollamaEndpoint: ollamaEndpoint,
            textLocalModel: ollamaLocalModel,
            textCloudModel: ollamaCloudModel,
            visionLocalModel: ollamaVisionLocalModel,
            visionCloudModel: ollamaVisionCloudModel,
            claudeModel: claudeModel,
            claudeAPIKey: includeClaudeKey && companionProvider == .claude ? claudeAPIKey : nil
        )
    }

    var aiConfiguration: AIProviderConfiguration {
        AIProviderConfiguration(
            mode: aiMode,
            endpoint: ollamaEndpoint,
            localModel: ollamaLocalModel,
            cloudModel: ollamaCloudModel
        )
    }

    private enum Keys {
        static let aiEnabled = "ai.enabled"
        static let preferAIForCommands = "ai.preferForCommands"
        static let preferredBrowser = "browser.preferred"
        static let aiMode = "ai.mode"
        static let ollamaEndpoint = "ai.ollama.endpoint"
        static let ollamaLocalModel = "ai.ollama.localModel"
        static let ollamaCloudModel = "ai.ollama.cloudModel"
        static let speechEngine = "speech.engine"
        static let localVoiceEndpoint = "speech.localVoiceEndpoint"
        static let spokenRepliesEnabled = "speech.spokenReplies"
        static let autoStartVoiceService = "speech.autoStartVoiceService"
        static let localVoiceProjectPath = "speech.localVoiceProjectPath"
        static let companionEnabled = "companion.enabled"
        static let companionProvider = "companion.provider"
        static let companionSendsScreenshot = "companion.sendsScreenshot"
        static let companionAllowsActions = "companion.allowsActions"
        static let ollamaVisionLocalModel = "companion.ollama.visionLocalModel"
        static let ollamaVisionCloudModel = "companion.ollama.visionCloudModel"
        static let claudeModel = "companion.claude.model"
        static let claudeAPIKeyAccount = "anthropic-api-key"
        static let englishVoiceID = "voice.english"
        static let buddyColor = "companion.buddyColor"
        static let russianVoiceID = "voice.russian"
        static let voiceRate = "voice.rate"
        static let companionLanguage = "companion.language"
        static let voicePrintEnabled = "voicePrint.enabled"
        static let learnContactNames = "names.learnContacts"
        static let voicePrintStrictness = "voicePrint.strictness"
    }
}
