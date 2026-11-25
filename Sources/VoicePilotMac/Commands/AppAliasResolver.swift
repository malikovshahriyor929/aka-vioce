import Foundation

struct AppAliasResolver {
    private static let aliases: [String: String] = [
        "safari": "Safari",
        "safarini": "Safari",
        "chrome": "Google Chrome",
        "google chrome": "Google Chrome",
        "chromeni": "Google Chrome",
        "chromni": "Google Chrome",
        "crome": "Google Chrome",
        "chrom": "Google Chrome",
        "krom": "Google Chrome",
        "kromni": "Google Chrome",
        "xrom": "Google Chrome",
        "xromni": "Google Chrome",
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
        "text edit": "TextEdit",
        "mail": "Mail",
        "email": "Mail",
        "messages": "Messages",
        "message": "Messages",
        "calendar": "Calendar",
        "kalendar": "Calendar",
        "reminders": "Reminders",
        "eslatmalar": "Reminders",
        "calculator": "Calculator",
        "kalkulyator": "Calculator",
        "music": "Music",
        "photos": "Photos",
        "rasmlar": "Photos",
        "preview": "Preview",
        "onedesk": "OneDesk",
        "one desk": "OneDesk",
        "onedeskni": "OneDesk",
        "one deskni": "OneDesk"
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
