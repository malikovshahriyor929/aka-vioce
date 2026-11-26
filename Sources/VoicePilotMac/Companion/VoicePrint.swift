import Foundation

/// How sure the voice print must be before it accepts a voice.
enum VoicePrintStrictness: String, CaseIterable, Identifiable {
    case relaxed = "Relaxed"
    case normal = "Normal"
    case strict = "Strict"

    var id: String { rawValue }

    var offset: Double {
        switch self {
        case .relaxed: -0.08
        case .normal: 0
        case .strict: 0.08
        }
    }
}

/// The user's voice print: the average speaker fingerprint of a few
/// recordings of them. Requests are only acted on when the voice sounds like
/// that print, so videos, music and other people in the room are ignored.
///
/// The print never leaves the Mac; it is a list of 256 numbers stored in
/// Application Support, readable only by this user.
@MainActor
final class VoicePrint: ObservableObject {
    struct Stored: Codable, Equatable {
        var embedding: [Float]
        /// How alike the enrollment recordings were to each other (0...1).
        var consistency: Double
        var created: Date
    }

    enum Verdict: Equatable {
        case accepted(Double)
        case rejected(Double)
        /// No print, no model, or too little audio: the check is skipped.
        case skipped(String)

        var allows: Bool {
            if case .rejected = self { return false }
            return true
        }
    }

    static let shared = VoicePrint()
    static let samplesNeeded = 3
    static let phrases = [
        "Hey VoicePilot, open Spotify and play some music for me.",
        "Where is the share button on this page? Point at it, please.",
        "Click the first result, then scroll down a little."
    ]

    @Published private(set) var stored: Stored?
    @Published private(set) var samples: [[Float]] = []
    @Published private(set) var isRecording = false
    @Published private(set) var level: Float = 0
    @Published private(set) var status = ""

    private let recorder = PushToTalkRecorder()
    private let fileURL: URL

    init(fileURL: URL = NaturalVoiceService.directory.appendingPathComponent("voiceprint.json")) {
        self.fileURL = fileURL
        stored = Self.load(from: fileURL)
        recorder.onLevel = { [weak self] value in self?.level = value }
    }

    var isEnrolled: Bool { stored != nil }
    var isAvailable: Bool { NaturalVoiceService.shared.isInstalled && NaturalVoiceService.hasSpeakerModel }

    /// Score a voice must reach. Starts from how alike the user's own
    /// recordings were, so a print from a noisy room is not too strict.
    func threshold(strictness: VoicePrintStrictness) -> Double {
        Self.threshold(consistency: stored?.consistency ?? 0.68, strictness: strictness)
    }

    nonisolated static func threshold(consistency: Double, strictness: VoicePrintStrictness) -> Double {
        // Measured here: two halves of one person's recording score ~0.68,
        // that person against a synthetic voice ~0.44. A threshold a bit
        // below the user's own consistency keeps them in and others out.
        let base = min(0.55, max(0.35, consistency - 0.15))
        return base + strictness.offset
    }

    nonisolated static func similarity(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0
        for index in a.indices {
            dot += a[index] * b[index]
            normA += a[index] * a[index]
            normB += b[index] * b[index]
        }
        guard normA > 0, normB > 0 else { return 0 }
        return Double(dot / (normA.squareRoot() * normB.squareRoot()))
    }

    /// The normalized average of several prints, and how alike they are to
    /// each other (mean pairwise similarity).
    nonisolated static func combine(_ embeddings: [[Float]]) -> (embedding: [Float], consistency: Double)? {
        guard let first = embeddings.first, !first.isEmpty, embeddings.allSatisfy({ $0.count == first.count }) else { return nil }
        var sum = [Float](repeating: 0, count: first.count)
        for embedding in embeddings {
            for index in embedding.indices { sum[index] += embedding[index] }
        }
        let norm = sum.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard norm > 0 else { return nil }
        let centroid = sum.map { $0 / norm }
        var pairs: [Double] = []
        for i in embeddings.indices {
            for j in embeddings.indices where j > i {
                pairs.append(similarity(embeddings[i], embeddings[j]))
            }
        }
        let consistency = pairs.isEmpty ? 1 : pairs.reduce(0, +) / Double(pairs.count)
        return (centroid, consistency)
    }

