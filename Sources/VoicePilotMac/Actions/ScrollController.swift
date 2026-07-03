import Foundation
import CoreGraphics

struct ScrollController {
    func scroll(direction: ScrollDirection, amount: Int) -> CommandResult {
        let delta = direction == .down ? -amount : amount
        guard let event = CGEvent(
            scrollWheelEvent2Source: CGEventSource(stateID: .hidSystemState),
            units: .line,
            wheelCount: 1,
            wheel1: Int32(delta),
            wheel2: 0,
            wheel3: 0
        ) else {
            return .failed("Could not create scroll event.")
        }
        event.post(tap: .cghidEventTap)
        return .ok("Scrolled \(direction.rawValue).")
    }
}
