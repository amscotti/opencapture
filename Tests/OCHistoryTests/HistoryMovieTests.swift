import CoreGraphics
import Foundation
import OCCore
import OCHistory
import TestSupport
import Testing

private func movieDraft(name: String = "clip") throws -> (HistoryDraft, URL) {
    let root = try makeTemporaryTestDirectory(prefix: "OCHistoryMovieTest")
    let source = root.appendingPathComponent("\(name).mp4")
    try Data("movie-bytes-\(name)".utf8).write(to: source)
    let draft = HistoryDraft(
        kind: .recording, displayName: name, filename: "\(name).mp4",
        sourceApp: "TestApp",
        asset: .movie(
            sourceURL: source, pixelWidth: 1920, pixelHeight: 1080,
            durationSeconds: 12.5, audioSummary: "mic+system",
            thumbnailData: Data("thumb-\(name)".utf8)))
    return (draft, root)
}

@Suite struct HistoryMovieTests {
    @Test func recordingKindIsAvailable() {
        #expect(HistoryItemKind.recording.isAvailable)
        #expect(HistoryItemKind.studio.isAvailable)
    }

    @Test func recordCopiesMovieWithFactsAndThumbnail() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let (draft, movieRoot) = try movieDraft()
        defer { removeTemporaryTestDirectory(movieRoot) }
        let entry = try await store.record(draft)
        #expect(entry.kind == .recording)
        #expect(entry.durationSeconds == 12.5)
        #expect(entry.audioSummary == "mic+system")
        #expect(entry.pixelWidth == 1920)
        #expect(entry.pixelHeight == 1080)
        let data = try await store.originalData(id: entry.id)
        #expect(data == Data("movie-bytes-clip".utf8))
        let thumbnail = try await store.thumbnailData(id: entry.id)
        #expect(thumbnail == Data("thumb-clip".utf8))
        // Restore survives the source file's deletion (owned bytes).
        let source = movieRoot.appendingPathComponent("clip.mp4")
        try FileManager.default.removeItem(at: source)
        #expect(try await store.originalData(id: entry.id) == Data("movie-bytes-clip".utf8))
    }

    @Test func rehydrateRecreatesDeletedMovieExport() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let (draft, movieRoot) = try movieDraft(name: "exported")
        defer { removeTemporaryTestDirectory(movieRoot) }
        let exportURL = movieRoot.appendingPathComponent("Exports/exported.mp4")
        var exporting = draft
        exporting.exportedPath = exportURL.path
        let entry = try await store.record(exporting)
        // The export never existed on disk: rehydrate recreates it
        // from history-owned bytes.
        let rehydrated = try await store.rehydrate(id: entry.id)
        #expect(rehydrated.path == exportURL.path)
        #expect(try Data(contentsOf: rehydrated) == Data("movie-bytes-exported".utf8))
    }

    @Test func emptyMovieFactsRefuse() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let (draft, movieRoot) = try movieDraft()
        defer { removeTemporaryTestDirectory(movieRoot) }
        var zero = draft
        zero = HistoryDraft(
            kind: .recording, displayName: "zero", filename: "zero.mp4",
            asset: .movie(
                sourceURL: movieRoot.appendingPathComponent("clip.mp4"),
                pixelWidth: 0, pixelHeight: 0, durationSeconds: 0,
                audioSummary: "silent", thumbnailData: Data("t".utf8)))
        do {
            try await store.record(zero)
            Issue.record("expected historyCorrupt for empty movie facts")
        } catch let error as OCError {
            #expect(error.code == .historyCorrupt)
        }
        #expect(await store.count() == 0)
    }

    @Test func movieEntryRoundTripsNewFields() throws {
        let entry = HistoryEntry(
            kind: .recording, displayName: "clip", filename: "clip.mp4",
            byteCount: 10, pixelWidth: 64, pixelHeight: 48,
            originalRelativePath: "originals/original.mp4",
            durationSeconds: 3.25, audioSummary: "mic")
        let restored = try JSONDecoder().decode(
            HistoryEntry.self, from: JSONEncoder().encode(entry))
        #expect(restored == entry)
        // Pre-recording payloads decode with nil movie fields.
        let legacy = try JSONDecoder().decode(
            HistoryEntry.self,
            from: Data(
                #"{"kind":"screenshot","displayName":"s","filename":"s.png","originalRelativePath":"o"}"#.utf8))
        #expect(legacy.durationSeconds == nil)
        #expect(legacy.audioSummary == nil)
        #expect(legacy.retainedBundlePath == nil)
    }

    @Test func deleteRemovesLinkedBundle() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let (draft, movieRoot) = try movieDraft(name: "bundled")
        defer { removeTemporaryTestDirectory(movieRoot) }
        let bundle = movieRoot.appendingPathComponent("bundle.ocrec", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data("track".utf8).write(to: bundle.appendingPathComponent("screen.mp4"))
        var linked = draft
        linked.retainedBundlePath = bundle.path
        let entry = try await store.record(linked)
        #expect(entry.retainedBundlePath == bundle.path)
        await store.delete(id: entry.id)
        #expect(!FileManager.default.fileExists(atPath: bundle.path))
    }

    @Test func pruneRemovesExpiredBundles() async throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let (store, root) = try makeStore(retention: .oneDay, now: base)
        defer { removeTemporaryTestDirectory(root) }
        let (draft, movieRoot) = try movieDraft(name: "pruned")
        defer { removeTemporaryTestDirectory(movieRoot) }
        let bundle = movieRoot.appendingPathComponent("bundle.ocrec", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data("track".utf8).write(to: bundle.appendingPathComponent("screen.mp4"))
        var linked = draft
        linked.capturedAt = base
        linked.retainedBundlePath = bundle.path
        let entry = try await store.record(linked)
        let report = await store.prune(now: base.addingTimeInterval(25 * 3600))
        #expect(report.removedIDs == [entry.id])
        #expect(!FileManager.default.fileExists(atPath: bundle.path))
    }

    @Test func clearRemovesLinkedBundles() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let (draft, movieRoot) = try movieDraft(name: "cleared")
        defer { removeTemporaryTestDirectory(movieRoot) }
        let bundle = movieRoot.appendingPathComponent("bundle.ocrec", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        var linked = draft
        linked.retainedBundlePath = bundle.path
        _ = try await store.record(linked)
        _ = await store.clear()
        #expect(!FileManager.default.fileExists(atPath: bundle.path))
    }
}
