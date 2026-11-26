import Combine
import SwiftUI

/// Where the buddy should fly to and what to call it there.
struct CursorPointTarget: Equatable {
    let id = UUID()
    /// Global AppKit coordinates (origin bottom-left of the primary display).
    let location: CGPoint
    let label: String
}

@MainActor
final class CursorAssistantPresentation: ObservableObject {
    @Published var cursorPoint: CGPoint
    @Published var model: HUDViewModel
    @Published var isPresented = false
    /// AppKit frame of the screen the overlay currently covers.
    @Published var screenFrame: CGRect
    @Published var audioLevel: CGFloat = 0
    @Published var pointTarget: CursorPointTarget?
    /// Rings and arrows drawn on screen while the companion talks.
    @Published var drawings: [ScreenDrawing] = []

    init(cursorPoint: CGPoint, model: HUDViewModel, screenFrame: CGRect) {
        self.cursorPoint = cursorPoint
        self.model = model
        self.screenFrame = screenFrame
    }
}

/// Quadratic Bézier from the buddy to its target, arcing upward like a
/// thrown pointer rather than sliding in a straight line.
private struct BuddyFlight: Equatable {
    var start: CGPoint
    var control: CGPoint
    var end: CGPoint

    init(from start: CGPoint, to end: CGPoint) {
        self.start = start
        self.end = end
        let distance = hypot(end.x - start.x, end.y - start.y)
        let lift = min(180, max(40, distance * 0.35))
        control = CGPoint(x: (start.x + end.x) / 2, y: min(start.y, end.y) - lift)
    }

    var duration: Double {
        let distance = hypot(end.x - start.x, end.y - start.y)
        return 0.45 + min(0.55, Double(distance) / 2_200)
    }

    func point(at t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(
            x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
            y: u * u * start.y + 2 * u * t * control.y + t * t * end.y
        )
    }

    /// Heading in degrees for a glyph whose tip points up at 0°.
    func heading(at t: CGFloat) -> Double {
        let dx = 2 * (1 - t) * (control.x - start.x) + 2 * t * (end.x - control.x)
        let dy = 2 * (1 - t) * (control.y - start.y) + 2 * t * (end.y - control.y)
        guard abs(dx) + abs(dy) > 0.001 else { return -35 }
        return atan2(Double(dx), Double(-dy)) * 180 / .pi
    }
}

/// Positions and rotates the buddy: follows a resting point normally and
/// rides the flight curve while pointing.
private struct BuddyPlacement: ViewModifier, Animatable {
    var progress: CGFloat
    var restX: CGFloat
    var restY: CGFloat
    var restRotation: Double
    let flight: BuddyFlight?

    nonisolated var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, Double>> {
        get { AnimatablePair(AnimatablePair(progress, restX), AnimatablePair(restY, restRotation)) }
        set {
            progress = newValue.first.first
            restX = newValue.first.second
            restY = newValue.second.first
            restRotation = newValue.second.second
        }
    }

    func body(content: Content) -> some View {
        let position: CGPoint
        let rotation: Double
        if let flight, progress < 1 {
            position = flight.point(at: progress)
            // Turn toward the travel direction, then settle into the
            // pointing pose as the buddy lands.
            let settle = Double(max(0, (progress - 0.75) / 0.25))
            rotation = flight.heading(at: progress) * (1 - settle) + restRotation * settle
        } else if let flight {
            position = flight.end
            rotation = restRotation
        } else {
            position = CGPoint(x: restX, y: restY)
            rotation = restRotation
        }
        return content
            .rotationEffect(.degrees(rotation))
            .position(position)
    }
}

struct CursorAssistantView: View {
    @ObservedObject var presentation: CursorAssistantPresentation

    @State private var buddyPosition = CGPoint.zero
    @State private var buddyOpacity = 0.0
    @State private var buddyScale: CGFloat = 0.56
    @State private var buddyRotation = 145.0
    @State private var isLaunching = true
    @State private var glowPulse = false
    @State private var showBubble = false
    @State private var bubbleScale: CGFloat = 0.72
    @State private var bubbleHideTask: Task<Void, Never>?
    @State private var flight: BuddyFlight?
    @State private var flightProgress: CGFloat = 1
    @State private var flightTask: Task<Void, Never>?
    @State private var isPointing = false

    private var model: HUDViewModel { presentation.model }
    private var screenFrame: CGRect { presentation.screenFrame }

