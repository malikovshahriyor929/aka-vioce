import AVFoundation
import Foundation
import NaturalLanguage

/// Reads companion replies aloud. Uzbek goes through the local Uzbek voice
/// when that service answers; everything else, and Uzbek when the service is
/// down, uses the best installed macOS voice for the reply's language.
@MainActor
final class ReplySpeaker: NSObject {
    var onFinish: (() -> Void)?
    private(set) var isSpeaking = false
    /// Voice the user picked per language prefix ("en", "ru"); missing or
    /// uninstalled means the best installed voice.
    var preferredVoices: [String: String] = [:]
    /// Speaking speed multiplier chosen in Settings.
    var rateMultiplier: Float = 1.0

    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var playerDelegate: PlayerDelegate?
    private var currentUtterance: ObjectIdentifier?
    private var generation = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, localService: LocalVoiceService?) {
        stop()
        let clean = Self.speakable(text)
        guard !clean.isEmpty else { return }
        generation &+= 1
        let generation = generation
        isSpeaking = true

        let language = SpokenLanguage.detect(clean)
        guard language == .uzbek, let localService else {
            speakWithSystemVoice(clean, language: language)
            return
        }
        Task { [weak self] in
            do {
                let audio = try await localService.synthesize(clean)
                guard let self, self.generation == generation, self.isSpeaking else { return }
                self.play(audio, generation: generation, fallbackText: clean)
            } catch {
                guard let self, self.generation == generation, self.isSpeaking else { return }
                self.speakWithSystemVoice(clean, language: language)
            }
        }
    }

    func stop() {
        generation &+= 1
        isSpeaking = false
        currentUtterance = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        player?.stop()
        player = nil
        playerDelegate = nil
    }

    private func play(_ audio: Data, generation: Int, fallbackText: String) {
        guard let made = try? AVAudioPlayer(data: audio) else {
            speakWithSystemVoice(fallbackText, language: .uzbek)
            return
        }
        let delegate = PlayerDelegate { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == generation else { return }
                self.finish()
            }
        }
        made.delegate = delegate
        player = made
        playerDelegate = delegate
        if !made.play() {
            speakWithSystemVoice(fallbackText, language: .uzbek)
        }
    }

    private func speakWithSystemVoice(_ text: String, language: SpokenLanguage) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice(for: language)
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 1.04 * rateMultiplier)
        utterance.prefersAssistiveTechnologySettings = false
        currentUtterance = ObjectIdentifier(utterance)
        synthesizer.speak(utterance)
    }

    fileprivate func utteranceEnded(_ identifier: ObjectIdentifier) {
        guard identifier == currentUtterance else { return }
        currentUtterance = nil
        finish()
    }

    private func finish() {
        guard isSpeaking else { return }
        isSpeaking = false
        player = nil
        playerDelegate = nil
        onFinish?()
    }

    // MARK: - Voices

    func voice(for language: SpokenLanguage) -> AVSpeechSynthesisVoice? {
        if let chosen = preferredVoices[language.voiceLanguagePrefix], !chosen.isEmpty,
           let voice = AVSpeechSynthesisVoice(identifier: chosen) {
            return voice
        }
        return Self.bestVoice(for: language)
    }

    /// Speaks a short sample so a voice can be judged before choosing it.
    func preview(language: SpokenLanguage, localService: LocalVoiceService?) {
        let sample: String
        switch language {
        case .uzbek: sample = "Salom! Men VoicePilot. Ekraningizni ko'rib, kerakli tugmani ko'rsatib beraman."
        case .russian: sample = "Привет! Я VoicePilot. Я вижу ваш экран и покажу, куда нажать."
        default: sample = "Hi! I'm VoicePilot. I can see your screen and show you exactly where to click."
        }
        speak(sample, localService: language == .uzbek ? localService : nil)
    }

    static func bestVoice(for language: SpokenLanguage) -> AVSpeechSynthesisVoice? {
        let options = voiceOptions(languagePrefix: language.voiceLanguagePrefix, preferredRegion: language.preferredRegion)
        return options.first.flatMap { AVSpeechSynthesisVoice(identifier: $0.id) }
            ?? AVSpeechSynthesisVoice(language: language.preferredRegion)
            ?? AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
    }

    struct VoiceOption: Identifiable, Hashable {
        let id: String
        let name: String
        let language: String
        let label: String
        let score: Int
    }

    /// Installed voices for a language, best first: Premium, then Siri and
    /// Enhanced, then standard; the robotic classic voices come last.
    static func voiceOptions(languagePrefix: String, preferredRegion: String? = nil) -> [VoiceOption] {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix(languagePrefix) && !$0.voiceTraits.contains(.isNoveltyVoice)
                && !$0.identifier.contains("eloquence")
        }
        let compactNames = Set(voices.filter { !$0.identifier.contains("super-compact") }.map { "\($0.language)|\($0.name)" })
        return voices.compactMap { voice -> VoiceOption? in
            let isSuperCompact = voice.identifier.contains("super-compact")
            if isSuperCompact, compactNames.contains("\(voice.language)|\(voice.name)") { return nil }
            let isSiri = voice.identifier.contains(".siri.")
            let isClassic = voice.identifier.contains("speech.synthesis.voice")
            let kind: String
            switch voice.quality {
            case .premium: kind = "Premium"
            case .enhanced: kind = isSiri ? "Siri" : "Enhanced"
            default: kind = isClassic ? "Classic" : "Standard"
            }
            var score = voice.quality.rawValue * 10
            if isSiri { score += 3 }
            if isClassic { score -= 20 }
            if isSuperCompact { score -= 1 }
            if voice.language == preferredRegion { score += 1 }
            let name = isSiri && voice.name.hasPrefix("Voice") ? "Siri \(voice.name)" : voice.name
            return VoiceOption(id: voice.identifier, name: name, language: voice.language, label: "\(name) — \(kind), \(voice.language)", score: score)
        }
        .sorted { $0.score == $1.score ? $0.name < $1.name : $0.score > $1.score }
    }

    /// Strips things a voice should not read: markdown, links, and stray
    /// symbols the model may have added despite instructions.
    nonisolated static func speakable(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
            // Element numbers and screen coordinates are not for reading aloud.
            .replacingOccurrences(of: #"\s*(\[\d+\]|\(?\d{2,4}\s*,\s*\d{2,4}\)?\s*(da|at|px)?)(?=[\s.,!?]|$)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[*_#`>|~\[\]]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*,\s*([.!?])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension ReplySpeaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let identifier = ObjectIdentifier(utterance)
        Task { @MainActor in self.utteranceEnded(identifier) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let identifier = ObjectIdentifier(utterance)
        Task { @MainActor in self.utteranceEnded(identifier) }
    }
}

private final class PlayerDelegate: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    private let onFinish: @Sendable () -> Void

    init(onFinish: @escaping @Sendable () -> Void) {
        self.onFinish = onFinish
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        onFinish()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        onFinish()
    }
}

