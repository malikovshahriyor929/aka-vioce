import SwiftUI

struct NotchHUDView: View {
    let model: HUDViewModel
    let layout: NotchHUDLayout

    private var accent: Color { HUDVisualStyle.accent(for: model.state) }
    private var expanded: Bool { HUDVisualStyle.isExpanded(model) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear

            NotchSideView(side: .left, accent: accent)
                .frame(width: layout.leftPodFrame.width, height: layout.leftPodFrame.height)
                .position(x: layout.leftPodFrame.midX, y: layout.leftPodFrame.midY)

            NotchMarkerView()
                .frame(width: layout.notchFrame.width, height: layout.notchFrame.height)
                .position(x: layout.notchFrame.midX, y: layout.notchFrame.midY)

            NotchSideView(side: .right, accent: accent)
                .frame(width: layout.rightPodFrame.width, height: layout.rightPodFrame.height)
                .position(x: layout.rightPodFrame.midX, y: layout.rightPodFrame.midY)

            if NotchHUDTuning.showNotchFrames {
                NotchDebugFrames(layout: layout)
            }
        }
        .frame(width: layout.windowFrame.width, height: layout.windowFrame.height)
        .background(Color.clear)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: layout)
    }
}

private enum NotchSide {
    case left
    case right
}

private struct NotchSideView: View {
    let side: NotchSide
    let accent: Color

    var body: some View {
        ZStack {
            UnevenCornerShape(radii: cornerRadii)
                .fill(Color.black.opacity(0.96))
                .overlay(
                    UnevenCornerShape(radii: cornerRadii)
                        .stroke(Color.yellow.opacity(borderOpacity), lineWidth: borderWidth)
                )

            if side == .right {
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { index in
                        Circle()
                            .fill(accent.opacity(index == 2 ? 0.48 : 0.9))
                            .frame(width: 4.5, height: 4.5)
                    }
                }
            }
        }
    }

    private var borderWidth: CGFloat {
        side == .left ? NotchHUDTuning.leftSideBorderWidth : NotchHUDTuning.rightSideBorderWidth
    }

    private var borderOpacity: Double {
        side == .left ? NotchHUDTuning.leftSideBorderOpacity : NotchHUDTuning.rightSideBorderOpacity
    }

    private var cornerRadii: CornerRadii {
        if side == .left {
            return CornerRadii(
                topLeft: NotchHUDTuning.leftSideTopLeftRadius,
                topRight: NotchHUDTuning.leftSideTopRightRadius,
                bottomRight: NotchHUDTuning.leftSideBottomRightRadius,
                bottomLeft: NotchHUDTuning.leftSideBottomLeftRadius
            )
        }
        return CornerRadii(
            topLeft: NotchHUDTuning.rightSideTopLeftRadius,
            topRight: NotchHUDTuning.rightSideTopRightRadius,
            bottomRight: NotchHUDTuning.rightSideBottomRightRadius,
            bottomLeft: NotchHUDTuning.rightSideBottomLeftRadius
        )
    }
}

private struct CornerRadii: Equatable {
    let topLeft: CGFloat
    let topRight: CGFloat
    let bottomRight: CGFloat
    let bottomLeft: CGFloat
}

private struct UnevenCornerShape: Shape {
    let radii: CornerRadii

    func path(in rect: CGRect) -> Path {
        let topLeft = min(radii.topLeft, min(rect.width, rect.height) / 2)
        let topRight = min(radii.topRight, min(rect.width, rect.height) / 2)
        let bottomRight = min(radii.bottomRight, min(rect.width, rect.height) / 2)
        let bottomLeft = min(radii.bottomLeft, min(rect.width, rect.height) / 2)

        var path = Path()
        path.move(to: CGPoint(x: rect.minX + topLeft, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - topRight, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + topRight),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottomRight))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - bottomRight, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX + bottomLeft, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - bottomLeft),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + topLeft))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topLeft, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

private struct NotchMarkerView: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Color.yellow.opacity(0.92))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.black.opacity(0.35), lineWidth: 1)
            )
            // .shadow(color: Color.yellow.opacity(0.3), radius: 5, x: 0, y: 0)
    }
}

private struct NotchDebugFrames: View {
    let layout: NotchHUDLayout

    var body: some View {
        ZStack(alignment: .topLeading) {
            debugRect(layout.notchFrame, color: .red)
            debugRect(layout.leftPodFrame, color: .green)
            debugRect(layout.rightPodFrame, color: .green)
            if NotchHUDTuning.showScreenMetrics {
                Text(
                    "notch \(Int(layout.notchWidth))x\(Int(layout.notchHeight)) \(layout.measurementSummary)"
                )
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .padding(4)
                .background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
                .position(x: layout.screenFrame.width / 2, y: layout.podHeight - 10)
            }
        }
    }

    private func debugRect(_ rect: CGRect, color: Color) -> some View {
        Rectangle()
            .stroke(color.opacity(0.85), lineWidth: 1)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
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
                    .animation(
                        .easeInOut(duration: 0.58).repeatForever(autoreverses: true).delay(
                            Double(index) * 0.05), value: phase)
            }
        }
        .frame(width: 36, height: 36)
        .background(
            Circle()
                .fill(Color.white.opacity(0.08))
                .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 1))
                .shadow(
                    color: accent.opacity(isAnimated ? 0.34 : 0.16), radius: isAnimated ? 12 : 7)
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
