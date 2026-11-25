import Foundation
import CoreGraphics

struct ScreenRecordingPermissionManager {
    func status() -> PermissionStatus {
        CGPreflightScreenCaptureAccess() ? .granted : .needsApproval
    }

    func request() {
        _ = CGRequestScreenCaptureAccess()
    }
}
