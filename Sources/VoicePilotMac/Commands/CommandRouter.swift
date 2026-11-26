import AppKit
import Foundation

@MainActor
final class CommandRouter {
    private let appLauncher: AppLauncher
    private let keyboard = KeyboardController()
    private let scroll = ScrollController()
    private let typer = TextTyper()
    private let clicker = ClickController()
    private let screenClicker = ScreenTextClickController()
    private let spotify = SpotifyController()
    private let applicationControl = ApplicationControlController()
    private let emailComposer = EmailComposer()
    private let logger = ActionLogger()

    private let settings: AppSettings
    private let permissionManager: PermissionManager
    private let memory: AssistantMemoryStore
    private let emergencyStop: EmergencyStopManager
    private let onStop: () -> Void
    private let onAccessibilityRequired: () -> Void

    init(
        appLauncher: AppLauncher,
        settings: AppSettings,
        permissionManager: PermissionManager,
        memory: AssistantMemoryStore,
        emergencyStop: EmergencyStopManager,
        onStop: @escaping () -> Void,
        onAccessibilityRequired: @escaping () -> Void
    ) {
        self.appLauncher = appLauncher
        self.settings = settings
        self.permissionManager = permissionManager
        self.memory = memory
        self.emergencyStop = emergencyStop
        self.onStop = onStop
        self.onAccessibilityRequired = onAccessibilityRequired
    }

    func route(_ intent: CommandIntent, rawText: String) async -> CommandResult {
        if case .stop = intent {
            emergencyStop.trigger()
            onStop()
            let result = CommandResult.ok("Stopped listening.")
            logger.log(rawText: rawText, intent: intent, result: result)
            return result
        }

        emergencyStop.reset()

        let guardResult = DangerousActionGuard(safetyModeEnabled: settings.safetyModeEnabled).validate(intent)
        if let guardResult {
            logger.log(rawText: rawText, intent: intent, result: guardResult)
            return guardResult
        }

        let result: CommandResult
        switch intent {
        case .openApp(let appName):
            result = await appLauncher.open(appName)
        case .scrollDown:
            result = accessibilityRequiredResult() ?? scroll.scroll(direction: .down, amount: 6)
        case .scrollUp:
            result = accessibilityRequiredResult() ?? scroll.scroll(direction: .up, amount: 6)
        case .shortcut(let shortcut):
            result = accessibilityRequiredResult() ?? keyboard.perform(shortcut)
        case .typeText(let text):
            result = accessibilityRequiredResult() ?? typer.type(text)
        case .search(let text):
            result = search(text)
        case .click(let target):
            if let blocked = accessibilityRequiredResult() {
                result = blocked
            } else {
                let semanticResult = clicker.click(target: target)
                if semanticResult.success {
                    result = semanticResult
                } else {
                    permissionManager.refresh()
                    result = permissionManager.snapshot.screenRecording == .granted
                        ? await screenClicker.click(target: target)
                        : semanticResult
                }
            }
        case .playMedia(let query):
            result = await spotify.play(query: query, appLauncher: appLauncher)
        case .mediaControl(let command):
            result = spotify.control(command)
        case .volume(let value):
            result = VolumeController.apply(value)
        case .assistant(let action):
            result = await PersonalAssistant.shared.perform(action)
        case .browserTabs(let command):
            if let blocked = accessibilityRequiredResult() {
                result = blocked
            } else {
                result = await applicationControl.controlBrowserTabs(
                    command,
                    preferredBrowser: settings.preferredBrowser
                )
            }
        case .windowControl(let command):
            result = accessibilityRequiredResult() ?? applicationControl.controlWindow(command)
        case .composeEmail(let draft):
            result = emailComposer.compose(draft)
        case .recallContext:
            result = .ok(memory.recallMessage)
        case .unknown(let raw):
            result = .failed("I do not recognize: \(raw)")
        case .stop:
            result = .ok("Stopped.")
        }

        logger.log(rawText: rawText, intent: intent, result: result)
        return result
    }

