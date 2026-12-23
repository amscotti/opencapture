import CoreGraphics
import Foundation
import OCRecording
import TestSupport
import Testing

@testable import OCStudio

@Suite struct StudioCalloutsTests {
    private func makeDocument(width: Int = 200, height: Int = 120) -> StudioProjectDocument {
        StudioProjectDocument(
            source: StudioSource(
                kind: .flatImport,
                files: StudioSourceFiles(screen: "flat.mp4"),
                width: width,
                height: height,
                duration: 6,
                frameRate: 30),
            segments: [StudioSegment(sourceStart: 0, sourceEnd: 6)],
            cursor: StudioCursorDecisions(mode: .hide))
    }

    private func solidFrame(width: Int = 200, height: Int = 120) throws -> CGImage {
        try #require(
            SyntheticCaptureImage.solid(width: width, height: height, red: 0.95, green: 0.95, blue: 0.95))
    }

    @Test func legacyV1DocumentWithoutCalloutsDecodesEmpty() throws {
        let original = makeDocument()
        let encoded = try JSONEncoder().encode(original)
        var json = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json.removeValue(forKey: "callouts")
        let stripped = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode(StudioProjectDocument.self, from: stripped)
        #expect(decoded.callouts.isEmpty)
    }

    @Test func codableRoundTripPreservesAllCalloutKinds() throws {
        var doc = makeDocument()
        let text = StudioCallout(
            kind: .text, startTime: 0.5, endTime: 3.5, fadeDuration: 0.25,
            color: .slate, text: "2x scroll", fontSize: 22, backgroundOpacity: 0.9,
            anchorX: 0.5, anchorY: 0.18)
        let arrow = StudioCallout(
            kind: .arrow, startTime: 1.0, endTime: 4.0, fadeDuration: 0.2,
            color: .coral, strokeWidth: 5, startX: 0.7, startY: 0.3, endX: 0.35, endY: 0.2,
            curved: true)
        let box = StudioCallout(
            kind: .box, startTime: 2.0, endTime: 5.0, fadeDuration: 0.15,
            color: .blue, strokeWidth: 3, backgroundOpacity: 0.16,
            startX: 0.2, startY: 0.25, endX: 0.65, endY: 0.55, cornerRadius: 12)
        doc.callouts = [text, arrow, box]

        let data = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(StudioProjectDocument.self, from: data)
        #expect(decoded.callouts == doc.callouts)
    }

    @Test func fadeOpacityFollowsClampedEnvelope() {
        let callout = StudioCallout(kind: .text, startTime: 1.0, endTime: 3.0, fadeDuration: 0.4, text: "Hi")
        #expect(callout.opacity(at: 0.9) == 0)
        #expect(callout.opacity(at: 1.0) == 0)
        #expect(abs(callout.opacity(at: 1.2) - 0.5) < 0.001)
        #expect(abs(callout.opacity(at: 2.0) - 1.0) < 0.001)
        #expect(abs(callout.opacity(at: 2.8) - 0.5) < 0.001)
        #expect(callout.opacity(at: 3.0) == 0)
        #expect(callout.opacity(at: 3.5) == 0)

        let shortCallout = StudioCallout(kind: .box, startTime: 1.0, endTime: 1.2, fadeDuration: 0.5)
        #expect(abs(shortCallout.opacity(at: 1.1) - 1.0) < 0.001)

        let instant = StudioCallout(kind: .arrow, startTime: 1.0, endTime: 2.0, fadeDuration: 0)
        #expect(instant.opacity(at: 1.0) == 1.0)
        #expect(instant.opacity(at: 2.0) == 1.0)
        #expect(instant.opacity(at: 2.01) == 0)
    }

    @Test func sanitizesOutOfRangeInputs() {
        let callout = StudioCallout(
            kind: .arrow,
            startTime: 4.0,
            endTime: 1.0,
            fadeDuration: -2,
            color: StudioCalloutColor(red: 2, green: -1, blue: .nan, alpha: 3),
            fontSize: 400,
            strokeWidth: -5,
            backgroundOpacity: 2,
            anchorX: 5,
            anchorY: -1,
            startX: -0.2,
            startY: 1.5,
            endX: .infinity,
            endY: 0.4,
            cornerRadius: -3)
        #expect(callout.endTime == callout.startTime)
        #expect(callout.fadeDuration == 0)
        #expect(callout.color.red == 1)
        #expect(callout.color.green == 0)
        #expect(callout.color.alpha == 1)
        #expect(callout.fontSize == 96)
        #expect(callout.strokeWidth == 1)
        #expect(callout.backgroundOpacity == 1)
        #expect(callout.anchorX == 1)
        #expect(callout.anchorY == 0)
        #expect(callout.startX == 0)
        #expect(callout.startY == 1)
        #expect(callout.cornerRadius == 0)
    }

    @Test func rendersTextArrowAndBoxOntoFlatFrameWithoutCursorEvents() throws {
        let frame = try solidFrame()
        let emptyJournal = EventJournal(document: EventJournalDocument(events: []))

        var doc = makeDocument()
        doc.callouts = [
            StudioCallout(
                kind: .text, startTime: 0, endTime: 4, fadeDuration: 0,
                color: .slate, text: "Top story", fontSize: 18, backgroundOpacity: 0.92,
                anchorX: 0.5, anchorY: 0.25),
            StudioCallout(
                kind: .arrow, startTime: 0, endTime: 4, fadeDuration: 0,
                color: .coral, strokeWidth: 6, startX: 0.2, startY: 0.65, endX: 0.8, endY: 0.65),
            StudioCallout(
                kind: .box, startTime: 0, endTime: 4, fadeDuration: 0,
                color: .blue, strokeWidth: 4, backgroundOpacity: 0.2,
                startX: 0.1, startY: 0.78, endX: 0.9, endY: 0.92),
        ]

        let rendered = try #require(
            StudioRenderGraph.render(
                StudioFrameInputs(
                    document: doc, timelineTime: 1.5, journal: emptyJournal, screenFrame: { _ in frame })))
        // Text pill near center-top should contain dark slate background pixels and bright text pixels.
        var sawDarkPill = false
        var sawBrightGlyph = false
        for pixelY in 20...40 {
            for pixelX in 65...135 {
                let pixel = try #require(SyntheticCaptureImage.pixel(rendered, pointX: pixelX, pointY: pixelY))
                if pixel.red < 80 && pixel.green < 90 && pixel.blue < 110 { sawDarkPill = true }
                if pixel.red > 220 && pixel.green > 220 && pixel.blue > 220 { sawBrightGlyph = true }
            }
        }
        #expect(sawDarkPill)
        #expect(sawBrightGlyph)

        // Horizontal coral arrow across y=78.
        let arrowPixel = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 100, pointY: 78))
        #expect(arrowPixel.red > 190 && arrowPixel.green < 110)

        // Blue box fill near bottom center.
        let boxPixel = try #require(SyntheticCaptureImage.pixel(rendered, pointX: 100, pointY: 102))
        #expect(boxPixel.blue > boxPixel.red)

        // Outside the callout window, frame stays clean near-white.
        let clean = try #require(
            StudioRenderGraph.render(
                StudioFrameInputs(
                    document: doc, timelineTime: 5.0, journal: emptyJournal, screenFrame: { _ in frame })))
        let cleanPixel = try #require(SyntheticCaptureImage.pixel(clean, pointX: 100, pointY: 78))
        #expect(cleanPixel.red > 230 && cleanPixel.green > 230 && cleanPixel.blue > 230)
    }

    @Test func fadeChangesRenderedPixelBlend() throws {
        let frame = try solidFrame()
        let emptyJournal = EventJournal(document: EventJournalDocument(events: []))

        var doc = makeDocument()
        doc.callouts = [
            StudioCallout(
                kind: .arrow, startTime: 1.0, endTime: 3.0, fadeDuration: 1.0,
                color: .coral, strokeWidth: 8, startX: 0.2, startY: 0.5, endX: 0.8, endY: 0.5)
        ]

        let half = try #require(
            StudioRenderGraph.render(
                StudioFrameInputs(
                    document: doc, timelineTime: 1.5, journal: emptyJournal, screenFrame: { _ in frame })))
        let full = try #require(
            StudioRenderGraph.render(
                StudioFrameInputs(
                    document: doc, timelineTime: 2.0, journal: emptyJournal, screenFrame: { _ in frame })))

        let halfPixel = try #require(SyntheticCaptureImage.pixel(half, pointX: 100, pointY: 60))
        let fullPixel = try #require(SyntheticCaptureImage.pixel(full, pointX: 100, pointY: 60))
        // At 50% fade over near-white, green channel sits clearly higher than at full opacity.
        #expect(halfPixel.green > fullPixel.green + 40)
    }

    @Test func calloutsTrackZoomInSourceCoordinates() throws {
        let frame = try solidFrame()
        let emptyJournal = EventJournal(document: EventJournalDocument(events: []))

        var doc = makeDocument()
        doc.callouts = [
            StudioCallout(
                kind: .box, startTime: 0, endTime: 4, fadeDuration: 0,
                color: .coral, strokeWidth: 4, backgroundOpacity: 0.9,
                startX: 0.25, startY: 0.25, endX: 0.45, endY: 0.45)
        ]
        doc.zoom = StudioZoomTrack(keys: [
            StudioZoomKey(time: 0, centerX: 0.35, centerY: 0.35, scale: 2.0, origin: .manual)
        ])

        let zoomed = try #require(
            StudioRenderGraph.render(
                StudioFrameInputs(
                    document: doc, timelineTime: 1.0, journal: emptyJournal, screenFrame: { _ in frame })))
        // Center of the box (0.35, 0.35) zooms right to canvas center (100, 60).
        let centerPixel = try #require(SyntheticCaptureImage.pixel(zoomed, pointX: 100, pointY: 60))
        #expect(centerPixel.red > 190 && centerPixel.green < 110)
    }
}
