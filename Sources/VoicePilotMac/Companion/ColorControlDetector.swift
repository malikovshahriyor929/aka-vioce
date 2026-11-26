import CoreGraphics
import Foundation

/// Finds solid colored controls in a screenshot: the round green Play
/// button, a red record dot, a blue Send button. Accessibility and OCR miss
/// controls that are only an icon on a colored shape, and the text model
/// cannot see colors, so these are added to the element list by color.
enum ColorControlDetector {
    struct Control: Equatable, Sendable {
        /// "green", "red", ...
        let color: String
        let isRound: Bool
        /// In display points (Quartz, top-left origin).
        let frame: CGRect

        var label: String { "\(color) \(isRound ? "round " : "")button" }
    }

    /// Controls in `image`, which covers `displayBounds`. Best candidates first.
    static func detect(in image: CGImage, displayBounds: CGRect, limit: Int = 8) -> [Control] {
        let width = 480
        let height = max(1, Int((Double(image.height) / Double(image.width) * Double(width)).rounded()))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return [] }

        // Color bucket per pixel (-1 = not a vivid color).
        var bucket = [Int8](repeating: -1, count: width * height)
        for index in 0..<(width * height) {
            bucket[index] = colorBucket(red: pixels[index * 4], green: pixels[index * 4 + 1], blue: pixels[index * 4 + 2])
        }

        var visited = [Bool](repeating: false, count: width * height)
        var found: [(control: Control, score: Double)] = []
        var queue: [Int] = []
        for start in 0..<(width * height) where bucket[start] >= 0 && !visited[start] {
            let color = bucket[start]
            queue.removeAll(keepingCapacity: true)
            queue.append(start)
            visited[start] = true
            var head = 0
            var minX = width, minY = height, maxX = 0, maxY = 0
            while head < queue.count {
                let current = queue[head]
                head += 1
                let x = current % width
                let y = current / width
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                for next in [current - 1, current + 1, current - width, current + width] {
                    guard next >= 0, next < width * height, !visited[next], bucket[next] == color else { continue }
                    if abs(next % width - x) > 1 { continue }
                    visited[next] = true
                    queue.append(next)
                }
            }
            let area = queue.count
            let boxWidth = maxX - minX + 1
            let boxHeight = maxY - minY + 1
            // Button sized (roughly 18-120 points across), compact and solid.
            guard area >= 30, area <= 1_500 else { continue }
            let aspect = Double(boxWidth) / Double(boxHeight)
            guard aspect >= 0.5, aspect <= 4 else { continue }
            let fill = Double(area) / Double(boxWidth * boxHeight)
            guard fill >= 0.6 else { continue }
            let round = aspect >= 0.8 && aspect <= 1.25 && fill >= 0.66 && fill <= 0.88
            let scaleX = displayBounds.width / CGFloat(width)
            let scaleY = displayBounds.height / CGFloat(height)
            let frame = CGRect(
                x: displayBounds.minX + CGFloat(minX) * scaleX,
                y: displayBounds.minY + CGFloat(minY) * scaleY,
                width: CGFloat(boxWidth) * scaleX,
                height: CGFloat(boxHeight) * scaleY
            )
            let score = fill + (round ? 0.3 : 0) + min(Double(area), 400) / 2_000
            found.append((Control(color: colorNames[Int(color)], isRound: round, frame: frame), score))
        }
        return found.sorted { $0.score > $1.score }.prefix(limit).map(\.control)
    }

    private static let colorNames = ["red", "orange", "yellow", "green", "blue", "purple", "pink"]

    /// Vivid colors only: grey, white, black and dark UI are ignored.
    static func colorBucket(red: UInt8, green: UInt8, blue: UInt8) -> Int8 {
        let r = Double(red) / 255, g = Double(green) / 255, b = Double(blue) / 255
        let maxValue = max(r, g, b), minValue = min(r, g, b)
        let delta = maxValue - minValue
        guard maxValue >= 0.45, delta / maxValue >= 0.5 else { return -1 }
        var hue: Double
        if maxValue == r {
            hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6)
        } else if maxValue == g {
            hue = 60 * ((b - r) / delta + 2)
        } else {
            hue = 60 * ((r - g) / delta + 4)
        }
        if hue < 0 { hue += 360 }
        switch hue {
        case ..<15, 345...: return 0
        case ..<40: return 1
        case ..<70: return 2
        case ..<170: return 3
        case ..<260: return 4
        case ..<300: return 5
        default: return 6
        }
    }
}
