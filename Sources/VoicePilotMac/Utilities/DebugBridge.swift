import AppKit
import ApplicationServices
import Foundation

/// Developer hooks for checking the app without a microphone: run a typed
/// request through the same pipeline as speech, or dump what Accessibility
/// exposes for an app. Off unless turned on with
/// `defaults write com.voicepilot.mac debugBridge -bool YES`, because it lets
/// other local processes drive VoicePilot.
@MainActor
final class DebugBridge {
    static let commandNotification = Notification.Name("com.voicepilot.mac.debug.command")
    static let dumpNotification = Notification.Name("com.voicepilot.mac.debug.dumpAX")
    /// Clears the focused text box of the given app (⌘A, Delete), to tidy
    /// up after a typing test.
    static let clearNotification = Notification.Name("com.voicepilot.mac.debug.clearText")

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "debugBridge") }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoicePilotMac/debug", isDirectory: true)
    }

    private var observers: [NSObjectProtocol] = []

    func start(onCommand: @escaping @MainActor (String) -> Void) {
        guard Self.isEnabled, observers.isEmpty else { return }
        SpeechLogStore.shared.append("Debug bridge on")
        let center = DistributedNotificationCenter.default()
        observers.append(center.addObserver(forName: Self.commandNotification, object: nil, queue: .main) { note in
            guard let text = note.object as? String, !text.isEmpty else { return }
            MainActor.assumeIsolated {
                SpeechLogStore.shared.append("Debug command: \(text)")
                onCommand(text)
            }
        })
        observers.append(center.addObserver(forName: Self.clearNotification, object: nil, queue: .main) { [weak self] note in
            guard let bundleID = note.object as? String else { return }
            MainActor.assumeIsolated { self?.clearText(in: bundleID) }
        })
        observers.append(center.addObserver(forName: Self.dumpNotification, object: nil, queue: .main) { note in
            let raw = note.object as? String ?? ""
            let enhanced = raw.hasSuffix("+enhanced")
            let bundleID: String? = raw.isEmpty ? nil : raw.replacingOccurrences(of: "+enhanced", with: "")
            MainActor.assumeIsolated {
                let app = bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
                    ?? NSWorkspace.shared.frontmostApplication
                guard let app else { return }
                let text = AXTreeDump.dump(processIdentifier: app.processIdentifier, enhanced: enhanced)
                try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                let file = Self.folder.appendingPathComponent("ax-\(app.bundleIdentifier ?? "app").txt")
                try? text.write(to: file, atomically: true, encoding: .utf8)
                SpeechLogStore.shared.append("Debug AX dump: \(file.path)")
            }
        })
    }

    private func clearText(in bundleID: String) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return }
        app.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            let keyboard = KeyboardController()
            keyboard.keyCombo(keyCode: 0, flags: .maskCommand)
            keyboard.keyPress(keyCode: 51)
            SpeechLogStore.shared.append("Debug: cleared the focused text in \(bundleID)")
        }
    }

    /// The element list a turn saw, for checking what the model was given.
    static func saveSnapshot(_ snapshot: ScreenSnapshot, request: String) {
        guard isEnabled else { return }
        var lines = ["Request: \(request)", "App: \(snapshot.activeApplication) — \(snapshot.windowTitle)", ""]
        for element in snapshot.elements {
            let frame = element.frame
            lines.append("[\(element.id)] \(element.role) \"\(element.label)\" @ \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height)) \(element.source.rawValue)")
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("last-snapshot.txt"), atomically: true, encoding: .utf8)
    }
}

/// The raw Accessibility tree of an app, one node per line.
enum AXTreeDump {
    static func dump(processIdentifier pid: pid_t, enhanced: Bool = false, maxNodes: Int = 5_000) -> String {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if enhanced {
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            Thread.sleep(forTimeInterval: 0.5)
        }
        var lines: [String] = []
        // Menu items with their shortcuts ("⌘F Search").
        if let menuBar = AXRead.element(app, kAXMenuBarAttribute) {
            for menu in AXRead.children(menuBar, kAXChildrenAttribute) {
                let title = AXRead.string(menu, kAXTitleAttribute)
                for list in AXRead.children(menu, kAXChildrenAttribute) {
                    for item in AXRead.children(list, kAXChildrenAttribute) {
                        let name = AXRead.string(item, kAXTitleAttribute)
                        guard !name.isEmpty else { continue }
                        let key = AXRead.string(item, kAXMenuItemCmdCharAttribute)
                        var modifiers: CFTypeRef?
                        AXUIElementCopyAttributeValue(item, kAXMenuItemCmdModifiersAttribute as CFString, &modifiers)
                        lines.append("MENU \(title) > \(name)" + (key.isEmpty ? "" : "  key=\(key) mods=\((modifiers as? Int) ?? 0)"))
                    }
                }
            }
        }
        var count = 0
        var stack: [(AXUIElement, Int)] = AXRead.children(app, kAXWindowsAttribute).reversed().map { ($0, 0) }
        if let focused = AXRead.element(app, kAXFocusedUIElementAttribute) {
            lines.append("FOCUSED: " + describe(focused))
        }
        while let (node, depth) = stack.popLast(), count < maxNodes {
            count += 1
            lines.append(String(repeating: "  ", count: depth) + describe(node))
            guard depth < 40 else { continue }
            for child in AXRead.children(node, kAXChildrenAttribute).reversed() {
                stack.append((child, depth + 1))
            }
        }
        return lines.joined(separator: "\n")
    }

    static func describe(_ node: AXUIElement) -> String {
        var parts = [AXRead.string(node, kAXRoleAttribute)]
        let subrole = AXRead.string(node, kAXSubroleAttribute)
        if !subrole.isEmpty { parts.append("(\(subrole))") }
        for (name, attribute) in [("title", kAXTitleAttribute), ("desc", kAXDescriptionAttribute), ("help", kAXHelpAttribute),
                                  ("placeholder", kAXPlaceholderValueAttribute), ("id", kAXIdentifierAttribute)] {
            let value = AXRead.string(node, attribute)
            if !value.isEmpty { parts.append("\(name)=\"\(value.prefix(80))\"") }
        }
        let value = AXRead.string(node, kAXValueAttribute)
        if !value.isEmpty { parts.append("value=\"\(value.prefix(80).replacingOccurrences(of: "\n", with: " "))\"") }
        if let frame = AXRead.frame(node) {
            parts.append("@\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))")
        }
        var actions: CFArray?
        if AXUIElementCopyActionNames(node, &actions) == .success, let names = actions as? [String], !names.isEmpty {
            parts.append("actions=" + names.map { $0.replacingOccurrences(of: "AX", with: "") }.joined(separator: ","))
        }
        return parts.joined(separator: " ")
    }
}

/// Small Accessibility readers shared by the debug dump and app drivers.
enum AXRead {
    static func string(_ element: AXUIElement, _ attribute: String) -> String {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return "" }
        return value as? String ?? ""
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    static func children(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let values = value as? [AnyObject] else { return [] }
        return values.compactMap { item in
            let reference = item as CFTypeRef
            guard CFGetTypeID(reference) == AXUIElementGetTypeID() else { return nil }
            return unsafeDowncast(reference, to: AXUIElement.self)
        }
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        var positionRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let positionRef, let sizeRef,
              CFGetTypeID(positionRef) == AXValueGetTypeID(), CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(positionRef, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeDowncast(sizeRef, to: AXValue.self), .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
}
