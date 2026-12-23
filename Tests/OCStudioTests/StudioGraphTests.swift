import CoreGraphics
import Foundation
import OCBackground
import OCRecording
import TestSupport
import Testing

@testable import OCStudio

// MARK: - Render graph (synthetic frames)

@Suite struct RenderGraphTests {
    private func solidFrame(width: Int = 64, height: Int = 64) throws -> CGImage {
        try #require(SyntheticCaptureImage.solid(width: width, height: height, red: 1, green: 0, blue: 0))
    }

    private func document() -> StudioProjectDocument {
        StudioProjectDocument(
            source: StudioSource(
                kind: .flatImport, files: StudioSourceFiles(screen: "flat.mp4"),
                width: 64, height: 64, duration: 4, frameRate: 30),
            segments: [StudioSegment(sourceStart: 0, sourceEnd: 4)])
    }

    @Test func identityDecisionsReproduceTheSourceFrame() throws {
        let frame = try solidFrame()
        var doc = document()
        doc.cursor.mode = .hide
        let inputs = StudioFrameInputs(
            document: doc, timelineTime: 1,
            journal: EventJournal(document: EventJournalDocument(events: [])),
            screenFrame: { _ in frame })
        let rendered = StudioRenderGraph.render(inputs)
        #expect(rendered?.width == 64)
        #expect(rendered?.height == 64)
    }

    @Test func zeroBlurMatchesSingleSample() throws {
        let frame = try solidFrame()
        var doc = document()
        doc.cursor.mode = .hide
        doc.blur = MotionBlurSettings(intensity: 0)
        let inputs = StudioFrameInputs(
            document: doc, timelineTime: 2,
            journal: EventJournal(document: EventJournalDocument(events: [])),
            screenFrame: { _ in frame })
        let blurred = StudioRenderGraph.render(inputs)
        let single = StudioRenderGraph.composeSingle(inputs: inputs, sourceTime: 2, timelineTime: 2)
        #expect(blurred?.width == single?.width)
        #expect(blurred?.height == single?.height)
    }

