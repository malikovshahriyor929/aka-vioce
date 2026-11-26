import AppKit
import ApplicationServices
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import Vision

/// Looks at the screen under the mouse the way the companion needs it: a
/// screenshot for vision models plus a numbered list of controls and text
/// with exact positions, so pointing and clicking land on real targets
/// instead of guessed coordinates.
@MainActor
struct ScreenContextCollector {
    var maxImageWidth: CGFloat = 1280
    /// Most relevant first (near the cursor, in the focused window). More
    /// than this mostly slows the model down.
    var maxElements = 100
    var accessibilityBudget: TimeInterval = 0.45
    var ocrTimeout: TimeInterval = 2.5
    /// Draw element numbers on the screenshot so a vision model's answer
    /// lines up with the element list ("Set-of-Mark" prompting).
    var marksElements = true

    func collect(includeImage: Bool) async -> ScreenSnapshot {
        let cursorAppKit = NSEvent.mouseLocation
        let cursor = ScreenGeometry.quartzPoint(fromAppKit: cursorAppKit)
        let screen = ScreenGeometry.screen(containingAppKitPoint: cursorAppKit) ?? NSScreen.main
        let displayID = screen.flatMap(ScreenGeometry.displayID(of:)) ?? CGMainDisplayID()
        let bounds = CGDisplayBounds(displayID)
        let backingScale = screen?.backingScaleFactor ?? 2

        var snapshot = ScreenSnapshot.empty(cursor: cursor)
        snapshot.displayBounds = bounds
        snapshot.referenceSize = bounds.size

        let target = Self.targetApplication()
        snapshot.activeApplication = target?.localizedName ?? ""
        snapshot.activeBundleIdentifier = target?.bundleIdentifier

        let screenRecordingGranted = CGPreflightScreenCaptureAccess()
        var axItems: [AXScreenElementCollector.Item] = []
        if AXIsProcessTrusted() {
            let collector = AXScreenElementCollector(
                displayBounds: bounds,
                deadline: Date().addingTimeInterval(accessibilityBudget),
                includeStaticText: !screenRecordingGranted
            )
            if let target {
                let result = collector.collect(processIdentifier: target.processIdentifier)
                axItems = result.items
                snapshot.windowTitle = result.windowTitle
            }
            snapshot.cursorElementDescription = collector.describeElement(at: cursor)
            if let target {
                snapshot.documentURL = AXScreenElementCollector.documentURL(processIdentifier: target.processIdentifier)
            }
        } else {
            snapshot.notes.append("Accessibility is off, so on-screen controls could not be listed.")
        }

        var textLines: [ScreenTextRecognizer.Line] = []
        var captured: CGImage?
        if screenRecordingGranted {
            let captureWidth = min(bounds.width * backingScale, 2560)
            if let image = await Self.captureDisplay(displayID: displayID, bounds: bounds, pixelWidth: captureWidth) {
                captured = image
                if let lines = await ScreenTextRecognizer.recognize(image, timeout: ocrTimeout) {
                    textLines = lines
                    snapshot.screenText = Self.readingOrder(lines)
                } else {
                    SpeechLogStore.shared.append("Companion OCR skipped or timed out; using accessibility data only")
                }
            } else {
                snapshot.notes.append("The screenshot could not be captured.")
            }
        } else {
            snapshot.notes.append("Screen Recording is off, so the screen itself could not be seen.")
        }

        let merged = Self.merge(
            accessibility: axItems,
            text: textLines,
            displayBounds: bounds,
            cursor: cursor,
            limit: maxElements
        )
        snapshot.elements = merged.elements
        snapshot.accessibilityElements = merged.axReferences
        if let captured {
            snapshot.elements = Self.addColoredControls(
                ColorControlDetector.detect(in: captured, displayBounds: bounds),
                to: snapshot.elements
            )
        }

        if includeImage, let captured {
            let marks = marksElements ? Self.marks(for: merged.elements, displayBounds: bounds, imageSize: CGSize(width: captured.width, height: captured.height), cursor: cursor) : []
            let wrapped = UncheckedImage(image: captured)
            let maxWidth = maxImageWidth
            let encoded = await Task.detached(priority: .userInitiated) {
                let source = marks.isEmpty ? wrapped.image : (ScreenTextRecognizer.markedImage(wrapped.image, marks: marks) ?? wrapped.image)
                return ScreenTextRecognizer.jpeg(from: source, maxWidth: maxWidth, quality: 0.72)
                    .map { EncodedImage(data: $0.data, size: $0.size) }
            }.value
            if let encoded {
                snapshot.imageJPEG = encoded.data
                snapshot.referenceSize = encoded.size
                snapshot.imageHasMarks = !marks.isEmpty
            }
        }
        return snapshot
    }

