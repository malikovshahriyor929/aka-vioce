import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

@MainActor
struct ClickController {
    private struct Candidate {
        let element: AXUIElement
        let role: String
        let label: String
        let url: String
        let order: Int
    }

    func click(
        target rawTarget: String,
        moveCursor: Bool = true,
        preferredBundleIdentifier: String? = nil
    ) -> CommandResult {
        let target = cleanedTarget(rawTarget)
        if target.isEmpty || ["cursor", "current", "this", "buni", "shuni"].contains(target) {
            return clickAtCursor()
        }

        guard AXIsProcessTrusted() else {
            return .failed("Accessibility permission required to click visible links and controls.")
        }
        guard let application = targetApplication(preferredBundleIdentifier: preferredBundleIdentifier) else {
            return .failed("No active application was found for the click command.")
        }

        let appElement = AXUIElementCreateApplication(application.processIdentifier)
        let root = copyElement(appElement, attribute: kAXFocusedWindowAttribute as CFString) ?? appElement
        let candidates = collectCandidates(from: root)
        guard !candidates.isEmpty else {
            return .failed("No clickable links or controls were found in \(application.localizedName ?? "the active app").")
        }

        let selected: Candidate?
        if let ordinal = ordinalIndex(in: target) {
            let links = candidates.filter(isLikelyContentLink)
            selected = links.indices.contains(ordinal) ? links[ordinal] : nil
        } else {
            selected = bestMatch(for: target, in: candidates)
        }

        guard let selected else {
            return .failed("Could not find a visible link or control matching \(rawTarget).")
        }

        if moveCursor {
            moveCursorToCenter(of: selected.element)
        }

        let result = AXUIElementPerformAction(selected.element, kAXPressAction as CFString)
        guard result == .success else {
            return .failed("Found \(selected.label), but macOS could not press it (AX error \(result.rawValue)).")
        }

        return .ok("Clicked \(selected.label).")
    }

    func hasExactTarget(_ rawTarget: String, preferredBundleIdentifier: String? = nil) -> Bool {
        guard AXIsProcessTrusted(),
              let application = targetApplication(preferredBundleIdentifier: preferredBundleIdentifier) else {
            return false
        }
        let appElement = AXUIElementCreateApplication(application.processIdentifier)
        let root = copyElement(appElement, attribute: kAXFocusedWindowAttribute as CFString) ?? appElement
        let target = cleanedTarget(rawTarget)
        return collectCandidates(from: root).contains {
            cleanedTarget($0.label) == target
        }
    }