    @Test func averageIsATrueMean() throws {
        let red = try solidFrame()
        let blue = try #require(
            SyntheticCaptureImage.solid(width: 64, height: 64, red: 0, green: 0, blue: 1))
        let mean = try #require(StudioRenderGraph.average(frames: [red, blue]))
        let pixel = try #require(SyntheticCaptureImage.pixel(mean, pointX: 32, pointY: 32))
        // True mean of red+blue: both channels near half, full alpha.
        #expect(pixel.red > 100 && pixel.red < 156)
        #expect(pixel.blue > 100 && pixel.blue < 156)
        #expect(pixel.green < 8)
        #expect(pixel.alpha > 250)
        #expect(StudioRenderGraph.average(frames: []) == nil)
        #expect(StudioRenderGraph.average(frames: [red])?.width == 64)
    }

    @Test func cutGapRendersNil() throws {
        let frame = try solidFrame()
        var doc = document()
        doc.segments = [StudioSegment(sourceStart: 0, sourceEnd: 1)]
        let inputs = StudioFrameInputs(
            document: doc, timelineTime: 5,
            journal: EventJournal(document: EventJournalDocument(events: [])),
            screenFrame: { _ in frame })
        #expect(StudioRenderGraph.render(inputs) == nil)
    }

    @Test func backgroundWrapExpandsTheCanvas() throws {
        let frame = try solidFrame()
        var doc = document()
        doc.cursor.mode = .hide
        doc.background = StudioBackgroundDecisions(
            style: BackgroundStyle(
                fill: .color(red: 0, green: 0, blue: 1, alpha: 1), padding: 10,
                alignment: .center, aspect: .content,
                contentCornerRadius: 0, shadowRadius: 0, shadowOpacity: 0, shadowOffsetY: 0))
        let inputs = StudioFrameInputs(
            document: doc, timelineTime: 1,
            journal: EventJournal(document: EventJournalDocument(events: [])),
            screenFrame: { _ in frame })
        let rendered = StudioRenderGraph.render(inputs)
        #expect((rendered?.width ?? 0) >= 64)
        #expect((rendered?.height ?? 0) >= 64)
    }

    @Test func proxyRendersAtReducedResolution() throws {
        let frame = try solidFrame()
        var doc = document()
        doc.cursor.mode = .hide
        let inputs = StudioFrameInputs(
            document: doc, timelineTime: 1,
            journal: EventJournal(document: EventJournalDocument(events: [])),
            screenFrame: { _ in frame },
            proxyScale: 0.5)
        let rendered = try #require(StudioRenderGraph.render(inputs))
        #expect(rendered.width == 32)
        #expect(rendered.height == 32)
    }

    @Test func windowedEventsStayBounded() {
        var events: [JournalEvent] = []
        for index in 0..<10_000 {
            events.append(JournalEvent(kind: .cursor, outputTime: Double(index) * 0.1, x: 1, y: 1))
        }
        events.append(JournalEvent(kind: .click, outputTime: 999.9, x: 1, y: 1, button: 1, clickCount: 1))
        let slice = StudioRenderGraph.windowedEvents(events, at: 1000)
        // ~25 in-window samples plus the click — never the full 10k.
        #expect(slice.count < 100)
        #expect(slice.contains { $0.kind == .click })
        #expect(slice.last?.kind == .click)
    }

    @Test func canvasPlacementMatchesPreset() throws {
        let frame = try solidFrame(width: 100, height: 50)
        let placed = StudioRenderer.placeOnCanvas(frame, preset: .landscape, canvasWidth: 1920, canvasHeight: 1080)
        #expect(placed.width == 1920)
        #expect(placed.height == 1080)
        let passthrough = StudioRenderer.placeOnCanvas(frame, preset: .sourceSize, canvasWidth: 100, canvasHeight: 50)
        #expect(passthrough.width == 100)
    }

    @Test func thumbnailPlanBoundsLongProjects() {
        let plan = StudioThumbnailPlan(timelineDuration: 1800)
        #expect(plan.pageCount == 6)
        #expect(plan.times.count == StudioThumbnailPlan.pageSize)
        #expect(StudioThumbnailPlan(timelineDuration: 0).times.isEmpty)
    }

    @Test func identityWithNoOverlaysReusesSourceFrameDirectly() throws {
        let frame = try solidFrame()
        var doc = document()
        doc.cursor.mode = .hide
        doc.clicks.enabled = false
        doc.keys.visible = false
        doc.blur = MotionBlurSettings(intensity: 0, maxSamples: 1)
        let inputs = StudioFrameInputs(
            document: doc, timelineTime: 1,
            journal: EventJournal(document: EventJournalDocument(events: [])),
            screenFrame: { _ in frame })
        let rendered = try #require(StudioRenderGraph.render(inputs))
        #expect(rendered === frame)
    }

    @Test func zoomedBlurredBackgroundRendersExpectedSizeAndColors() throws {
        let frame = try #require(
            SyntheticCaptureImage.solid(width: 128, height: 96, red: 0.9, green: 0.1, blue: 0.1))
        var doc = document()
        doc.source.width = 128
        doc.source.height = 96
        doc.cursor.mode = .hide
        doc.clicks.enabled = false
        doc.zoom = StudioZoomTrack(keys: [
            StudioZoomKey(time: 0, centerX: 0.5, centerY: 0.5, scale: 1, origin: .manual),
            StudioZoomKey(time: 2, centerX: 0.5, centerY: 0.5, scale: 2, origin: .manual),
        ])
        doc.blur = MotionBlurSettings(intensity: 0.8, maxSamples: 4)
        doc.background = StudioBackgroundDecisions(
            style: BackgroundStyle(
                fill: .color(red: 0, green: 0, blue: 1, alpha: 1), padding: 16,
                alignment: .center, aspect: .content,
                contentCornerRadius: 8, shadowRadius: 6, shadowOpacity: 0.3, shadowOffsetY: 2))
        let inputs = StudioFrameInputs(
            document: doc, timelineTime: 1,
            journal: EventJournal(document: EventJournalDocument(events: [])),
            screenFrame: { _ in frame })
        let rendered = try #require(StudioRenderGraph.render(inputs))
        #expect(rendered.width == 160)
        #expect(rendered.height == 128)
        let center = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 80, pointY: 64))
        let border = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 2, pointY: 2))
        #expect(center.red > 200 && center.blue < 40)
        #expect(border.blue > 200 && border.red < 40)
    }

    @Test func overlaySignatureSkipsEmptyAndTracksCursor() {
        var doc = document()
        doc.clicks.enabled = false
        doc.keys.visible = false
        var journal = EventJournal()
        let empty = StudioRenderGraph.overlaySignature(
            document: doc, journal: journal, cameraImage: nil, at: 1)
        #expect(empty == .empty)
        _ = journal.append(JournalEvent(kind: .cursor, outputTime: 0.5, x: 10, y: 20))
        let first = StudioRenderGraph.overlaySignature(
            document: doc, journal: journal, cameraImage: nil, at: 1)
        let same = StudioRenderGraph.overlaySignature(
            document: doc, journal: journal, cameraImage: nil, at: 1.01)
        #expect(first == .cursorOnly(posX: 10, posY: 20, hotspotX: 0, hotspotY: 0))
        #expect(first == same)
        _ = journal.append(JournalEvent(kind: .cursor, outputTime: 1.5, x: 30, y: 40))
        let moved = StudioRenderGraph.overlaySignature(
            document: doc, journal: journal, cameraImage: nil, at: 2)
        #expect(moved != first)
    }

    @Test func averageCIPreservesFullBrightnessForFourIdenticalFrames() throws {
        let red = try #require(
            SyntheticCaptureImage.solid(width: 32, height: 32, red: 1, green: 0, blue: 0))
        let averaged = try #require(StudioRenderGraph.average(frames: [red, red, red, red]))
        let pixel = try #require(SyntheticCaptureImage.pixel(averaged, pointX: 16, pointY: 16))
        #expect(pixel.red >= 254)
        #expect(pixel.green <= 1)
        #expect(pixel.blue <= 1)
        #expect(pixel.alpha >= 254)
    }
}
