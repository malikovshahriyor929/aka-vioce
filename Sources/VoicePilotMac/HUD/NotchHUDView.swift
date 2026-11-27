import SwiftUI

/// The black island that grows out of the notch. Compact when idle; while
/// VoicePilot listens, thinks, answers or works through a task it opens on
/// its own and shows what is happening; hovering it shows the controls.
struct NotchHUDView: View {
    @ObservedObject var presentation: NotchHUDPresentation

    private var model: HUDViewModel { presentation.model }
    private var layout: NotchHUDLayout { presentation.layout }
    private var mode: NotchMode { presentation.mode }
    private var buddy: Color { model.buddy.color }

    /// The glyph's colour: the buddy's, or red / amber when something is wrong.
    private var accent: Color {
        switch model.state {
        case .error: NotchPalette.red
        case .warning, .permissionNeeded: NotchPalette.amber
        default: buddy
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear

            island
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
        .frame(width: layout.windowFrame.width, height: layout.windowFrame.height, alignment: .top)
        .background(Color.clear)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: mode)
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: model)
        .animation(.easeInOut(duration: 0.22), value: presentation.isPresented)
    }

    private var island: some View {
        VStack(spacing: 0) {
            topBand
            switch mode {
            case .compact:
                EmptyView()
            case .live:
                liveContent
                    .transition(.opacity.combined(with: .move(edge: .top)))
            case .hover:
                hoverContent
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .frame(width: presentation.containerWidth)
        .background {
            NotchBodyShape(bottomRadius: mode == .compact ? 10 : 20, flare: NotchHUDTuning.shoulder)
                .fill(Color.black)
                .overlay {
                    NotchBodyShape(bottomRadius: mode == .compact ? 10 : 20, flare: NotchHUDTuning.shoulder)
                        .stroke(
                            LinearGradient(
                                colors: [.clear, .white.opacity(mode == .compact ? 0.05 : 0.12)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.8
                        )
                }
                .padding(.horizontal, -NotchHUDTuning.shoulder)
                .shadow(color: .black.opacity(mode == .compact ? 0.16 : 0.42), radius: mode == .compact ? 6 : 20, y: mode == .compact ? 3 : 10)
                .shadow(color: accent.opacity(mode == .compact ? 0.05 : 0.16), radius: 18, y: 6)
        }
        .contentShape(NotchBodyShape(bottomRadius: 20, flare: 0))
    }

    // MARK: - The band beside the camera

    private var topBand: some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                NotchGlyph(
                    kind: glyphKind,
                    accent: accent,
                    level: presentation.audioLevel,
                    pulses: model.isWakeWordListening && mode == .compact
                )
                .frame(width: 22, height: 22)
                if mode != .compact, !statusWord.isEmpty {
                    Text(statusWord)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .padding(.leading, mode == .compact ? 0 : 14)
            .frame(maxWidth: .infinity, alignment: mode == .compact ? .center : .leading)

            Color.clear.frame(width: layout.notchWidth)

            HStack(spacing: 5) {
                if mode != .compact { trailingHint }
            }
            .padding(.trailing, mode == .compact ? 0 : 14)
            .frame(maxWidth: .infinity, alignment: mode == .compact ? .center : .trailing)
        }
        .frame(height: layout.notchHeight)
    }

    private var glyphKind: NotchGlyph.Kind {
        if let task = model.task {
            return task.status == .running ? .thinking : .buddy
        }
        switch model.state {
        case .listening, .speaking: return .listening
        case .processing: return .thinking
        default: return .buddy
        }
    }

    private var statusWord: String {
        // The task card's own pill shows how a finished task ended.
        if let task = model.task {
            return task.status == .running ? "working" : ""
        }
        return switch model.state {
        case .listening, .speaking: "listening"
        case .processing: "thinking"
        case .success: mode == .hover ? "voicepilot" : ""
        case .warning: "hmm"
        case .error: "oops"
        case .permissionNeeded: "needs access"
        case .stopped: "stopped"
        case .idle: mode == .hover ? "voicepilot" : ""
        }
    }

    @ViewBuilder
    private var trailingHint: some View {
        if model.task?.status == .running {
            NotchKeycap("esc")
            Text("to stop")
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.4))
        } else if model.state == .listening || model.state == .speaking {
            Text("let go to send")
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.4))
        } else if mode == .hover, model.isWakeWordListening {
            Text("“OneDesk” is on")
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(NotchPalette.green.opacity(0.8))
        }
    }

    // MARK: - Opened on its own

    @ViewBuilder
    private var liveContent: some View {
        Group {
            if let task = model.task {
                NotchTaskCard(task: task, buddy: buddy)
            } else {
                switch model.state {
                case .listening, .speaking:
                    NotchListening(text: model.transcript)
                case .processing:
                    NotchThinking(request: presentation.lastRequest, status: model.lastResult)
                case .error, .warning, .permissionNeeded:
                    NotchNotice(text: model.lastResult, color: accent)
                default:
                    NotchExchange(request: presentation.lastRequest, reply: model.lastResult, buddy: buddy, replyLines: 5)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 14)
    }

    // MARK: - Hover

    private var hoverContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let task = model.task {
                NotchTaskCard(task: task, buddy: buddy)
            } else if hasExchange {
                NotchExchange(request: presentation.lastRequest, reply: model.lastResult, buddy: buddy, replyLines: 3)
            } else {
                Text("Hold Control + Option and ask about anything on your screen.")
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 8) {
                NotchPillButton(
                    title: model.isListening ? "Stop" : "Listen",
                    systemImage: model.isListening ? "stop.fill" : "mic.fill",
                    fill: buddy,
                    action: presentation.actions.onToggleListening
                )
                NotchPillButton(
                    title: "Settings",
                    systemImage: "slider.horizontal.3",
                    fill: nil,
                    action: presentation.actions.onOpenSettings
                )
                Spacer(minLength: 0)
                Button(action: presentation.actions.onHideHUD) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Hide the notch")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 14)
    }

    private var hasExchange: Bool {
        let reply = model.lastResult.trimmingCharacters(in: .whitespacesAndNewlines)
        return !reply.isEmpty && reply != "Ready" && model.state != .idle
    }
}

enum NotchMode: Equatable {
    case compact
    case live
    case hover
}

enum NotchPalette {
    static let red = Color(red: 1, green: 0.34, blue: 0.36)
    static let amber = Color(red: 1, green: 0.72, blue: 0.26)
    static let green = Color(red: 0.3, green: 0.9, blue: 0.55)
}

// MARK: - Content pieces

/// What the user is saying, live.
private struct NotchListening: View {
    let text: String

    var body: some View {
        Text(text.isEmpty ? "Go ahead, I'm listening…" : text)
            .font(.system(size: 14, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(text.isEmpty ? 0.42 : 0.96))
            .lineLimit(2)
            .truncationMode(.head)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentTransition(.interpolate)
    }
}

/// The request in a bubble, with a shimmering status under it.
private struct NotchThinking: View {
    let request: String
    let status: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if !request.isEmpty {
                NotchBubble(text: request, fill: .white.opacity(0.14), side: .user, lines: 2)
            }
            NotchShimmer(text: Self.friendly(status))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func friendly(_ status: String) -> String {
        let trimmed = status.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "...", with: "…")
        return trimmed.isEmpty ? "Thinking…" : trimmed
    }
}

/// The user's words and the buddy's answer, like a chat.
private struct NotchExchange: View {
    let request: String
    let reply: String
    let buddy: Color
    let replyLines: Int

    var body: some View {
        VStack(alignment: .trailing, spacing: 7) {
            if !request.isEmpty {
                NotchBubble(text: request, fill: .white.opacity(0.12), side: .user, lines: 1)
                    .opacity(0.8)
            }
            NotchBubble(text: reply, fill: buddy, side: .buddy, lines: replyLines)
        }
    }
}

private struct NotchNotice: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A job in progress: title and state, what it is doing now, and a bar
/// with the buddy riding its tip.
private struct NotchTaskCard: View {
    let task: HUDTask
    let buddy: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(task.title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                Text(pill.title)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(pill.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(pill.color.opacity(0.17), in: Capsule())
                    .fixedSize()
            }
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: task.status == .done ? "checkmark.bubble" : "text.bubble")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(pill.color)
                    .padding(.top, 1)
                Text(task.step)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.74))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.interpolate)
            }
            NotchProgressBar(fraction: task.fraction, buddy: buddy, running: task.status == .running)
                .frame(height: 14)
        }
    }

    private var pill: (title: String, color: Color) {
        switch task.status {
        case .running: ("running", NotchPalette.red)
        case .waiting: ("needs you", NotchPalette.amber)
        case .done: ("done", NotchPalette.green)
        case .stopped: ("stopped", .white.opacity(0.6))
        case .failed: ("stuck", NotchPalette.red)
        }
    }
}

