import SwiftUI

enum HUDVisualStyle {
    static let compactHeight: CGFloat = 58
    static let expandedHeight: CGFloat = 72
    static let segmentCornerRadius: CGFloat = 24
    static let controlCornerRadius: CGFloat = 24

    static func accent(for state: HUDState) -> Color {
        switch state {
        case .idle:
            Color(red: 0.72, green: 0.82, blue: 0.92)
        case .listening:
            Color(red: 0.18, green: 0.92, blue: 0.96)
        case .speaking:
            Color(red: 0.35, green: 0.96, blue: 0.78)
        case .processing:
            Color(red: 1.0, green: 0.68, blue: 0.28)
        case .success:
            Color(red: 0.35, green: 0.96, blue: 0.56)
        case .warning, .permissionNeeded:
            Color(red: 1.0, green: 0.76, blue: 0.28)
        case .error:
            Color(red: 1.0, green: 0.28, blue: 0.34)
        case .stopped:
            Color(red: 0.58, green: 0.62, blue: 0.68)
        }
    }

    static func isExpanded(_ model: HUDViewModel) -> Bool {
        !model.transcript.isEmpty || !model.parsedCommand.isEmpty || model.state == .error || model.state == .permissionNeeded || model.state == .warning
    }
}

struct HUDGlassBackground: View {
    let cornerRadius: CGFloat
    let accent: Color
    var intensity: Double = 1

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(.ultraThinMaterial)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.black.opacity(0.68),
                                Color.black.opacity(0.46)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(accent.opacity(0.22 * intensity), lineWidth: 1)
                    .blur(radius: 0.4)
            )
            .shadow(color: Color.black.opacity(0.34), radius: 26, x: 0, y: 16)
            .shadow(color: accent.opacity(0.18 * intensity), radius: 18, x: 0, y: 0)
    }
}

struct PremiumStatusPill: View {
    let title: String
    let accent: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(accent)
                .frame(width: 7, height: 7)
                .shadow(color: accent.opacity(0.8), radius: 6)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.86))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.08), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1))
    }
}

struct PremiumActionButton: View {
    let title: String
    let systemImage: String
    let accent: Color
    var isPrimary = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(isPrimary ? accent.opacity(0.22) : Color.white.opacity(0.09), in: Capsule())
                .overlay(Capsule().stroke((isPrimary ? accent : Color.white).opacity(0.18), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.92))
    }
}