    func route(_ plan: ActionPlan, rawText: String) async -> CommandResult {
        guard !plan.requiresConfirmation else {
            return .failed("This AI plan requires confirmation and was not executed: \(plan.summary)")
        }
        guard !plan.steps.isEmpty else { return .failed("AI returned an empty action plan.") }

        var messages: [String] = []
        for (index, step) in plan.steps.enumerated() {
            if index > 0 {
                try? await Task.sleep(for: .milliseconds(180))
            }

            let result: CommandResult
            switch step.kind {
            case .openApp:
                guard let appName = AppAliasResolver.resolve(step.value) else {
                    return .failed("AI returned an empty app name.")
                }
                result = await route(.openApp(appName: appName), rawText: rawText)
            case .shortcut:
                guard let shortcut = shortcut(named: step.value) else {
                    return .failed("AI requested an unsupported shortcut: \(step.value)")
                }
                result = await route(.shortcut(shortcut), rawText: rawText)
            case .typeText:
                result = await route(.typeText(text: step.value), rawText: rawText)
            case .search:
                result = await route(.search(step.value), rawText: rawText)
            case .click:
                result = await route(.click(step.value), rawText: rawText)
            case .clickElement:
                result = .failed("Clicking a numbered screen element needs the companion's screen snapshot.")
            case .composeEmail:
                guard let draft = EmailComposer.decodeAIValue(step.value) else {
                    return .failed("AI returned an invalid email draft. Expected recipient|||subject|||body.")
                }
                result = await route(.composeEmail(draft), rawText: rawText)
            case .playMedia:
                result = await route(.playMedia(step.value), rawText: rawText)
            case .volume:
                result = VolumeController.apply(step.value)
            case .explain, .research, .sendMessage:
                result = .failed("Explaining, research and messages need the companion (hold Control + Option and ask).")
            case .timer, .reminder, .calendar, .findFile:
                guard let action = AssistantAction.from(step) else {
                    return .failed("I couldn't understand that \(step.kind.rawValue) request: \(step.value)")
                }
                result = await PersonalAssistant.shared.perform(action)
            case .mediaControl:
                guard let command = MediaCommand(rawValue: step.value.lowercased()) else {
                    return .failed("AI requested an unsupported media control: \(step.value)")
                }
                result = await route(.mediaControl(command), rawText: rawText)
            case .browserTabs:
                guard let command = BrowserTabCommand(rawValue: step.value) else {
                    return .failed("AI requested an unsupported browser tab action: \(step.value)")
                }
                result = await route(.browserTabs(command), rawText: rawText)
            case .windowControl:
                guard let command = WindowCommand(rawValue: step.value) else {
                    return .failed("AI requested an unsupported window action: \(step.value)")
                }
                result = await route(.windowControl(command), rawText: rawText)
            case .scroll:
                result = await route(step.value.lowercased() == "up" ? .scrollUp : .scrollDown, rawText: rawText)
            case .stop:
                result = await route(.stop, rawText: rawText)
            case .respond:
                result = .ok(step.value)
            case .unsupported:
                result = .failed(step.value.isEmpty ? "This action is not supported yet." : step.value)
            }

            guard result.success else { return result }
            if !result.message.isEmpty { messages.append(result.message) }
        }

        return .ok(messages.last ?? plan.summary)
    }

    private func shortcut(named value: String) -> ShortcutType? {
        switch value {
        case "copy": .copy
        case "paste": .paste
        case "save": .save
        case "undo": .undo
        case "newTab": .newTab
        case "closeTab": .closeTab
        case "focusAddressBar": .focusAddressBar
        case "enter": .enter
        default: nil
        }
    }

    private func search(_ text: String) -> CommandResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failed("Search query is empty.") }

        var components = URLComponents(string: "https://www.google.com/search")
        components?.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        guard let searchURL = components?.url else {
            return .failed("Could not create the Google search URL.")
        }

        let frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let browserBundleID = ["com.apple.Safari", "com.google.Chrome"].contains(frontmostBundleID)
            ? frontmostBundleID!
            : settings.preferredBrowser.bundleIdentifier
        let browserName = browserBundleID == "com.google.Chrome" ? "Google Chrome" : "Safari"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-b", browserBundleID, searchURL.absoluteString]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return .failed("Failed to search Google in \(browserName): \(error.localizedDescription)")
        }
        return .ok("Searched for \(trimmed) in \(browserName).")
    }

    private func accessibilityRequiredResult() -> CommandResult? {
        permissionManager.refresh()
        guard permissionManager.snapshot.accessibility != .granted else { return nil }
        onAccessibilityRequired()
        return .failed("Accessibility permission required.")
    }
}