private struct NotchProgressBar: View {
    let fraction: Double
    let buddy: Color
    let running: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width - 14
            let head = max(0, min(1, fraction)) * width
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !running)) { timeline in
                let bob = running ? sin(timeline.date.timeIntervalSinceReferenceDate * 5) * 1.2 : 0
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.1))
                        .frame(height: 3)
                    Capsule()
                        .fill(LinearGradient(colors: [.white.opacity(0.18), buddy.opacity(0.9)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(3, head), height: 3)
                    ClickyTriangle()
                        .fill(buddy)
                        .frame(width: 11, height: 11)
                        .rotationEffect(.degrees(90))
                        .shadow(color: buddy.opacity(0.9), radius: 5)
                        .offset(x: head + 1, y: bob)
                }
                .frame(height: proxy.size.height)
            }
        }
    }
}

// MARK: - Small parts

private struct NotchBubble: View {
    enum Side { case user, buddy }

    let text: String
    let fill: Color
    let side: Side
    let lines: Int

    var body: some View {
        HStack(spacing: 0) {
            if side == .user { Spacer(minLength: 48) }
            Text(text)
                .font(.system(size: side == .buddy ? 13 : 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(side == .buddy ? 1 : 0.9))
                .lineLimit(lines)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(fill, in: shape)
                .contentTransition(.interpolate)
            if side == .buddy { Spacer(minLength: 28) }
        }
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 13,
            bottomLeadingRadius: side == .buddy ? 4 : 13,
            bottomTrailingRadius: side == .user ? 4 : 13,
            topTrailingRadius: 13,
            style: .continuous
        )
    }
}

