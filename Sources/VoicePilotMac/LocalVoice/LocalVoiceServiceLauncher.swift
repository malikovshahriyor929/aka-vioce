import Foundation

/// Starts and supervises the local Uzbek voice service so the user never has
/// to run it by hand.
///
/// The service is a Python process (FastConformer STT + MMS TTS). Embedding
/// PyTorch and NeMo inside the app bundle is not practical, so the project is
/// installed once on disk and launched from here.
@MainActor
final class LocalVoiceServiceLauncher {
    enum LaunchError: LocalizedError {
        case projectNotFound(String)
        case uvNotFound
        case launchFailed(String)
        case didNotBecomeReady(TimeInterval)

        var errorDescription: String? {
            switch self {
            case .projectNotFound(let path):
                "local-ai-voice project was not found at \(path)."
            case .uvNotFound:
                "The `uv` tool was not found. Install it with `brew install uv`."
            case .launchFailed(let detail):
                "Could not start the local voice service: \(detail)"
            case .didNotBecomeReady(let seconds):
                "The local voice service did not become ready within \(Int(seconds)) seconds."
            }
        }
    }

    /// Shared so `applicationWillTerminate` can shut the service down
    /// synchronously; an async hop does not survive app termination.
    static let shared = LocalVoiceServiceLauncher()

    private(set) var isManagingProcess = false
    private var process: Process?

    /// A launch from this app is running but may not be serving yet.
    var isStarting: Bool { isManagingProcess && process?.isRunning == true }

    private static let uvCandidates = [
        "/opt/homebrew/bin/uv",
        "/usr/local/bin/uv",
        "\(NSHomeDirectory())/.local/bin/uv",
        "\(NSHomeDirectory())/.cargo/bin/uv",
    ]

    static func defaultProjectPath() -> String {
        locateProject() ?? "\(NSHomeDirectory())/Desktop/local-ai-voice"
    }

    static func isProject(_ path: String) -> Bool {
        let root = (path as NSString).expandingTildeInPath
        return FileManager.default.fileExists(atPath: root + "/apps/ai-service")
    }

