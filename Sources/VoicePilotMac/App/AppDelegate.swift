import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        NotificationCenter.default.post(name: .voicePilotAppDidBecomeActive, object: nil)
    }
}

extension Notification.Name {
    static let voicePilotAppDidBecomeActive = Notification.Name("voicePilotAppDidBecomeActive")
}
