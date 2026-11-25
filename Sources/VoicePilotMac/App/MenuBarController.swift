import SwiftUI
import AppKit

struct MenuBarController: View {
    @EnvironmentObject private var model: VoicePilotAppModel
    @State private var manualCommand = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("VoicePilot Mac")
                        .font(.system(size: 17, weight: .semibold))
                    Text(model.listeningLifecycle.label)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Circle()
                    .fill(model.listeningLifecycle.isStartingOrListening ? Color.green : Color.gray.opacity(0.65))
                    .frame(width: 11, height: 11)
            }

            if model.settings.companionEnabled {
                HStack(spacing: 8) {
                    Image(systemName: "keyboard")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hold ⌃ Control + ⌥ Option and talk")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Ask about anything on screen. Let go to send.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            PermissionCompactView()

            HStack(spacing: 8) {
                MouseDownButton(
                    title: "Start Listening",
                    systemImageName: "mic.fill",
                    isEnabled: model.canStartListening,
                    isProminent: true
                ) {
                    model.startListening()
                }
                .frame(width: 148, height: 34)

                Button {
                    model.stopListening()
                } label: {
                    Label(model.listeningLifecycle.isStartingOrListening && !model.isListening ? "Cancel Start" : "Stop Listening", systemImage: "stop.fill")
                }
                .disabled(!model.canStopListening)
            }

            HStack(spacing: 8) {
                Button {
                    model.refreshPermissions()
                } label: {
                    Label("Check Permissions", systemImage: "checkmark.shield")
                }

                Button {
                    model.openPrivacySettings(.accessibility)
                } label: {
                    Label("Accessibility Settings", systemImage: "cursorarrow.click")
                }

                Button {
                    model.openPrivacySettings(.screenRecording)
                } label: {
                    Label("Screen Settings", systemImage: "rectangle.on.rectangle")
                }
            }

            HStack(spacing: 8) {
                Button {
                    model.toggleHUD()
                } label: {
                    Label(model.settings.hudEnabled ? "Hide HUD" : "Show HUD", systemImage: "macwindow")
                }

                Button {
                    model.toggleCursorAssistant()
                } label: {
                    Label(
                        model.settings.cursorAssistantEnabled ? "Hide Cursor" : "Show Cursor",
                        systemImage: "cursorarrow.motionlines"
                    )
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                Text(model.settings.companionEnabled ? "Ask or command" : "Manual command")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                HStack {
                    TextField(model.settings.companionEnabled ? "where is the share button?" : "open Safari", text: $manualCommand)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(runManualCommand)
                    Button {
                        runManualCommand()
                    } label: {
                        Image(systemName: "arrow.forward.circle.fill")
                    }
                    .disabled(manualCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text(model.transcript.isEmpty ? "No transcript yet" : model.transcript)
                    .font(.system(size: 12))
                    .lineLimit(2)
                Text(model.lastResult.isEmpty ? "Ready" : model.lastResult)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack {
                Button("Open Settings") {
                    model.openSettingsWindow()
                }
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(16)
        .onAppear {
            model.refreshPermissionsSilently()
            model.ensureHUDVisible()
        }
    }

    private func runManualCommand() {
        let command = manualCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return }
        model.handleManualCommand(command)
        manualCommand = ""
    }
}

struct PermissionCompactView: View {
    @EnvironmentObject private var model: VoicePilotAppModel

    var body: some View {
        VStack(spacing: 6) {
            compactRow("Mic", model.permissions.snapshot.microphone)
            compactRow("Speech", model.permissions.snapshot.speech)
            compactRow("Accessibility", model.permissions.snapshot.accessibility)
            compactRow("Screen", model.permissions.snapshot.screenRecording)
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func compactRow(_ title: String, _ status: PermissionStatus) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(status.rawValue)
                .foregroundStyle(status == .granted ? Color.green : Color.orange)
        }
        .font(.system(size: 12))
    }
}
