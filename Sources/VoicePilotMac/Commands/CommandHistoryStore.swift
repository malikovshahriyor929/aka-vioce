import Foundation
import Combine

struct CommandHistoryEntry: Identifiable, Sendable {
    let id: UUID = UUID()
    let timestamp: Date
    let rawText: String
    let intent: String
    let result: String
    let success: Bool
}

@MainActor
final class CommandHistoryStore: ObservableObject {
    @Published private(set) var entries: [CommandHistoryEntry] = []

    func append(rawText: String, intent: CommandIntent, result: CommandResult) {
        entries.insert(
            CommandHistoryEntry(
                timestamp: Date(),
                rawText: rawText,
                intent: intent.displayName,
                result: result.message,
                success: result.success
            ),
            at: 0
        )

        if entries.count > 100 {
            entries.removeLast(entries.count - 100)
        }
    }

    func clear() {
        entries.removeAll()
    }
}
