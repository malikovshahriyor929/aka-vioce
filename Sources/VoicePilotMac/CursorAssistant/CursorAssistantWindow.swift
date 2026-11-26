import AppKit
import SwiftUI

/// Click-through overlay that carries the cursor buddy. It covers one screen
/// at a time and hops to whichever screen the cursor (or the thing being
/// pointed at) is on.
@MainActor
final class CursorAssistantWindow {
    private var panel: NSPanel?
    private var presentation: CursorAssistantPresentation?
    private let tracker = CursorTracker()
    private var pendingHide: DispatchWorkItem?
    private var pointResetTask: Task<Void, Never>?
    private var drawingResetTask: Task<Void, Never>?
    private var drawingMonitor: Any?

    var isPointing: Bool { presentation?.pointTarget != nil }

    func show(model: HUDViewModel) {
        let screenFrame = currentScreenFrame(for: presentation?.pointTarget?.location ?? NSEvent.mouseLocation)

        if panel == nil {
            let presentation = CursorAssistantPresentation(
                cursorPoint: NSEvent.mouseLocation,
                model: model,
                screenFrame: screenFrame
            )
            let created = NSPanel(
                contentRect: screenFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = false
            created.level = .screenSaver
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            created.hidesOnDeactivate = false
            created.ignoresMouseEvents = true
            created.isReleasedWhenClosed = false

            let hostingView = NSHostingView(rootView: CursorAssistantView(presentation: presentation))
            hostingView.wantsLayer = true
            hostingView.layer?.backgroundColor = NSColor.clear.cgColor
            created.contentView = hostingView
            self.presentation = presentation
            panel = created
        }

        pendingHide?.cancel()
        move(to: screenFrame)
        presentation?.model = model
        panel?.orderFrontRegardless()

        if presentation?.isPresented == false {
            presentation?.isPresented = true
            tracker.start { [weak self] point in
                self?.cursorMoved(to: point)
            }
        }
    }

    func update(model: HUDViewModel) {
        presentation?.model = model
    }

    func hide() {
        pendingHide?.cancel()
        pointResetTask?.cancel()
        clearDrawings()
        presentation?.pointTarget = nil
        presentation?.isPresented = false
        tracker.stop()
        let hide = DispatchWorkItem { [weak self] in
            self?.panel?.orderOut(nil)
        }
        pendingHide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: hide)
    }

    func setAudioLevel(_ level: Float) {
        guard let presentation else { return }
        // Smooth so the bars breathe instead of flickering per buffer.
        let target = CGFloat(level)
        let smoothed = target > presentation.audioLevel
            ? presentation.audioLevel * 0.35 + target * 0.65
            : presentation.audioLevel * 0.75 + target * 0.25
        presentation.audioLevel = smoothed < 0.01 ? 0 : smoothed
    }

    /// Flies the buddy to a global AppKit point and keeps it there for
    /// `duration`, then sends it back to the cursor.
    func point(at location: CGPoint, label: String, duration: TimeInterval) {
        guard let presentation else { return }
        pointResetTask?.cancel()
        move(to: currentScreenFrame(for: location))
        presentation.pointTarget = CursorPointTarget(location: location, label: label)
        pointResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.clearPointing()
        }
    }

    /// Draws rings around controls for `duration`. A click or a scroll
    /// clears them, since what they circle may have moved.
    func draw(_ drawings: [ScreenDrawing], duration: TimeInterval) {
        guard let presentation, !drawings.isEmpty else { return }
        drawingResetTask?.cancel()
        if let first = drawings.first, presentation.pointTarget == nil {
            move(to: currentScreenFrame(for: CGPoint(x: first.frame.midX, y: first.frame.midY)))
        }
        presentation.drawings = drawings
        if drawingMonitor == nil {
            drawingMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .scrollWheel]) { [weak self] _ in
                MainActor.assumeIsolated {
                    // Give a click a moment so the ring is seen landing on it.
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(180))
                        self?.clearDrawings()
                    }
                }
            }
        }
        drawingResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.clearDrawings()
        }
    }

    func clearDrawings() {
        drawingResetTask?.cancel()
        drawingResetTask = nil
        if let drawingMonitor { NSEvent.removeMonitor(drawingMonitor) }
        drawingMonitor = nil
        if presentation?.drawings.isEmpty == false {
            presentation?.drawings = []
        }
    }

    func clearPointing() {
        pointResetTask?.cancel()
        pointResetTask = nil
        guard presentation?.pointTarget != nil else { return }
        presentation?.pointTarget = nil
        move(to: currentScreenFrame(for: NSEvent.mouseLocation))
    }

    private func cursorMoved(to point: CGPoint) {
        guard let presentation else { return }
        presentation.cursorPoint = point
        if presentation.pointTarget == nil, !NSMouseInRect(point, presentation.screenFrame, false) {
            move(to: currentScreenFrame(for: point))
        }
    }

    private func move(to frame: CGRect) {
        guard let panel, let presentation else { return }
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
        if presentation.screenFrame != frame {
            presentation.screenFrame = frame
        }
    }

    private func currentScreenFrame(for point: CGPoint) -> CGRect {
        ScreenGeometry.screen(containingAppKitPoint: point)?.frame
            ?? NSScreen.main?.frame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }
}
