import SwiftUI

/// Something VoicePilot draws on screen while it talks: a hand-drawn ring
/// around a control, with an optional short note ("1", "Bold").
struct ScreenDrawing: Identifiable, Equatable {
    let id = UUID()
    /// Global AppKit rect (origin bottom-left of the primary display).
    let frame: CGRect
    let label: String
}

/// Rings, notes and arrows between steps, drawn on as if by a pen.
struct ScreenDrawingLayer: View {
    let drawings: [ScreenDrawing]
    let screenFrame: CGRect

    @State private var progress: CGFloat

    /// `drawn` skips the pen animation (for previews and snapshots).
    init(drawings: [ScreenDrawing], screenFrame: CGRect, drawn: Bool = false) {
        self.drawings = drawings
        self.screenFrame = screenFrame
        _progress = State(initialValue: drawn ? 1 : 0)
    }

    private let ink = Color(red: 1, green: 0.78, blue: 0.18)

    var body: some View {
        let rings = drawings
            .filter { $0.frame.intersects(screenFrame) }
            .map { (drawing: $0, rect: ringRect(for: $0.frame)) }
        ZStack(alignment: .topLeading) {
            ForEach(Array(rings.enumerated()), id: \.element.drawing.id) { index, ring in
                HandDrawnRing(rect: ring.rect, seed: index)
                    .trim(from: 0, to: stagger(progress, index: index, count: rings.count))
                    .stroke(ink, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                    .shadow(color: .black.opacity(0.45), radius: 1.5, x: 0, y: 1)
                    .shadow(color: ink.opacity(0.6), radius: 8)
                if !ring.drawing.label.isEmpty {
                    Text(ring.drawing.label)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(ink))
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                        .fixedSize()
                        .position(x: ring.rect.minX + 6, y: max(12, ring.rect.minY - 4))
                        .opacity(stagger(progress, index: index, count: rings.count) > 0.6 ? 1 : 0)
                }
            }
            // Arrows lead from each step to the next.
            ForEach(Array(zip(rings, rings.dropFirst()).enumerated()), id: \.offset) { index, pair in
                StepArrow(from: pair.0.rect, to: pair.1.rect)
                    .trim(from: 0, to: stagger(progress, index: index + 1, count: rings.count))
                    .stroke(ink.opacity(0.9), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [7, 5]))
                    .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1)
            }
        }
        .frame(width: screenFrame.width, height: screenFrame.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .onAppear { if progress < 1 { drawOn() } }
        .onChange(of: drawings) { _, _ in drawOn() }
    }

    private func drawOn() {
        progress = 0
        guard !drawings.isEmpty else { return }
        withAnimation(.easeOut(duration: 0.55 + 0.25 * Double(min(drawings.count, 4)))) {
            progress = 1
        }
    }

    /// Rings appear one after another rather than all at once.
    private func stagger(_ value: CGFloat, index: Int, count: Int) -> CGFloat {
        guard count > 1 else { return value }
        let slice = 1 / CGFloat(count)
        return min(1, max(0, (value - CGFloat(index) * slice * 0.7) / (slice * 1.3)))
    }

    /// The control's rect in this view (top-left origin), with breathing room.
    private func ringRect(for frame: CGRect) -> CGRect {
        let local = CGRect(
            x: frame.minX - screenFrame.minX,
            y: screenFrame.maxY - frame.maxY,
            width: frame.width,
            height: frame.height
        )
        let padX = max(8, min(18, local.width * 0.08))
        let padY = max(7, min(14, local.height * 0.25))
        return local.insetBy(dx: -padX, dy: -padY)
    }
}

/// An ellipse-like loop that overshoots where it started, like a quick
/// circle drawn with a marker.
struct HandDrawnRing: Shape {
    let rect: CGRect
    let seed: Int

    func path(in _: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radiusX = rect.width / 2
        let radiusY = rect.height / 2
        let start = -2.2 + Double(seed) * 0.7
        let sweep = 2 * Double.pi * 1.12
        let steps = 90
        for step in 0...steps {
            let t = Double(step) / Double(steps)
            let angle = start + sweep * t
            // A little wobble and a drift outwards, so the end does not
            // land exactly on the start.
            let wobble = 1 + 0.025 * sin(angle * 3 + Double(seed)) + 0.05 * t
            let point = CGPoint(
                x: center.x + CGFloat(cos(angle) * wobble) * radiusX,
                y: center.y + CGFloat(sin(angle) * wobble) * radiusY
            )
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

/// A curved arrow from one ring to the next.
struct StepArrow: Shape {
    let from: CGRect
    let to: CGRect

    func path(in _: CGRect) -> Path {
        let start = edgePoint(of: from, toward: CGPoint(x: to.midX, y: to.midY))
        let end = edgePoint(of: to, toward: CGPoint(x: from.midX, y: from.midY))
        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = max(1, hypot(dx, dy))
        // Bow the line sideways for a hand-drawn curve.
        let control = CGPoint(x: mid.x - dy / length * min(60, length * 0.25), y: mid.y + dx / length * min(60, length * 0.25))
        var path = Path()
        path.move(to: start)
        path.addQuadCurve(to: end, control: control)
        // Arrowhead along the last segment.
        let angle = atan2(end.y - control.y, end.x - control.x)
        for side in [-1.0, 1.0] {
            let head = angle + .pi + side * 0.45
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x + 13 * cos(head), y: end.y + 13 * sin(head)))
        }
        return path
    }

    private func edgePoint(of rect: CGRect, toward point: CGPoint) -> CGPoint {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let dx = point.x - center.x
        let dy = point.y - center.y
        guard abs(dx) + abs(dy) > 0.1 else { return center }
        let scale = 1 / max(abs(dx) / (rect.width / 2), abs(dy) / (rect.height / 2))
        return CGPoint(x: center.x + dx * scale, y: center.y + dy * scale)
    }
}
