import Foundation
import Speech

struct SpeechPermissionManager: Sendable {
    func status() -> PermissionStatus {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .restricted: .restricted
        case .authorized: .granted
        @unknown default: .unknown
        }
    }

    func request() async -> PermissionStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { _ in
                continuation.resume(returning: status())
            }
        }
    }

    func request(timeoutSeconds: Int) async -> PermissionStatus {
        await withTaskGroup(of: PermissionStatus.self) { group in
            group.addTask {
                await request()
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                return status()
            }
            let result = await group.next() ?? status()
            group.cancelAll()
            return result
        }
    }
}
