import AppKit
import Combine
import SwiftUI

struct NotchHUDActions {
    let onToggleListening: @MainActor () -> Void
    let onOpenSettings: @MainActor () -> Void
    let onHideHUD: @MainActor () -> Void
}

@MainActor
final class NotchHUDPresentation: ObservableObject {
    @Published var model: HUDViewModel
    @Published var layout: NotchHUDLayout
    @Published var isPresented = false
    /// The pointer is over the island: show the controls.
    @Published var isExpanded = false
    /// Something is happening (or was just said): open without a hover.
    @Published var isLive = false
    @Published var audioLevel: CGFloat = 0
    /// The last thing the user said, kept for the answer bubble.
    @Published var lastRequest = ""
    var actions: NotchHUDActions

    init(model: HUDViewModel, layout: NotchHUDLayout, actions: NotchHUDActions) {
        self.model = model
        self.layout = layout
        self.actions = actions
    }

    var mode: NotchMode {
        if isExpanded { return .hover }
        return isLive ? .live : .compact
    }

    var containerWidth: CGFloat {
        switch mode {
        case .hover: min(NotchHUDTuning.expandedWidth, layout.screenFrame.width - 80)
        case .live: min(NotchHUDTuning.liveWidth, layout.screenFrame.width - 80)
        case .compact: layout.notchWidth + NotchHUDTuning.leftSideWidth + NotchHUDTuning.rightSideWidth
        }
    }

    var interactiveWidth: CGFloat {
        isExpanded ? containerWidth : layout.notchWidth
    }

    var interactiveHeight: CGFloat {
        isExpanded ? NotchHUDTuning.expandedPodHeight : layout.notchHeight
    }
}

@MainActor
final class NotchHUDWindow {
    private var panel: NSPanel?
    private var presentation: NotchHUDPresentation?
    private var pendingHide: DispatchWorkItem?
    private var hoverTimer: Timer?
    private var hoverExitStartedAt: Date?
    private var collapseLive: DispatchWorkItem?

    func show(model: HUDViewModel, actions: NotchHUDActions) {
        let layout = NotchHUDLayout.make(for: NSScreen.main, model: model)
        if panel == nil {
            let presentation = NotchHUDPresentation(model: model, layout: layout, actions: actions)
            let created = NSPanel(
                contentRect: layout.windowFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = false
            created.level = .statusBar
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            created.hidesOnDeactivate = false
            created.ignoresMouseEvents = true
            created.acceptsMouseMovedEvents = true
            created.isReleasedWhenClosed = false

            let hostingView = NSHostingView(rootView: NotchHUDView(presentation: presentation))
            hostingView.wantsLayer = true
            hostingView.layer?.backgroundColor = NSColor.clear.cgColor
            hostingView.autoresizingMask = [.width, .height]

            let hitTestView = NotchHUDHitTestView(frame: CGRect(origin: .zero, size: layout.windowFrame.size))
            hitTestView.wantsLayer = true
            hitTestView.layer?.backgroundColor = NSColor.clear.cgColor
            hitTestView.addSubview(hostingView)
            hostingView.frame = hitTestView.bounds
            hitTestView.interactiveRect = { [weak hitTestView, weak presentation] in
                guard let hitTestView, let presentation else { return .zero }
                let width = presentation.interactiveWidth
                let height = presentation.interactiveHeight
                return CGRect(
                    x: (hitTestView.bounds.width - width) / 2,
                    y: hitTestView.bounds.height - height,
                    width: width,
                    height: height
                )
            }

            created.contentView = hitTestView
            self.presentation = presentation
            panel = created
        }

        pendingHide?.cancel()
        panel?.setFrame(layout.windowFrame, display: true)
        let previous = presentation?.model
        presentation?.model = model
        updateLive(from: previous, to: model)
        presentation?.layout = layout
        presentation?.actions = actions
        panel?.orderFrontRegardless()
        startHoverTrackingIfNeeded()
        guard presentation?.isPresented == false else { return }
        DispatchQueue.main.async { [weak self] in
            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                self?.presentation?.isPresented = true
            }
        }
    }

