import Foundation

/// Keeps the companion's Ollama models usable: shows which configured models
/// are ready, downloads missing ones in-app, repairs settings that point at
/// models this Mac cannot run, and preloads the main model so the first
/// answer is fast.
@MainActor
final class ModelHealthMonitor: ObservableObject {
    struct Status: Identifiable, Equatable {
        enum State: Equatable {
            case ready
            case notInstalled
            case unavailable(String)
            case notChecked
        }

        var role: String
        var model: String
        var state: State
        var isLocal: Bool
        var id: String { role }
    }

    @Published private(set) var statuses: [Status] = []
    @Published private(set) var isChecking = false
    @Published private(set) var downloads: [String: Double] = [:]
    @Published private(set) var downloadErrors: [String: String] = [:]
    @Published private(set) var note = ""

    private var preloadedModel: String?

    /// Reads installed models and fills `statuses`. Local models are checked
    /// against the installed list; cloud models only report errors already
    /// seen, so a check never spends cloud quota.
    func check(settings: AppSettings) async {
        isChecking = true
        defer { isChecking = false }
        let backend = OllamaCompanionBackend(endpoint: settings.ollamaEndpoint)
        guard await backend.ensureReachable() else {
            statuses = []
            note = "Ollama is not running at \(settings.ollamaEndpoint). Install or open the Ollama app."
            return
        }
        let installed = await backend.installedModels() ?? []

        var result: [Status] = []
        func add(_ role: String, _ model: String) async {
            let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            if CompanionBrain.isCloudModel(name) {
                let reason = await OllamaFailureCache.shared.reasonToSkip(name)
                result.append(Status(role: role, model: name, state: reason.map { .unavailable($0) } ?? .notChecked, isLocal: false))
            } else {
                result.append(Status(role: role, model: name, state: installed.contains(name) ? .ready : .notInstalled, isLocal: true))
            }
        }
        if settings.aiMode != .cloudOnly {
            await add("Main (reads the screen)", settings.ollamaLocalModel)
            await add("Vision (for pictures)", settings.ollamaVisionLocalModel)
        }
        if settings.aiMode != .localOnly {
            await add("Cloud vision", settings.ollamaVisionCloudModel)
            await add("Cloud text", settings.ollamaCloudModel)
        }
        statuses = result
    }

    /// Fixes settings that point at models this Mac cannot use, preferring
    /// what is already installed. Returns true when something changed.
    @discardableResult
    func repairSettings(_ settings: AppSettings) async -> Bool {
        let backend = OllamaCompanionBackend(endpoint: settings.ollamaEndpoint)
        guard await backend.ensureReachable(), let installed = await backend.installedModels() else { return false }
        var changes: [String] = []

        let text = settings.ollamaLocalModel
        if CompanionBrain.isCloudModel(text) || !installed.contains(text),
           let replacement = CompanionBrain.fallbackLocalModel(installed: installed, excluding: [settings.ollamaVisionLocalModel])
            ?? CompanionBrain.fallbackLocalModel(installed: installed, excluding: []) {
            settings.ollamaLocalModel = replacement
            changes.append("text model \(text) → \(replacement)")
        }

        let vision = settings.ollamaVisionLocalModel
        if !installed.contains(vision),
           let replacement = installed.filter({ !CompanionBrain.isCloudModel($0) && CompanionBrain.looksVisionCapable($0) && !$0.hasSuffix(":latest") }).sorted().first {
            settings.ollamaVisionLocalModel = replacement
            changes.append("vision model \(vision) → \(replacement)")
        }

        guard !changes.isEmpty else { return false }
        note = "Switched to models installed on this Mac: " + changes.joined(separator: ", ") + "."
        SpeechLogStore.shared.append("Model setup: \(note)")
        return true
    }

    /// Recommended local setup: qwen3.5:4b sees the screen, the best other
    /// installed model is the text fallback.
    func applyRecommendedSetup(_ settings: AppSettings) async {
        settings.ollamaVisionLocalModel = "qwen3.5:4b"
        settings.ollamaVisionCloudModel = ""
        if settings.aiMode == .cloudOnly { settings.aiMode = .localThenCloud }
        await OllamaFailureCache.shared.reset()
        await repairSettings(settings)
        await check(settings: settings)
        if statuses.contains(where: { $0.model == "qwen3.5:4b" && $0.state == .notInstalled }) {
            note = "Download qwen3.5:4b (about 3.3 GB) to let the companion see the screen."
        }
    }

