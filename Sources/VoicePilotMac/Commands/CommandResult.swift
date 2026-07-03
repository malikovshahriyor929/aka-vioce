import Foundation

struct CommandResult: Sendable {
    let success: Bool
    let message: String

    static func ok(_ message: String) -> CommandResult {
        CommandResult(success: true, message: message)
    }

    static func failed(_ message: String) -> CommandResult {
        CommandResult(success: false, message: message)
    }
}
