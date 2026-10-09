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
    private static let tolerance: UInt8 = 2
    private static let maxDifferingFraction = 0.001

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
        try Self.check(rendered, reference: "studio-graph-blur")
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
        try Self.check(rendered, reference: "studio-graph-zoom")
    }

    @Test func presetCanvasMatchesReference() throws {
        let card = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 64))
        let placed = StudioRenderer.placeOnCanvas(card, preset: .landscape, canvasWidth: 192, canvasHeight: 108)
        try Self.check(placed, reference: "studio-preset-canvas")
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
            .deletingLastPathComponent()
            .appendingPathComponent("References", isDirectory: true)
        try FileManager.default.createDirectory(at: references, withIntermediateDirectories: true)
        try data.write(to: references.appendingPathComponent("\(name).png", isDirectory: false))
    }
}
