import Foundation
import OCCore
import OCStudio
import Testing

@Suite struct StudioStoreTests {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func document() -> StudioProjectDocument {
        StudioProjectDocument(
            source: StudioSource(
                kind: .bundle, files: StudioSourceFiles(screen: "screen.mp4", journal: "events.json"),
                width: 1280, height: 720, duration: 10, frameRate: 30),
            segments: [StudioSegment(sourceStart: 0, sourceEnd: 10)],
            zoom: StudioZoomTrack(keys: [StudioZoomKey(time: 1, centerX: 0.5, centerY: 0.5, scale: 2)]))
    }

    private func stageSources(packageURL: URL) throws {
        let sources = packageURL.appendingPathComponent("sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try Data("fake-screen".utf8).write(to: sources.appendingPathComponent("screen.mp4"))
        let journal = try JSONEncoder().encode(EventJournalDocumentCodable())
        try journal.write(to: sources.appendingPathComponent("events.json"))
    }

    private struct EventJournalDocumentCodable: Codable {
        var version = 1
        var events: [String] = []
    }

    @Test func saveOpenRoundTripPreservesDecisions() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("roundtrip.ocproj", isDirectory: true)
        try stageSources(packageURL: package)
        let saved = try StudioStore.save(document: document(), packageURL: package, appVersion: "0.1.0")
        let reopened = try StudioStore.open(packageURL: package)
        #expect(reopened.document == saved.document)
        #expect(reopened.compatibility == .compatible)
        #expect(reopened.envelope.kind == .studio)
    }

    @Test func symlinkEscapeRefusesCleanly() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("escape.ocproj", isDirectory: true)
        try stageSources(packageURL: package)
        _ = try StudioStore.save(document: document(), packageURL: package, appVersion: "0.1.0")
        let outside = root.appendingPathComponent("outside.mp4")
        try Data("outside".utf8).write(to: outside)
        let link = package.appendingPathComponent("sources/screen.mp4")
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        #expect(throws: OCError.self) {
            try StudioStore.open(packageURL: package)
        }
    }

    @Test func movedPackageReopensWithIdenticalDecisions() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("moved.ocproj", isDirectory: true)
        try stageSources(packageURL: package)
        let saved = try StudioStore.save(document: document(), packageURL: package, appVersion: "0.1.0")
        let relocated = root.appendingPathComponent("elsewhere.ocproj", isDirectory: true)
        try FileManager.default.moveItem(at: package, to: relocated)
        #expect(!FileManager.default.fileExists(atPath: package.path))
        let reopened = try StudioStore.open(packageURL: relocated)
        #expect(reopened.document == saved.document)
        #expect(reopened.compatibility == .compatible)
    }

    @Test func reopenedProjectRendersIdenticalDecisions() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("rerender.ocproj", isDirectory: true)
        try stageSources(packageURL: package)
        var doc = document()
        doc.audio = StudioAudioMix(micMuted: true, micGain: 0.5, mono: true)
        _ = try StudioStore.save(document: doc, packageURL: package, appVersion: "0.1.0")
        let reopened = try StudioStore.open(packageURL: package)
        #expect(reopened.document.audio == doc.audio)
        #expect(reopened.document.zoom == doc.zoom)
    }

    @Test func saveIsAtomicAndLeavesPriorManifestOnFailure() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("atomic.ocproj", isDirectory: true)
        try stageSources(packageURL: package)
        _ = try StudioStore.save(document: document(), packageURL: package, appVersion: "0.1.0")
        // A save naming a missing source fails before touching the manifest.
        var broken = document()
        broken.source.files = StudioSourceFiles(screen: "gone.mp4")
        do {
            _ = try StudioStore.save(document: broken, packageURL: package, appVersion: "0.1.0")
            Issue.record("expected studioSourceMissing")
        } catch let error as OCError {
            #expect(error.code == .studioSourceMissing)
        }
        let reopened = try StudioStore.open(packageURL: package)
        #expect(reopened.document.source.files.screen == "screen.mp4")
    }

    @Test func corruptPackagesFailCleanly() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }

        let missing = root.appendingPathComponent("missing.ocproj", isDirectory: true)
        try FileManager.default.createDirectory(at: missing, withIntermediateDirectories: true)
        #expect(throws: OCError.self) {
            try StudioStore.open(packageURL: missing)
        }

        let garbage = root.appendingPathComponent("garbage.ocproj", isDirectory: true)
        try FileManager.default.createDirectory(at: garbage, withIntermediateDirectories: true)
        try Data("not-json".utf8).write(to: garbage.appendingPathComponent("manifest.json"))
        do {
            _ = try StudioStore.open(packageURL: garbage)
            Issue.record("expected projectCorrupt")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
        }

        let annotation = root.appendingPathComponent("annotation.ocproj", isDirectory: true)
        try FileManager.default.createDirectory(at: annotation, withIntermediateDirectories: true)
        let envelope = ProjectEnvelope(kind: .annotation, appVersion: "0.1.0")
        let data = try JSONEncoder().encode(envelope)
        try data.write(to: annotation.appendingPathComponent("manifest.json"))
        do {
            _ = try StudioStore.open(packageURL: annotation)
            Issue.record("expected projectCorrupt for wrong kind")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
        }
    }

    @Test func unsupportedMajorRefusesWithoutTouchingBytes() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("future.ocproj", isDirectory: true)
        try stageSources(packageURL: package)
        var doc = document()
        doc.version = 99
        let envelope = ProjectEnvelope(
            formatVersion: 99, minimumReaderVersion: 99, kind: .studio,
            appVersion: "99", payload: try doc.jsonObject())
        let data = try JSONEncoder().encode(envelope)
        let manifestURL = package.appendingPathComponent("manifest.json")
        try data.write(to: manifestURL)
        let before = try Data(contentsOf: manifestURL)
        do {
            _ = try StudioStore.open(packageURL: package)
            Issue.record("expected studioUnsupportedVersion")
        } catch let error as OCError {
            #expect(error.code == .studioUnsupportedVersion)
        }
        #expect(try Data(contentsOf: manifestURL) == before)
    }

    @Test func absoluteSourcePathsAreRejected() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("escape.ocproj", isDirectory: true)
        try stageSources(packageURL: package)
        var doc = document()
        doc.source.files = StudioSourceFiles(screen: "../escape.mp4")
        do {
            _ = try StudioStore.save(document: doc, packageURL: package, appVersion: "0.1.0")
            Issue.record("expected projectCorrupt for escaping path")
        } catch let error as OCError {
            #expect(error.code == .projectCorrupt)
        }
    }

    @Test func screenStartOutputDecodesZeroDefaultAndRoundTrips() throws {
        let legacyJSON =
            #"{"kind":"bundle","files":{"screen":"screen.mp4"},"width":100,"height":100,"duration":5,"frameRate":30}"#
        let legacy = try JSONDecoder().decode(StudioSource.self, from: Data(legacyJSON.utf8))
        #expect(legacy.screenStartOutput == 0)

        var doc = document()
        doc.source.screenStartOutput = 0.42
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("offset.ocproj", isDirectory: true)
        try stageSources(packageURL: package)
        _ = try StudioStore.save(document: doc, packageURL: package, appVersion: "0.1.0")
        let reopened = try StudioStore.open(packageURL: package)
        #expect(abs(reopened.document.source.screenStartOutput - 0.42) < 0.000_001)
    }
}
