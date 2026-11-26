import AppKit
import Foundation

/// Sound-alike matching for names said inside Uzbek speech.
///
/// Uzbek speakers say "Spotify" as "spotifay", and the Uzbek recognizer
/// writes what it hears ("spotfayni", "spotini"). The English recognizer
/// spells the name right but mangles the Uzbek around it. Comparing
/// consonant skeletons lets the two hearings meet in the middle.
enum PhoneticMatch {
    /// Lowercased letters and digits only; apostrophes and spaces dropped.
    static func letters(_ text: String) -> String {
        let folded = text.lowercased()
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter {
            CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
        }))
    }

    /// Consonant skeleton: spellings of one sound collapse, vowels drop, and a
    /// leading vowel is kept as a placeholder ("Spotify" and "spotfay" → "sptf").
    static func key(_ text: String) -> String {
        var value = letters(text)
        guard !value.isEmpty else { return "" }
        let replacements: [(String, String)] = [
            ("sch", "S"), ("sh", "S"), ("ch", "C"), ("ck", "k"), ("ph", "f"), ("kh", "h"),
            ("gh", "g"), ("th", "t"), ("x", "h"), ("q", "k"), ("c", "k"), ("w", "v"), ("z", "s")
        ]
        for (from, to) in replacements {
            value = value.replacingOccurrences(of: from, with: to)
        }
        let vowels: Set<Character> = ["a", "e", "i", "o", "u", "y"]
        var skeleton = ""
        for (index, character) in value.enumerated() {
            if vowels.contains(character) {
                if index == 0 { skeleton.append("a") }
                continue
            }
            if skeleton.last == character { continue }
            skeleton.append(character)
        }
        return skeleton
    }

    /// 0...1 likeness of a spoken word to a name: mostly how the consonants
    /// line up, partly how the spelling lines up.
    static func similarity(_ spoken: String, _ name: String) -> Double {
        let a = letters(spoken)
        let b = letters(name)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 1 }
        let keyA = Array(key(spoken))
        let keyB = Array(key(name))
        guard !keyA.isEmpty, !keyB.isEmpty else { return 0 }
        let keySimilarity = 1 - Double(levenshtein(keyA, keyB)) / Double(max(keyA.count, keyB.count))
        return 0.6 * keySimilarity + 0.4 * jaroWinkler(Array(a), Array(b))
    }

    /// The word plus its stems with Uzbek case endings removed
    /// ("spotifyni" → "spotify", "telegramga" → "telegram").
    static func uzbekForms(_ word: String) -> [String] {
        let lowered = word.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "ʻ", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "ʼ", with: "'")
        var forms = [lowered]
        for split in uzbekSplits(lowered) where !forms.contains(split.stem) {
            forms.append(split.stem)
        }
        return forms
    }

    /// Every way to split off one Uzbek case ending ("spotini" → "spot"+"ini"
    /// and "spoti"+"ni"), keeping stems of at least 3 letters.
    static func uzbekSplits(_ word: String) -> [(stem: String, suffix: String)] {
        let suffixes = [
            "larining", "laridan", "larini", "lariga", "lardan", "larni", "larda", "sining", "sini", "ining",
            "ning", "dagi", "dan", "ini", "ni", "ga", "ka", "qa", "da"
        ]
        return suffixes.compactMap { suffix in
            guard word.hasSuffix(suffix) else { return nil }
            var stem = String(word.dropLast(suffix.count))
            while stem.hasSuffix("'") || stem.hasSuffix("-") || stem.hasSuffix("’") { stem.removeLast() }
            return letters(stem).count >= 3 ? (stem, suffix) : nil
        }
    }

    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var previous = Array(0...b.count)
        for (i, left) in a.enumerated() {
            var current = [i + 1]
            for (j, right) in b.enumerated() {
                current.append(min(previous[j + 1] + 1, current[j] + 1, previous[j] + (left == right ? 0 : 1)))
            }
            previous = current
        }
        return previous[b.count]
    }

    static func jaroWinkler(_ a: [Character], _ b: [Character]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let window = max(0, max(a.count, b.count) / 2 - 1)
        var matchedA = Array(repeating: false, count: a.count)
        var matchedB = Array(repeating: false, count: b.count)
        var matches = 0
        for i in a.indices {
            let low = max(0, i - window)
            let high = min(b.count - 1, i + window)
            guard low <= high else { continue }
            for j in low...high where !matchedB[j] && a[i] == b[j] {
                matchedA[i] = true
                matchedB[j] = true
                matches += 1
                break
            }
        }
        guard matches > 0 else { return 0 }
        var transpositions = 0
        var k = 0
        for i in a.indices where matchedA[i] {
            while !matchedB[k] { k += 1 }
            if a[i] != b[k] { transpositions += 1 }
            k += 1
        }
        let m = Double(matches)
        let jaro = (m / Double(a.count) + m / Double(b.count) + (m - Double(transpositions) / 2) / m) / 3
        var prefix = 0
        for (left, right) in zip(a, b).prefix(4) {
            guard left == right else { break }
            prefix += 1
        }
        return jaro + Double(prefix) * 0.1 * (1 - jaro)
    }
}

