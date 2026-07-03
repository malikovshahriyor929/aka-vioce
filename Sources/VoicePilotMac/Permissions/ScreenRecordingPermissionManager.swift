import Foundation
import CoreGraphics

struct ScreenRecordingPermissionManager {
    func status() -> PermissionStatus {
        CGPreflightScreenCaptureAccess() ? .granted : .denied
    }

    func request() {
        _ = CGRequestScreenCaptureAccess()
    }
}
