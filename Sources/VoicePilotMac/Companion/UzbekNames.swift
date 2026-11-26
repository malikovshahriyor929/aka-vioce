import AppKit
import Contacts
import Foundation
import Speech

/// Uzbek names English speech recognition does not know: people, artists,
/// places. Built in, plus names seen on screen and (if allowed) Contacts.
enum UzbekNames {
    static let firstNames = [
        // Male
        "Abdulla", "Abdurahmon", "Abdulaziz", "Abror", "Akbar", "Akmal", "Alisher", "Ali", "Anvar", "Asad", "Aziz", "Azizbek",
        "Bahodir", "Bahrom", "Bekzod", "Bobur", "Botir", "Bunyod", "Davron", "Diyor", "Doniyor", "Dostonbek", "Elbek", "Elyor",
        "Eldor", "Farhod", "Farrux", "Fazliddin", "Hasan", "Husan", "Ibrohim", "Ilhom", "Islom", "Ismoil", "Jahongir", "Jamshid",
        "Javlon", "Javohir", "Jasur", "Jaloliddin", "Kamol", "Komil", "Laziz", "Mansur", "Mirjalol", "Mirzo", "Muhammad",
        "Muhammadali", "Muhammadyusuf", "Murod", "Nodir", "Nodirbek", "Nurbek", "Nuriddin", "Odil", "Otabek", "Oybek", "Ozod",
        "Rahim", "Ravshan", "Rustam", "Sanjar", "Sardor", "Sarvar", "Sherzod", "Shahriyor", "Shahzod", "Shavkat", "Shohruh",
        "Shoxrux", "Shuhrat", "Sirojiddin", "Sobir", "Temur", "Timur", "Ulug'bek", "Umid", "Umar", "Usmon", "Xurshid", "Yusuf",
        "Zafar", "Zokir", "Zoir", "Jo'rabek", "Behruz", "Dilshod", "Farid", "G'ayrat", "Mirshod", "Nozim", "Otabek", "Sanjarbek",
        "Shamsiddin", "Sukhrob", "Suhrob", "Ulmas", "Xusan", "Yahyo", "Asadbek", "Ilyos", "Muhriddin", "Nurmuhammad", "Bekhruz",
        // Female
        "Aziza", "Barno", "Barchinoy", "Charos", "Dildora", "Dilfuza", "Dilnoza", "Dilorom", "Dilrabo", "Durdona", "Feruza",
        "Gavhar", "Gulchehra", "Gulnora", "Gulnoza", "Gulsanam", "Gulshan", "Hilola", "Iroda", "Kamola", "Laylo", "Lola",
        "Madina", "Malika", "Mahliyo", "Marjona", "Mohinur", "Mohira", "Munira", "Munisa", "Mushtariy", "Nargiza", "Nasiba",
        "Nigora", "Nilufar", "Nodira", "Nozima", "Oydin", "Oysha", "Rayhona", "Robiya", "Rushana", "Sabina", "Sadoqat",
        "Sevara", "Sevinch", "Shahlo", "Shahnoza", "Shaxnoza", "Shohista", "Sitora", "Umida", "Xadicha", "Xurshida", "Yulduz",
        "Zarina", "Zebo", "Zilola", "Ziyoda", "Zuhra", "Dilshoda", "Farangiz", "Gulhayo", "Maftuna", "Mohlaroyim", "Nafisa",
        "Ozoda", "Parizoda", "Saida", "Shoira", "Zarnigor", "Kumush", "Muattar", "Nigina", "Rano", "Ruxsora", "Sarvinoz", "Sojida"
    ]

    static let surnames = [
        "Karimov", "Karimova", "Rahimov", "Rahimova", "Aliyev", "Aliyeva", "Usmonov", "Usmonova", "Yusupov", "Yusupova",
        "Tursunov", "Tursunova", "Ismoilov", "Ismoilova", "Abdullayev", "Abdullayeva", "Nazarov", "Nazarova", "Sobirov",
        "Sobirova", "Qodirov", "Qodirova", "Ergashev", "Ergasheva", "Xolmatov", "Xolmatova", "Mirzayev", "Mirzayeva",
        "Saidov", "Saidova", "Hasanov", "Hasanova", "Rustamov", "Rustamova", "Jo'rayev", "Jo'rayeva", "Malikov", "Malikova",
        "Toshmatov", "Toshmatova", "Umarov", "Umarova", "Normatov", "Normatova", "Sultonov", "Sultonova", "Qosimov",
        "Qosimova", "Raximov", "Raximova", "Nurmatov", "Nurmatova", "Ahmedov", "Ahmedova", "Mahmudov", "Mahmudova"
    ]

