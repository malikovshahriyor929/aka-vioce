import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

@MainActor
struct ApplicationControlController {
    private let keyboard = KeyboardController()

    func controlBrowserTabs(_ command: BrowserTabCommand, preferredBrowser: PreferredBrowser) async -> CommandResult {
        guard AXIsProcessTrusted() else {
            return .failed("Accessibility permission is required to control browser tabs.")
        }
        guard let browser = targetBrowser(preferredBrowser: preferredBrowser) else {
            return .failed("Open Safari or Google Chrome first.")
        }

        browser.activate(options: [.activateAllWindows])
        try? await Task.sleep(for: .milliseconds(220))

        switch command {
        case .closeAll:
            keyboard.keyCombo(keyCode: 13, flags: [.maskCommand, .maskShift])
            return .ok("Closed all tabs in the current \(browser.localizedName ?? "browser") window. Say reopen closed tab to restore them.")
        case .closeCurrent:
            keyboard.keyCombo(keyCode: 13, flags: .maskCommand)
            return .ok("Closed the current browser tab.")
        case .closeOthers:
            keyboard.keyCombo(keyCode: 13, flags: [.maskCommand, .maskAlternate])
            return .ok("Closed the other browser tabs.")
        case .reopenClosed:
            keyboard.keyCombo(keyCode: 17, flags: [.maskCommand, .maskShift])
            return .ok("Reopened the last closed browser tab.")
        case .next:
            keyboard.keyCombo(keyCode: 48, flags: .maskControl)
            return .ok("Selected the next browser tab.")
        case .previous:
            keyboard.keyCombo(keyCode: 48, flags: [.maskControl, .maskShift])
            return .ok("Selected the previous browser tab.")
        }
    }

    func controlWindow(_ command: WindowCommand) -> CommandResult {
        guard AXIsProcessTrusted() else {
            return .failed("Accessibility permission is required to control application windows.")
        }
        guard let application = NSWorkspace.shared.frontmostApplication,
              application.bundleIdentifier != "com.voicepilot.mac",
              application.bundleIdentifier != "com.apple.systempreferences" else {
            return .failed("No controllable application is active.")
        }

        switch command {
        case .close:
            keyboard.keyCombo(keyCode: 13, flags: .maskCommand)
        case .minimize:
            keyboard.keyCombo(keyCode: 46, flags: .maskCommand)
        case .toggleFullScreen:
            keyboard.keyCombo(keyCode: 3, flags: [.maskCommand, .maskControl])
        case .hide:
            keyboard.keyCombo(keyCode: 4, flags: .maskCommand)
        }
        return .ok("Applied \(command.rawValue) to \(application.localizedName ?? "the current app").")
    }

    private func targetBrowser(preferredBrowser: PreferredBrowser) -> NSRunningApplication? {
        let workspace = NSWorkspace.shared
        let browserIDs = ["com.google.Chrome", "com.apple.Safari"]
        if let frontmost = workspace.frontmostApplication,
           let bundleID = frontmost.bundleIdentifier,
           browserIDs.contains(bundleID) {
            return frontmost
        }
        return workspace.runningApplications.first {
            $0.bundleIdentifier == preferredBrowser.bundleIdentifier && !$0.isTerminated
        } ?? workspace.runningApplications.first {
            guard let bundleID = $0.bundleIdentifier else { return false }
            return browserIDs.contains(bundleID) && !$0.isTerminated
        }
    }

}
