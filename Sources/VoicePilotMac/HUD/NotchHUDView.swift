import SwiftUI

struct NotchHUDView: View {
    @ObservedObject var presentation: NotchHUDPresentation

    private var model: HUDViewModel { presentation.model }
    private var layout: NotchHUDLayout { presentation.layout }
    private var accent: Color {
        model.isWakeWordListening
            ? Color(red: 0.28, green: 0.98, blue: 0.55)
            : HUDVisualStyle.accent(for: model.state)
    }
    private var expanded: Bool { presentation.isExpanded }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear

            ZStack(alignment: .top) {
                NotchBodyShape(bottomRadius: expanded ? 22 : 10)
                    .fill(Color.black.opacity(0.99))
                    .overlay {
                        NotchBodyShape(bottomRadius: expanded ? 22 : 10)
                            .stroke(
                                LinearGradient(
                                    colors: [.clear, Color.white.opacity(expanded ? 0.14 : 0.06)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.8
                            )
                    }
                    .shadow(color: Color.black.opacity(expanded ? 0.46 : 0.16), radius: expanded ? 22 : 6, y: expanded ? 12 : 3)
                    .shadow(color: accent.opacity(expanded ? 0.13 : 0.04), radius: expanded ? 16 : 7, y: 4)

                compactRail

                if expanded {
                    ExpandedNotchContent(
                        model: model,
                        accent: accent,
                        actions: presentation.actions
                    )
                    .padding(.top, layout.notchHeight + 12)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .move(edge: .top)),
                            removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .top))
                        )
                    )
                }
            }
            .frame(width: presentation.containerWidth, height: presentation.containerHeight)
            .contentShape(NotchBodyShape(bottomRadius: expanded ? 22 : 10))
            .position(
                x: layout.windowFrame.width / 2,
                y: presentation.containerHeight / 2
            )
            .scaleEffect(
                x: presentation.isPresented ? 1 : 0.76,
                y: presentation.isPresented ? 1 : 0.84,
                anchor: .top
            )
            .opacity(presentation.isPresented ? 1 : 0)

            if NotchHUDTuning.showNotchFrames {
                NotchDebugFrames(layout: layout)
            }
        }
        .frame(width: layout.windowFrame.width, height: layout.windowFrame.height)
        .background(Color.clear)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: expanded)
        .animation(.easeInOut(duration: 0.18), value: model.state)
        .animation(.easeInOut(duration: 0.22), value: presentation.isPresented)
    }

    private var compactRail: some View {
        HStack(spacing: 0) {
            NotchCompanionGlyph(
                state: model.state,
                accent: accent,
                isWakeWordListening: model.isWakeWordListening
            )
                .frame(width: NotchHUDTuning.leftSideWidth, height: layout.notchHeight)

            Color.clear
                .frame(width: layout.notchWidth, height: layout.notchHeight)

            NotchActivityDots(
                state: model.state,
                accent: accent,
                isWakeWordListening: model.isWakeWordListening
            )
                .frame(width: NotchHUDTuning.rightSideWidth, height: layout.notchHeight)
        }
        .frame(
            width: layout.notchWidth + NotchHUDTuning.leftSideWidth + NotchHUDTuning.rightSideWidth,
            height: layout.notchHeight
        )
    }

}

private struct ExpandedNotchContent: View {
    let model: HUDViewModel
    let accent: Color
    let actions: NotchHUDActions

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("VoicePilot")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(statusSubtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.48))
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Circle()
                        .fill(accent)
                        .frame(width: 6, height: 6)
                        .shadow(color: accent.opacity(0.9), radius: 6)
                    Text(statusLabel)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.075), in: Capsule())
            }

            Text(primaryText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(2)
                .minimumScaleFactor(0.82)
                .contentTransition(.interpolate)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)

            HStack(spacing: 8) {
                NotchActionButton(
                    title: model.isListening ? "Stop" : "Listen",
                    systemImage: model.isListening ? "stop.fill" : "mic.fill",
                    accent: accent,
                    isPrimary: true,
                    action: actions.onToggleListening
                )

                NotchActionButton(
                    title: "Settings",
                    systemImage: "slider.horizontal.3",
                    accent: accent,
                    action: actions.onOpenSettings
                )

                Spacer(minLength: 0)

                Button(action: actions.onHideHUD) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.58))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.065), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Hide HUD")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var primaryText: String {
        if !model.transcript.isEmpty { return model.transcript }
        if !model.lastResult.isEmpty { return model.lastResult }
        return model.state.title
    }

    private var statusLabel: String {
        if model.isWakeWordListening { return "OneDesk ready" }
        return switch model.state {
        case .listening, .speaking: "Listening"
        case .processing: "Working"
        case .success: "Done"
        case .warning: "Warning"
        case .error: "Error"
        case .permissionNeeded: "Permission"
        case .stopped: "Stopped"
        case .idle: "Ready"
        }
    }

    private var statusSubtitle: String {
        if !model.parsedCommand.isEmpty { return "Intent: \(model.parsedCommand)" }
        if model.isWakeWordListening { return "Say “OneDesk” to activate" }
        return model.isListening ? "Voice control is active" : "Hover controls"
    }
}

