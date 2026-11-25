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
    @Published var isExpanded = false
    var actions: NotchHUDActions

    init(model: HUDViewModel, layout: NotchHUDLayout, actions: NotchHUDActions) {
        self.model = model
        self.layout = layout
        self.actions = actions
    }

    var containerWidth: CGFloat {
        if isExpanded {
            return min(NotchHUDTuning.expandedWidth, layout.screenFrame.width - 80)
        }
        return layout.notchWidth + NotchHUDTuning.leftSideWidth + NotchHUDTuning.rightSideWidth
    }

    var containerHeight: CGFloat {
        isExpanded ? NotchHUDTuning.expandedPodHeight : layout.notchHeight
    }

    var interactiveWidth: CGFloat {
        isExpanded ? containerWidth : layout.notchWidth
    }

    var interactiveHeight: CGFloat {
        isExpanded ? containerHeight : layout.notchHeight
    }
}

@MainActor
final class NotchHUDWindow {
    private var panel: NSPanel?
    private var presentation: NotchHUDPresentation?
    private var pendingHide: DispatchWorkItem?
    private var hoverTimer: Timer?
    private var hoverExitStartedAt: Date?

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
        presentation?.model = model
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

    func hide() {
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
