import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Something visible on screen that the companion can talk about, point at,
/// or click. Frames are global Quartz coordinates in points (origin at the
/// top-left of the primary display), the space CGEvent and AX use.
struct ScreenElement: Sendable, Equatable {
    enum Source: String, Sendable {
        case accessibility
        case text
    }

    let id: Int
    let role: String
    let label: String
    let frame: CGRect
    let source: Source

    var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
}

/// What the companion saw when the user asked: the screen under the cursor,
/// as a screenshot and as a numbered element list.
///
/// Main-actor confined because it keeps live AX references for clicking.
@MainActor
struct ScreenSnapshot {
    /// Display that was captured, in global Quartz points.
    var displayBounds: CGRect
    /// JPEG sent to vision models, or nil when unavailable or disabled.
    var imageJPEG: Data?
    /// Size of the coordinate space described to the model. Equals the JPEG
    /// pixel size when there is an image, else the display size in points.
    var referenceSize: CGSize
    var elements: [ScreenElement]
    var activeApplication: String
    var activeBundleIdentifier: String?
    var windowTitle: String
    /// Mouse location in global Quartz points.
    var cursorLocation: CGPoint
    var cursorElementDescription: String
    var notes: [String]
    var accessibilityElements: [Int: AXUIElement] = [:]
    /// The screenshot carries numbered tags matching the element list.
    var imageHasMarks = false
    /// All text read off the screen, in reading order, for "explain this".
    var screenText = ""
    /// The file the front window shows (a PDF in Preview), if any.
    var documentURL: URL?

    static func empty(cursor: CGPoint = .zero) -> ScreenSnapshot {
        ScreenSnapshot(
            displayBounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
            imageJPEG: nil,
            referenceSize: CGSize(width: 1440, height: 900),
            elements: [],
            activeApplication: "",
            activeBundleIdentifier: nil,
            windowTitle: "",
            cursorLocation: cursor,
            cursorElementDescription: "",
            notes: []
        )
    }

    func element(id: Int) -> ScreenElement? {
        elements.first { $0.id == id }
    }

    private var scale: CGFloat {
        guard displayBounds.width > 0 else { return 1 }
        return referenceSize.width / displayBounds.width
    }

    /// Model coordinates (screenshot pixels) to global Quartz points.
    func globalPoint(fromReference point: CGPoint) -> CGPoint {
        let factor = scale > 0 ? scale : 1
        return CGPoint(
            x: displayBounds.minX + point.x / factor,
            y: displayBounds.minY + point.y / factor
        )
    }

    /// Global Quartz points to model coordinates (screenshot pixels).
    func referencePoint(fromGlobal point: CGPoint) -> CGPoint {
        CGPoint(
            x: (point.x - displayBounds.minX) * scale,
            y: (point.y - displayBounds.minY) * scale
        )
    }

    func contains(referencePoint point: CGPoint) -> Bool {
        point.x >= 0 && point.y >= 0 && point.x <= referenceSize.width && point.y <= referenceSize.height
    }

    /// Element list in the compact form the prompt uses.
    var elementListText: String {
        guard !elements.isEmpty else { return "(no elements could be read)" }
        return elements.map { element in
            let center = referencePoint(fromGlobal: element.center)
            let label = element.label
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\"", with: "'")
            return "[\(element.id)] \(element.role) \"\(label.prefix(90))\" @(\(Int(center.x)),\(Int(center.y)))"
        }
        .joined(separator: "\n")
    }

    /// Finds the element the model most likely meant when it gave raw
    /// coordinates and a label, so the buddy lands on the real control.
    func snappedElement(near reference: CGPoint, label: String) -> ScreenElement? {
        let global = globalPoint(fromReference: reference)
        let wanted = StringNormalizer.normalize(label)
        let radius: CGFloat = 140

        let scored = elements.compactMap { element -> (ScreenElement, Double)? in
            let distance = hypot(element.center.x - global.x, element.center.y - global.y)
            let inside = element.frame.insetBy(dx: -6, dy: -6).contains(global)
            guard inside || distance <= radius else { return nil }
            let text = StringNormalizer.normalize(element.label)
            var score = 0.0
            if !wanted.isEmpty, !text.isEmpty {
                if text == wanted { score += 3 }
                else if text.contains(wanted) || wanted.contains(text) { score += 2 }
                else { score += StringNormalizer.similarity(text, wanted) * 1.5 }
            }
            if inside { score += 1.2 }
            score += Double(max(0, radius - distance) / radius)
            return (element, score)
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 >= 1.6 else { return nil }
        return best.0
    }
}

