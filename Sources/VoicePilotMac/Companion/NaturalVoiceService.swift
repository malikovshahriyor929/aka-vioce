import Foundation

/// Natural-sounding English voices: Kokoro, a small neural text-to-speech
/// model, running on this Mac behind a tiny local server.
///
/// Apple's built-in compact voices (Samantha, Daniel, Moira) are old
/// concatenative voices and sound robotic. Kokoro is a modern neural voice,
/// fast on the CPU (a sentence in well under a second) and fully offline.
@MainActor
final class NaturalVoiceService: ObservableObject {
    struct Voice: Identifiable, Hashable, Sendable {
        /// Kokoro's own voice name, e.g. "af_heart".
        let id: String
        let name: String
        let detail: String

        var optionID: String { NaturalVoiceService.optionPrefix + id }
    }

    enum ServiceError: LocalizedError {
        case notInstalled
        case notRunning
        case badResponse(String)

        var errorDescription: String? {
            switch self {
            case .notInstalled: "Natural voices are not installed."
            case .notRunning: "The natural voice server did not start."
            case .badResponse(let detail): "The natural voice server failed: \(detail)"
            }
        }
    }

    static let shared = NaturalVoiceService()
    nonisolated static let optionPrefix = "kokoro:"
    static let defaultVoice = "af_heart"
    /// Bumped when the server script gains endpoints, so a server left over
    /// from an older build (it exits with its app) is never reused.
    nonisolated static let port = 8014

    /// Best-sounding English voices first.
    static let voices: [Voice] = [
        Voice(id: "af_heart", name: "Heart", detail: "US English, female, warm"),
        Voice(id: "af_bella", name: "Bella", detail: "US English, female, lively"),
        Voice(id: "af_nicole", name: "Nicole", detail: "US English, female, soft"),
        Voice(id: "af_sarah", name: "Sarah", detail: "US English, female"),
        Voice(id: "am_michael", name: "Michael", detail: "US English, male"),
        Voice(id: "am_fenrir", name: "Fenrir", detail: "US English, male, deep"),
        Voice(id: "am_puck", name: "Puck", detail: "US English, male, upbeat"),
        Voice(id: "bf_emma", name: "Emma", detail: "British English, female"),
        Voice(id: "bf_isabella", name: "Isabella", detail: "British English, female"),
        Voice(id: "bm_george", name: "George", detail: "British English, male"),
        Voice(id: "bm_fable", name: "Fable", detail: "British English, male")
    ]

    @Published private(set) var isInstalled: Bool
    @Published private(set) var installProgress: Double?
    @Published private(set) var installStatus = ""

    private var process: Process?
    private var startTask: Task<Bool, Never>?

    init() {
        isInstalled = Self.checkInstalled()
    }

