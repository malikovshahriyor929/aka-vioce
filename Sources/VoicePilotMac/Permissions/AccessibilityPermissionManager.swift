import Foundation
import ApplicationServices

@MainActor
struct AccessibilityPermissionManager {
    func status() -> PermissionStatus {
        AXIsProcessTrusted() ? .granted : .needsApproval
    }

    func promptIfNeeded() {
        // kAXTrustedCheckOptionPrompt is imported as mutable global state in Swift 6.
        // The documented key string is stable and avoids concurrency diagnostics.
        let promptKey = "AXTrustedCheckOptionPrompt"
        let options = [promptKey: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}
