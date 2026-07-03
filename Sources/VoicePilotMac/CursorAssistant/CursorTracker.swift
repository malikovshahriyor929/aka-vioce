import AppKit
import Combine

@MainActor
final class CursorTracker: ObservableObject {
    @Published private(set) var point: CGPoint = NSEvent.mouseLocation

    private var timer: Timer?

    func start(_ onMove: @escaping @MainActor (CGPoint) -> Void) {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.point = NSEvent.mouseLocation
                onMove(self.point)
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}