    static let artists = [
        "Yulduz Usmonova", "Sherali Jo'rayev", "Shahzoda", "Ozodbek Nazarbekov", "Lola Yuldasheva", "Rayhon", "Sevara Nazarxon",
        "Jaloliddin Ahmadaliyev", "Ulug'bek Rahmatullayev", "Sardor Rahimxon", "Xamdam Sobirov", "Munisa Rizayeva",
        "Shohruhxon", "Yulduz Turdiyeva", "Kumush Razzoqova", "Benom", "Konsta", "Ziyoda", "Dildora Niyozova", "Feruza Jumaniyozova",
        "Botir Qodirov", "Muhriddin Holiqov", "Abdurashid Yo'ldoshev", "Nasiba Abdullayeva", "Sevinch Mo'minova", "Jasur Umirov",
        "Ozoda Nursaidova", "Bojalar", "Kozim Qayumov", "Mahmud Namozov", "Dilnoza Ismiyaminova", "Shoxrux Mirzo"
    ]

    static let places = [
        "Toshkent", "Tashkent", "Samarqand", "Buxoro", "Xiva", "Farg'ona", "Andijon", "Namangan", "Qarshi", "Termiz", "Nukus",
        "Navoiy", "Jizzax", "Guliston", "Urganch", "Chilonzor", "Yunusobod", "Mirzo Ulug'bek", "Sergeli", "Olmazor", "Yakkasaroy",
        "Shayxontohur", "Chorsu", "Amir Temur", "Uchtepa", "Bektemir", "Qo'qon", "Marg'ilon", "Chirchiq", "Olmaliq"
    ]

    static var all: [String] { firstNames + surnames + artists + places }

    /// Uzbek Latin spelling → X-SAMPA phonemes for Apple's custom speech
    /// model. Uzbek is written as it sounds, so letter rules are enough.
    static func pronunciation(_ name: String) -> String {
        var text = name.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "ʻ", with: "'")
            .replacingOccurrences(of: "ʼ", with: "'")
        let digraphs: [(String, String)] = [("o'", "oU"), ("g'", "g"), ("sh", "S"), ("ch", "tS"), ("ng", "N"), ("kh", "h")]
        var phonemes: [String] = []
        while !text.isEmpty {
            if let match = digraphs.first(where: { text.hasPrefix($0.0) }) {
                phonemes.append(match.1)
                text.removeFirst(match.0.count)
                continue
            }
            let letter = text.removeFirst()
            switch letter {
            case "a": phonemes.append("A")
            case "o": phonemes.append("O")
            case "e": phonemes.append("E")
            case "i": phonemes.append("i")
            case "u": phonemes.append("u")
            case "j": phonemes.append("dZ")
            case "y": phonemes.append("j")
            case "q": phonemes.append("k")
            case "x": phonemes.append("h")
            case "c": phonemes.append("k")
            case "w": phonemes.append("v")
            case " ", "-", "'": continue
            default:
                if letter.isLetter, letter.isASCII { phonemes.append(String(letter)) }
            }
        }
        return phonemes.joined(separator: " ")
    }
}

/// Every name VoicePilot should recognise right now.
@MainActor
final class NameLexicon {
    static let shared = NameLexicon()

    private(set) var contactNames: [String] = []
    private var screenNames: [(name: String, seen: Date)] = []

    /// Contacts first (most likely to be said), then recent screen names,
    /// then the built-in list.
    var names: [String] {
        var seen = Set<String>()
        let recent = screenNames.filter { Date().timeIntervalSince($0.seen) < 86_400 }.map(\.name)
        return (contactNames + recent + UzbekNames.all).filter { seen.insert($0.lowercased()).inserted }
    }

