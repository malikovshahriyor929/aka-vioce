import SwiftUI

struct NotchHUDView: View {
    let model: HUDViewModel
    let layout: NotchHUDLayout

    private var accent: Color { HUDVisualStyle.accent(for: model.state) }
    private var expanded: Bool { HUDVisualStyle.isExpanded(model) }

    var body: some View {
        HStack(alignment: .center, spacing: layout.segmentSpacing) {
            NotchLeftSegment(model: model, accent: accent, expanded: expanded)
                .frame(width: layout.leftWidth, height: layout.height)

            NotchCenterGapView(width: layout.centerGap, accent: accent)
                .frame(width: layout.centerGap, height: layout.height)

            NotchRightSegment(model: model, accent: accent, expanded: expanded)
                .frame(width: layout.rightWidth, height: layout.height)
        }
        .frame(width: layout.totalWidth, height: layout.height)
        .animation(.spring(response: 0.36, dampingFraction: 0.84), value: model)
    }
}

private struct NotchLeftSegment: View {
    let model: HUDViewModel
    let accent: Color
    let expanded: Bool

    var body: some View {
        HStack(spacing: 10) {
            HUDWaveformView(state: model.state, accent: accent)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(shortTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    HUDStatusDot(accent: accent, active: isActive)
                }

                Text(subtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13)
        .background(HUDGlassBackground(cornerRadius: HUDVisualStyle.segmentCornerRadius, accent: accent, intensity: isActive ? 1.1 : 0.72))
    }

    private var shortTitle: String {
        switch model.state {
        case .idle: "Ready"
        case .permissionNeeded: "Permission"
        case .success: "Complete"
        default: model.state.title
        }
    }

    private var subtitle: String {
        switch model.state {
        case .listening: "Say a command"
        case .processing: "Working locally"
        case .success: "Confirmed"
        case .error: "Review needed"
        case .permissionNeeded, .warning: "Needs setup"
        case .stopped: "Paused"
        case .speaking: "Voice activity"
        case .idle: "VoicePilot Mac"
        }
    }

    private var isActive: Bool {
        model.state == .listening || model.state == .processing || model.state == .speaking
    }
}

private struct NotchCenterGapView: View {
    let width: CGFloat
    let accent: Color

    var body: some View {
        ZStack {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            accent.opacity(0.10),
                            Color.clear,
                            accent.opacity(0.10)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 2)
                .padding(.horizontal, 8)
                .opacity(width > 90 ? 0.8 : 0.45)
        }
    }
}

private struct NotchRightSegment: View {
    let model: HUDViewModel
    let accent: Color
    let expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                PremiumStatusPill(title: statusLabel, accent: accent)
                Spacer(minLength: 0)
            }

            Text(primaryLine)
                .font(.system(size: expanded ? 13 : 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.78)

            if expanded {
                Text(secondaryLine)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.58))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, expanded ? 10 : 8)
        .background(HUDGlassBackground(cornerRadius: HUDVisualStyle.segmentCornerRadius, accent: accent, intensity: expanded ? 1 : 0.76))
    }

    private var statusLabel: String {
        switch model.state {
        case .listening: "Live"
        case .processing: "Processing"
        case .success: "Done"
        case .error: "Error"
        case .permissionNeeded: "Permission"
        case .warning: "Warning"
        case .speaking: "Input"
        case .stopped: "Stopped"
        case .idle: "Ready"
        }
    }

    private var primaryLine: String {
        if !model.transcript.isEmpty {
            return model.transcript
        }
        if !model.lastResult.isEmpty {
            return model.lastResult
        }
        return "Say a command"
    }

    private var secondaryLine: String {
        if !model.parsedCommand.isEmpty {
            return "Intent: \(model.parsedCommand)"
        }
        return model.state == .idle ? "Local rule-based control" : model.state.title
    }
}

private struct HUDWaveformView: View {
    let state: HUDState
    let accent: Color
    @State private var phase = false

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<5, id: \.self) { index in
                Capsule()
                    .fill(accent)
                    .frame(width: 4, height: height(for: index))
                    .shadow(color: accent.opacity(0.46), radius: 5)
                    .animation(.easeInOut(duration: 0.58).repeatForever(autoreverses: true).delay(Double(index) * 0.05), value: phase)
            }
        }
        .frame(width: 36, height: 36)
        .background(
            Circle()
                .fill(Color.white.opacity(0.08))
                .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 1))
                .shadow(color: accent.opacity(isAnimated ? 0.34 : 0.16), radius: isAnimated ? 12 : 7)
        )
        .onAppear { phase = true }
    }

    private var isAnimated: Bool {
        state == .listening || state == .speaking || state == .processing
    }

    private func height(for index: Int) -> CGFloat {
        guard isAnimated else { return [9, 13, 16, 12, 9][index] }
        let high = [13, 22, 17, 24, 14][index]
        let low = [8, 13, 10, 15, 9][index]
        return phase ? CGFloat(high) : CGFloat(low)
    }
}

private struct HUDStatusDot: View {
    let accent: Color
    let active: Bool
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(accent)
            .frame(width: 7, height: 7)
            .shadow(color: accent.opacity(active ? 0.85 : 0.45), radius: active ? 8 : 4)
            .scaleEffect(active && pulse ? 1.18 : 1)
            .onAppear { pulse = true }
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
    }
}
