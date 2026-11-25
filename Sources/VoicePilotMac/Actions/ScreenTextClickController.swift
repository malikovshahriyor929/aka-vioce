import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import Vision

@MainActor
struct ScreenTextClickController {
    private struct TextCandidate {
        let text: String
        let box: CGRect
        let score: Double
    }

    func click(
        target rawTarget: String,
        preferredBundleIdentifier: String? = nil,
        doubleClick: Bool = false
    ) async -> CommandResult {
        guard CGPreflightScreenCaptureAccess() else {
            return .failed("Screen Recording permission is required to understand visible controls.")
        }
        guard AXIsProcessTrusted() else {
            return .failed("Accessibility permission is required to move the cursor and click.")
        }

        let target = cleaned(rawTarget)
        guard !target.isEmpty else { return .failed("The visible target name is empty.") }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
            guard let window = bestWindow(in: content, preferredBundleIdentifier: preferredBundleIdentifier) else {
                return .failed("Could not find the target app window on screen.")
            }

            let filter = SCContentFilter(desktopIndependentWindow: window)
            let configuration = SCStreamConfiguration()
            configuration.width = max(1, Int(window.frame.width * 2))
            configuration.height = max(1, Int(window.frame.height * 2))
            configuration.showsCursor = false
            configuration.capturesAudio = false
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            )

            guard let candidate = recognize(target: target, in: image) else {
                return .failed("Could not see \(rawTarget) in the current app window.")
            }

            let point = CGPoint(
                x: window.frame.minX + candidate.box.midX * window.frame.width,
                y: window.frame.minY + (1 - candidate.box.midY) * window.frame.height
            )
            guard performVisibleClick(at: point, doubleClick: doubleClick) else {
                return .failed("Found \(candidate.text), but could not move the cursor to it.")
            }
            return .ok("Found \(candidate.text) on screen and clicked it.")
        } catch {
            return .failed("Screen understanding failed: \(error.localizedDescription)")
        }
    }

    private func bestWindow(
        in content: SCShareableContent,
        preferredBundleIdentifier: String?
    ) -> SCWindow? {
        let preferred = preferredBundleIdentifier
            ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let windows = content.windows.filter {
            $0.isOnScreen && $0.frame.width >= 300 && $0.frame.height >= 180
        }
        if let preferred,
           let match = windows.first(where: { $0.owningApplication?.bundleIdentifier == preferred }) {
            return match
        }
        return windows.first(where: {
            let bundleID = $0.owningApplication?.bundleIdentifier
            return bundleID != "com.voicepilot.mac" && bundleID != "com.apple.systempreferences"
        })
    }

    private func recognize(target: String, in image: CGImage) -> TextCandidate? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["en-US", "uz-Latn"]

        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            return nil
        }

        return (request.results ?? [])
            .compactMap { observation -> TextCandidate? in
                guard let candidate = observation.topCandidates(1).first else { return nil }
                let value = cleaned(candidate.string)
                guard !value.isEmpty else { return nil }
                let similarity = StringNormalizer.similarity(target, value)
                let containsBoost = value.contains(target) || target.contains(value) ? 0.35 : 0
                let exactBoost = value == target ? 0.55 : 0
                let verticalCenter = observation.boundingBox.midY
                let chromePenalty = verticalCenter > 0.88 || verticalCenter < 0.08 ? 0.28 : 0
                let score = similarity + containsBoost + exactBoost
                    + Double(min(observation.boundingBox.height, 0.08))
                    - chromePenalty
                guard score >= 0.72 else { return nil }
                return TextCandidate(text: candidate.string, box: observation.boundingBox, score: score)
            }
            .max(by: { $0.score < $1.score })
    }

    private func performVisibleClick(at point: CGPoint, doubleClick: Bool) -> Bool {
        guard let move = CGEvent(
            mouseEventSource: nil,
            mouseType: .mouseMoved,
            mouseCursorPosition: point,
            mouseButton: .left
        ) else { return false }
        move.post(tap: .cghidEventTap)

        let clickCount = doubleClick ? 2 : 1
        for index in 1...clickCount {
            guard let down = CGEvent(
                mouseEventSource: nil,
                mouseType: .leftMouseDown,
                mouseCursorPosition: point,
                mouseButton: .left
            ), let up = CGEvent(
                mouseEventSource: nil,
                mouseType: .leftMouseUp,
                mouseCursorPosition: point,
                mouseButton: .left
            ) else { return false }
            down.setIntegerValueField(.mouseEventClickState, value: Int64(index))
            up.setIntegerValueField(.mouseEventClickState, value: Int64(index))
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
        return true
    }

    private func cleaned(_ value: String) -> String {
        StringNormalizer.normalize(value)
            .replacingOccurrences(of: " link", with: "")
            .replacingOccurrences(of: " button", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