    private var buddyColor: Color {
        switch model.state {
        case .error: Color(red: 1, green: 0.30, blue: 0.38)
        case .warning, .permissionNeeded: Color(red: 1, green: 0.68, blue: 0.25)
        default: Color(red: 0.12, green: 0.67, blue: 1)
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001)

            ScreenDrawingLayer(drawings: presentation.drawings, screenFrame: screenFrame)

            if showBubble && (!bubbleText.isEmpty || pointLabel != nil) {
                CursorBuddyBubble(title: pointLabel, message: bubbleText, accent: buddyColor)
                    .frame(maxWidth: bubbleMaxWidth, alignment: bubbleAppearsOnLeft ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .scaleEffect(bubbleScale, anchor: bubbleAppearsOnLeft ? .topTrailing : .topLeading)
                    .opacity(buddyOpacity)
                    .position(bubblePosition)
                    .transition(.opacity.combined(with: .scale(scale: 0.72)))
                    .allowsHitTesting(false)
            }

            CursorBuddyGlyph(
                state: model.state,
                accent: buddyColor,
                glowPulse: glowPulse,
                level: presentation.audioLevel,
                isPointing: isPointing
            )
            .scaleEffect(buddyScale)
            .opacity(buddyOpacity)
            .modifier(BuddyPlacement(
                progress: flightProgress,
                restX: buddyPosition.x,
                restY: buddyPosition.y,
                restRotation: buddyRotation,
                flight: flight
            ))
            .allowsHitTesting(false)
        }
        .frame(width: screenFrame.width, height: screenFrame.height)
        .background(Color.clear)
        .onAppear(perform: launchFromNotch)
        .onDisappear {
            bubbleHideTask?.cancel()
            flightTask?.cancel()
        }
        .onChange(of: presentation.cursorPoint) { _, _ in
            guard !isLaunching, !isPointing, flight == nil else { return }
            withAnimation(.spring(response: 0.20, dampingFraction: 0.64, blendDuration: 0)) {
                buddyPosition = followPosition
            }
        }
        .onChange(of: presentation.screenFrame) { _, _ in
            guard !isPointing else { return }
            buddyPosition = followPosition
        }
        .onChange(of: presentation.model) { _, _ in
            updateBubbleVisibility()
        }
        .onChange(of: presentation.pointTarget) { _, target in
            if let target {
                flyToPoint(target)
            } else {
                flyHome()
            }
        }
        .onChange(of: presentation.isPresented) { _, isPresented in
            withAnimation(.easeInOut(duration: isPresented ? 0.28 : 0.2)) {
                buddyOpacity = isPresented ? 1 : 0
                buddyScale = isPresented ? 1 : 0.72
            }
        }
    }

    // MARK: - Geometry

    private func local(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - screenFrame.minX, y: screenFrame.maxY - point.y)
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(point.x, 22), screenFrame.width - 22),
            y: min(max(point.y, 22), screenFrame.height - 28)
        )
    }

    private var followPosition: CGPoint {
        let cursor = local(presentation.cursorPoint)
        return clamped(CGPoint(x: cursor.x + 35, y: cursor.y + 25))
    }

    private var notchAnchor: CGPoint {
        CGPoint(x: screenFrame.width / 2 - 28, y: 14)
    }

    private var pointLabel: String? {
        guard isPointing, let label = presentation.pointTarget?.label, !label.isEmpty else { return nil }
        return label
    }

    private var bubbleMaxWidth: CGFloat {
        bubbleText.count > 60 ? 300 : 240
    }

    private var bubbleAppearsOnLeft: Bool {
        buddyPosition.x > screenFrame.width - (bubbleMaxWidth + 40)
    }

    private var bubblePosition: CGPoint {
        let half = bubbleMaxWidth / 2
        let x = bubbleAppearsOnLeft ? buddyPosition.x - half - 18 : buddyPosition.x + half + 18
        let wantsAbove = buddyPosition.y > screenFrame.height - 150
        let y = wantsAbove ? buddyPosition.y - 60 : buddyPosition.y + 56
        return CGPoint(
            x: min(max(x, half + 8), screenFrame.width - half - 8),
            y: min(max(y, 46), screenFrame.height - 46)
        )
    }

    private var bubbleText: String {
        switch model.state {
        case .listening, .speaking:
            return model.transcript.isEmpty ? "" : model.transcript
        case .processing:
            if !model.transcript.isEmpty { return model.transcript }
            return model.lastResult
        default:
            if !model.lastResult.isEmpty { return model.lastResult }
            return model.state.title
        }
    }

    // MARK: - Motion

    private func launchFromNotch() {
        buddyPosition = notchAnchor
        buddyOpacity = 0
        buddyScale = 0.56
        buddyRotation = 145
        glowPulse = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.spring(response: 0.78, dampingFraction: 0.68, blendDuration: 0)) {
                buddyPosition = followPosition
                buddyOpacity = presentation.isPresented ? 1 : 0
                buddyScale = 1
                buddyRotation = -35
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.82) {
            isLaunching = false
            if presentation.pointTarget == nil {
                buddyPosition = followPosition
            }
            updateBubbleVisibility()
        }
    }

    private func flyToPoint(_ target: CursorPointTarget) {
        // The glyph's tip sits up-left of its center at the resting angle,
        // so offset the center to land the tip on the target.
        let destination = clamped(CGPoint(x: local(target.location).x + 8, y: local(target.location).y + 11))
        isPointing = true
        startFlight(to: destination)
        updateBubbleVisibility()
    }

    private func flyHome() {
        guard isPointing else { return }
        isPointing = false
        startFlight(to: followPosition)
        updateBubbleVisibility()
    }

    private func startFlight(to destination: CGPoint) {
        flightTask?.cancel()
        let current = flight.map { $0.point(at: min(flightProgress, 1)) } ?? buddyPosition
        let path = BuddyFlight(from: current, to: destination)
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            flight = path
            flightProgress = 0
            buddyPosition = destination
            buddyRotation = -35
        }
        withAnimation(.timingCurve(0.42, 0, 0.18, 1, duration: path.duration)) {
            flightProgress = 1
        }
        flightTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(path.duration + 0.05))
            guard !Task.isCancelled else { return }
            var settle = Transaction()
            settle.disablesAnimations = true
            withTransaction(settle) {
                flight = nil
                if !isPointing { buddyPosition = followPosition }
            }
        }
    }

    private func updateBubbleVisibility() {
        bubbleHideTask?.cancel()
        let staysVisible = isPointing || model.state == .listening || model.state == .speaking || model.state == .processing
        let hasContent = !bubbleText.isEmpty || pointLabel != nil
        let shouldShow = (model.state != .idle && model.state != .stopped && hasContent) || isPointing

        withAnimation(.spring(response: 0.34, dampingFraction: 0.7)) {
            showBubble = shouldShow
            bubbleScale = shouldShow ? 1 : 0.72
        }

        guard shouldShow, !staysVisible else { return }
        // Long replies stay up roughly as long as they take to read aloud.
        let seconds = min(16, 3.2 + Double(bubbleText.count) / 15)
        bubbleHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.24)) {
                showBubble = false
                bubbleScale = 0.84
            }
        }
    }
}

