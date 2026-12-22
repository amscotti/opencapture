import CoreGraphics
import Foundation
import OCCore
import OCRecording
import TestSupport
import Testing

@testable import OCStudio

@Suite struct StudioCursorPolishTests {
    @Test func legacyBundleManifestWithoutCursorModeDefaultsToShow() throws {
        let manifest = SourceBundleManifest(
            target: .display(displayID: 1),
            preset: .balanced1080p30,
            codec: .h264,
            outputWidth: 160,
            outputHeight: 120,
            frameRate: .fps30,
            outputDuration: 2,
            cursorMode: .hide)
        let encoded = try JSONEncoder().encode(manifest)
        let decodedHide = try JSONDecoder().decode(SourceBundleManifest.self, from: encoded)
        #expect(decodedHide.cursorMode == .hide)

        var json = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json.removeValue(forKey: "cursorMode")
        let stripped = try JSONSerialization.data(withJSONObject: json)
        let decodedLegacy = try JSONDecoder().decode(SourceBundleManifest.self, from: stripped)
        #expect(decodedLegacy.cursorMode == .show)
    }

    @Test func cursorHighlightDefaultsOffAndHidingCursorSuppressesRing() throws {
        let frame = try #require(
            SyntheticCaptureImage.solid(width: 120, height: 120, red: 0.95, green: 0.95, blue: 0.95))
        let journal = EventJournal(
            document: EventJournalDocument(events: [
                JournalEvent(
                    kind: .cursor, outputTime: 0.5,
                    x: 60, y: 60, cursorVisible: true, hotspotX: 0, hotspotY: 0)
            ]))
        var doc = StudioProjectDocument(
            source: StudioSource(
                kind: .bundle,
                files: StudioSourceFiles(screen: "screen.mp4", journal: "events.json"),
                width: 120, height: 120, duration: 2, frameRate: 30),
            segments: [StudioSegment(sourceStart: 0, sourceEnd: 2)])
        #expect(doc.cursor.mode == .show)
        #expect(doc.cursor.highlight == nil)

        // With highlight enabled and cursor visible, blue ring pixels appear around (60, 60) at radius 22.
        doc.cursor.highlight = CursorHighlight(radius: 22, lineWidth: 4)
        let withRing = try #require(
            StudioRenderGraph.render(
                StudioFrameInputs(document: doc, timelineTime: 0.6, journal: journal, screenFrame: { _ in frame })))
        let ringPixel = try #require(SyntheticCaptureImage.pixel(withRing, pointX: 82, pointY: 60))
        #expect(ringPixel.blue > ringPixel.red + 60)

        // With highlight nil and cursor visible, no blue ring appears at radius 22.
        doc.cursor.highlight = nil
        let noRing = try #require(
            StudioRenderGraph.render(
                StudioFrameInputs(document: doc, timelineTime: 0.6, journal: journal, screenFrame: { _ in frame })))
        let cleanRingPixel = try #require(SyntheticCaptureImage.pixel(noRing, pointX: 82, pointY: 60))
        #expect(cleanRingPixel.red > 230 && cleanRingPixel.green > 230 && cleanRingPixel.blue > 230)

        // With cursor hidden even if highlight is configured, neither cursor nor ring renders (clean b-roll).
        doc.cursor.mode = .hide
        doc.cursor.highlight = CursorHighlight(radius: 22, lineWidth: 4)
        let broll = try #require(
            StudioRenderGraph.render(
                StudioFrameInputs(document: doc, timelineTime: 0.6, journal: journal, screenFrame: { _ in frame })))
        let brollRing = try #require(SyntheticCaptureImage.pixel(broll, pointX: 82, pointY: 60))
        let brollCenter = try #require(SyntheticCaptureImage.pixel(broll, pointX: 60, pointY: 60))
        #expect(brollRing.red > 230 && brollRing.blue > 230)
        #expect(brollCenter.red > 230 && brollCenter.blue > 230)
    }

    @Test func studioStoreSeedsCursorModeFromBundleManifest() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("oc-cursor-seed-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("broll.ocrec", isDirectory: true)
        let project = root.appendingPathComponent("broll.ocproj", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)

        let manifest = SourceBundleManifest(
            target: .display(displayID: 1),
            preset: .balanced1080p30,
            codec: .h264,
            outputWidth: 160,
            outputHeight: 120,
            frameRate: .fps30,
            outputDuration: 1,
            cursorMode: .hide)
        try JSONEncoder().encode(manifest).write(
            to: bundle.appendingPathComponent(SourceBundleLayout.manifestFilename))
        try Data("stub".utf8).write(to: bundle.appendingPathComponent(SourceBundleLayout.screenTrack))
        try JSONEncoder().encode(EventJournalDocument(events: [])).write(
            to: bundle.appendingPathComponent(SourceBundleLayout.journalFilename))

        let loaded = try await StudioStore.createFromBundle(bundleURL: bundle, packageURL: project)
        #expect(loaded.document.cursor.mode == .hide)
        #expect(loaded.document.cursor.highlight == nil)
    }
}
