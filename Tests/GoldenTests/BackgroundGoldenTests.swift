import CoreGraphics
import Foundation
import OCBackground
import OCCore
import TestSupport
import Testing

/// Background renderer goldens: one design per fill family plus a
/// composed content+shadow output. Record mode (`OC_RECORD_GOLDENS=1`)
/// rewrites references from the current renderer; CI never records.
@Suite struct BackgroundGoldenTests {
    private static let tolerance: UInt8 = 0
    private static let maxDifferingFraction = 0.0

    @Test func linearDesignMatchesReference() throws {
        try Self.checkDesign(id: "linear-dusk", reference: "background-linear-dusk")
    }

    @Test func radialDesignMatchesReference() throws {
        try Self.checkDesign(id: "radial-lantern", reference: "background-radial")
    }

    @Test func wavesDesignMatchesReference() throws {
        let waves = BackgroundLibrary.allDesigns.first { $0.category == .waves }
        let design = try #require(waves)
        try Self.checkDesign(id: design.id, reference: "background-waves")
    }

    @Test func meshDesignMatchesReference() throws {
        let mesh = BackgroundLibrary.allDesigns.first { $0.category == .mesh }
        let design = try #require(mesh)
        try Self.checkDesign(id: design.id, reference: "background-mesh")
    }

    @Test func composedContentMatchesReference() throws {
        let content = try #require(
            SyntheticCaptureImage.solid(width: 64, height: 48, red: 0.92, green: 0.92, blue: 0.94))
        let style = BackgroundStyle(
            fill: .library(designID: "linear-dusk"), padding: 24,
            contentCornerRadius: 8, shadowRadius: 16, shadowOpacity: 0.4, shadowOffsetY: 6)
        let rendered = try #require(BackgroundRenderer.compose(content: content, style: style))
        let unshadowed = try #require(
            BackgroundRenderer.compose(
                content: content,
                style: BackgroundStyle(
                    fill: .library(designID: "linear-dusk"), padding: 24,
                    contentCornerRadius: 8, shadowRadius: 0, shadowOpacity: 0, shadowOffsetY: 0)))
        let shadowProbe = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 56, pointY: 76))
        let cleanProbe = try #require(SyntheticCaptureImage.pixel(unshadowed, pointX: 56, pointY: 76))
        #expect(
            shadowProbe.red < cleanProbe.red || shadowProbe.green < cleanProbe.green
                || shadowProbe.blue < cleanProbe.blue,
            "rounded-corner shadow must cast outside content bounds")
        try Self.check(rendered, reference: "background-composed")
    }

    @Test func windowBackgroundBridgeMatchesFramingReference() throws {
        // BGT-07: the window-framing fixture re-rendered through the
        // editor background path must match P2's framing reference —
        // same renderer, visually identical results.
        let base = try #require(
            SyntheticCaptureImage.solid(width: 96, height: 64, red: 0.9, green: 0.3, blue: 0.2))
        let framing = WindowFraming(
            style: FramingStyle(
                padding: 24,
                background: .color(red: 0.1, green: 0.2, blue: 0.6, alpha: 1),
                contentCornerRadius: 12,
                shadowRadius: 20, shadowOpacity: 0.4, shadowOffsetY: 8))
        let style = WindowBackgroundBridge.style(from: framing, background: framing.effectiveStyle.background)
        let rendered = try #require(BackgroundRenderer.compose(content: base, style: style))
        try Self.check(rendered, reference: "capture-framing-shadow-rounding")
    }

    // MARK: - Harness

    private static func checkDesign(id: String, reference name: String) throws {
        let content = try #require(
            SyntheticCaptureImage.solid(width: 48, height: 32, red: 0.9, green: 0.9, blue: 0.9))
        let style = BackgroundStyle(
            fill: .library(designID: id), padding: 12,
            contentCornerRadius: 0, shadowRadius: 0, shadowOpacity: 0, shadowOffsetY: 0)
        let rendered = try #require(BackgroundRenderer.compose(content: content, style: style))
        try Self.check(rendered, reference: name)
    }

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
            .deletingLastPathComponent()
            .appendingPathComponent("References", isDirectory: true)
        try FileManager.default.createDirectory(at: references, withIntermediateDirectories: true)
        try data.write(to: references.appendingPathComponent("\(name).png", isDirectory: false))
    }
}