private struct NotchActionButton: View {
    let title: String
    let systemImage: String
    let accent: Color
    var isPrimary = false
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(
                    isPrimary ? accent.opacity(0.24) : Color.white.opacity(0.075),
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .stroke(
                            isPrimary ? accent.opacity(0.32) : Color.white.opacity(0.08),
                            lineWidth: 0.7
                        )
                }
        }
        .buttonStyle(.plain)
    }
}

private struct NotchCompanionGlyph: View {
    let state: HUDState
    let accent: Color
    let isWakeWordListening: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isWakeWordListening)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate * 3.8
            let pulse = isWakeWordListening ? (sin(phase) + 1) / 2 : 0.5
            ZStack {
                if isWakeWordListening && showsTriangle {
                    Circle()
                        .fill(accent.opacity(0.10 + pulse * 0.09))
                        .frame(width: 29, height: 29)
                        .scaleEffect(0.78 + pulse * 0.30)
                        .blur(radius: 1.8)
                }

                ClickyTriangle()
                    .fill(accent)
                    .frame(width: 15, height: 15)
                    .rotationEffect(.degrees(-35 + (isWakeWordListening ? sin(phase * 0.58) * 2.2 : 0)))
                    .shadow(color: accent.opacity(0.62 + pulse * 0.28), radius: 5 + pulse * 5)
                    .opacity(showsTriangle ? 1 : 0)
                    .scaleEffect(showsTriangle ? (isWakeWordListening ? 0.93 + pulse * 0.13 : 1) : 0.7)
                    .offset(y: isWakeWordListening ? -pulse * 1.4 : 0)

                NotchWaveform(accent: accent)
                    .opacity(showsWaveform ? 1 : 0)
                    .scaleEffect(showsWaveform ? 1 : 0.72)

                NotchSpinner(accent: accent)
                    .opacity(state == .processing ? 1 : 0)
                    .scaleEffect(state == .processing ? 1 : 0.72)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: state)
    }

    private var showsTriangle: Bool {
        state != .listening && state != .speaking && state != .processing
    }

    private var showsWaveform: Bool {
        state == .listening || state == .speaking
    }
}

private struct NotchActivityDots: View {
    let state: HUDState
    let accent: Color
    let isWakeWordListening: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { timeline in
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = timeline.date.timeIntervalSinceReferenceDate * 5.2 + Double(index) * 0.72
                    Circle()
                        .fill(accent.opacity(index == 2 ? 0.5 : 0.9))
                        .frame(width: 4.2, height: 4.2)
                        .scaleEffect(isActive ? 0.82 + (sin(phase) + 1) * 0.16 : 1)
                        .offset(y: isActive ? -max(0, sin(phase)) * 2.2 : 0)
                }
            }
        }
    }

    private var isActive: Bool {
        isWakeWordListening || state == .listening || state == .speaking || state == .processing
    }
}

private struct NotchWaveform: View {
    let accent: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 36.0)) { timeline in
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule()
                        .fill(accent)
                        .frame(width: 2.4, height: barHeight(index, at: timeline.date))
                        .shadow(color: accent.opacity(0.72), radius: 4)
                }
            }
            .frame(width: 22, height: 20)
        }
    }

    private func barHeight(_ index: Int, at date: Date) -> CGFloat {
        let profile: [CGFloat] = [0.48, 0.76, 1, 0.72, 0.46]
        let phase = date.timeIntervalSinceReferenceDate * 5.4 + Double(index) * 0.68
        return 4 + CGFloat((sin(phase) + 1) / 2) * 11 * profile[index]
    }
}

private struct NotchSpinner: View {
    let accent: Color
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0.14, to: 0.84)
            .stroke(
                AngularGradient(colors: [.clear, accent], center: .center),
                style: StrokeStyle(lineWidth: 2.3, lineCap: .round)
            )
            .frame(width: 15, height: 15)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .shadow(color: accent.opacity(0.72), radius: 5)
            .onAppear {
                withAnimation(.linear(duration: 0.78).repeatForever(autoreverses: false)) {
                    spinning = true
                }
            }
    }
}

struct ClickyTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        let size = min(rect.width, rect.height)
        let height = size * sqrt(3) / 2
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.midY - height / 1.5))
        path.addLine(to: CGPoint(x: rect.midX - size / 2, y: rect.midY + height / 3))
        path.addLine(to: CGPoint(x: rect.midX + size / 2, y: rect.midY + height / 3))
        path.closeSubpath()
        return path
    }
}

private struct NotchBodyShape: Shape {
    let bottomRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let radius = min(bottomRadius, min(rect.width, rect.height) / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - radius, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - radius),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.closeSubpath()
        return path
    }
}

private struct NotchDebugFrames: View {
    let layout: NotchHUDLayout

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .stroke(Color.red.opacity(0.85), lineWidth: 1)
                .frame(width: layout.notchFrame.width, height: layout.notchFrame.height)
                .position(x: layout.notchFrame.midX, y: layout.notchFrame.midY)
            if NotchHUDTuning.showScreenMetrics {
                Text("notch \(Int(layout.notchWidth))x\(Int(layout.notchHeight)) \(layout.measurementSummary)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
                    .position(x: layout.screenFrame.width / 2, y: layout.notchHeight + 16)
            }
        }
    }
}
