import Foundation
import Combine

enum CommandLanguageMode: String, CaseIterable, Identifiable {
    case english = "English"
    case uzbek = "Uzbek commands"
    case mixed = "Mixed"

    var id: String { rawValue }
}

@MainActor
final class AppSettings: ObservableObject {
    @Published var languageMode: CommandLanguageMode = .mixed
    @Published var hudEnabled = true
    @Published var cursorAssistantEnabled = true
    @Published var safetyModeEnabled = true
}
