import AppKit
import SwiftUI
import XCTest
@testable import VoicePilotMac

/// Renders the notch in each state to PNGs so the design can be checked by
/// eye. Set VOICEPILOT_SNAPSHOT_DIR to a folder to write them.
@MainActor
final class NotchDesignTests: XCTestCase {
    func testRendersEveryNotchState() throws {
        guard let folder = ProcessInfo.processInfo.environment["VOICEPILOT_SNAPSHOT_DIR"] else {
            throw XCTSkip("Set VOICEPILOT_SNAPSHOT_DIR to render the notch")
        }
        let ask = "What does the Export button do in this app?"
        let goal = "Open Telegram and tell Ali I'll be 10 minutes late"
        var running = model(.processing, result: "Working on it…")
        running.task = HUDTask(title: goal, step: "Opening the chat with Ali Karimov.", round: 3, maxRounds: 7, status: .running)
        var waiting = model(.success, result: "I've typed it. Should I send it?")
        waiting.task = HUDTask(title: goal, step: "I've typed it. Should I send it?", round: 4, maxRounds: 7, status: .waiting)
        var teal = model(.success, result: "It saves your project as a PDF or PNG. Pick the format in the menu that opens, then choose where to save it.")
        teal.buddy = .teal
        let cases: [(String, HUDViewModel, NotchMode, String)] = [
            ("01-idle", .idle, .compact, ""),
            ("02-listening-empty", model(.listening), .live, ""),
            ("03-listening", model(.listening, transcript: ask), .live, ""),
            ("04-thinking", model(.processing, transcript: ask, result: "Looking at your screen..."), .live, ask),
            ("05-reply", model(.success, result: "It saves your project as a PDF or PNG. Pick the format in the menu that opens, then choose where to save it."), .live, ask),
            ("06-task-running", running, .live, goal),
            ("07-task-waiting", waiting, .live, goal),
            ("08-error", model(.error, result: "I lost the AI model. Make sure Ollama is running, then try again."), .live, ""),
            ("09-hover", teal, .hover, ask),
            ("10-hover-empty", .idle, .hover, "")
        ]
        for (name, viewModel, mode, request) in cases {
            let layout = NotchHUDLayout.make(for: nil, model: viewModel)
            let presentation = NotchHUDPresentation(
                model: viewModel,
                layout: layout,
                actions: NotchHUDActions(onToggleListening: {}, onOpenSettings: {}, onHideHUD: {})
            )
            presentation.isPresented = true
            presentation.isExpanded = mode == .hover
            presentation.isLive = mode == .live
            presentation.lastRequest = request
            presentation.audioLevel = 0.6
            let view = NotchHUDView(presentation: presentation)
                .background(Color(white: 0.93))
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.nsImage)
            let data = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("notch-\(name).png"))
        }
    }

    func testTaskCardTitleAndProgress() {
        XCTAssertEqual(VoicePilotAppModel.taskTitle("can you open Telegram and tell Ali I'll be late?"), "Open Telegram and tell Ali I'll be late")
        XCTAssertEqual(VoicePilotAppModel.taskTitle("Please play Back in Black"), "Play Back in Black")
        var task = HUDTask(title: "x", step: "", round: 1, maxRounds: 7, status: .running)
        XCTAssertGreaterThan(task.fraction, 0)
        task.round = 7
        XCTAssertLessThan(task.fraction, 1, "a running task never looks finished")
        task.status = .done
        XCTAssertEqual(task.fraction, 1)
    }

    private func model(_ state: HUDState, transcript: String = "", result: String = "") -> HUDViewModel {
        HUDViewModel(state: state, isListening: state == .listening, isWakeWordListening: false, transcript: transcript, parsedCommand: "", lastResult: result)
    }
}
