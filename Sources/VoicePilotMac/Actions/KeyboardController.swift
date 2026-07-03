import Foundation
import CoreGraphics

struct KeyboardController {
    func perform(_ shortcut: ShortcutType) -> CommandResult {
        switch shortcut {
        case .copy:
            keyCombo(keyCode: 8, flags: .maskCommand)
        case .paste:
            keyCombo(keyCode: 9, flags: .maskCommand)
        case .save:
            keyCombo(keyCode: 1, flags: .maskCommand)
        case .undo:
            keyCombo(keyCode: 6, flags: .maskCommand)
        case .newTab:
            keyCombo(keyCode: 17, flags: .maskCommand)
        case .closeTab:
            keyCombo(keyCode: 13, flags: .maskCommand)
        case .focusAddressBar:
            keyCombo(keyCode: 37, flags: .maskCommand)
        case .enter:
            keyPress(keyCode: 36)
        }

        return .ok("Sent \(shortcut.displayName).")
    }

    func keyCombo(keyCode: CGKeyCode, flags: CGEventFlags) {
        keyPress(keyCode: keyCode, flags: flags)
    }

    func keyPress(keyCode: CGKeyCode, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        usleep(20_000)
        up?.post(tap: .cghidEventTap)
    }
}