    /// Tags for the elements nearest the cursor, in image pixel space.
    nonisolated static func marks(for elements: [ScreenElement], displayBounds: CGRect, imageSize: CGSize, cursor: CGPoint, limit: Int = 80) -> [ScreenTextRecognizer.Mark] {
        let scale = imageSize.width / max(displayBounds.width, 1)
        return elements
            .sorted { hypot($0.center.x - cursor.x, $0.center.y - cursor.y) < hypot($1.center.x - cursor.x, $1.center.y - cursor.y) }
            .prefix(limit)
            .map { element in
                ScreenTextRecognizer.Mark(id: element.id, rect: CGRect(
                    x: (element.frame.minX - displayBounds.minX) * scale,
                    y: (element.frame.minY - displayBounds.minY) * scale,
                    width: element.frame.width * scale,
                    height: element.frame.height * scale
                ))
            }
    }

    // MARK: - Target app

    /// The app the user is looking at. When VoicePilot itself is frontmost
    /// (its menu is open), that is the owner of the topmost normal window.
    static func targetApplication() -> NSRunningApplication? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != ownPID {
            return frontmost
        }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for window in windows {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  pid != ownPID,
                  let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular else { continue }
            return app
        }
        return nil
    }

    // MARK: - Capture

    private static func captureDisplay(displayID: CGDirectDisplayID, bounds: CGRect, pixelWidth: CGFloat) async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else { return nil }
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let ownApps = content.applications.filter { $0.processID == ownPID }
            let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            let configuration = SCStreamConfiguration()
            let scale = pixelWidth / max(bounds.width, 1)
            configuration.width = max(1, Int(bounds.width * scale))
            configuration.height = max(1, Int(bounds.height * scale))
            configuration.showsCursor = false
            configuration.capturesAudio = false
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            SpeechLogStore.shared.append("Companion screen capture failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Reading order

    /// OCR lines top to bottom, left to right within a row.
    nonisolated static func readingOrder(_ lines: [ScreenTextRecognizer.Line], limit: Int = 9_000) -> String {
        let sorted = lines.sorted { a, b in
            let rowA = 1 - a.box.maxY
            let rowB = 1 - b.box.maxY
            if abs(rowA - rowB) > 0.008 { return rowA < rowB }
            return a.box.minX < b.box.minX
        }
        var text = ""
        var lastRow: CGFloat?
        for line in sorted {
            let row = 1 - line.box.maxY
            if let lastRow { text += abs(row - lastRow) > 0.008 ? "\n" : "   " }
            text += line.text
            lastRow = row
            if text.count > limit { break }
        }
        return String(text.prefix(limit))
    }

    // MARK: - Colored controls

    /// Names the color of controls the list already has ("Play (green round
    /// button)") and adds the ones it is missing, so "click the green
    /// button" works without a vision model.
    nonisolated static func addColoredControls(_ controls: [ColorControlDetector.Control], to elements: [ScreenElement]) -> [ScreenElement] {
        var result = elements
        var nextID = (elements.map(\.id).max() ?? 0) + 1
        for control in controls {
            let center = CGPoint(x: control.frame.midX, y: control.frame.midY)
            if let index = result.firstIndex(where: {
                $0.frame.contains(center) && $0.frame.width < control.frame.width * 4 && $0.frame.height < control.frame.height * 4
            }) {
                let element = result[index]
                guard !element.label.contains("(\(control.color)") else { continue }
                result[index] = ScreenElement(id: element.id, role: element.role, label: "\(element.label) (\(control.label))", frame: element.frame, source: element.source)
            } else {
                result.append(ScreenElement(id: nextID, role: "button", label: control.label, frame: control.frame, source: .text))
                nextID += 1
            }
        }
        return result
    }

    // MARK: - Merge

    struct MergeResult {
        var elements: [ScreenElement]
        var axReferences: [Int: AXUIElement]
    }

    /// Combines accessibility controls with OCR text, drops OCR lines that
    /// only repeat a control's label, keeps the most relevant items near the
    /// cursor when there are too many, and numbers them in reading order.
    static func merge(
        accessibility: [AXScreenElementCollector.Item],
        text: [ScreenTextRecognizer.Line],
        displayBounds: CGRect,
        cursor: CGPoint,
        limit: Int
    ) -> MergeResult {
        struct Pending {
            var role: String
            var label: String
            var frame: CGRect
            var source: ScreenElement.Source
            var reference: AXUIElement?
            var interactive: Bool
        }

        var pending: [Pending] = accessibility.map {
            Pending(role: $0.role, label: $0.label, frame: $0.frame, source: .accessibility, reference: $0.element, interactive: $0.interactive)
        }

        for line in text {
            let frame = CGRect(
                x: displayBounds.minX + line.box.minX * displayBounds.width,
                y: displayBounds.minY + (1 - line.box.maxY) * displayBounds.height,
                width: line.box.width * displayBounds.width,
                height: line.box.height * displayBounds.height
            )
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let normalized = StringNormalizer.normalize(line.text)
            guard !normalized.isEmpty else { continue }
            let duplicate = accessibility.contains { item in
                guard item.frame.insetBy(dx: -3, dy: -3).contains(center) else { return false }
                let label = StringNormalizer.normalize(item.label)
                guard !label.isEmpty else { return false }
                return label.contains(normalized) || normalized.contains(label)
                    || StringNormalizer.similarity(label, normalized) > 0.6
            }
            if duplicate { continue }
            pending.append(Pending(role: "text", label: line.text, frame: frame, source: .text, reference: nil, interactive: false))
        }

        if pending.count > limit {
            func distance(_ item: Pending) -> CGFloat {
                hypot(item.frame.midX - cursor.x, item.frame.midY - cursor.y)
            }
            let interactive = pending.filter(\.interactive).sorted { distance($0) < distance($1) }
            let others = pending.filter { !$0.interactive }.sorted { distance($0) < distance($1) }
            let interactiveQuota = min(interactive.count, Int(Double(limit) * 0.65))
            var kept = Array(interactive.prefix(interactiveQuota))
            kept.append(contentsOf: others.prefix(limit - kept.count))
            if kept.count < limit {
                kept.append(contentsOf: interactive.dropFirst(interactiveQuota).prefix(limit - kept.count))
            }
            pending = kept
        }

        pending.sort {
            let rowA = Int($0.frame.minY / 10)
            let rowB = Int($1.frame.minY / 10)
            return rowA == rowB ? $0.frame.minX < $1.frame.minX : rowA < rowB
        }

        var elements: [ScreenElement] = []
        var references: [Int: AXUIElement] = [:]
        for (index, item) in pending.enumerated() {
            let id = index + 1
            elements.append(ScreenElement(id: id, role: item.role, label: item.label, frame: item.frame, source: item.source))
            if let reference = item.reference { references[id] = reference }
        }
        return MergeResult(elements: elements, axReferences: references)
    }
}

