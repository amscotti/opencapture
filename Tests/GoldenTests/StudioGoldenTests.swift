import CoreGraphics
import Foundation
import OCBackground
import OCCore
import OCRecording
import OCStudio
import TestSupport
import Testing

/// Studio render-graph goldens: background wrap, motion-blur average,
/// zoom crop/scale, and preset canvas placement over synthetic
/// frames. Record mode (`OC_RECORD_GOLDENS=1`) rewrites references
/// from the current graph; CI never records.
@Suite struct StudioGoldenTests {
    private static let tolerance: UInt8 = 0
    private static let maxDifferingFraction = 0.0

    private static func document() -> StudioProjectDocument {
        StudioProjectDocument(
            source: StudioSource(
                kind: .bundle,
                files: StudioSourceFiles(screen: "screen.mp4", journal: "events.json"),
                width: 64, height: 64, duration: 4, frameRate: 30),
            segments: [StudioSegment(sourceStart: 0, sourceEnd: 4)])
    }

    private static func journal() -> EventJournal {
        EventJournal(
            document: EventJournalDocument(events: [
                JournalEvent(kind: .cursor, outputTime: 0, x: 16, y: 16),
                JournalEvent(kind: .cursor, outputTime: 2, x: 48, y: 48),
            ]))
    }

    @Test func backgroundWrapMatchesReference() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 64))
        var doc = Self.document()
        doc.background = StudioBackgroundDecisions(
            style: BackgroundStyle(
                fill: .library(designID: "linear-dusk"), padding: 12,
                contentCornerRadius: 6, shadowRadius: 8, shadowOpacity: 0.4, shadowOffsetY: 4))
        let inputs = StudioFrameInputs(
            document: doc, timelineTime: 1, journal: Self.journal(),
            screenFrame: { _ in card })
        let rendered = try #require(StudioRenderGraph.render(inputs))
        // Asymmetric quadrantCard (TL=red, TR=green, BL=blue, BR=white) inside 12px padding.
        // Sample inner quadrant corners away from the interpolated cursor near center.
        let topLeft = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 20, pointY: 20))
        let topRight = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 68, pointY: 20))
        let bottomLeft = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 20, pointY: 68))
        let bottomRight = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 68, pointY: 68))
        #expect(topLeft.red > 220 && topLeft.green < 30 && topLeft.blue < 30)
        #expect(topRight.green > 220 && topRight.red < 30 && topRight.blue < 30)
        #expect(bottomLeft.blue > 220 && bottomLeft.red < 30 && bottomLeft.green < 30)
        #expect(bottomRight.red > 220 && bottomRight.green > 220 && bottomRight.blue > 220)
        try Self.check(rendered, reference: "studio-graph-background")
    }

    @Test func motionBlurAverageMatchesReference() throws {
        var doc = Self.document()
        doc.cursor.mode = .hide
        doc.blur = MotionBlurSettings(intensity: 1, maxSamples: 4)
        // Frames alternate red/blue at 100Hz: the 4-sample window
        // at t=2.5 straddles both, pinning the blend.
        let inputs = StudioFrameInputs(
            document: doc, timelineTime: 2.5, journal: Self.journal(),
            screenFrame: { time in
                let red = Int(time * 100) % 2 == 0
                return SyntheticCaptureImage.solid(
                    width: 64, height: 64, red: red ? 1 : 0, green: 0, blue: red ? 0 : 1)
            })
        let rendered = try #require(StudioRenderGraph.render(inputs))
        // Allow 1/255 rounding delta between Metal float addition and CPU uint8 .plusLighter.
        try Self.check(rendered, reference: "studio-graph-blur", tolerance: 1)
    }

    @Test func zoomCropMatchesReference() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 64))
        var doc = Self.document()
        doc.cursor.mode = .hide
        doc.zoom = StudioZoomTrack(keys: [
            StudioZoomKey(time: 0, centerX: 0.25, centerY: 0.25, scale: 2, origin: .manual)
        ])
        let inputs = StudioFrameInputs(
            document: doc, timelineTime: 1, journal: Self.journal(),
            screenFrame: { _ in card })
        let rendered = try #require(StudioRenderGraph.render(inputs))
        // Zoom center (0.25, 0.25) at 2x targets top-left red quadrant only.
        for (pointX, pointY) in [(16, 16), (48, 16), (16, 48), (48, 48)] {
            let pixel = try #require(SyntheticCaptureImage.pixel(rendered, pointX: pointX, pointY: pointY))
            #expect(pixel.red > 220 && pixel.green < 30 && pixel.blue < 30)
        }
        try Self.check(rendered, reference: "studio-graph-zoom")
    }

    @Test func presetCanvasMatchesReference() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 64))
        let placed = StudioRenderer.placeOnCanvas(card, preset: .landscape, canvasWidth: 192, canvasHeight: 108)
        let topLeft = try #require(SyntheticCaptureImage.pixel(placed, pointX: 68, pointY: 24))
        let topRight = try #require(SyntheticCaptureImage.pixel(placed, pointX: 124, pointY: 24))
        let bottomLeft = try #require(SyntheticCaptureImage.pixel(placed, pointX: 68, pointY: 84))
        let bottomRight = try #require(SyntheticCaptureImage.pixel(placed, pointX: 124, pointY: 84))
        #expect(topLeft.red > 220 && topLeft.green < 30 && topLeft.blue < 30)
        #expect(topRight.green > 220 && topRight.red < 30 && topRight.blue < 30)
        #expect(bottomLeft.blue > 220 && bottomLeft.red < 30 && bottomLeft.green < 30)
        #expect(bottomRight.red > 220 && bottomRight.green > 220 && bottomRight.blue > 220)
        try Self.check(placed, reference: "studio-preset-canvas")
    }

    @Test func speedSegmentRendersExpectedSourceTimestamp() throws {
        var doc = Self.document()
        doc.cursor.mode = .hide
        doc.segments = [StudioSegment(sourceStart: 0, sourceEnd: 4, rate: 2.0)]
        // Color encodes source time directly: red ramps linearly across 0..4s.
        let frameAt: @Sendable (Double) -> CGImage? = { time in
            SyntheticCaptureImage.solid(
                width: 64, height: 64, red: min(max(time / 4.0, 0), 1), green: 0.25, blue: 0.5)
        }
        let speedInputs = StudioFrameInputs(
            document: doc, timelineTime: 1.0, journal: EventJournal(document: EventJournalDocument(events: [])),
            screenFrame: frameAt)
        let speedRendered = try #require(StudioRenderGraph.render(speedInputs))

        var normalDoc = doc
        normalDoc.segments = [StudioSegment(sourceStart: 0, sourceEnd: 4, rate: 1.0)]
        let normalInputs = StudioFrameInputs(
            document: normalDoc, timelineTime: 2.0, journal: EventJournal(document: EventJournalDocument(events: [])),
            screenFrame: frameAt)
        let normalRendered = try #require(StudioRenderGraph.render(normalInputs))

        let comparison = try #require(TestImageComparator.compare(speedRendered, normalRendered, tolerance: 0))
        #expect(comparison.differingPixelFraction == 0)
    }

    // MARK: - Harness

    private static func check(
        _ rendered: CGImage, reference name: String, tolerance: UInt8 = Self.tolerance
    ) throws {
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
