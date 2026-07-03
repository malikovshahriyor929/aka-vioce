import Foundation

struct ActionLogger {
    func log(rawText: String, intent: CommandIntent, result: CommandResult) {
        let status = result.success ? "ok" : "failed"
        VoicePilotLog.actions.info("[\(status)] \(rawText) -> \(intent.displayName): \(result.message)")
    }
}