    // MARK: - Files

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoicePilotMac/natural-voice", isDirectory: true)
    }
    static var python: URL { directory.appendingPathComponent("venv/bin/python") }
    static var modelsDirectory: URL { directory.appendingPathComponent("models", isDirectory: true) }
    static var modelFile: URL { modelsDirectory.appendingPathComponent("kokoro-v1.0.onnx") }
    static var voicesFile: URL { modelsDirectory.appendingPathComponent("voices-v1.0.bin") }
    static var serverScript: URL { directory.appendingPathComponent("server.py") }
    /// Speaker-embedding model for the voice print (WeSpeaker ResNet34).
    static var speakerModelFile: URL { modelsDirectory.appendingPathComponent("wespeaker_en_voxceleb_resnet34_LM.onnx") }
    static var hasSpeakerModel: Bool { FileManager.default.fileExists(atPath: speakerModelFile.path) }

    static func checkInstalled() -> Bool {
        let files = FileManager.default
        return files.isExecutableFile(atPath: python.path)
            && files.fileExists(atPath: modelFile.path)
            && files.fileExists(atPath: voicesFile.path)
    }

    static func voiceName(forOptionID optionID: String) -> String? {
        guard optionID.hasPrefix(optionPrefix) else { return nil }
        let name = String(optionID.dropFirst(optionPrefix.count))
        return name.isEmpty ? nil : name
    }

    // MARK: - Server

    /// Starts the server in the background so the first reply is quick.
    func warmUp() {
        guard isInstalled else { return }
        Task { _ = await ensureRunning() }
    }

    func ensureRunning() async -> Bool {
        guard isInstalled else { return false }
        if await Self.isHealthy() { return true }
        if let startTask { return await startTask.value }
        let task = Task<Bool, Never> { [weak self] in
            guard let self else { return false }
            guard self.launch() else { return false }
            // Loading the model and speaking a warm-up line takes a few seconds.
            let deadline = Date().addingTimeInterval(45)
            while Date() < deadline {
                if await Self.isHealthy() { return true }
                if self.process?.isRunning == false { return false }
                try? await Task.sleep(for: .milliseconds(300))
            }
            return false
        }
        startTask = task
        let ready = await task.value
        startTask = nil
        SpeechLogStore.shared.append(ready ? "Natural voice: ready" : "Natural voice: server did not start (see natural-voice.log)")
        return ready
    }

    private func launch() -> Bool {
        if process?.isRunning == true { return true }
        do {
            try Self.serverSource.write(to: Self.serverScript, atomically: true, encoding: .utf8)
            let made = Process()
            made.executableURL = Self.python
            made.arguments = [
                Self.serverScript.path,
                Self.modelsDirectory.path,
                String(Self.port),
                String(ProcessInfo.processInfo.processIdentifier)
            ]
            made.standardOutput = FileHandle.nullDevice
            made.standardError = Self.logHandle() ?? FileHandle.nullDevice
            try made.run()
            process = made
            return true
        } catch {
            SpeechLogStore.shared.append("Natural voice: could not start server: \(error.localizedDescription)")
            return false
        }
    }

    nonisolated static func isHealthy() async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/health") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 1.5)
        request.httpMethod = "GET"
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// Speech for `text` as WAV audio.
    func synthesize(_ text: String, voice: String, speed: Float) async throws -> Data {
        guard isInstalled else { throw ServiceError.notInstalled }
        guard await ensureRunning(), let url = URL(string: "http://127.0.0.1:\(Self.port)/tts") else {
            throw ServiceError.notRunning
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["text": text, "voice": voice, "speed": Double(speed)])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw ServiceError.badResponse(String(data: data, encoding: .utf8)?.prefix(200).description ?? "")
        }
        return data
    }

    /// A 256-number voice fingerprint of whoever speaks in `wav`
    /// (16 kHz mono PCM). Silence is trimmed on the server.
    func embed(wav: Data) async throws -> [Float] {
        guard isInstalled, Self.hasSpeakerModel else { throw ServiceError.notInstalled }
        guard await ensureRunning(), let url = URL(string: "http://127.0.0.1:\(Self.port)/embed") else {
            throw ServiceError.notRunning
        }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
        request.httpBody = wav
        let (data, response) = try await URLSession.shared.data(for: request)
        struct Reply: Decodable { let embedding: [Float] }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let reply = try? JSONDecoder().decode(Reply.self, from: data), !reply.embedding.isEmpty else {
            throw ServiceError.badResponse(String(data: data, encoding: .utf8)?.prefix(200).description ?? "")
        }
        return reply.embedding
    }

    private static func logHandle() -> FileHandle? {
        let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/VoicePilotMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let file = logs.appendingPathComponent("natural-voice.log")
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        let handle = try? FileHandle(forWritingTo: file)
        _ = try? handle?.seekToEnd()
        return handle
    }

    // MARK: - Install

    private static let modelURL = URL(string: "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/kokoro-v1.0.onnx")!
    private static let voicesURL = URL(string: "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/voices-v1.0.bin")!
    private static let speakerModelURL = URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/wespeaker_en_voxceleb_resnet34_LM.onnx")!
    private static let uvCandidates = [
        "/opt/homebrew/bin/uv", "/usr/local/bin/uv",
        "\(NSHomeDirectory())/.local/bin/uv", "\(NSHomeDirectory())/.cargo/bin/uv"
    ]

    /// Downloads Kokoro (about 400 MB in all) and its Python runtime.
    func install() async {
        guard installProgress == nil else { return }
        installProgress = 0
        installStatus = "Preparing..."
        defer {
            installProgress = nil
            isInstalled = Self.checkInstalled()
        }
        do {
            try FileManager.default.createDirectory(at: Self.modelsDirectory, withIntermediateDirectories: true)
            guard let uv = Self.uvCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                installStatus = "The `uv` tool is needed. Install it with `brew install uv`, then try again."
                return
            }
            if !FileManager.default.isExecutableFile(atPath: Self.python.path) {
                installStatus = "Setting up Python..."
                try await Self.run(uv, ["venv", "--python", "3.12", Self.directory.appendingPathComponent("venv").path])
            }
            installStatus = "Installing the voice engine..."
            try await Self.run(uv, ["pip", "install", "--python", Self.python.path, "kokoro-onnx", "sherpa-onnx==2.0.3"])
            installProgress = 0.1

            if !FileManager.default.fileExists(atPath: Self.voicesFile.path) {
                installStatus = "Downloading voices (27 MB)..."
                try await download(Self.voicesURL, to: Self.voicesFile, range: 0.1...0.18)
            }
            if !FileManager.default.fileExists(atPath: Self.modelFile.path) {
                installStatus = "Downloading the voice model (310 MB)..."
                try await download(Self.modelURL, to: Self.modelFile, range: 0.18...0.93)
            }
            if !Self.hasSpeakerModel {
                installStatus = "Downloading the voice-print model (25 MB)..."
                try await download(Self.speakerModelURL, to: Self.speakerModelFile, range: 0.93...1.0)
            }
            installStatus = "Installed."
            isInstalled = Self.checkInstalled()
            warmUp()
        } catch {
            installStatus = "Install failed: \(error.localizedDescription)"
            SpeechLogStore.shared.append("Natural voice install failed: \(error.localizedDescription)")
        }
    }

    private func download(_ source: URL, to destination: URL, range: ClosedRange<Double>) async throws {
        let progress = DownloadProgress { [weak self] fraction in
            Task { @MainActor in
                self?.installProgress = range.lowerBound + (range.upperBound - range.lowerBound) * fraction
            }
        }
        let (temporary, response) = try await URLSession.shared.download(from: source, delegate: progress)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw ServiceError.badResponse("download of \(source.lastPathComponent) returned \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
    }

    private nonisolated static func run(_ executable: String, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            let errors = Pipe()
            process.standardError = errors
            process.standardOutput = FileHandle.nullDevice
            process.terminationHandler = { finished in
                if finished.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    let detail = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    continuation.resume(throwing: ServiceError.badResponse(String(detail.suffix(300))))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    // MARK: - Server source

    /// A small HTTP server around kokoro-onnx: GET /health, POST /tts
    /// {text, voice, speed} → WAV. It exits when the app does.
    static let serverSource = #"""
    import io, json, os, sys, threading, time, wave
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    import numpy as np
    from kokoro_onnx import Kokoro

    model_dir, port, parent = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    kokoro = Kokoro(os.path.join(model_dir, "kokoro-v1.0.onnx"), os.path.join(model_dir, "voices-v1.0.bin"))
    lock = threading.Lock()


    def watch_parent():
        while True:
            time.sleep(3)
            try:
                os.kill(parent, 0)
            except OSError:
                os._exit(0)


    def to_wav(samples, rate):
        pcm = (np.clip(samples, -1.0, 1.0) * 32767).astype("<i2")
        buffer = io.BytesIO()
        with wave.open(buffer, "wb") as out:
            out.setnchannels(1)
            out.setsampwidth(2)
            out.setframerate(rate)
            out.writeframes(pcm.tobytes())
        return buffer.getvalue()


    speaker = None
    speaker_lock = threading.Lock()


    def read_wav(body):
        with wave.open(io.BytesIO(body)) as source:
            rate, channels, width = source.getframerate(), source.getnchannels(), source.getsampwidth()
            raw = source.readframes(source.getnframes())
        if width != 2:
            raise ValueError("expected 16-bit PCM")
        samples = np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768.0
        if channels > 1:
            samples = samples.reshape(-1, channels)[:, 0]
        if rate != 16000 and len(samples) > 1:
            count = int(len(samples) * 16000 / rate)
            samples = np.interp(np.linspace(0, len(samples) - 1, count), np.arange(len(samples)), samples).astype(np.float32)
        return samples


    def voiced(samples):
        # Keep the frames with speech; silence before and after the words
        # weakens the fingerprint.
        frame = 320
        count = len(samples) // frame
        if count < 10:
            return samples
        frames = samples[: count * frame].reshape(count, frame)
        energy = np.sqrt((frames ** 2).mean(axis=1))
        threshold = max(0.004, 0.12 * float(np.percentile(energy, 95)))
        kept = frames[energy > threshold].reshape(-1)
        return kept if len(kept) >= 8000 else samples


    def embed(samples):
        global speaker
        with speaker_lock:
            if speaker is None:
                import sherpa_onnx
                config = sherpa_onnx.SpeakerEmbeddingExtractorConfig(
                    model=os.path.join(model_dir, "wespeaker_en_voxceleb_resnet34_LM.onnx"), num_threads=2, provider="cpu")
                speaker = sherpa_onnx.SpeakerEmbeddingExtractor(config)
            stream = speaker.create_stream()
            stream.accept_waveform(16000, voiced(samples))
            stream.input_finished()
            vector = np.array(speaker.compute(stream), dtype=np.float32)
        norm = float(np.linalg.norm(vector)) or 1.0
        return (vector / norm).tolist()


    def speak(text, voice, speed):
        lang = "en-gb" if voice.startswith("b") else "en-us"
        with lock:
            return kokoro.create(text, voice=voice, speed=max(0.5, min(2.0, speed)), lang=lang)


    class Handler(BaseHTTPRequestHandler):
        def send(self, code, body, kind):
            self.send_response(code)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            if self.path == "/health":
                self.send(200, b'{"ok": true}', "application/json")
            else:
                self.send(404, b"{}", "application/json")

        def do_POST(self):
            if self.path == "/embed":
                try:
                    length = int(self.headers.get("Content-Length", 0))
                    vector = embed(read_wav(self.rfile.read(length)))
                    return self.send(200, json.dumps({"embedding": vector}).encode(), "application/json")
                except Exception as error:
                    return self.send(500, json.dumps({"error": str(error)}).encode(), "application/json")
            if self.path != "/tts":
                return self.send(404, b"{}", "application/json")
            try:
                length = int(self.headers.get("Content-Length", 0))
                request = json.loads(self.rfile.read(length) or b"{}")
                text = str(request.get("text", "")).strip()
                if not text:
                    raise ValueError("empty text")
                samples, rate = speak(text, str(request.get("voice", "af_heart")), float(request.get("speed", 1.0)))
                self.send(200, to_wav(samples, rate), "audio/wav")
            except Exception as error:
                self.send(500, json.dumps({"error": str(error)}).encode(), "application/json")

        def log_message(self, *args):
            pass


    threading.Thread(target=watch_parent, daemon=True).start()
    speak("Ready.", "af_heart", 1.0)
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
    """#
}

/// Reports download progress for one URLSession download.
private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
