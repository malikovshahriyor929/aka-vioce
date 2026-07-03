import AppKit
import SwiftUI

struct MouseDownButton: NSViewRepresentable {
    let title: String
    let systemImageName: String?
    let isEnabled: Bool
    let isProminent: Bool
    let action: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(action: action)
    }

    func makeNSView(context: Context) -> MouseDownNSButton {
        let button = MouseDownNSButton()
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.font = .systemFont(ofSize: 14, weight: .semibold)
        button.mouseDownAction = context.coordinator.action
        return button
    }

    func updateNSView(_ button: MouseDownNSButton, context: Context) {
        button.title = title
        button.isEnabled = isEnabled
        button.mouseDownAction = context.coordinator.action
        button.contentTintColor = isProminent ? .controlAccentColor : nil
        if let systemImageName {
            button.image = NSImage(systemSymbolName: systemImageName, accessibilityDescription: title)
            button.imagePosition = .imageLeading
        } else {
            button.image = nil
        }
    }

    final class Coordinator {
        let action: () -> Void

        init(action: @escaping () -> Void) {
            self.action = action
        }
    }
}

final class MouseDownNSButton: NSButton {
    var mouseDownAction: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else {
            super.mouseDown(with: event)
            return
        }
        mouseDownAction?()
    }
}