extension ScreenSnapshot {
    /// What to circle on screen (Quartz frames): the model's `draw` list;
    /// else every control the reply names, in the order named ("press Bold,
    /// then pick Text color" → 1 Bold, 2 Text color); else the pointed one.
    func drawingTargets(for response: CompanionResponse) -> [(frame: CGRect, label: String)] {
        var used = Set<Int>()
        let listed = response.drawings.compactMap { drawing -> (frame: CGRect, label: String)? in
            guard let element = element(id: drawing.element), used.insert(element.id).inserted else { return nil }
            return (element.frame, drawing.label)
        }
        if !listed.isEmpty { return listed }

        // Names written as on screen (case matters: "Back" the button, not
        // "go back"), longest first so "Text color" wins over "Text".
        var mentions: [(position: String.Index, element: ScreenElement)] = []
        var claimed: [Range<String.Index>] = []
        for element in elements.sorted(by: { $0.label.count > $1.label.count }) {
            let label = element.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard label.count >= 3, label.count <= 40, !used.contains(element.id) else { continue }
            guard let range = response.reply.range(of: label),
                  !claimed.contains(where: { $0.overlaps(range) }),
                  Self.isWholeWord(range, in: response.reply) else { continue }
            claimed.append(range)
            used.insert(element.id)
            mentions.append((range.lowerBound, element))
        }
        let ordered = mentions.sorted { $0.position < $1.position }.prefix(4)
        if ordered.count >= 2 {
            return ordered.enumerated().map { ($0.element.element.frame, String($0.offset + 1)) }
        }
        if let target = pointTarget(for: response) {
            let frame = target.element?.frame ?? CGRect(x: target.point.x - 22, y: target.point.y - 22, width: 44, height: 44)
            return [(frame, "")]
        }
        return ordered.map { ($0.element.frame, "") }
    }

    private static func isWholeWord(_ range: Range<String.Index>, in text: String) -> Bool {
        let before = range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : " "
        let after = range.upperBound < text.endIndex ? text[range.upperBound] : " "
        return !before.isLetter && !before.isNumber && !after.isLetter && !after.isNumber
    }

    struct PointTarget {
        /// Global Quartz point.
        var point: CGPoint
        var label: String
        var element: ScreenElement?
    }

    /// Where the buddy should go for this answer: the numbered element, else
    /// raw coordinates snapped to a matching control, else the element the
    /// answer clicks.
    func pointTarget(for response: CompanionResponse) -> PointTarget? {
        func target(_ element: ScreenElement) -> PointTarget {
            PointTarget(point: element.center, label: element.label, element: element)
        }
        let quoted = quotedElements(in: response.reply)
        if response.pointElement > 0, let element = element(id: response.pointElement) {
            // Models sometimes name one control and number another; trust the
            // name when it clearly identifies a different element.
            if !response.pointLabel.isEmpty, !Self.labelsAgree(element.label, response.pointLabel),
               let named = elementNamed(response.pointLabel) {
                return target(named)
            }
            let reply = StringNormalizer.normalize(response.reply)
            if quoted.count == 1, let mentioned = quoted.first, mentioned.id != element.id,
               !reply.contains(StringNormalizer.normalize(element.label)) {
                return target(mentioned)
            }
            return target(element)
        }
        if let named = elementNamed(response.pointLabel) ?? (quoted.count == 1 ? quoted.first : nil) {
            return target(named)
        }
        if response.pointX >= 0, response.pointY >= 0,
           let raw = rawPointTarget(x: response.pointX, y: response.pointY, label: response.pointLabel) {
            return raw
        }
        if let click = response.steps.first(where: { $0.kind == .clickElement }),
           let id = Int(click.value),
           let element = element(id: id) {
            return PointTarget(point: element.center, label: response.pointLabel.isEmpty ? element.label : response.pointLabel, element: element)
        }
        return nil
    }