/// Which language a reply (or a request) is in, for picking a voice.
enum SpokenLanguage: Equatable, Sendable {
    case uzbek
    case russian
    case english
    case other(String)

    var voiceLanguagePrefix: String {
        switch self {
        case .uzbek: "uz"
        case .russian: "ru"
        case .english: "en"
        case .other(let code): code
        }
    }

    var preferredRegion: String {
        switch self {
        case .uzbek: "uz-UZ"
        case .russian: "ru-RU"
        case .english: "en-US"
        case .other(let code): code
        }
    }

    static func detect(_ text: String) -> SpokenLanguage {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return .english }
        let cyrillic = letters.filter { (0x0400...0x04FF).contains($0.value) }
        if Double(cyrillic.count) / Double(letters.count) > 0.3 {
            let uzbekCyrillic: Set<Character> = ["ў", "қ", "ғ", "ҳ", "Ў", "Қ", "Ғ", "Ҳ"]
            return text.contains(where: uzbekCyrillic.contains) ? .uzbek : .russian
        }
        if looksUzbekLatin(text) { return .uzbek }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage else { return .english }
        // NaturalLanguage has no Uzbek model and files Uzbek Latin under
        // Turkic neighbours; Turkish spelling (ş, ç, ğ, ı, ö, ü) tells them apart.
        let turkicGuesses: Set<String> = ["tr", "az", "tk", "uz", "kk", "ky"]
        if turkicGuesses.contains(language.rawValue), !hasTurkishLetters(text) {
            return .uzbek
        }
        switch language {
        case .english: return .english
        case .russian: return .russian
        default: return .other(language.rawValue)
        }
    }

    private static func hasTurkishLetters(_ text: String) -> Bool {
        text.contains { "şçğıöüİŞÇĞÖÜ".contains($0) }
    }

    static func looksUzbekLatin(_ text: String) -> Bool {
        let lowered = " " + text.lowercased()
            .replacingOccurrences(of: "ʻ", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "ʼ", with: "'")
            .replacingOccurrences(of: "o'clock", with: "") + " "
        let markers = [
            " va ", "uchun", "bilan", " bu ", " shu ", "qiling", "bosing", "bosib", "kerak", " emas",
            " yoki", "mana", "qanday", " nima", "tugma", "oching", " bor ", " yo'q", "sizga", " men ", " siz ",
            "ekran", "qayer", "yordam", " ham ", "keyin", "hozir", "beraman", "qilaman", "bajar", "sozlama", "saqla",
            "odatda", "joylash", "ko'rsat", "papka", "o'zingiz", "chap tomon", "o'ng tomon", "yuqori", "pastki"
        ]
        var score = markers.reduce(0) { $0 + (lowered.contains($1) ? 1 : 0) }
        // o' and g' inside words (ko'rsat, bo'lim, to'g'ri) are distinctly Uzbek.
        if lowered.range(of: #"\p{L}[og]'\p{L}|\s[og]'\p{L}"#, options: .regularExpression) != nil { score += 2 }
        let words = lowered.split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        let strongWords: Set<String> = [
            "och", "yop", "qil", "qiling", "ber", "bos", "bosing", "uni", "buni", "shuni", "qayerda", "qayerdan",
            "nima", "qanday", "menga", "kerak", "qo'y", "ko'rsat", "yoz", "qidir", "saqla", "tugmasi", "tugmani"
        ]
        score += Set(words).intersection(strongWords).count
        // Present-continuous and progressive verb endings are unmistakable.
        let verbEndings = ["yapman", "yapmiz", "yapsiz", "yapti", "moqda", "moqdaman", "ayapman"]
        let verbHits = words.filter { word in word.count >= 6 && verbEndings.contains { word.hasSuffix($0) } }.count
        score += verbHits
        // Agglutinative endings (-lar, -ning, -dagi, -gan, -ingiz…) stack up
        // quickly in Uzbek and rarely in English.
        let suffixes = ["lar", "larni", "ning", "dagi", "sida", "gan", "ingiz", "moqda", "yapman", "yapti", "ladi", "ini", "sini", "dan"]
        let suffixHits = words.filter { word in word.count >= 5 && suffixes.contains { word.hasSuffix($0) } }.count
        if suffixHits >= 2 { score += 1 }
        if suffixHits >= 3 { score += 1 }
        if score >= 2 { return true }
        return score >= 1 && words.count <= 4 && (!Set(words).intersection(strongWords).isEmpty || verbHits > 0)
    }
}