/// A status line with light sweeping across it.
private struct NotchShimmer: View {
    let text: String

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let cycle = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.7) / 1.7
            let center = cycle * 1.6 - 0.3
            label
                .foregroundStyle(.white.opacity(0.38))
                .overlay {
                    label
                        .foregroundStyle(.white.opacity(0.95))
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: max(0, center - 0.22)),
                                    .init(color: .white, location: min(1, max(0, center))),
                                    .init(color: .clear, location: min(1, center + 0.22))
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                }
        }
    }

    private var label: some View {
        Text(text)
            .font(.system(size: 12.5, weight: .medium, design: .rounded))
            .lineLimit(1)
    }
}

private struct NotchKeycap: View {
    let label: String

    init(_ label: String) { self.label = label }

    var body: some View {
        Text(label)
            .font(.system(size: 9.5, weight: .bold, design: .rounded))
            .foregroundStyle(.white.opacity(0.7))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

private struct NotchPillButton: View {
    let title: String
    let systemImage: String
    /// Filled with this colour, or a quiet grey when nil.
    let fill: Color?
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(fill == nil ? 0.85 : 1))
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(fill ?? Color.white.opacity(0.09), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The buddy beside the camera: a triangle, a live waveform while the user
/// talks, or a spinner while it thinks.
private struct NotchGlyph: View {
    enum Kind: Equatable { case buddy, listening, thinking }

    let kind: Kind
    let accent: Color
    let level: CGFloat
    let pulses: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !pulses)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate * 3.8
            let pulse = pulses ? (sin(phase) + 1) / 2 : 0.5
            ZStack {
                if pulses {
                    Circle()
                        .fill(accent.opacity(0.1 + pulse * 0.09))
                        .frame(width: 26, height: 26)
                        .scaleEffect(0.78 + pulse * 0.3)
                }
                ClickyTriangle()
                    .fill(accent)
                    .frame(width: 14, height: 14)
                    .rotationEffect(.degrees(-35))
                    .shadow(color: accent.opacity(0.7 + pulse * 0.2), radius: 5 + pulse * 4)
                    .opacity(kind == .buddy ? 1 : 0)
                    .scaleEffect(kind == .buddy ? 1 : 0.6)

                NotchWaveform(accent: accent, level: level)
                    .opacity(kind == .listening ? 1 : 0)
                    .scaleEffect(kind == .listening ? 1 : 0.6)

                NotchSpinner(accent: accent)
                    .opacity(kind == .thinking ? 1 : 0)
                    .scaleEffect(kind == .thinking ? 1 : 0.6)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: kind)
    }
}

private struct NotchWaveform: View {
    let accent: Color
    let level: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 36.0)) { timeline in
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule()
                        .fill(accent)
                        .frame(width: 2.4, height: height(index, at: timeline.date))
                        .shadow(color: accent.opacity(0.7), radius: 4)
                }
            }
            .frame(width: 22, height: 20)
        }
    }

    /// Follows the microphone, with a little motion while the user pauses.
    private func height(_ index: Int, at date: Date) -> CGFloat {
        let profile: [CGFloat] = [0.46, 0.74, 1, 0.72, 0.44]
        let phase = date.timeIntervalSinceReferenceDate * 7 + Double(index) * 0.64
        let wobble = CGFloat((sin(phase) + 1) / 2)
        let energy = 0.2 + min(1, level * 1.25) * 0.8
        return 3 + (wobble * 0.35 + 0.65) * energy * 15 * profile[index]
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

/// The island's outline: square at the top where it meets the screen edge,
/// with small inward-curving shoulders so it melts into the notch, and
/// rounded at the bottom.
struct NotchBodyShape: Shape {
    var bottomRadius: CGFloat
    var flare: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, flare) }
        set {
            bottomRadius = newValue.first
            flare = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let body = rect.insetBy(dx: flare, dy: 0)
        let radius = min(bottomRadius, body.width / 2, body.height / 2)
        let shoulder = min(flare, body.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: body.minX, y: rect.minY + shoulder),
            control: CGPoint(x: body.minX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: body.minX, y: body.maxY - radius))
        path.addQuadCurve(
            to: CGPoint(x: body.minX + radius, y: body.maxY),
            control: CGPoint(x: body.minX, y: body.maxY)
        )
        path.addLine(to: CGPoint(x: body.maxX - radius, y: body.maxY))
        path.addQuadCurve(
            to: CGPoint(x: body.maxX, y: body.maxY - radius),
            control: CGPoint(x: body.maxX, y: body.maxY)
        )
        path.addLine(to: CGPoint(x: body.maxX, y: rect.minY + shoulder))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: body.maxX, y: rect.minY)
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
