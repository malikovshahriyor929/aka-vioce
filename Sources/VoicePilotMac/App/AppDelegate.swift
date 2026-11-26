import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let onboardingShownKey = "onboarding.permissions.shown.v3"

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        guard !UserDefaults.standard.bool(forKey: onboardingShownKey) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [onboardingShownKey] in
            NSApp.activate(ignoringOtherApps: true)
            let appMenu = NSApp.mainMenu?.items.first?.submenu
            if let settingsItem = appMenu?.items.first(where: {
                $0.keyEquivalent == "," || $0.title.hasPrefix("Settings")
            }), let action = settingsItem.action {
                NSApp.sendAction(action, to: settingsItem.target, from: settingsItem)
            } else {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
            UserDefaults.standard.set(true, forKey: onboardingShownKey)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        NotificationCenter.default.post(name: .voicePilotAppDidBecomeActive, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Called directly rather than through a notification hop: an async
        // observer does not reliably run before the app exits, which would
        // leave the voice service running with no app attached.
        MainActor.assumeIsolated {
            LocalVoiceServiceLauncher.shared.stop()
            AudioDucker.restore()
        }
    }
}

extension Notification.Name {
    static let voicePilotAppDidBecomeActive = Notification.Name("voicePilotAppDidBecomeActive")
    static let voicePilotAppWillTerminate = Notification.Name("voicePilotAppWillTerminate")
}