struct UncheckedImage: @unchecked Sendable {
    let image: CGImage
}

private struct EncodedImage: Sendable {
    let data: Data
    let size: CGSize
}

/// Allows one OCR pass at a time, so a stalled Vision call is not joined
/// by a queue of others behind it.
private final class OCRGate: @unchecked Sendable {
    static let shared = OCRGate()
    private let lock = NSLock()
    private var busy = false

    func tryEnter() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !busy else { return false }
        busy = true
        return true
    }

    func leave() {
        lock.lock()
        busy = false
        lock.unlock()
    }
}

private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !claimed else { return false }
        claimed = true
        return true
    }
}

// MARK: - OCR

enum ScreenTextRecognizer {
    struct Line: Sendable {
        let text: String
        /// Vision normalized box: origin bottom-left, 0...1.
        let box: CGRect
        let confidence: Float
    }

    /// OCR that never holds up a reply. Vision can stall for minutes while
    /// the Neural Engine compiles its model on first use, so the caller stops
    /// waiting after `timeout` and answers with accessibility data instead.
    nonisolated static func recognize(_ image: CGImage, timeout: TimeInterval) async -> [Line]? {
        guard OCRGate.shared.tryEnter() else { return nil }
        let wrapped = UncheckedImage(image: image)
        return await withCheckedContinuation { (continuation: CheckedContinuation<[Line]?, Never>) in
            let once = ResumeOnce()
            DispatchQueue.global(qos: .userInitiated).async {
                let lines = recognize(wrapped.image)
                OCRGate.shared.leave()
                if once.claim() { continuation.resume(returning: lines) }
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                if once.claim() { continuation.resume(returning: nil) }
            }
        }
    }

