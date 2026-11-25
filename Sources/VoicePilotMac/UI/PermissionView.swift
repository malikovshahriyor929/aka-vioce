import SwiftUI

struct PermissionView: View {
    @EnvironmentObject private var model: VoicePilotAppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Permission Setup")
                        .font(.title2.weight(.semibold))
                    Text("Microphone and Speech can be requested in-app. Accessibility and Screen Recording must be turned on manually in macOS Settings.")
                        .foregroundStyle(.secondary)
                }

                permissionAssistant

                HStack {
                    Button {
                        model.refreshPermissions()
                    } label: {
                        Label("Refresh Permissions", systemImage: "arrow.clockwise")
                    }
                    Spacer()
                    Text("Last check: \(lastCheckText)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                Text(model.permissions.lastRequestResult)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                if !model.permissions.lastPermissionError.isEmpty {
                    Text(model.permissions.lastPermissionError)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }

                Text("Do not run reset_permissions.sh unless troubleshooting. Resetting permissions removes macOS approvals and you must enable them again.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(22)
        }
        .onAppear {
            model.refreshPermissions()
        }
    }

    private var lastCheckText: String {
        guard let date = model.permissions.lastCheckDate else { return "Never" }
        return date.formatted(date: .omitted, time: .standard)
    }

    private var permissionAssistant: some View {
        PermissionAssistantView()
            .environmentObject(model)
    }
}

struct PermissionAssistantView: View {
    @EnvironmentObject private var model: VoicePilotAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Set up VoicePilot Mac")
                    .font(.title2.weight(.semibold))
                Text("Allow the permissions VoicePilot needs to listen and control your Mac.")
                    .font(.system(size: 13))
                progressRow
                if model.permissions.snapshot.microphone != .granted
                    || model.permissions.snapshot.speech != .granted {
                    Button {
                        model.requestListeningPermissions()
                    } label: {
                        Label("Enable Listening Permissions", systemImage: "mic.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 8)
                }
            }
            .foregroundStyle(.secondary)

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 14) {
                GridRow {
                    automaticPermissionSection(
                        title: "Microphone",
                        status: model.permissions.snapshot.microphone,
                        why: "Needed to hear voice commands.",
                        requestTitle: "Request Microphone",
                        requestAction: model.requestMicrophonePermission,
                        settingsTitle: "Open Microphone Settings",
                        settingsAction: { model.openPrivacySettings(.microphone) }
                    )
                    automaticPermissionSection(
                        title: "Speech Recognition",
                        status: model.permissions.snapshot.speech,
                        why: "Needed to convert voice into command text.",
                        requestTitle: "Request Speech Recognition",
                        requestAction: model.requestSpeechPermission,
                        settingsTitle: "Open Speech Recognition Settings",
                        settingsAction: { model.openPrivacySettings(.speechRecognition) }
                    )
                }

                GridRow {
                    manualPermissionSection(
                        title: "Accessibility",
                        status: model.permissions.snapshot.accessibility,
                        why: "Needed for keyboard, mouse, scroll, typing, and semantic link/button clicking.",
                        note: "Open System Settings, enable VoicePilot Mac, then return and refresh permissions.",
                        settingsTitle: "Open Accessibility Settings",
                        settingsAction: model.requestAccessibility
                    )
                    manualPermissionSection(
                        title: "Screen Recording",
                        status: model.permissions.snapshot.screenRecording,
                        why: "Needed later for OCR/screen understanding. Not required for Start Listening.",
                        note: "Open System Settings, enable VoicePilot Mac, then return and refresh permissions.",
                        settingsTitle: "Open Screen & System Audio Recording Settings",
                        settingsAction: model.requestScreenRecordingStatusPrompt
                    )
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Expected installed app: \(PermissionManager.stableInstalledAppDisplayPath)")
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                Text("Current running app path: \(Bundle.main.bundlePath)")
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text(model.permissions.isRunningFromStableInstalledPath ? "Stable path detected: YES" : "Stable path detected: NO")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(model.permissions.isRunningFromStableInstalledPath ? .green : .orange)
                if !model.permissions.isRunningFromStableInstalledPath {
                    Text("You are not running an installed copy. Move VoicePilot Mac.app into /Applications and reopen it before granting permissions.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.orange)
                }
                Text("Production builds should live in /Applications and keep the same Developer ID signature across updates so approvals remain stable.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
            }
        }
        .padding(14)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var progressRow: some View {
        HStack(spacing: 8) {
            progressPill("Microphone", model.permissions.snapshot.microphone)
            progressPill("Speech", model.permissions.snapshot.speech)
            progressPill("Accessibility", model.permissions.snapshot.accessibility)
            progressPill("Screen", model.permissions.snapshot.screenRecording)
        }
        .padding(.top, 8)
    }

    private func progressPill(_ title: String, _ status: PermissionStatus) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(status == .granted ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private func automaticPermissionSection(
        title: String,
        status: PermissionStatus,
        why: String,
        requestTitle: String,
        requestAction: @escaping () -> Void,
        settingsTitle: String,
        settingsAction: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(title: title, status: status)
            Text(why)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button(status.needsSettingsChange ? settingsTitle : requestTitle) {
                status.needsSettingsChange ? settingsAction() : requestAction()
            }
            .disabled(status == .granted)
            if !status.needsSettingsChange {
                Button(settingsTitle, action: settingsAction)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private func manualPermissionSection(
        title: String,
        status: PermissionStatus,
        why: String,
        note: String,
        settingsTitle: String,
        settingsAction: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(title: title, status: status)
            Text(why)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if !model.permissions.isRunningFromStableInstalledPath {
                PermissionAppDragCard()
                    .frame(height: 72)
            }
            Text(note)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.orange)
            Button(settingsTitle, action: settingsAction)
            HStack {
                Button("Reveal VoicePilot Mac.app in Finder") { model.revealInstalledAppInFinder() }
                Button("Copy App Path") { model.copyInstalledAppPath() }
                Button("Refresh Permissions") { model.refreshPermissions() }
            }
            .font(.system(size: 12))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private func sectionHeader(title: String, status: PermissionStatus) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            Text(status.rawValue)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(status == .granted ? .green : .orange)
        }
    }
}
