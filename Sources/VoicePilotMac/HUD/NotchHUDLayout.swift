import AppKit

enum NotchHUDTuning {
    static let showNotchFrames = false
    static let showScreenMetrics = false

    static let fallbackNotchWidth: CGFloat = 182
    static let fallbackNotchHeight: CGFloat = 32
    static let podHeight: CGFloat = 32
    static let expandedWidth: CGFloat = 460
    static let liveWidth: CGFloat = 420
    static let expandedPodHeight: CGFloat = 196
    /// Room for the tallest answer plus its shadow; the window passes
    /// clicks through everywhere but the hovered island.
    static let windowHeight: CGFloat = 240
    /// The inward curves where the island meets the top edge.
    static let shoulder: CGFloat = 6
    static let podTopInset: CGFloat = 0
    static let leftSideWidth: CGFloat = 54
    static let rightSideWidth: CGFloat = 54
    static let sideGap: CGFloat = 0

    /// How long an answer stays open: roughly the time to read it.
    static func readingTime(for text: String) -> TimeInterval {
        min(16, 3.5 + Double(text.count) / 14)
    }
    static let leftSideBorderWidth: CGFloat = 1
    static let rightSideBorderWidth: CGFloat = 1
    static let leftSideBorderOpacity: Double = 0
    static let rightSideBorderOpacity: Double = 0
    static let leftSideTopLeftRadius: CGFloat = 9
    static let leftSideTopRightRadius: CGFloat = 0
    static let leftSideBottomRightRadius: CGFloat = 9
    static let leftSideBottomLeftRadius: CGFloat = 0
    static let rightSideTopLeftRadius: CGFloat = 0
    static let rightSideTopRightRadius: CGFloat = 0
    static let rightSideBottomRightRadius: CGFloat = 9
    static let rightSideBottomLeftRadius: CGFloat = 0
}

struct NotchHUDLayout: Equatable {
    let screenFrame: CGRect
    let visibleFrame: CGRect
    let safeAreaInsetsTop: CGFloat
    let usedRuntimeNotchMeasurement: Bool

    let screenTopY: CGFloat
    let screenCenterX: CGFloat
    let notchHeight: CGFloat
    let notchWidth: CGFloat
    let notchLeftX: CGFloat
    let notchRightX: CGFloat
    let podHeight: CGFloat
    let podY: CGFloat
    let leftPodFrame: CGRect
    let rightPodFrame: CGRect
    let notchFrame: CGRect

    var windowFrame: CGRect {
        let width = min(max(NotchHUDTuning.expandedWidth, NotchHUDTuning.liveWidth) + 2 * NotchHUDTuning.shoulder + 40, screenFrame.width - 40)
        return CGRect(
            x: screenCenterX - width / 2,
            y: screenTopY - NotchHUDTuning.windowHeight - NotchHUDTuning.podTopInset,
            width: width,
            height: NotchHUDTuning.windowHeight
        )
    }

    var measurementSummary: String {
        usedRuntimeNotchMeasurement ? "runtime" : "fallback"
    }

    static func make(for screen: NSScreen?, model: HUDViewModel) -> NotchHUDLayout {
        let fallbackFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let screenFrame = screen?.frame ?? fallbackFrame
        let visibleFrame = screen?.visibleFrame ?? screenFrame
        let runtime = runtimeNotchMetrics(for: screen, screenFrame: screenFrame)
        let topInset = NotchHUDTuning.podTopInset
        let podHeight = NotchHUDTuning.podHeight
        let screenTopY = screenFrame.maxY
        let podY = screenTopY - podHeight - topInset
        let centerX = screenFrame.midX
        let measuredNotchWidth = runtime?.width ?? NotchHUDTuning.fallbackNotchWidth
        let measuredNotchHeight = runtime?.height ?? NotchHUDTuning.fallbackNotchHeight
        let notchWidth = min(measuredNotchWidth, NotchHUDTuning.fallbackNotchWidth)
        let notchHeight = min(max(measuredNotchHeight, 24), NotchHUDTuning.fallbackNotchHeight)
        let notchLeftX = centerX - notchWidth / 2
        let notchRightX = centerX + notchWidth / 2
        let sideGap = NotchHUDTuning.sideGap

        return NotchHUDLayout(
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            safeAreaInsetsTop: runtime?.safeAreaTop ?? 0,
            usedRuntimeNotchMeasurement: runtime?.usedRuntimeMeasurement ?? false,
            screenTopY: screenTopY,
            screenCenterX: centerX,
            notchHeight: notchHeight,
            notchWidth: notchWidth,
            notchLeftX: notchLeftX,
            notchRightX: notchRightX,
            podHeight: podHeight,
            podY: podY,
            leftPodFrame: CGRect(
                x: notchLeftX - sideGap - NotchHUDTuning.leftSideWidth - screenFrame.minX,
                y: 0,
                width: NotchHUDTuning.leftSideWidth,
                height: podHeight
            ),
            rightPodFrame: CGRect(
                x: notchRightX + sideGap - screenFrame.minX,
                y: 0,
                width: NotchHUDTuning.rightSideWidth,
                height: podHeight
            ),
            notchFrame: CGRect(x: notchLeftX - screenFrame.minX, y: 0, width: notchWidth, height: podHeight)
        )
    }

    private static func clamp(_ value: CGFloat, to range: ClosedRange<CGFloat>) -> CGFloat {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private static func runtimeNotchMetrics(for screen: NSScreen?, screenFrame: CGRect) -> NotchMetrics? {
        guard let screen else { return nil }
        var safeAreaTop: CGFloat = 0

        if #available(macOS 12.0, *) {
            safeAreaTop = screen.safeAreaInsets.top
            if let leftArea = screen.auxiliaryTopLeftArea,
               let rightArea = screen.auxiliaryTopRightArea {
                let width = rightArea.minX - leftArea.maxX
                let height = max(screenFrame.maxY - leftArea.minY, screenFrame.maxY - rightArea.minY, safeAreaTop)
                if isPlausibleNotch(width: width, height: height, screenFrame: screenFrame) {
                    return NotchMetrics(width: width, height: height, safeAreaTop: safeAreaTop, usedRuntimeMeasurement: true)
                }
            }

            if safeAreaTop >= 20 {
                let estimatedWidth = clamp(screenFrame.width * 0.135, to: 210...230)
                let estimatedHeight = clamp(safeAreaTop, to: 28...34)
                return NotchMetrics(width: estimatedWidth, height: estimatedHeight, safeAreaTop: safeAreaTop, usedRuntimeMeasurement: true)
            }
        }

        return nil
    }

    private static func isPlausibleNotch(width: CGFloat, height: CGFloat, screenFrame: CGRect) -> Bool {
        width >= 120 &&
            width <= min(360, screenFrame.width * 0.28) &&
            height >= 20 &&
            height <= 70
    }
}

private struct NotchMetrics: Equatable {
    let width: CGFloat
    let height: CGFloat
    let safeAreaTop: CGFloat
    let usedRuntimeMeasurement: Bool
}
