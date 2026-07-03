import Foundation

struct AppAliasResolver {
    private static let aliases: [String: String] = [
        "safari": "Safari",
        "safarini": "Safari",
        "chrome": "Google Chrome",
        "google chrome": "Google Chrome",
        "spotify": "Spotify",
        "finderni": "Finder",
        "finder": "Finder",
        "terminal": "Terminal",
        "settings": "System Settings",
        "system settings": "System Settings",
        "sozlamalar": "System Settings",
        "sozlamalarni": "System Settings",
        "vscode": "Visual Studio Code",
        "vs code": "Visual Studio Code",
        "visual studio code": "Visual Studio Code",
        "xcode": "Xcode",
        "notes": "Notes",
        "note": "Notes",
        "textedit": "TextEdit",
        "text edit": "TextEdit"
    ]

    static var knownAliases: [String] {
        aliases.keys.sorted { $0.count > $1.count }
    }

    static func resolve(_ rawName: String) -> String? {
        let normalized = StringNormalizer.normalize(rawName)
        guard !normalized.isEmpty else { return nil }
        return aliases[normalized] ?? normalized.capitalized
    }

    static func canonicalKey(for displayName: String) -> String {
        StringNormalizer.normalize(displayName)
    }
}
