import AppKit
import SwiftUI

@MainActor
final class NotchHUDWindow {
    private var panel: NSPanel?

    func show(model: HUDViewModel) {
        let layout = NotchHUDLayout.make(for: NSScreen.main, model: model)
        if panel == nil {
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
            panel = created
        }

        panel?.setFrame(layout.windowFrame, display: true)
        let hostingView = NSHostingView(rootView: NotchHUDView(model: model, layout: layout))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel?.contentView = hostingView
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

}
