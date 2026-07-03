import AppKit
import Foundation

final class SpeechLogStore: @unchecked Sendable {
    static let shared = SpeechLogStore()

    let logURL: URL
    private let queue = DispatchQueue(label: "VoicePilotMac.SpeechLog")

    private init() {
        let logs = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/VoicePilotMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        logURL = logs.appendingPathComponent("speech.log")
    }

    func append(_ message: String) {
        let line = "\(Self.timestamp()) \(message)\n"
        queue.async { [logURL] in
            if let data = line.data(using: .utf8) {
                if FileManager.default.fileExists(atPath: logURL.path),
                   let handle = try? FileHandle(forWritingTo: logURL) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                    try? handle.close()
                } else {
                    try? data.write(to: logURL, options: .atomic)
                }
            }
        }
    }

    func read() -> String {
        (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
    }

    func lastLines(_ count: Int) -> String {
        let lines = read().split(separator: "\n", omittingEmptySubsequences: false)
        return lines.suffix(count).joined(separator: "\n")
    }

    func clear() {
        queue.sync {
            try? "".write(to: logURL, atomically: true, encoding: .utf8)
        }
    }

    @MainActor
    func open() {
        NSWorkspace.shared.open(logURL)
    }

    private static func timestamp() -> String {
        ISO8601DateFormatter().string(from: Date())
    }
}
