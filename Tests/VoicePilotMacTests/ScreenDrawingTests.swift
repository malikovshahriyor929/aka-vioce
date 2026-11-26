import SwiftUI
import XCTest
@testable import VoicePilotMac

@MainActor
final class ScreenDrawingTests: XCTestCase {
    func testRectConversionKeepsSize() {
        let quartz = CGRect(x: 100, y: 50, width: 80, height: 30)
        let appKit = VoicePilotAppModel.appKitRect(quartz)
        XCTAssertEqual(appKit.size, quartz.size)
        XCTAssertEqual(ScreenGeometry.quartzPoint(fromAppKit: CGPoint(x: appKit.minX, y: appKit.maxY)).y, quartz.minY, accuracy: 0.5)
    }

    /// Renders rings, notes and arrows over a screenshot so they can be looked
    /// at. Set VOICEPILOT_DRAWING_BACKGROUND (a 1512x949 point window capture)
    /// and VOICEPILOT_DRAWING_OUTPUT (a .png path).
    func testRenderDrawingsForReview() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["VOICEPILOT_DRAWING_OUTPUT"] else { throw XCTSkip("Set VOICEPILOT_DRAWING_OUTPUT") }
        let size = CGSize(width: 1512, height: 949)
        let screen = CGRect(origin: .zero, size: size)
        func ring(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ label: String) -> ScreenDrawing {
            ScreenDrawing(frame: CGRect(x: x, y: size.height - y - h, width: w, height: h), label: label)
        }
        let drawings = [
            ring(410, 80, 70, 30, "1"),
            ring(450, 248, 140, 26, "2"),
            ring(1065, 155, 47, 50, "3")
        ]
        let background: AnyView
        if let path = environment["VOICEPILOT_DRAWING_BACKGROUND"], let image = NSImage(contentsOfFile: path) {
            background = AnyView(Image(nsImage: image).resizable().frame(width: size.width, height: size.height))
        } else {
            background = AnyView(Color(white: 0.12))
        }
        let view = ZStack(alignment: .topLeading) {
            background
            ScreenDrawingLayer(drawings: drawings, screenFrame: screen, drawn: true)
        }
        .frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.nsImage)
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: output))
    }
}