    /// Streams `ollama pull` progress into `downloads`.
    func download(_ model: String, settings: AppSettings) async {
        guard downloads[model] == nil else { return }
        downloads[model] = 0
        downloadErrors[model] = nil
        defer { downloads[model] = nil }

        var trimmed = settings.ollamaEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed + "/api/pull") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 3_600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["model": model, "stream": true])

        struct Progress: Decodable {
            let status: String?
            let total: Int64?
            let completed: Int64?
            let error: String?
        }
        do {
            let (bytes, _) = try await URLSession.shared.bytes(for: request)
            for try await line in bytes.lines {
                guard let data = line.data(using: .utf8),
                      let progress = try? JSONDecoder().decode(Progress.self, from: data) else { continue }
                if let error = progress.error {
                    downloadErrors[model] = error
                    return
                }
                if let total = progress.total, total > 50_000_000, let completed = progress.completed {
                    downloads[model] = Double(completed) / Double(total)
                }
                if progress.status == "success" { break }
            }
            await check(settings: settings)
            preload(settings: settings, force: true)
        } catch {
            downloadErrors[model] = error.localizedDescription
        }
    }

    /// Loads the main model into memory with the same context size the
    /// companion uses, so Ollama does not reload it on the first question.
    /// On a talk-key press: if another model pushed the main one out of
    /// memory, start loading it now, while the user is still talking.
    func keepWarm(settings: AppSettings) {
        let endpoint = settings.ollamaEndpoint
        Task { [weak self] in
            guard let self else { return }
            let readyLocal = self.statuses.filter { $0.isLocal && $0.state == .ready }
            guard let model = (readyLocal.first(where: { $0.role == "Main (reads the screen)" }) ?? readyLocal.first)?.model else { return }
            var trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            while trimmed.hasSuffix("/") { trimmed.removeLast() }
            guard let url = URL(string: trimmed + "/api/ps") else { return }
            var request = URLRequest(url: url, timeoutInterval: 1.5)
            request.httpMethod = "GET"
            struct Loaded: Decodable { struct Model: Decodable { let name: String }; let models: [Model] }
            let loaded = (try? await URLSession.shared.data(for: request))
                .flatMap { try? JSONDecoder().decode(Loaded.self, from: $0.0) }?.models.map(\.name) ?? []
            if !loaded.contains(model) {
                SpeechLogStore.shared.append("Main model \(model) was not loaded; warming it up while you talk")
                self.preload(settings: settings, force: true)
            }
        }
    }

    func preload(settings: AppSettings, force: Bool = false) {
        // The main model answers most turns (vision leads only for visual
        // questions), so it is the one worth keeping warm.
        let readyLocal = statuses.filter { $0.isLocal && $0.state == .ready }
        let model = (readyLocal.first(where: { $0.role == "Main (reads the screen)" }) ?? readyLocal.first)?.model
        guard let model, force || preloadedModel != model else { return }
        preloadedModel = model
        let endpoint = settings.ollamaEndpoint
        // Load the model and read the (long, unchanging) system prompt once,
        // so Ollama's prompt cache makes the first real question fast too.
        let system = CompanionPrompt.system(installedApps: CompanionPrompt.installedAppNames())
        Task.detached(priority: .utility) {
            var trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            while trimmed.hasSuffix("/") { trimmed.removeLast() }
            guard let url = URL(string: trimmed + "/api/chat") else { return }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 180
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var payload: [String: Any] = [
                "model": model,
                "stream": false,
                "keep_alive": "4h",
                "messages": [["role": "system", "content": system], ["role": "user", "content": "Ready?"]],
                "options": ["num_ctx": OllamaCompanionBackend.localContextLength, "num_predict": 1]
            ]
            if model.lowercased().hasPrefix("gpt-oss") { payload["think"] = "low" }
            request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
            let started = Date()
            _ = try? await URLSession.shared.data(for: request)
            SpeechLogStore.shared.append(String(format: "Model warm-up (%@, system prompt cached) took %.1fs", model, Date().timeIntervalSince(started)))
        }
    }
}