    /// Loads names from Contacts (asks for permission the first time).
    func loadContacts() async -> Bool {
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .denied || status == .restricted { return false }
        if status == .notDetermined {
            guard (try? await store.requestAccess(for: .contacts)) == true else { return false }
        }
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey] as [CNKeyDescriptor]
        let found: [String] = await Task.detached {
            var names: [String] = []
            let request = CNContactFetchRequest(keysToFetch: keys)
            try? store.enumerateContacts(with: request) { contact, _ in
                let full = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                for name in [full, contact.givenName, contact.nickname] where name.count >= 2 {
                    names.append(name)
                }
            }
            return names
        }.value
        var seen = Set<String>()
        contactNames = found.filter { seen.insert($0.lowercased()).inserted }.prefix(600).map { $0 }
        SpeechLogStore.shared.append("Names: \(contactNames.count) names from Contacts")
        return true
    }

    /// Remembers people's names seen on screen (a chat list, an email).
    func noteScreen(_ snapshot: ScreenSnapshot) {
        let candidates = snapshot.elements.map(\.label).filter(Self.looksLikePersonName)
        for name in candidates.prefix(40) where !screenNames.contains(where: { $0.name == name }) {
            screenNames.append((name, Date()))
        }
        if screenNames.count > 80 { screenNames.removeFirst(screenNames.count - 80) }
    }

    /// "Dilnoza Karimova", "Ali": one to three capitalised words that are
    /// not ordinary English words.
    static func looksLikePersonName(_ label: String) -> Bool {
        let words = label.split(separator: " ").map(String.init)
        guard (1...3).contains(words.count), label.count <= 40 else { return false }
        guard words.allSatisfy({ word in
            guard let first = word.first, first.isUppercase, word.count >= 2 else { return false }
            return word.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }
        }) else { return false }
        return words.contains { !EnglishWords.isWord($0) }
    }
}

/// Whether a word is ordinary English, using the system spell checker.
@MainActor
enum EnglishWords {
    private static var cache: [String: Bool] = [:]

    static func isWord(_ word: String) -> Bool {
        let key = word.lowercased()
        if let known = cache[key] { return known }
        let range = NSSpellChecker.shared.checkSpelling(of: key, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        let valid = range.location == NSNotFound
        if cache.count > 5_000 { cache.removeAll() }
        cache[key] = valid
        return valid
    }
}

/// Fixes Uzbek names the English recognizer misheard ("Dylan Oza" →
/// "Dilnoza"), by sound, never touching ordinary English words.
@MainActor
enum NameCorrector {
    struct Result: Equatable {
        var text: String
        var fixes: [String]
    }

    /// `hint`: a second hearing tuned to the names (Apple's on-device model
    /// with VoicePilot's name list), whose names win when they sound alike.
    static func correct(_ text: String, names: [String], hint: String = "") -> Result {
        var current = text
        var fixes: [String] = []
        // 1. Names the name-tuned hearing caught.
        if !hint.isEmpty {
            let lowerHint = " " + hint.lowercased() + " "
            let heard = names.filter { name in
                let lowered = name.lowercased()
                return lowered.count >= 3 && lowerHint.contains(" " + lowered + " ") && !current.lowercased().contains(lowered)
            }
            if !heard.isEmpty {
                let borrowed = SpeechFusion.borrowNames(into: current, from: heard.joined(separator: " , "), knownNames: heard)
                current = borrowed.text
                fixes += borrowed.changes
            }
        }
        // 2. Sound-alike names from the list for words that are not English.
        let tokens = current.split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return Result(text: current, fixes: fixes) }
        var output: [String] = []
        var index = 0
        while index < tokens.count {
            var replaced = false
            for length in stride(from: min(3, tokens.count - index), through: 1, by: -1) {
                let span = Array(tokens[index..<(index + length)])
                let words = span.map { $0.trimmingCharacters(in: .punctuationCharacters) }
                let phrase = words.joined(separator: " ")
                guard PhoneticMatch.letters(phrase).count >= 4,
                      !words.contains(where: { SpeechFusion.isCommonWord($0) }),
                      words.contains(where: { !EnglishWords.isWord($0) }) || length > 1 else { continue }
                var best: (name: String, score: Double)?
                for name in names where abs(name.split(separator: " ").count - length) <= 1 {
                    if PhoneticMatch.letters(name) == PhoneticMatch.letters(phrase) { best = nil; break }
                    let score = PhoneticMatch.similarity(phrase, name)
                    if score >= 0.86, score > (best?.score ?? 0) { best = (name, score) }
                }
                guard let best else { continue }
                // Only replace when the span is not already a real word sequence.
                if length > 1, words.allSatisfy({ EnglishWords.isWord($0) }), best.score < 0.93 { continue }
                let trailing = String(span[span.count - 1].reversed().prefix(while: { $0.isPunctuation }).reversed())
                output.append(best.name + trailing)
                fixes.append("\(phrase) → \(best.name)")
                index += length
                replaced = true
                break
            }
            if !replaced {
                output.append(tokens[index])
                index += 1
            }
        }
        return Result(text: output.joined(separator: " "), fixes: fixes)
    }
}

