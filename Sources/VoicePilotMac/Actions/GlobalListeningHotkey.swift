import AppKit

/// Push-to-talk on Control + Option, like Clicky: hold to talk, release to
/// send. Adding Shift makes it dictation: what you say is typed where the
/// text cursor is. Pressing another key while holding the chord means the
/// user is using an ordinary Control-Option shortcut, so the recording is
/// dropped.
@MainActor
final class GlobalListeningHotkey {
    private var monitors: [Any] = []
    private var chordDown = false
    private var shiftSeen = false
    /// Whether the chord that was just released was held with Shift.
    private(set) var lastChordWasDictation = false
    private var onPress: (@MainActor () -> Void)?
    private var onRelease: (@MainActor () -> Void)?
    private var onCancel: (@MainActor () -> Void)?

    var isHeld: Bool { chordDown }

    func start(
        onPress: @escaping @MainActor () -> Void,
        onRelease: @escaping @MainActor () -> Void,
        onCancel: @escaping @MainActor () -> Void
    ) {
        stop()
        self.onPress = onPress
        self.onRelease = onRelease
        self.onCancel = onCancel

        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { [weak self] event in
            let type = event.type
            let flags = event.modifierFlags
            Task { @MainActor in self?.handle(type: type, flags: flags) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { [weak self] event in
            let type = event.type
            let flags = event.modifierFlags
            Task { @MainActor in self?.handle(type: type, flags: flags) }
            return event
        }) {
            monitors.append(local)
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        chordDown = false
        onPress = nil
        onRelease = nil
        onCancel = nil
    }

    private func handle(type: NSEvent.EventType, flags: NSEvent.ModifierFlags) {
        if type == .keyDown {
            guard chordDown else { return }
            chordDown = false
            onCancel?()
            return
        }

        let modifiers = flags.intersection(.deviceIndependentFlagsMask)
        let isDown = modifiers.contains(.control) && modifiers.contains(.option) && !modifiers.contains(.command)
        if isDown, modifiers.contains(.shift) { shiftSeen = true }
        if isDown, !chordDown {
            chordDown = true
            shiftSeen = modifiers.contains(.shift)
            onPress?()
        } else if !isDown, chordDown {
            chordDown = false
            lastChordWasDictation = shiftSeen
            shiftSeen = false
            onRelease?()
        }
    }
}