    /// Finds local-ai-voice when it is not where Settings says, for example
    /// after the projects folder was moved: checks the home folder and one
    /// level of folders inside it.
    static func locateProject() -> String? {
        let home = NSHomeDirectory()
        var candidates = ["\(home)/Desktop/local-ai-voice", "\(home)/local-ai-voice"]
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: home)) ?? []
        for folder in folders.sorted() where !folder.hasPrefix(".") && folder != "Library" {
            candidates.append("\(home)/\(folder)/local-ai-voice")
        }
        return candidates.first(where: isProject)
    }

    static func logFileURL() -> URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appending(path: "Library/Logs/VoicePilotMac/voice-service.log")
    }

    /// The tail of the service log, for showing a real reason in Settings.
    static func recentLog(lines: Int = 12) -> String {
        guard let contents = try? String(contentsOf: logFileURL(), encoding: .utf8) else { return "" }
        return contents.split(separator: "\n").suffix(lines).joined(separator: "\n")
    }

    private static func locateUV() -> URL? {
        for candidate in uvCandidates where FileManager.default.isExecutableFile(atPath: candidate) {
            return URL(fileURLWithPath: candidate)
        }
        return nil
    }

    /// Starts the service unless something is already serving the endpoint.
    /// Returns `false` when an already-running service was reused.
    @discardableResult
    func startIfNeeded(projectPath: String, service: LocalVoiceService) async throws -> Bool {
        if await service.isReachable() { return false }
        if isManagingProcess, process?.isRunning == true { return false }

        let root = URL(fileURLWithPath: (projectPath as NSString).expandingTildeInPath)
        let aiService = root.appending(path: "apps/ai-service")
        guard FileManager.default.fileExists(atPath: aiService.path) else {
            throw LaunchError.projectNotFound(root.path)
        }
        guard let uv = Self.locateUV() else { throw LaunchError.uvNotFound }

        let task = Process()
        task.executableURL = uv
        // VoicePilot plans commands itself, so the heavy LLM extra is not
        // installed here; only speech recognition and the Uzbek voice.
        task.arguments = [
            "run", "--project", aiService.path,
            "--extra", "stt", "--extra", "tts",
            "uvicorn", "app.main:app",
            "--app-dir", aiService.path,
            "--host", "127.0.0.1", "--port", "8001",
        ]
        task.currentDirectoryURL = root
        // A GUI app inherits a minimal environment, so give the child the
        // usual tool locations and a HOME; uv needs both to resolve Python.
        var environment = ProcessInfo.processInfo.environment
        let path = environment["PATH"] ?? ""
        let extraPaths = ["/opt/homebrew/bin", "/usr/local/bin", "\(NSHomeDirectory())/.local/bin"]
        environment["PATH"] = (extraPaths + [path]).filter { !$0.isEmpty }.joined(separator: ":")
        environment["HOME"] = NSHomeDirectory()
        task.environment = environment

        // Keeping the output makes a failed start diagnosable instead of silent.
        let log = Self.logFileURL()
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: log.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: log) {
            task.standardOutput = handle
            task.standardError = handle
        }

        do {
            try task.run()
        } catch {
            throw LaunchError.launchFailed(error.localizedDescription)
        }
        process = task
        isManagingProcess = true

        // Model loading makes the first start slow; poll rather than guess.
        // The very first start also downloads several GB of models: while
        // that download keeps growing the service is making progress, so it
        // is given time instead of being killed and restarted from zero.
        let started = Date()
        let hardLimit = started.addingTimeInterval(3_600)
        var deadline = started.addingTimeInterval(180)
        var lastProgress = Self.firstRunProgress(root: root)
        while Date() < deadline {
            if await service.isReachable() { return true }
            if !task.isRunning {
                isManagingProcess = false
                let detail = Self.recentLog(lines: 6)
                throw LaunchError.launchFailed(detail.isEmpty ? "the service exited during startup" : detail)
            }
            try? await Task.sleep(for: .seconds(2))
            let progress = Self.firstRunProgress(root: root)
            if progress > lastProgress {
                lastProgress = progress
                deadline = min(hardLimit, max(deadline, Date().addingTimeInterval(120)))
                startupDetail = progress > 50_000_000
                    ? "Downloading speech models (\(ByteCountFormatter.string(fromByteCount: progress, countStyle: .file)) so far)..."
                    : "Installing the speech service..."
            }
        }
        stop()
        throw LaunchError.didNotBecomeReady(Date().timeIntervalSince(started))
    }

    /// What the first start is doing right now, for status text.
    private(set) var startupDetail = ""

    /// Bytes written so far by a first-run install or model download.
    private static func firstRunProgress(root: URL) -> Int64 {
        var total: Int64 = 0
        let manager = FileManager.default
        if let enumerator = manager.enumerator(at: root.appending(path: "models/llm"), includingPropertiesForKeys: [.fileSizeKey]) {
            for case let url as URL in enumerator where url.lastPathComponent.hasSuffix(".incomplete") {
                total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        let log = logFileURL()
        total += Int64((try? log.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        return total
    }

    /// Only stops a service this app started; a service the user runs in a
    /// terminal keeps running.
    ///
    /// `uv` runs uvicorn as a separate child, so terminating `uv` alone would
    /// leave the server listening. Foundation puts the child in its own
    /// process group, so signalling the whole group takes both down.
    func stop() {
        defer {
            self.process = nil
            isManagingProcess = false
        }
        guard isManagingProcess, let process, process.isRunning else { return }

        let group = process.processIdentifier
        if kill(-group, SIGTERM) != 0 {
            process.terminate()
        }

        // Give the server a moment to close, then insist.
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning, Date() < deadline {
            usleep(100_000)
        }
        if process.isRunning {
            _ = kill(-group, SIGKILL)
        }
    }
}