    /// Compiles the OCR model in the background at launch, so the first
    /// question does not pay for it.
    nonisolated static func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            guard OCRGate.shared.tryEnter() else { return }
            defer { OCRGate.shared.leave() }
            guard let image = sampleImage() else { return }
            _ = recognize(image)
        }
    }

    private nonisolated static func sampleImage() -> CGImage? {
        guard let context = CGContext(
            data: nil, width: 480, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 480, height: 80))
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 32, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "VoicePilot ready", attributes: attributes))
        context.textPosition = CGPoint(x: 20, y: 25)
        CTLineDraw(line, context)
        return context.makeImage()
    }

    nonisolated static func recognize(_ image: CGImage) -> [Line] {
        // Under memory pressure Vision can fail outright; a second, lighter
        // pass usually still reads the screen. After repeated failures the
        // accurate pass is skipped for a while instead of failing every turn.
        let levels: [VNRequestTextRecognitionLevel] = AccuratePassBreaker.shared.allowsAccurate ? [.accurate, .fast] : [.fast]
        for level in levels {
            do {
                let lines = try recognize(image, level: level)
                if level == .accurate { AccuratePassBreaker.shared.recordSuccess() }
                return lines
            } catch {
                if level == .accurate { AccuratePassBreaker.shared.recordFailure() }
                SpeechLogStore.shared.append("Companion OCR (\(level == .accurate ? "accurate" : "fast")) failed: \(error.localizedDescription)")
            }
        }
        return []
    }

    /// Skips the accurate OCR pass for 10 minutes after it fails twice in a row.
    final class AccuratePassBreaker: @unchecked Sendable {
        static let shared = AccuratePassBreaker()
        private let lock = NSLock()
        private var failures = 0
        private var pausedUntil: Date?

        var allowsAccurate: Bool {
            lock.lock()
            defer { lock.unlock() }
            if let pausedUntil, Date() < pausedUntil { return false }
            return true
        }

        func recordSuccess() {
            lock.lock()
            failures = 0
            pausedUntil = nil
            lock.unlock()
        }

        func recordFailure() {
            lock.lock()
            failures += 1
            if failures >= 2 {
                failures = 0
                pausedUntil = Date().addingTimeInterval(600)
                SpeechLogStore.shared.append("Companion OCR: accurate pass keeps failing; using the fast pass for 10 minutes")
            }
            lock.unlock()
        }
    }

    private nonisolated static func recognize(_ image: CGImage, level: VNRequestTextRecognitionLevel) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = level == .accurate
        // The Neural Engine path can stall for minutes compiling its model;
        // the CPU path is just as fast once warm (~0.1 s per screen).
        if let stages = try? request.supportedComputeStageDevices {
            for (stage, devices) in stages {
                if let cpu = devices.first(where: { if case .cpu = $0 { return true } else { return false } }) {
                    request.setComputeDevice(cpu, for: stage)
                }
            }
        }
        let wanted = ["en-US", "ru-RU", "tr-TR", "uz-Latn", "de-DE", "fr-FR"]
        if level == .accurate, let supported = try? request.supportedRecognitionLanguages() {
            let usable = wanted.filter(supported.contains)
            if !usable.isEmpty { request.recognitionLanguages = usable }
        }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first,
                  candidate.confidence >= 0.3 else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return Line(text: text, box: observation.boundingBox, confidence: candidate.confidence)
        }
    }

    struct Mark: Sendable {
        let id: Int
        /// Image pixel space, origin top-left.
        let rect: CGRect
    }

    /// Draws a small numbered tag at the top-left corner of each element.
    nonisolated static func markedImage(_ image: CGImage, marks: [Mark]) -> CGImage? {
        let width = image.width
        let height = image.height
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let fontSize = max(10, CGFloat(width) / 115)
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        for mark in marks {
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 1)
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(mark.id)", attributes: attributes))
            let textWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
            let tag = CGRect(
                x: max(0, mark.rect.minX - 2),
                y: CGFloat(height) - max(0, mark.rect.minY - 2) - fontSize * 1.25,
                width: CGFloat(textWidth) + fontSize * 0.6,
                height: fontSize * 1.25
            )
            context.setFillColor(CGColor(red: 0.85, green: 0.1, blue: 0.45, alpha: 0.88))
            context.fill(tag)
            context.textPosition = CGPoint(x: tag.minX + fontSize * 0.3, y: tag.minY + fontSize * 0.28)
            CTLineDraw(line, context)
        }
        return context.makeImage()
    }

    nonisolated static func jpeg(from image: CGImage, maxWidth: CGFloat, quality: CGFloat) -> (data: Data, size: CGSize)? {
        let scale = min(1, maxWidth / CGFloat(max(image.width, 1)))
        let width = max(1, Int(CGFloat(image.width) * scale))
        let height = max(1, Int(CGFloat(image.height) * scale))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = context.makeImage() else { return nil }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, scaled, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (data as Data, CGSize(width: width, height: height))
    }
}

