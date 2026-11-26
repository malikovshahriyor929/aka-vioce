import Foundation
import AVFoundation

/// Client for the local-ai-voice service (Uzbek STT, planning, and TTS).
///
/// Apple Speech mishears Uzbek badly. This service runs a Uzbek-specialised
/// FastConformer model on the same machine, so nothing leaves the Mac while
/// recognition quality improves substantially.
struct LocalVoiceService {
    enum ServiceError: LocalizedError {
        case unreachable(String)
        case badStatus(Int, String)
        case emptyTranscript
        case decodingFailed(String)

        var errorDescription: String? {
            switch self {
            case .unreachable(let detail):
                "Local voice service is unreachable: \(detail). Start it with `pnpm dev` in local-ai-voice."
            case .badStatus(let code, let body):
                "Local voice service returned HTTP \(code): \(body)"
            case .emptyTranscript:
                "No speech was recognised."
            case .decodingFailed(let detail):
                "Local voice service returned an unexpected response: \(detail)"
            }
        }
    }

    var baseURL: URL
    var timeout: TimeInterval = 60

    init(baseURL: String) {
        self.baseURL = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))
            ?? URL(string: "http://127.0.0.1:8001")!
    }

    // MARK: - Health

    func isReachable() async -> Bool {
        var request = URLRequest(url: baseURL.appending(path: "api/system/health"), timeoutInterval: 5)
        request.httpMethod = "GET"
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }

    // MARK: - Speech to text

    func transcribe(wav: Data) async throws -> String {
        let boundary = "voicepilot-\(UUID().uuidString)"
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"utterance.wav\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(wav)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var request = URLRequest(url: baseURL.appending(path: "api/stt/transcribe"), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let data: Data
        do {
            data = try await send(request)
        } catch ServiceError.badStatus(_, let body)
            where body.contains("EMPTY_TRANSCRIPTION") || (body.contains("STT_MODEL_NOT_FOUND") && body.contains("Whisper")) {
            // The Uzbek model heard no words; in hybrid mode the service then
            // tries Whisper, which may not be installed. Either way: silence.
            throw ServiceError.emptyTranscript
        }
        struct Response: Decodable { let text: String }
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
            throw ServiceError.decodingFailed(String(data: data, encoding: .utf8)?.prefix(200).description ?? "")
        }
        let text = decoded.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ServiceError.emptyTranscript }
        return text
    }

    // MARK: - Text to speech

    /// Synthesises `text` and returns the local audio file, ready to play.
    func synthesize(_ text: String) async throws -> Data {
        var request = URLRequest(url: baseURL.appending(path: "api/tts/synthesize"), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["text": text, "language": "uz"])

        let data = try await send(request)
        struct Response: Decodable { let audioUrl: String }
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
            throw ServiceError.decodingFailed(String(data: data, encoding: .utf8)?.prefix(200).description ?? "")
        }
        // The service returns the browser proxy path; the file itself is served
        // from the static /audio mount on this same host.
        let filename = decoded.audioUrl.split(separator: "/").last.map(String.init) ?? ""
        var audioRequest = URLRequest(url: baseURL.appending(path: "audio/\(filename)"), timeoutInterval: timeout)
        audioRequest.httpMethod = "GET"
        return try await send(audioRequest)
    }

    // MARK: - Shared transport

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.dataRetryingDroppedConnection(for: request)
        } catch {
            throw ServiceError.unreachable(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw ServiceError.decodingFailed("no HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ServiceError.badStatus(http.statusCode, String(data: data, encoding: .utf8)?.prefix(300).description ?? "")
        }
        return data
    }
}

/// Plays synthesised answers one at a time, so a new answer interrupts the old.
@MainActor
final class LocalVoicePlayer {
    private var player: AVAudioPlayer?

    func play(_ audio: Data) {
        stop()
        player = try? AVAudioPlayer(data: audio)
        player?.play()
    }

    func stop() {
        player?.stop()
        player = nil
    }
}
