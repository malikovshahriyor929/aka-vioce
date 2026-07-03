import Foundation

struct ShortcutExecutor {
    private let keyboard = KeyboardController()

    func execute(_ shortcut: ShortcutType) -> CommandResult {
        keyboard.perform(shortcut)
    }
}
