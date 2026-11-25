import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

struct UIContextSnapshot: Sendable {
    var visibleControls: String
    var cursorElement: String
}

@MainActor
struct UIContextProvider {
    func snapshot(preferredBundleIdentifier: String? = nil) -> UIContextSnapshot {
        guard AXIsProcessTrusted() else {
            return UIContextSnapshot(
                visibleControls: "Accessibility is not granted; visible controls are unavailable.",
                cursorElement: "Accessibility is not granted; cursor context is unavailable."
            )
        }

        let app = targetApplication(preferredBundleIdentifier: preferredBundleIdentifier)
        let controls = app.map(visibleControls) ?? "No target application window found."
        return UIContextSnapshot(visibleControls: controls, cursorElement: cursorContext())
    }

    private func targetApplication(preferredBundleIdentifier: String?) -> NSRunningApplication? {
        let workspace = NSWorkspace.shared
        if let preferredBundleIdentifier,
           let preferred = workspace.runningApplications.first(where: {
               $0.bundleIdentifier == preferredBundleIdentifier && !$0.isTerminated
           }) {
            return preferred
        }
        if let frontmost = workspace.frontmostApplication,
           frontmost.bundleIdentifier != "com.voicepilot.mac",
           frontmost.bundleIdentifier != "com.apple.systempreferences" {
            return frontmost
        }
        return nil
    }

    private func visibleControls(in application: NSRunningApplication) -> String {
        let appElement = AXUIElementCreateApplication(application.processIdentifier)
        let root = copyElement(appElement, attribute: kAXFocusedWindowAttribute as CFString) ?? appElement
        var descriptions: [String] = []
        var tabDescriptions: [String] = []
        var visited = Set<Int>()
        var inspected = 0

        func visit(_ element: AXUIElement, depth: Int) {
            guard depth <= 35, inspected < 4_000 else { return }
            inspected += 1
            let identity = Int(CFHash(element))
            guard visited.insert(identity).inserted else { return }

            let role = copyString(element, attribute: kAXRoleAttribute as CFString)
            let label = [
                copyString(element, attribute: kAXTitleAttribute as CFString),
                copyString(element, attribute: kAXDescriptionAttribute as CFString),
                copyString(element, attribute: kAXValueAttribute as CFString)
            ].first(where: { !$0.isEmpty }) ?? ""
            if role == "AXTab", !label.isEmpty {
                let tab = String(label.prefix(180))
                if !tabDescriptions.contains(tab) { tabDescriptions.append(tab) }
            }
            if !label.isEmpty,
               descriptions.count < 80,
               ["AXButton", "AXLink", "AXTextField", "AXComboBox", "AXCheckBox", "AXMenuItem", "AXPopUpButton", "AXTab", "AXRow"].contains(role) {
                let line = "\(role.replacingOccurrences(of: "AX", with: "")): \(String(label.prefix(140)))"
                if !descriptions.contains(line) { descriptions.append(line) }
            }
            for child in copyElements(element, attribute: kAXChildrenAttribute as CFString) {
                visit(child, depth: depth + 1)
            }
        }

        visit(root, depth: 0)
        let tabs = tabDescriptions.isEmpty
            ? ""
            : "Open tabs (\(tabDescriptions.count)): \(tabDescriptions.joined(separator: " | "))\n"
        return descriptions.isEmpty && tabs.isEmpty
            ? "No named controls were exposed by \(application.localizedName ?? "the app")."
            : tabs + descriptions.joined(separator: "\n")
    }

    private func cursorContext() -> String {
        guard let point = CGEvent(source: nil)?.location else { return "Cursor position unavailable." }
        let systemWide = AXUIElementCreateSystemWide()
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &element) == .success,
              let element else {
            return "No accessible element under cursor at \(Int(point.x)),\(Int(point.y))."
        }
        let role = copyString(element, attribute: kAXRoleAttribute as CFString)
        let label = [
            copyString(element, attribute: kAXTitleAttribute as CFString),
            copyString(element, attribute: kAXDescriptionAttribute as CFString),
            copyString(element, attribute: kAXValueAttribute as CFString)
        ].first(where: { !$0.isEmpty }) ?? "unnamed"
        return "\(role.replacingOccurrences(of: "AX", with: "")): \(String(label.prefix(240))) at \(Int(point.x)),\(Int(point.y))"
    }

    private func copyString(_ element: AXUIElement, attribute: CFString) -> String {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let value else { return "" }
        return value as? String ?? ""
    }

    private func copyElement(_ element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private func copyElements(_ element: AXUIElement, attribute: CFString) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let values = value as? [Any] else { return [] }
        return values.compactMap { item in
            let reference = item as CFTypeRef
            guard CFGetTypeID(reference) == AXUIElementGetTypeID() else { return nil }
            return unsafeDowncast(reference, to: AXUIElement.self)
        }
    }
}
