import AppKit
import SwiftUI

@MainActor
final class CursorAssistantWindow {
    private var panel: NSPanel?
    private let tracker = CursorTracker()

    func show() {
        if panel == nil {
            let created = NSPanel(
                contentRect: CGRect(x: 0, y: 0, width: 52, height: 52),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isOpaque = false
            created.backgroundColor = .clear
            created.level = .floating
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            created.hidesOnDeactivate = false
            created.ignoresMouseEvents = true
            created.contentView = NSHostingView(rootView: CursorAssistantView())
            panel = created
        }

        panel?.orderFront(nil)
        tracker.start { [weak self] point in
            self?.move(to: point)
        }
    }

    func hide() {
        tracker.stop()
        panel?.orderOut(nil)
    }

    private func move(to point: CGPoint) {
        let size = CGSize(width: 52, height: 52)
        panel?.setFrame(
            CGRect(x: point.x - 26, y: point.y - 50, width: size.width, height: size.height),
            display: true
        )
    }
}
