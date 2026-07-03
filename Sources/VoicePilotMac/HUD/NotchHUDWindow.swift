import AppKit
import SwiftUI

struct NotchHUDLayout: Equatable {
    let leftWidth: CGFloat
    let rightWidth: CGFloat
    let centerGap: CGFloat
    let segmentSpacing: CGFloat
    let height: CGFloat

    var totalWidth: CGFloat {
        leftWidth + rightWidth + centerGap + segmentSpacing * 2
    }
}

@MainActor
final class NotchHUDWindow {
    private var panel: NSPanel?

    func show(model: HUDViewModel) {
        let layout = Self.layout(for: model)
        if panel == nil {
            let frame = Self.defaultFrame(layout: layout)
            let created = NSPanel(
                contentRect: frame,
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
            panel = created
        }

        panel?.setFrame(Self.defaultFrame(layout: layout), display: true)
        panel?.contentView = NSHostingView(rootView: NotchHUDView(model: model, layout: layout))
        panel?.orderFront(nil)
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private static func defaultFrame(layout: NotchHUDLayout) -> CGRect {
        let screenFrame = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let topInset = likelyHasNotch(screenFrame: screenFrame) ? CGFloat(2) : CGFloat(6)
        return CGRect(
            x: screenFrame.midX - layout.totalWidth / 2,
            y: screenFrame.maxY - layout.height - topInset,
            width: layout.totalWidth,
            height: layout.height
        )
    }

    private static func layout(for model: HUDViewModel) -> NotchHUDLayout {
        let screenFrame = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let hasNotch = likelyHasNotch(screenFrame: screenFrame)
        let expanded = HUDVisualStyle.isExpanded(model)
        let availableWidth = min(screenFrame.width - 120, expanded ? 620 : 520)
        let centerGap: CGFloat = hasNotch ? min(132, screenFrame.width * 0.075) : 54
        let spacing: CGFloat = hasNotch ? 8 : 7
        let leftWidth = expanded ? CGFloat(190) : CGFloat(172)
        let rightWidth = max(220, availableWidth - leftWidth - centerGap - spacing * 2)
        let height = expanded ? HUDVisualStyle.expandedHeight : HUDVisualStyle.compactHeight
        return NotchHUDLayout(
            leftWidth: leftWidth,
            rightWidth: rightWidth,
            centerGap: centerGap,
            segmentSpacing: spacing,
            height: height
        )
    }

    private static func likelyHasNotch(screenFrame: CGRect) -> Bool {
        guard screenFrame.width >= 1440, screenFrame.height >= 900 else { return false }
        let aspect = screenFrame.width / max(screenFrame.height, 1)
        return aspect > 1.45 && aspect < 1.9
    }
}
