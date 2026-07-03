import AppKit
import SwiftUI

struct PermissionAppDragCard: NSViewRepresentable {
    func makeNSView(context: Context) -> PermissionAppDragNSView {
        PermissionAppDragNSView()
    }

    func updateNSView(_ nsView: PermissionAppDragNSView, context: Context) {
        nsView.configure()
    }
}

final class PermissionAppDragNSView: NSView, NSDraggingSource {
    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "VoicePilot Mac.app")
    private let pathField = NSTextField(labelWithString: PermissionManager.stableInstalledAppDisplayPath)
    private let hintField = NSTextField(labelWithString: "Drag me into System Settings")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.85).cgColor
        layer?.shadowColor = NSColor.black.withAlphaComponent(0.18).cgColor
        layer?.shadowOpacity = 1
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        configureSubviews()
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        configureSubviews()
        configure()
    }

    func configure() {
        let appURL = URL(fileURLWithPath: PermissionManager.stableInstalledAppPath)
        iconView.image = NSWorkspace.shared.icon(forFile: appURL.path)
        titleField.stringValue = "VoicePilot Mac.app"
        pathField.stringValue = PermissionManager.stableInstalledAppDisplayPath
        hintField.stringValue = "Drag me into System Settings"
    }

    private func configureSubviews() {
        [iconView, titleField, pathField, hintField].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        iconView.imageScaling = .scaleProportionallyUpOrDown
        titleField.font = .systemFont(ofSize: 13, weight: .semibold)
        pathField.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        pathField.textColor = .secondaryLabelColor
        hintField.font = .systemFont(ofSize: 10, weight: .medium)
        hintField.textColor = .secondaryLabelColor

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 38),
            iconView.heightAnchor.constraint(equalToConstant: 38),

            titleField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 11),
            titleField.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            titleField.topAnchor.constraint(equalTo: topAnchor, constant: 10),

            pathField.leadingAnchor.constraint(equalTo: titleField.leadingAnchor),
            pathField.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            pathField.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 2),

            hintField.leadingAnchor.constraint(equalTo: titleField.leadingAnchor),
            hintField.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            hintField.topAnchor.constraint(equalTo: pathField.bottomAnchor, constant: 2)
        ])
    }

    override func mouseDown(with event: NSEvent) {
        let appURL = URL(fileURLWithPath: PermissionManager.stableInstalledAppPath)
        let draggingItem = NSDraggingItem(pasteboardWriter: appURL as NSURL)
        draggingItem.setDraggingFrame(bounds, contents: dragImage())
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    private func dragImage() -> NSImage {
        let representation = bitmapImageRepForCachingDisplay(in: bounds)
        let image = NSImage(size: bounds.size)
        if let representation {
            cacheDisplay(in: bounds, to: representation)
            image.addRepresentation(representation)
        } else {
            image.lockFocus()
            NSColor.controlBackgroundColor.setFill()
            bounds.fill()
            image.unlockFocus()
        }
        return image
    }
}
