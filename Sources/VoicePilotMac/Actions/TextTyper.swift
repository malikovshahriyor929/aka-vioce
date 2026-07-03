import Foundation
import CoreGraphics
import ApplicationServices
import AppKit

struct TextTyper {
    func type(_ text: String) -> CommandResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failed("Nothing to type.")
        }

        if focusedElementLooksSecure() {
            return .failed("Refusing to type into a secure text field.")
        }

        for scalar in trimmed.unicodeScalars {
            var value = UniChar(scalar.value)
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else {
                return .failed("Could not create typing event.")
            }
            down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &value)
            up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &value)
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            usleep(8_000)
        }

        return .ok("Typed text.")
    }

    private func focusedElementLooksSecure() -> Bool {
        guard AXIsProcessTrusted(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            return false
        }

        let app = AXUIElementCreateApplication(pid)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused else {
            return false
        }

        let axElement = element as! AXUIElement
        let role = copyAXString(axElement, attribute: kAXRoleAttribute as CFString) ?? ""
        let subrole = copyAXString(axElement, attribute: kAXSubroleAttribute as CFString) ?? ""
        let normalized = StringNormalizer.normalize("\(role) \(subrole)")
        return normalized.contains("secure")
    }

    private func copyAXString(_ element: AXUIElement, attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        return value as? String
    }
}
