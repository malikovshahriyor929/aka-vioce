import AppKit
import SwiftUI

@MainActor
final class ListeningControlWindow {
    private var panel: NSPanel?

    func show(model: VoicePilotAppModel) {
        if panel == nil {
            let frame = Self.defaultFrame()
            let created = PersistentListeningPanel(
                contentRect: frame,
                styleMask: [.titled, .fullSizeContentView, .closable],
                backing: .buffered,
                defer: false
            )
            created.title = "VoicePilot Mac"
            created.titleVisibility = .hidden
            created.titlebarAppearsTransparent = true
            created.isFloatingPanel = true
            created.level = .statusBar
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            created.hidesOnDeactivate = false
            created.isReleasedWhenClosed = false
            created.becomesKeyOnlyIfNeeded = false
            created.isMovableByWindowBackground = true
            panel = created
        }

        panel?.setFrame(Self.defaultFrame(), display: true)
        panel?.contentView = NSHostingView(rootView: ListeningControlView(model: model))
        panel?.makeKeyAndOrderFront(nil)
        panel?.orderFrontRegardless()
        DispatchQueue.main.async { [weak panel] in
            panel?.orderFrontRegardless()
        }
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private static func defaultFrame() -> CGRect {
        let screenFrame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let width: CGFloat = 390
        let height: CGFloat = 206
        return CGRect(
            x: screenFrame.maxX - width - 22,
            y: screenFrame.maxY - height - 22,
            width: width,
            height: height
        )
    }
}

private final class PersistentListeningPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct ListeningControlView: View {
    @ObservedObject var model: VoicePilotAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                HUDWavelet(accent: statusColor, active: model.listeningLifecycle.isStartingOrListening)

                VStack(alignment: .leading, spacing: 4) {
                    Text("VoicePilot Mac")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(model.listeningLifecycle.label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                PremiumStatusPill(title: statusTitle, accent: statusColor)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(model.lastResult.isEmpty ? "Ready" : model.lastResult)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)

                Text(model.transcript.isEmpty ? "No transcript yet" : model.transcript)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }

            HStack(spacing: 9) {
                PremiumActionButton(
                    title: model.listeningLifecycle.isStartingOrListening && !model.isListening ? "Cancel" : "Stop",
                    systemImage: "stop.fill",
                    accent: statusColor,
                    isPrimary: model.canStopListening
                ) {
                    model.stopListening()
                }
                .disabled(!model.canStopListening)

                PremiumActionButton(title: "Settings", systemImage: "slider.horizontal.3", accent: statusColor) {
                    model.openSettingsWindow()
                }

                PremiumActionButton(title: "Debug", systemImage: "doc.on.doc", accent: statusColor) {
                    model.copyStartListeningDebugReport()
                }
            }
        }
        .padding(18)
        .frame(width: 390, height: 206)
        .background(HUDGlassBackground(cornerRadius: HUDVisualStyle.controlCornerRadius, accent: statusColor, intensity: 0.88))
    }

    private var statusColor: Color {
        switch model.listeningLifecycle {
        case .listening, .hearingPartialTranscript:
            return .green
        case .failed:
            return .red
        case .checkingPermissions, .requestingMicrophone, .requestingSpeech, .startingAudioEngine, .startingRecognitionTask, .processingCommand:
            return .orange
        case .idle, .stoppingByUser, .stopped:
            return .gray
        }
    }

    private var statusTitle: String {
        switch model.listeningLifecycle {
        case .listening, .hearingPartialTranscript:
            "Live"
        case .failed:
            "Error"
        case .checkingPermissions, .requestingMicrophone, .requestingSpeech, .startingAudioEngine, .startingRecognitionTask:
            "Starting"
        case .processingCommand:
            "Working"
        case .stoppingByUser, .stopped:
            "Stopped"
        case .idle:
            "Ready"
        }
    }
}

private struct HUDWavelet: View {
    let accent: Color
    let active: Bool
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .fill(accent.opacity(active ? 0.18 : 0.10))
                .frame(width: 44, height: 44)
                .scaleEffect(active && pulse ? 1.08 : 1)
            HStack(spacing: 3) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule()
                        .fill(accent)
                        .frame(width: 4, height: barHeight(index))
                }
            }
        }
        .frame(width: 48, height: 48)
        .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 1))
        .onAppear { pulse = true }
        .animation(.easeInOut(duration: 0.82).repeatForever(autoreverses: true), value: pulse)
    }

    private func barHeight(_ index: Int) -> CGFloat {
        guard active else { return [10, 14, 16, 12][index] }
        return pulse ? [14, 25, 18, 28][index] : [10, 15, 12, 17][index]
    }
}