/// Apple's on-device recognizer, taught VoicePilot's names with their Uzbek
/// pronunciation. It listens next to the normal recognizer; its names are
/// borrowed into the normal transcript.
@MainActor
final class SpeechNamesModel {
    static let shared = SpeechNamesModel()

    private(set) var configuration: SFSpeechLanguageModel.Configuration?
    private var building = false

    private var directory: URL {
        NaturalVoiceService.directory.deletingLastPathComponent().appendingPathComponent("speech-names", isDirectory: true)
    }

    func build(names: [String]) async {
        guard !building, SFSpeechRecognizer.authorizationStatus() == .authorized,
              SFSpeechRecognizer(locale: Locale(identifier: "en_US"))?.supportsOnDeviceRecognition == true else { return }
        building = true
        defer { building = false }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let started = Date()
        for withPronunciations in [true, false] {
            let asset = directory.appendingPathComponent("names.bin")
            let config = SFSpeechLanguageModel.Configuration(
                languageModel: directory.appendingPathComponent("names.lm"),
                vocabulary: directory.appendingPathComponent("names.vocab")
            )
            do {
                try await Self.exportTrainingData(names: names, pronunciations: withPronunciations, to: asset)
                try await SFSpeechLanguageModel.prepareCustomLanguageModel(for: asset, clientIdentifier: "com.voicepilot.mac", configuration: config)
                configuration = config
                SpeechLogStore.shared.append(String(format: "Speech names model ready: %d names%@, %.1fs", names.count, withPronunciations ? " with pronunciations" : "", Date().timeIntervalSince(started)))
                return
            } catch {
                SpeechLogStore.shared.append("Speech names model failed\(withPronunciations ? " with pronunciations" : ""): \(error.localizedDescription)")
            }
        }
    }

    /// Builds and writes the training data off the main actor.
    nonisolated static func exportTrainingData(names: [String], pronunciations: Bool, to asset: URL) async throws {
        let data = trainingData(names: names, pronunciations: pronunciations)
        try await data.export(to: asset)
    }

    private nonisolated static func trainingData(names: [String], pronunciations: Bool) -> SFCustomLanguageModelData {
        let data = SFCustomLanguageModelData(locale: Locale(identifier: "en_US"), identifier: "com.voicepilot.names", version: "1.0")
        let templates = ["send a message to %@", "message %@", "call %@", "text %@", "open the chat with %@", "email %@",
                         "remind me to call %@", "play %@", "find %@", "%@"]
        for name in names.prefix(700) {
            for template in templates {
                data.insert(phraseCount: SFCustomLanguageModelData.PhraseCount(phrase: String(format: template, name), count: 8))
            }
            if pronunciations {
                for word in name.split(separator: " ").map(String.init) where word.count >= 3 {
                    let phonemes = UzbekNames.pronunciation(word)
                    if !phonemes.isEmpty {
                        data.insert(term: SFCustomLanguageModelData.CustomPronunciation(grapheme: word, phonemes: [phonemes]))
                    }
                }
            }
        }
        return data
    }
}
