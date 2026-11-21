import CoreGraphics
import Foundation
import OCBackground
import OCCapture
import OCCore
import TestSupport
import Testing

/// Capture pipeline goldens: downscaling, color conversion, framing
/// (shadow/rounding), cursor compositing, and spanning stitch output.
/// Record mode (`OC_RECORD_GOLDENS=1`) rewrites references from the
/// current renderers; CI never records. References fix sRGB, fixture
/// dimensions, and tolerance; no system materials or fonts are involved.
@Suite struct CaptureGoldenTests {
    private static let tolerance: UInt8 = 0
    private static let maxDifferingFraction = 0.0

    @Test func downscaleMatchesReference() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let rendered = CaptureColor.downscaleTo1x(card, sourceScale: .retina)
        let topLeft = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 8, pointY: 8))
        let topRight = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 24, pointY: 8))
        let bottomLeft = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 8, pointY: 24))
        let bottomRight = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 24, pointY: 24))
        #expect(topLeft.red > 220 && topLeft.green < 30 && topLeft.blue < 30)
        #expect(topRight.green > 220 && topRight.red < 30 && topRight.blue < 30)
        #expect(bottomLeft.blue > 220 && bottomLeft.red < 30 && bottomLeft.green < 30)
        #expect(bottomRight.red > 220 && bottomRight.green > 220 && bottomRight.blue > 220)
        try Self.check(rendered, reference: "capture-downscale-1x")
    }

    @Test func srgbConversionMatchesReference() throws {
        guard let p3Space = CGColorSpace(name: CGColorSpace.displayP3) else {
            Issue.record("Display-P3 color space unavailable")
            return
        }
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 128, height: 128, space: p3Space))
        let rendered = CaptureColor.applyPolicy(card, policy: .convertToSRGB)
        try Self.check(rendered, reference: "capture-srgb-conversion")
    }

    @Test func framingMatchesReference() throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 96, height: 64, red: 0.9, green: 0.3, blue: 0.2))
        let style = FramingStyle(
            padding: 24,
            background: .color(red: 0.1, green: 0.2, blue: 0.6, alpha: 1),
            contentCornerRadius: 12,
            shadowRadius: 20, shadowOpacity: 0.4, shadowOffsetY: 8)
        let rendered = try #require(FramingRenderer.compose(base: base, style: style))
        // Verify non-zero shadow darkens the blue padding band below rounded content
        // while far corners stay near clean background blue.
        let corner = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 2, pointY: 2))
        let belowContent = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 72, pointY: 92))
        #expect(belowContent.blue + 10 < corner.blue, "rounded-corner drop shadow must darken padding margin")
        let inside = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 72, pointY: 56))
        #expect(inside.red > 200 && inside.blue < 70)
        try Self.check(rendered, reference: "capture-framing-shadow-rounding")
    }

    @Test func cursorCompositeMatchesReference() throws {
        let base = try #require(SyntheticCaptureImage.solid(width: 96, height: 96, red: 0.1, green: 0.1, blue: 0.1))
        let stampImage = try #require(
            SyntheticCaptureImage.solid(width: 16, height: 16, red: 1, green: 1, blue: 1))
        let stamp = CursorStamp(
            image: stampImage, hotspot: CGPoint(x: 2, y: 2),
            positionQuartzPoints: CGPoint(x: 40, y: 40), scale: .one)
        let rendered = CaptureColor.compositeCursor(
            base: base, stamp: stamp, outputScale: .one, outputOriginQuartzPoints: .zero)
        #expect(rendered.applied)
        try Self.check(rendered.image, reference: "capture-cursor-composite")
    }

    @Test func spanningStitchMatchesReference() throws {
        let left = try #require(SyntheticCaptureImage.solid(width: 64, height: 64, red: 1, green: 0, blue: 0))
        let right = try #require(SyntheticCaptureImage.solid(width: 64, height: 64, red: 0, green: 0, blue: 1))
        let sources = [
            StitchSource(image: left, frameQuartzPoints: CGRect(x: 0, y: 0, width: 64, height: 64), scale: .one),
            StitchSource(image: right, frameQuartzPoints: CGRect(x: 64, y: 0, width: 64, height: 64), scale: .one),
        ]
        let selection = SpanningSelection(
            rectPoints: CGRect(x: 32, y: 0, width: 64, height: 64),
            displayIDs: [1, 2], outputScale: .one)
        let rendered = try #require(AreaStitch.stitch(sources: sources, selection: selection))
        try Self.check(rendered, reference: "capture-spanning-stitch")
    }

    @Test func tonemapLeavesSDRBitIdentical() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard())
        let rendered = CaptureColor.tonemapToSDR(card)
        let comparison = try #require(TestImageComparator.compare(rendered, card, tolerance: 0))
        #expect(comparison.differingPixelFraction == 0)
        #expect(comparison.maxChannelDelta == 0)
    }

    // MARK: - Harness

    private static func check(_ rendered: CGImage, reference name: String) throws {
        if ProcessInfo.processInfo.environment["OC_RECORD_GOLDENS"] == "1" {
            try record(rendered, reference: name)
            return
        }
        let referenceURL = try #require(Bundle.module.url(forResource: name, withExtension: "png"))
        let referenceData = try Data(contentsOf: referenceURL)
        let reference = try #require(TestGradient.image(fromPNG: referenceData))
        let comparison = try #require(TestImageComparator.compare(rendered, reference, tolerance: tolerance))
        #expect(
            comparison.differingPixelFraction <= maxDifferingFraction,
            "differing fraction \(comparison.differingPixelFraction), max delta \(comparison.maxChannelDelta)")
    }

    private static func record(_ image: CGImage, reference name: String) throws {
        let data = try #require(TestGradient.pngData(from: image))
        let references = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/GoldenTests/References", isDirectory: true)
        try FileManager.default.createDirectory(at: references, withIntermediateDirectories: true)
        try data.write(to: references.appendingPathComponent("\(name).png", isDirectory: false))
    }
}