    // MARK: - Checking a request

    func verify(wav: Data?, duration: TimeInterval, strictness: VoicePrintStrictness) async -> Verdict {
        guard let stored else { return .skipped("no voice print") }
        guard isAvailable else { return .skipped("voice-print model not installed") }
        guard let wav, duration >= 0.7 else { return .skipped("too short to check") }
        do {
            let embedding = try await NaturalVoiceService.shared.embed(wav: wav)
            let score = Self.similarity(embedding, stored.embedding)
            return score >= threshold(strictness: strictness) ? .accepted(score) : .rejected(score)
        } catch {
            return .skipped(error.localizedDescription)
        }
    }

    // MARK: - Enrollment

    /// Records one enrollment phrase for `seconds`, then fingerprints it.
    func recordSample(seconds: Double = 4.5) async {
        guard !isRecording else { return }
        guard isAvailable else {
            status = "Install the natural voices first; the voice print uses the same local engine."
            return
        }
        do {
            try recorder.start(useAppleSpeech: false, captureWAV: true, localeIdentifier: "en_US")
        } catch {
            status = error.localizedDescription
            return
        }
        isRecording = true
        status = "Recording... read the sentence out loud."
        try? await Task.sleep(for: .seconds(seconds))
        let capture = await recorder.finish()
        isRecording = false
        level = 0
        guard let wav = capture.wav, capture.peakLevel >= 0.2 else {
            status = "I couldn't hear you. Speak a little louder and try again."
            return
        }
        do {
            let embedding = try await NaturalVoiceService.shared.embed(wav: wav)
            samples.append(embedding)
            if samples.count >= Self.samplesNeeded {
                finishEnrollment()
            } else {
                status = "Got it (\(samples.count) of \(Self.samplesNeeded)). Next sentence."
            }
        } catch {
            status = "Could not read the recording: \(error.localizedDescription)"
        }
    }

    /// Records a few seconds and reports how much it sounds like the print.
    func test(strictness: VoicePrintStrictness, seconds: Double = 3) async {
        guard !isRecording, isEnrolled else { return }
        do {
            try recorder.start(useAppleSpeech: false, captureWAV: true, localeIdentifier: "en_US")
        } catch {
            status = error.localizedDescription
            return
        }
        isRecording = true
        status = "Say anything..."
        try? await Task.sleep(for: .seconds(seconds))
        let capture = await recorder.finish()
        isRecording = false
        level = 0
        let verdict = await verify(wav: capture.wav, duration: capture.duration, strictness: strictness)
        let needed = Int((threshold(strictness: strictness) * 100).rounded())
        switch verdict {
        case .accepted(let score): status = "That's you: match \(Int((score * 100).rounded()))% (needs \(needed)%)."
        case .rejected(let score): status = "Not recognised: match \(Int((score * 100).rounded()))% (needs \(needed)%)."
        case .skipped(let reason): status = "Could not check: \(reason)."
        }
    }

    func restartEnrollment() {
        samples = []
        status = ""
    }

    func delete() {
        samples = []
        stored = nil
        try? FileManager.default.removeItem(at: fileURL)
        status = "Voice print deleted."
    }

    private func finishEnrollment() {
        guard let combined = Self.combine(samples) else {
            status = "Could not build the voice print. Try again."
            samples = []
            return
        }
        let print = Stored(embedding: combined.embedding, consistency: combined.consistency, created: Date())
        do {
            try save(print)
            stored = print
            samples = []
            status = "Voice print saved (consistency \(Int((combined.consistency * 100).rounded()))%). VoicePilot now answers only your voice."
            SpeechLogStore.shared.append("Voice print enrolled, consistency \(String(format: "%.2f", combined.consistency))")
        } catch {
            status = "Could not save the voice print: \(error.localizedDescription)"
        }
    }

    private func save(_ print: Stored) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(print)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private static func load(from url: URL) -> Stored? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Stored.self, from: data)
    }
}