/// Apps installed on this Mac, so any app can be opened by a spoken,
/// misspelled or Uzbek-inflected name.
final class InstalledAppCatalog: @unchecked Sendable {
    struct App: Sendable, Equatable {
        let name: String
        let url: URL
    }

    static let shared = InstalledAppCatalog()

    private let lock = NSLock()
    private var cached: [App] = []
    private var loadedAt: Date?
    private let fixedApps: [App]?

    init(apps: [App]? = nil) {
        fixedApps = apps
    }

    var apps: [App] {
        if let fixedApps { return fixedApps }
        lock.lock()
        defer { lock.unlock() }
        if let loadedAt, Date().timeIntervalSince(loadedAt) < 300 { return cached }
        cached = Self.scan()
        loadedAt = Date()
        return cached
    }

    /// Names worth biasing speech recognition towards.
    var spokenNames: [String] {
        let common = ["Spotify", "Telegram", "YouTube", "Safari", "Google Chrome", "WhatsApp", "Instagram", "ChatGPT", "Finder"]
        var seen = Set<String>()
        return (common + apps.map(\.name)).filter { seen.insert($0.lowercased()).inserted }
    }

    /// The installed app a spoken name most likely means.
    func bestMatch(for spoken: String, minimum: Double = 0.8) -> (app: App, score: Double)? {
        let words = spoken.split(whereSeparator: { $0 == " " }).map(String.init)
        guard !words.isEmpty else { return nil }
        // Inflection sits on the last word: "visual studio kodni" → "visual studio kod".
        var forms = [spoken]
        if let last = words.last {
            for stem in PhoneticMatch.uzbekForms(last).dropFirst() {
                forms.append((words.dropLast() + [stem]).joined(separator: " "))
            }
        }
        var best: (app: App, score: Double)?
        for app in apps {
            for name in Self.namesToMatch(app.name) {
                for form in forms where PhoneticMatch.letters(form).count >= 3 {
                    let score = PhoneticMatch.similarity(form, name)
                    if score > (best?.score ?? 0) { best = (app, score) }
                }
            }
        }
        guard let best, best.score >= minimum else { return nil }
        return best
    }

    /// An installed app named somewhere in `text` ("Spotifi ochib beraman").
    func mentionedApp(in text: String, minimum: Double = 0.86) -> App? {
        let tokens = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }).map(String.init)
        var best: (app: App, score: Double)?
        for length in 1...3 {
            guard tokens.count >= length else { break }
            for start in 0...(tokens.count - length) {
                let span = tokens[start..<(start + length)]
                guard !span.contains(where: { SpeechFusion.isCommonWord($0) }) else { continue }
                let phrase = span.joined(separator: " ")
                guard PhoneticMatch.letters(phrase).count >= 4,
                      let match = bestMatch(for: phrase, minimum: minimum),
                      match.score > (best?.score ?? 0) else { continue }
                best = match
            }
        }
        return best?.app
    }

    /// "Google Chrome" also answers to "Chrome", "System Settings" to "Settings".
    static func namesToMatch(_ name: String) -> [String] {
        var names = [name]
        for prefix in ["Google ", "Microsoft ", "Adobe ", "Apple ", "System ", "Visual Studio "] where name.hasPrefix(prefix) {
            let rest = String(name.dropFirst(prefix.count))
            if rest.count >= 3 { names.append(rest) }
        }
        return names
    }

    private static func scan() -> [App] {
        let fileManager = FileManager.default
        let roots = [
            "/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
            NSHomeDirectory() + "/Applications"
        ]
        var apps: [App] = [App(name: "Finder", url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))]
        var seen: Set<String> = ["finder"]
        for root in roots {
            guard let items = try? fileManager.contentsOfDirectory(atPath: root) else { continue }
            for item in items where item.hasSuffix(".app") {
                let name = String(item.dropLast(4))
                guard seen.insert(name.lowercased()).inserted else { continue }
                apps.append(App(name: name, url: URL(fileURLWithPath: root).appendingPathComponent(item)))
            }
        }
        return apps
    }
}