    /// Raw coordinates are a fallback; some vision models answer in a
    /// 0-1000 grid instead of pixels, so both readings are tried and the one
    /// that lands on a matching control wins.
    private func rawPointTarget(x: Double, y: Double, label: String) -> PointTarget? {
        let pixel = CGPoint(x: x, y: y)
        var readings = [pixel]
        if x <= 1000, y <= 1000 {
            readings.append(CGPoint(x: x / 1000 * referenceSize.width, y: y / 1000 * referenceSize.height))
        }
        for reading in readings {
            if let snapped = snappedElement(near: reading, label: label) {
                return PointTarget(point: snapped.center, label: label.isEmpty ? snapped.label : label, element: snapped)
            }
        }
        // Unsnapped coordinates are only trusted from a model that saw the
        // screenshot and said what it points at.
        guard imageJPEG != nil, !label.isEmpty, contains(referencePoint: pixel) else { return nil }
        return PointTarget(point: globalPoint(fromReference: pixel), label: label, element: nil)
    }

    /// The element whose label is exactly `label`, nearest the cursor when
    /// several share it; else the only element containing it.
    func elementNamed(_ label: String) -> ScreenElement? {
        let wanted = StringNormalizer.normalize(label)
        guard wanted.count >= 2 else { return nil }
        let exact = elements.filter { StringNormalizer.normalize($0.label) == wanted }
        if let nearest = exact.min(by: { distanceToCursor($0) < distanceToCursor($1) }) { return nearest }
        guard wanted.count >= 4 else { return nil }
        let containing = elements.filter { StringNormalizer.normalize($0.label).contains(wanted) }
        return containing.count == 1 ? containing.first : nil
    }

    /// Elements named in quotes in the reply ('Share', "Share", «Share», “Share”).
    func quotedElements(in reply: String) -> [ScreenElement] {
        let pattern = #"(?<![\p{L}])['‘"“«]([^'’"”»]{2,60})['’"”»](?![\p{L}])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(reply.startIndex..., in: reply)
        var found: [ScreenElement] = []
        for match in regex.matches(in: reply, range: range) {
            guard let inner = Range(match.range(at: 1), in: reply) else { continue }
            let wanted = StringNormalizer.normalize(String(reply[inner]))
            if let element = elements
                .filter({ StringNormalizer.normalize($0.label) == wanted })
                .min(by: { distanceToCursor($0) < distanceToCursor($1) }),
               !found.contains(where: { $0.id == element.id }) {
                found.append(element)
            }
        }
        return found
    }

    private func distanceToCursor(_ element: ScreenElement) -> CGFloat {
        hypot(element.center.x - cursorLocation.x, element.center.y - cursorLocation.y)
    }

    static func labelsAgree(_ lhs: String, _ rhs: String) -> Bool {
        let a = StringNormalizer.normalize(lhs)
        let b = StringNormalizer.normalize(rhs)
        guard !a.isEmpty, !b.isEmpty else { return true }
        return a == b || a.contains(b) || b.contains(a)
    }

    /// The element under the mouse, or the closest one within a short reach.
    var elementUnderCursor: ScreenElement? {
        if let inside = elements
            .filter({ $0.frame.insetBy(dx: -4, dy: -4).contains(cursorLocation) })
            .min(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
            return inside
        }
        return elements
            .map { ($0, hypot($0.center.x - cursorLocation.x, $0.center.y - cursorLocation.y)) }
            .filter { $0.1 < 60 }
            .min(by: { $0.1 < $1.1 })?.0
    }
}

enum ScreenGeometry {
    /// Height of the display whose AppKit origin is (0,0); Quartz and AppKit
    /// global spaces are mirrored around it.
    @MainActor
    static var primaryDisplayHeight: CGFloat {
        NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.screens.first?.frame.height
            ?? CGDisplayBounds(CGMainDisplayID()).height
    }

    @MainActor
    static func appKitPoint(fromQuartz point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryDisplayHeight - point.y)
    }

    @MainActor
    static func quartzPoint(fromAppKit point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryDisplayHeight - point.y)
    }

    @MainActor
    static func screen(containingAppKitPoint point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
            ?? NSScreen.screens.min(by: {
                distance(from: point, to: $0.frame) < distance(from: point, to: $1.frame)
            })
    }

    @MainActor
    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    private static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }
}