// MARK: - Accessibility

/// Walks the target window's accessibility tree and returns named controls
/// with their on-screen frames. Time-boxed so a huge web page or a hung app
/// cannot stall the reply.
@MainActor
struct AXScreenElementCollector {
    struct Item {
        let role: String
        let label: String
        let frame: CGRect
        let element: AXUIElement
        let interactive: Bool
    }

    let displayBounds: CGRect
    let deadline: Date
    var includeStaticText: Bool
    var maxNodes = 3_000

    private static var manualAccessibilityEnabled = Set<pid_t>()

    /// The file shown by the app's front window (AXDocument), e.g. a PDF.
    static func documentURL(processIdentifier pid: pid_t) -> URL? {
        let app = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success, let window else { return nil }
        var document: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXDocumentAttribute as CFString, &document) == .success,
              let path = document as? String, let url = URL(string: path), url.isFileURL else { return nil }
        return url
    }
    /// Chromium-embedded apps that ignore AXManualAccessibility.
    static let enhancedInterfaceApps: Set<String> = ["com.spotify.client"]

    func collect(processIdentifier pid: pid_t) -> (items: [Item], windowTitle: String) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        if !Self.manualAccessibilityEnabled.contains(pid) {
            // Chromium and Electron only build their web accessibility tree
            // when an assistive app asks for it. Electron answers to
            // AXManualAccessibility; CEF apps such as Spotify only to
            // AXEnhancedUserInterface (what VoiceOver sets).
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
            if Self.enhancedInterfaceApps.contains(bundleID) {
                AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
            Self.manualAccessibilityEnabled.insert(pid)
        }

        var items: [Item] = []
        let window = element(app, kAXFocusedWindowAttribute)
            ?? element(app, kAXMainWindowAttribute)
            ?? elements(app, kAXWindowsAttribute).first
        let windowTitle = window.map { string($0, kAXTitleAttribute) } ?? ""
        let windowFrame = window.flatMap(frame(of:))
        let clip = windowFrame.map { $0.intersection(displayBounds) } ?? displayBounds

        if let menuBar = element(app, kAXMenuBarAttribute) {
            for item in elements(menuBar, kAXChildrenAttribute) {
                let title = string(item, kAXTitleAttribute)
                guard !title.isEmpty, let itemFrame = frame(of: item), displayBounds.intersects(itemFrame) else { continue }
                items.append(Item(role: "menu", label: title, frame: itemFrame, element: item, interactive: true))
            }
        }

        guard let window else { return (items, windowTitle) }
        var visited = Set<Int>()
        var inspected = 0
        var stack: [(AXUIElement, Int)] = [(window, 0)]

        while let (current, depth) = stack.popLast() {
            if inspected >= maxNodes || Date() > deadline { break }
            inspected += 1
            guard visited.insert(Int(CFHash(current))).inserted else { continue }

            let values = attributes(current)
            if let item = makeItem(from: values, element: current, clip: clip) {
                items.append(item)
            }
            if depth < 45 {
                // Reverse so the stack visits children in document order.
                for child in values.children.reversed() {
                    stack.append((child, depth + 1))
                }
            }
        }
        return (items, windowTitle)
    }

    /// One-line description of whatever is under the mouse.
    func describeElement(at point: CGPoint) -> String {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.25)
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &found) == .success,
              let found else { return "" }
        let role = string(found, kAXRoleAttribute).replacingOccurrences(of: "AX", with: "")
        let label = [
            string(found, kAXTitleAttribute),
            string(found, kAXDescriptionAttribute),
            string(found, kAXHelpAttribute)
        ].first { !$0.isEmpty } ?? ""
        if string(found, kAXSubroleAttribute) == "AXSecureTextField" { return "\(role): password field" }
        let value = label.isEmpty ? String(string(found, kAXValueAttribute).prefix(160)) : ""
        let text = label.isEmpty ? value : label
        return text.isEmpty ? role : "\(role): \(text.prefix(160))"
    }

    // MARK: Item building

    private struct Attributes {
        var role = ""
        var subrole = ""
        var title = ""
        var description = ""
        var help = ""
        var placeholder = ""
        var position: CGPoint?
        var size: CGSize?
        var children: [AXUIElement] = []
    }

    private func makeItem(from values: Attributes, element: AXUIElement, clip: CGRect) -> Item? {
        guard let roleName = displayRole(role: values.role, subrole: values.subrole),
              let position = values.position,
              let size = values.size,
              size.width >= 3, size.height >= 3 else { return nil }
        let itemFrame = CGRect(origin: position, size: size)
        guard itemFrame.intersects(clip) else { return nil }

        var label = [values.title, values.description, values.help].first { !$0.isEmpty } ?? ""
        let isTextInput = ["text field", "text area", "search field", "combo box"].contains(roleName)
        if label.isEmpty, isTextInput { label = values.placeholder }
        if label.isEmpty, ["text", "popup button", "link", "option", "tab", "checkbox", "switch"].contains(roleName) {
            label = String(string(element, kAXValueAttribute).prefix(140))
        }
        if roleName == "password field" { label = label.isEmpty ? "password" : label }
        if label.isEmpty {
            guard isTextInput || roleName == "password field" else { return nil }
            label = "unlabeled"
        }
        if roleName == "image", values.description.isEmpty { return nil }
        let interactive = roleName != "text" && roleName != "image"
        return Item(role: roleName, label: label, frame: itemFrame, element: element, interactive: interactive)
    }

    private func displayRole(role: String, subrole: String) -> String? {
        switch subrole {
        case "AXSecureTextField": return "password field"
        case "AXSearchField": return "search field"
        case "AXTabButton": return "tab"
        case "AXSwitch": return "switch"
        default: break
        }
        switch role {
        case "AXButton": return "button"
        case "AXLink": return "link"
        case "AXTextField": return "text field"
        case "AXTextArea": return "text area"
        case "AXCheckBox": return "checkbox"
        case "AXRadioButton": return "option"
        case "AXPopUpButton": return "popup button"
        case "AXMenuButton": return "menu button"
        case "AXComboBox": return "combo box"
        case "AXSlider": return "slider"
        case "AXMenuItem": return "menu item"
        case "AXMenuBarItem": return "menu"
        case "AXDisclosureTriangle": return "disclosure"
        case "AXIncrementor": return "stepper"
        case "AXImage": return "image"
        case "AXStaticText": return includeStaticText ? "text" : nil
        default: return nil
        }
    }

    // MARK: AX helpers

    private func attributes(_ element: AXUIElement) -> Attributes {
        let names = [
            kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
            kAXHelpAttribute, kAXPlaceholderValueAttribute, kAXPositionAttribute, kAXSizeAttribute,
            kAXChildrenAttribute
        ] as CFArray
        var raw: CFArray?
        var result = Attributes()
        guard AXUIElementCopyMultipleAttributeValues(element, names, AXCopyMultipleAttributeOptions(rawValue: 0), &raw) == .success,
              let values = raw as? [AnyObject], values.count == 9 else { return result }

        func text(_ index: Int) -> String { values[index] as? String ?? "" }
        result.role = text(0)
        result.subrole = text(1)
        result.title = text(2)
        result.description = text(3)
        result.help = text(4)
        result.placeholder = text(5)
        result.position = axPoint(values[6])
        result.size = axSize(values[7])
        if let children = values[8] as? [AnyObject] {
            result.children = children.compactMap { item in
                let reference = item as CFTypeRef
                guard CFGetTypeID(reference) == AXUIElementGetTypeID() else { return nil }
                return unsafeDowncast(reference, to: AXUIElement.self)
            }
        }
        return result
    }

    private func axValue(_ object: AnyObject, type: AXValueType) -> AXValue? {
        let reference = object as CFTypeRef
        guard CFGetTypeID(reference) == AXValueGetTypeID() else { return nil }
        let value = unsafeDowncast(reference, to: AXValue.self)
        return AXValueGetType(value) == type ? value : nil
    }

    private func axPoint(_ object: AnyObject) -> CGPoint? {
        guard let value = axValue(object, type: .cgPoint) else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value, .cgPoint, &point) ? point : nil
    }

    private func axSize(_ object: AnyObject) -> CGSize? {
        guard let value = axValue(object, type: .cgSize) else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value, .cgSize, &size) ? size : nil
    }

    private func frame(of element: AXUIElement) -> CGRect? {
        var positionRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let positionRef, let sizeRef,
              let position = axPoint(positionRef as AnyObject),
              let size = axSize(sizeRef as AnyObject) else { return nil }
        return CGRect(origin: position, size: size)
    }

    private func string(_ element: AXUIElement, _ attribute: String) -> String {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return "" }
        return value as? String ?? ""
    }

    private func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let values = value as? [AnyObject] else { return [] }
        return values.compactMap { item in
            let reference = item as CFTypeRef
            guard CFGetTypeID(reference) == AXUIElementGetTypeID() else { return nil }
            return unsafeDowncast(reference, to: AXUIElement.self)
        }
    }
}
