import Foundation

@MainActor
final class CommandRouter {
    private let appLauncher: AppLauncher
    private let keyboard = KeyboardController()
    private let scroll = ScrollController()
    private let typer = TextTyper()
    private let logger = ActionLogger()

    private let settings: AppSettings
    private let permissionManager: PermissionManager
    private let emergencyStop: EmergencyStopManager
    private let onStop: () -> Void
    private let onAccessibilityRequired: () -> Void

    init(
        appLauncher: AppLauncher,
        settings: AppSettings,
        permissionManager: PermissionManager,
        emergencyStop: EmergencyStopManager,
        onStop: @escaping () -> Void,
        onAccessibilityRequired: @escaping () -> Void
    ) {
        self.appLauncher = appLauncher
        self.settings = settings
        self.permissionManager = permissionManager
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
            result = accessibilityRequiredResult() ?? search(text)
        case .unknown(let raw):
            result = .failed("I do not recognize: \(raw)")
        case .stop:
            result = .ok("Stopped.")
        }

        logger.log(rawText: rawText, intent: intent, result: result)
        return result
    }

    private func search(_ text: String) -> CommandResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failed("Search query is empty.") }

        _ = keyboard.perform(.focusAddressBar)
        usleep(120_000)
        let typed = typer.type(trimmed)
        guard typed.success else { return typed }
        usleep(70_000)
        _ = keyboard.perform(.enter)
        return .ok("Searched for \(trimmed).")
    }

    private func accessibilityRequiredResult() -> CommandResult? {
        guard permissionManager.snapshot.accessibility != .granted else { return nil }
        onAccessibilityRequired()
        return .failed("Accessibility permission required.")
    }
}
