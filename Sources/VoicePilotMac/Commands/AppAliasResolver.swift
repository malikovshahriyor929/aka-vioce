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
        "camera": "Photo Booth",
        "kamera": "Photo Booth",
        "kamerani": "Photo Booth",
        "webcam": "Photo Booth",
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
        if let alias = aliases[normalized] { return alias }
        // Uzbek endings: "spotifyni", "telegram'ga" name the same app.
        for stem in PhoneticMatch.uzbekForms(normalized).dropFirst() {
            if let alias = aliases[stem] { return alias }
        }
        // Any installed app, even when misheard ("spotfay", "tiligram").
        if let match = InstalledAppCatalog.shared.bestMatch(for: normalized) {
            return match.app.name
        }
        // Well-known apps even before they are installed.
        if let match = knownAppCatalog.bestMatch(for: normalized) {
            return match.app.name
        }
        return normalized.capitalized
    }

    private static let knownAppCatalog = InstalledAppCatalog(
        apps: Set(aliases.values).sorted().map { .init(name: $0, url: URL(fileURLWithPath: "/Applications/\($0).app")) }
    )

    static func canonicalKey(for displayName: String) -> String {
        StringNormalizer.normalize(displayName)
    }
}