    private func clickAtCursor() -> CommandResult {
        guard AXIsProcessTrusted() else {
            return .failed("Accessibility permission required to click at the cursor.")
        }
        guard let location = CGEvent(source: nil)?.location,
              let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: location, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: location, mouseButton: .left) else {
            return .failed("Could not create the mouse click event.")
        }
        down.post(tap: .cghidEventTap)
        usleep(35_000)
        up.post(tap: .cghidEventTap)
        return .ok("Clicked at the cursor.")
    }

    private func moveCursorToCenter(of element: AXUIElement) {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue,
              CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return }

        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(positionValue, to: AXValue.self), .cgPoint, &position),
              AXValueGetValue(unsafeDowncast(sizeValue, to: AXValue.self), .cgSize, &size) else { return }

        let center = CGPoint(x: position.x + size.width / 2, y: position.y + size.height / 2)
        CGEvent(
            mouseEventSource: nil,
            mouseType: .mouseMoved,
            mouseCursorPosition: center,
            mouseButton: .left
        )?.post(tap: .cghidEventTap)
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

        let preferredBundleIDs = ["com.apple.Safari", "com.google.Chrome"]
        for bundleID in preferredBundleIDs {
            if let app = workspace.runningApplications.first(where: { $0.bundleIdentifier == bundleID && !$0.isTerminated }) {
                return app
            }
        }
        return workspace.frontmostApplication
    }

    private func collectCandidates(from root: AXUIElement) -> [Candidate] {
        var candidates: [Candidate] = []
        var visited = Set<Int>()
        var inspected = 0

        func visit(_ element: AXUIElement, depth: Int) {
            guard depth <= 45, inspected < 3_000 else { return }
            inspected += 1
            let identity = Int(CFHash(element))
            guard visited.insert(identity).inserted else { return }

            let role = copyString(element, attribute: kAXRoleAttribute as CFString)
            let actions = copyActions(element)
            let pressable = actions.contains(kAXPressAction as String)
            if pressable || role == "AXLink" || role == kAXButtonRole as String {
                let labelParts = [
                    copyString(element, attribute: kAXTitleAttribute as CFString),
                    copyString(element, attribute: kAXDescriptionAttribute as CFString),
                    copyString(element, attribute: kAXHelpAttribute as CFString)
                ].filter { !$0.isEmpty }
                let value = copyString(element, attribute: kAXValueAttribute as CFString)
                let url = copyString(element, attribute: "AXURL" as CFString)
                let label = labelParts.first ?? (url.isEmpty ? value : url)
                if !label.isEmpty {
                    candidates.append(Candidate(element: element, role: role, label: label, url: url.isEmpty ? value : url, order: candidates.count))
                }
            }

            for child in copyElements(element, attribute: kAXChildrenAttribute as CFString) {
                visit(child, depth: depth + 1)
            }
        }

        visit(root, depth: 0)
        return candidates
    }

    private func bestMatch(for target: String, in candidates: [Candidate]) -> Candidate? {
        let normalizedTarget = cleanedTarget(target)
        guard !normalizedTarget.isEmpty else { return nil }

        let ranked = candidates.map { candidate -> (Candidate, Double) in
            let label = cleanedTarget(candidate.label)
            let url = StringNormalizer.normalize(candidate.url)
            var score = 0.0
            if label == normalizedTarget { score = 120 }
            else if label.hasPrefix(normalizedTarget) { score = 105 }
            else if label.contains(normalizedTarget) { score = 95 }
            else if normalizedTarget.contains(label), label.count >= 3 { score = 80 }
            else { score = StringNormalizer.similarity(normalizedTarget, label) * 70 }

            if url.contains(normalizedTarget.replacingOccurrences(of: " ", with: "")) { score += 12 }
            if candidate.role == "AXLink" { score += 8 }
            score -= Double(candidate.order) * 0.001
            return (candidate, score)
        }
        .filter { $0.1 >= 48 }
        .sorted { $0.1 > $1.1 }

        return ranked.first?.0
    }

    private func isLikelyContentLink(_ candidate: Candidate) -> Bool {
        guard candidate.role == "AXLink" else { return false }
        let label = StringNormalizer.normalize(candidate.label)
        let ignoredLabels = [
            "skip to main content", "accessibility help", "sign in", "images", "videos",
            "short videos", "news", "forums", "tools", "settings", "share", "next", "previous"
        ]
        if ignoredLabels.contains(label) { return false }
        if label.hasPrefix("page ") || label.count < 2 { return false }

        if let url = URL(string: candidate.url), let host = url.host?.lowercased() {
            let path = url.path.lowercased()
            if host.contains("google.com"), ["/search", "/webhp", "/preferences"].contains(path) {
                return false
            }
            if host == "accounts.google.com" || host == "support.google.com" { return false }
        }
        return true
    }

    private func ordinalIndex(in target: String) -> Int? {
        let words = Set(StringNormalizer.normalize(target).split(separator: " ").map(String.init))
        let ordinals: [(Set<String>, Int)] = [
            (["first", "1", "birinchi"], 0),
            (["second", "2", "ikkinchi"], 1),
            (["third", "3", "uchinchi"], 2),
            (["fourth", "4", "tortinchi", "to'rtinchi"], 3),
            (["fifth", "5", "beshinchi"], 4)
        ]
        return ordinals.first(where: { !$0.0.isDisjoint(with: words) })?.1
    }

    private func cleanedTarget(_ raw: String) -> String {
        var value = StringNormalizer.normalize(raw)
        let fillerWords = ["the", "link", "button", "result", "site", "sayt", "natija", "havola"]
        let words = value.split(separator: " ").map(String.init).filter { !fillerWords.contains($0) }
        value = words.joined(separator: " ")
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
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

    private func copyActions(_ element: AXUIElement) -> [String] {
        var actions: CFArray?
        guard AXUIElementCopyActionNames(element, &actions) == .success else { return [] }
        return actions as? [String] ?? []
    }
}
