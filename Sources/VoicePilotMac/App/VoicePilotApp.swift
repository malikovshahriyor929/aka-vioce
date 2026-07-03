import SwiftUI

@main
struct VoicePilotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = VoicePilotAppModel()

    var body: some Scene {
        MenuBarExtra("VoicePilot Mac", systemImage: "mic") {
            MenuBarController()
                .environmentObject(model)
                .frame(width: 320)
        }
        .menuBarExtraStyle(.window)

        Settings {
            MainSettingsView()
                .environmentObject(model)
        }
    }
}