    func setAudioLevel(_ level: Float) {
        guard let presentation, presentation.isLive else { return }
        let target = CGFloat(level)
        let smoothed = target > presentation.audioLevel
            ? presentation.audioLevel * 0.35 + target * 0.65
            : presentation.audioLevel * 0.75 + target * 0.25
        presentation.audioLevel = smoothed < 0.01 ? 0 : smoothed
    }

    /// Opens the island while VoicePilot listens, thinks or works, and keeps
    /// an answer up about as long as it takes to read before folding away.
    private func updateLive(from previous: HUDViewModel?, to model: HUDViewModel) {
        guard let presentation else { return }
        let request = model.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.state == .listening, previous?.state != .listening {
            presentation.lastRequest = ""
            presentation.audioLevel = 0
        }
        if !request.isEmpty { presentation.lastRequest = request }

        let busy = [.listening, .speaking, .processing].contains(model.state) || model.task?.status == .running
        if busy {
            collapseLive?.cancel()
            collapseLive = nil
            setLive(true)
            return
        }

        let message = model.lastResult.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasMessage = !message.isEmpty && message != "Ready" && model.state != .idle && model.state != .stopped
        guard hasMessage else {
            collapseLive?.cancel()
            collapseLive = nil
            setLive(false)
            return
        }
        // Only a new answer restarts the clock; other refreshes leave it be.
        let changed = previous?.lastResult != model.lastResult || previous?.state != model.state || previous?.task != model.task
        guard changed else { return }
        setLive(true)
        collapseLive?.cancel()
        let seconds = NotchHUDTuning.readingTime(for: message) + (model.task == nil ? 0 : 2)
        let collapse = DispatchWorkItem { [weak self] in
            self?.collapseLive = nil
            self?.setLive(false)
        }
        collapseLive = collapse
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: collapse)
    }

    private func setLive(_ live: Bool) {
        guard let presentation, presentation.isLive != live else { return }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) {
            presentation.isLive = live
        }
    }

    func hide() {
        collapseLive?.cancel()
        collapseLive = nil
        presentation?.isLive = false
        pendingHide?.cancel()
        withAnimation(.easeInOut(duration: 0.22)) {
            presentation?.isExpanded = false
            presentation?.isPresented = false
        }
        panel?.ignoresMouseEvents = true
        hoverTimer?.invalidate()
        hoverTimer = nil
        hoverExitStartedAt = nil
        let hide = DispatchWorkItem { [weak self] in
            self?.panel?.orderOut(nil)
        }
        pendingHide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: hide)
    }

    private func startHoverTrackingIfNeeded() {
        guard hoverTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateHoverState()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func updateHoverState() {
        guard let presentation, presentation.isPresented else { return }
        let layout = presentation.layout
        let width = presentation.interactiveWidth
        let height = presentation.interactiveHeight
        let hoverFrame = CGRect(
            x: layout.screenCenterX - width / 2,
            y: layout.screenTopY - height,
            width: width,
            height: height
        )
        let isInside = hoverFrame.contains(NSEvent.mouseLocation)

        if isInside {
            hoverExitStartedAt = nil
            guard !presentation.isExpanded else { return }
            panel?.ignoresMouseEvents = false
            withAnimation(.spring(response: 0.42, dampingFraction: 0.76)) {
                presentation.isExpanded = true
            }
            return
        }

        guard presentation.isExpanded else {
            hoverExitStartedAt = nil
            return
        }
        if hoverExitStartedAt == nil {
            hoverExitStartedAt = Date()
            return
        }
        guard let hoverExitStartedAt,
              Date().timeIntervalSince(hoverExitStartedAt) >= 0.65 else { return }
        self.hoverExitStartedAt = nil
        panel?.ignoresMouseEvents = true
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
            presentation.isExpanded = false
        }
    }
}

private final class NotchHUDHitTestView: NSView {
    var interactiveRect: () -> CGRect = { .zero }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard interactiveRect().contains(point) else { return nil }
        return super.hitTest(point)
    }
}