private struct CursorBuddyGlyph: View {
    let state: HUDState
    let accent: Color
    let glowPulse: Bool
    let level: CGFloat
    let isPointing: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [accent.opacity(isPointing ? 0.5 : 0.34), accent.opacity(0.08), .clear],
                        center: .center,
                        startRadius: 1,
                        endRadius: 27
                    )
                )
                .frame(width: 58, height: 58)
                .scaleEffect(glowPulse ? 1.08 : 0.9)
                .scaleEffect(showsWaveform ? 1 + level * 0.25 : 1)
                .animation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true), value: glowPulse)

            ClickyTriangle()
                .fill(accent)
                .frame(width: 17, height: 17)
                .shadow(color: accent, radius: isPointing ? 12 : 9)
                .opacity(showsTriangle ? 1 : 0)
                .scaleEffect(showsTriangle ? (isPointing ? 1.15 : 1) : 0.68)

            CursorBuddyWaveform(accent: accent, level: level)
                .rotationEffect(.degrees(35))
                .opacity(showsWaveform ? 1 : 0)
                .scaleEffect(showsWaveform ? 1 : 0.7)

            CursorBuddySpinner(accent: accent)
                .rotationEffect(.degrees(35))
                .opacity(state == .processing && !isPointing ? 1 : 0)
                .scaleEffect(state == .processing && !isPointing ? 1 : 0.7)
        }
        .frame(width: 58, height: 58)
        .animation(.easeInOut(duration: 0.16), value: state)
        .animation(.easeInOut(duration: 0.2), value: isPointing)
    }

    private var showsTriangle: Bool {
        isPointing || (state != .listening && state != .speaking && state != .processing)
    }

    private var showsWaveform: Bool {
        !isPointing && (state == .listening || state == .speaking)
    }
}

private struct CursorBuddyWaveform: View {
    let accent: Color
    let level: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 36.0)) { timeline in
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule()
                        .fill(accent)
                        .frame(width: 2.6, height: height(index, date: timeline.date))
                        .shadow(color: accent.opacity(0.8), radius: 5)
                }
            }
            .frame(width: 24, height: 22)
        }
    }

    /// Bars follow the live microphone level, with a little motion so the
    /// buddy still looks alive while the user pauses.
    private func height(_ index: Int, date: Date) -> CGFloat {
        let profile: [CGFloat] = [0.44, 0.72, 1, 0.7, 0.42]
        let phase = date.timeIntervalSinceReferenceDate * 7.2 + Double(index) * 0.62
        let wobble = CGFloat((sin(phase) + 1) / 2)
        let energy = 0.18 + min(1, level * 1.25) * 0.82
        return 3 + (wobble * 0.35 + 0.65) * energy * 16 * profile[index]
    }
}

private struct CursorBuddySpinner: View {
    let accent: Color
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0.14, to: 0.84)
            .stroke(
                AngularGradient(colors: [.clear, accent], center: .center),
                style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
            )
            .frame(width: 17, height: 17)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .shadow(color: accent.opacity(0.8), radius: 7)
            .onAppear {
                withAnimation(.linear(duration: 0.76).repeatForever(autoreverses: false)) {
                    spinning = true
                }
            }
    }
}

private struct CursorBuddyBubble: View {
    let title: String?
    let message: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)
            }
            if !message.isEmpty {
                Text(message)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(6)
                    .multilineTextAlignment(.leading)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(accent.opacity(0.94))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.7)
                }
                .shadow(color: Color.black.opacity(0.28), radius: 8, y: 4)
                .shadow(color: accent.opacity(0.38), radius: 7)
        }
    }
}