/// Joins what the Uzbek recognizer and the English recognizer heard.
///
/// People here mix languages in one breath: "Spotify'ni och", "Back in Black
/// qo'shig'ini qo'y". The Uzbek model gets the Uzbek right and the English
/// names wrong; Apple's English model does the opposite. The fused text keeps
/// the Uzbek sentence and borrows the English spelling of the names.
enum SpeechFusion {
    struct Result: Equatable, Sendable {
        /// What to act on.
        var text: String
        /// The other recognizer's hearing, for the AI to cross-check names.
        var alternate: String?
        /// Which hearing led: "uzbek+english", "uzbek", "english".
        var source: String
        var corrections: [String]
    }

    static func fuse(
        local: String?,
        apple: String,
        appleConfidence: Float,
        knownNames: [String] = InstalledAppCatalog.shared.spokenNames
    ) -> Result {
        let localText = (local ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let appleText = apple.trimmingCharacters(in: .whitespacesAndNewlines)
        if localText.isEmpty {
            return Result(text: appleText, alternate: nil, source: "english", corrections: [])
        }
        if appleText.isEmpty {
            return Result(text: localText, alternate: nil, source: "uzbek", corrections: [])
        }

        // English speech: the Uzbek model turns "Open Spotify" into "opanis bot".
        if !looksUzbek(localText), appleConfidence >= 0.5 || isEnglishCommand(appleText) {
            return Result(text: appleText, alternate: localText, source: "english", corrections: [])
        }

        let corrected = borrowNames(into: localText, from: appleText, knownNames: knownNames)
        return Result(
            text: corrected.text,
            alternate: appleText,
            source: corrected.changes.isEmpty ? "uzbek" : "uzbek+english",
            corrections: corrected.changes
        )
    }

    /// Replaces spans of the Uzbek hearing that sound like a span of the
    /// English hearing ("backin bilak" → "Back in Black", "spotfayni" →
    /// "Spotify'ni"), keeping Uzbek case endings.
    static func borrowNames(into local: String, from apple: String, knownNames: [String] = []) -> (text: String, changes: [String]) {
        // A name Apple heard that is also an installed app ("Spotify") is
        // strong evidence, so it may match a looser Uzbek spelling.
        let known = Set(knownNames.map(PhoneticMatch.letters))
        let localTokens = local.split(separator: " ").map(String.init)
        let appleTokens = apple
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" })
            .map(String.init)
        guard !localTokens.isEmpty, !appleTokens.isEmpty else { return (local, []) }

        var appleSpans: [String] = []
        for length in 1...3 where appleTokens.count >= length {
            for start in 0...(appleTokens.count - length) {
                let span = appleTokens[start..<(start + length)]
                // A span made of filler words carries no name.
                guard span.contains(where: { !isCommonWord($0) }) else { continue }
                appleSpans.append(span.joined(separator: " "))
            }
        }

        var output: [String] = []
        var changes: [String] = []
        var index = 0
        while index < localTokens.count {
            var replaced = false
            for length in stride(from: min(3, localTokens.count - index), through: 1, by: -1) {
                let span = Array(localTokens[index..<(index + length)])
                guard !span.contains(where: { isCommonWord(trimPunctuation($0)) }) else { continue }
                let lastWord = trimPunctuation(span[span.count - 1])
                let bodies: [(text: String, suffix: String)] = {
                    let head = span.dropLast().map(trimPunctuation)
                    var options = [((head + [lastWord]).joined(separator: " "), "")]
                    for split in PhoneticMatch.uzbekSplits(lastWord.lowercased()) {
                        options.append(((head + [split.stem]).joined(separator: " "), split.suffix))
                    }
                    return options
                }()

                var best: (name: String, suffix: String, score: Double)?
                for body in bodies {
                    let bodyKey = PhoneticMatch.key(body.text)
                    guard bodyKey.count >= 3, PhoneticMatch.letters(body.text).count >= 4 else { continue }
                    for name in appleSpans {
                        let nameKey = PhoneticMatch.key(name)
                        guard nameKey.count >= 3 else { continue }
                        let score = PhoneticMatch.similarity(body.text, name)
                        let needed = known.contains(PhoneticMatch.letters(name)) ? 0.78 : 0.86
                        if score >= needed, score > (best?.score ?? 0) {
                            best = (name, body.suffix, score)
                        }
                    }
                }
                guard let best else { continue }
                let original = span.joined(separator: " ")
                let trailing = String(span[span.count - 1].reversed().prefix(while: { $0.isPunctuation }).reversed())
                let replacement = best.name + (best.suffix.isEmpty ? "" : "'" + best.suffix) + trailing
                if PhoneticMatch.letters(original) != PhoneticMatch.letters(replacement) {
                    changes.append("\(original) → \(replacement)")
                }
                output.append(replacement)
                index += length
                replaced = true
                break
            }
            if !replaced {
                output.append(localTokens[index])
                index += 1
            }
        }
        return (output.joined(separator: " "), changes)
    }

    /// Uzbek words, endings or spelling in the Uzbek hearing.
    static func looksUzbek(_ text: String) -> Bool {
        if SpokenLanguage.looksUzbekLatin(text) { return true }
        let words = StringNormalizer.normalize(text)
            .replacingOccurrences(of: "’", with: "'")
            .split(separator: " ")
            .map(String.init)
        if words.contains(where: { uzbekCommandWords.contains($0) }) { return true }
        // Case endings on longer words: "telegramga", "sozlamalarni", "youtubedan".
        let endings = ["ni", "ga", "dan", "ning", "dagi", "larni", "lari"]
        if words.contains(where: { word in word.count >= 5 && endings.contains { word.hasSuffix($0) } }) { return true }
        // o' and g' inside a word only occur in Uzbek.
        return text.range(of: #"[oOgG]['’ʻ‘]\p{L}{2,}"#, options: .regularExpression) != nil
    }

    /// "Open Spotify", "play Back in Black": a short English command.
    static func isEnglishCommand(_ text: String) -> Bool {
        let words = StringNormalizer.normalize(text).split(separator: " ")
        guard let first = words.first, words.count <= 8 else { return false }
        let verbs: Set<String> = ["open", "launch", "start", "play", "close", "quit", "search", "find", "show", "go", "click", "type", "pause", "stop", "turn"]
        return verbs.contains(String(first))
    }

    static func isCommonWord(_ word: String) -> Bool {
        let normalized = StringNormalizer.normalize(word).replacingOccurrences(of: "’", with: "'")
        return commonWords.contains(normalized) || uzbekCommandWords.contains(normalized)
    }

    private static func trimPunctuation(_ word: String) -> String {
        word.trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'’")))
    }

    /// Uzbek command verbs and question words that never name anything.
    static let uzbekCommandWords: Set<String> = [
        "och", "ochib", "ochgin", "oching", "ochsang", "ochchi", "ochvor", "ochil", "yop", "yopib", "yoping", "kir", "kiring",
        "chiq", "chiqar", "qo'y", "qoy", "qo'yib", "qo'ying", "qo'ygin", "ber", "bering", "bergin", "bos", "bosing", "bosib",
        "top", "toping", "topib", "qidir", "qidiring", "yoz", "yozing", "yozib", "o'chir", "o'chiring", "yoq", "yoqing",
        "ishga", "tushir", "tushiring", "ko'rsat", "ko'rsating", "ayt", "aytib", "qil", "qiling", "kerak", "menga", "iltimos",
        "qani", "qayerda", "qayer", "nima", "qanday", "qaysi", "nega", "uni", "buni", "shuni", "shu", "bu", "va", "ham",
        "ichida", "ichidan", "dan", "ga", "ni", "qo'shiq", "qo'shig'ini", "qo'shiqni", "musiqa", "musiqani", "eshit", "ijro",
        "qanaqa", "bugun", "ertaga", "necha", "qachon", "kim", "salom", "rahmat", "yaxshi", "bor", "yo'q", "emas", "edi",
        "deb", "keyin", "oldin", "hozir", "sen", "siz", "men", "mana", "yana"
    ]

    /// Filler words of either language.
    static let commonWords: Set<String> = [
        "a", "an", "the", "and", "or", "of", "to", "in", "on", "at", "for", "with", "my", "me", "it", "is", "this", "that",
        "please", "can", "you", "open", "play", "start", "launch", "go", "app", "application", "song", "music", "watch",
        "about", "notch", "now", "up", "down", "i", "i'll", "will", "let", "here", "there", "what", "how", "where",
        "opening", "playing", "search", "find", "show"
    ]
}
