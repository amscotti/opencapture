import Foundation
import OCCore
import TestSupport
import Testing

@testable import OCHistory

@Suite struct HistoryQuarantineTests {
    @Test func rebuildNeverSweepsTheQuarantineDirectory() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let historyRoot = root.appendingPathComponent("History", isDirectory: true)
        _ = try await store.record(imageDraft())
        // Corrupt every item's metadata so the first rebuild quarantines.
        for url in try FileManager.default.contentsOfDirectory(
            at: historyRoot, includingPropertiesForKeys: [.isDirectoryKey])
        {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            guard isDirectory, url.lastPathComponent != "quarantine" else { continue }
            try Data("not-json".utf8).write(
                to: url.appendingPathComponent("metadata.json", isDirectory: false), options: .atomic)
        }
        let first = await store.rebuild()
        #expect(first.dropped >= 1)
        let quarantine = historyRoot.appendingPathComponent("quarantine", isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: quarantine.path))
        // The second rebuild must not destroy previously quarantined media.
        let second = await store.rebuild()
        #expect(second.dropped == 0)
        #expect(second.orphanedDirectoriesRemoved == 0)
        let rescued = try FileManager.default.contentsOfDirectory(
            at: quarantine, includingPropertiesForKeys: nil)
        #expect(!rescued.isEmpty)
    }

    @Test func storageReportIncludesRetainedBundlesAndQuarantine() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let historyRoot = root.appendingPathComponent("History", isDirectory: true)
        let bundle = root.appendingPathComponent("Sources/clip.ocrec", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let bundlePayload = Data(repeating: 7, count: 4096)
        try bundlePayload.write(to: bundle.appendingPathComponent("screen.mp4"))
        let quarantine = historyRoot.appendingPathComponent("quarantine", isDirectory: true)
        try FileManager.default.createDirectory(at: quarantine, withIntermediateDirectories: true)
        let quarantineBytes = Data(repeating: 9, count: 2048)
        try quarantineBytes.write(to: quarantine.appendingPathComponent("orphan.bin"))
        let source = root.appendingPathComponent("clip.mp4")
        try Data("mp4".utf8).write(to: source)
        let draft = HistoryDraft(
            kind: .recording, displayName: "clip", filename: "clip.mp4",
            asset: .movie(
                sourceURL: source, pixelWidth: 640, pixelHeight: 360,
                durationSeconds: 1, audioSummary: "silent", thumbnailData: Data("t".utf8)),
            retainedBundlePath: bundle.path)
        _ = try await store.record(draft)
        let report = await store.storageReport()
        #expect(report.totalBytes >= 4096 + 2048)
    }

    @Test func autoPruneRemovesExpiredEntriesOnEntriesQuery() async throws {
        final class ClockBox: @unchecked Sendable {
            var now: Date
            init(_ now: Date) { self.now = now }
        }
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = ClockBox(base)
        let root = try makeTemporaryTestDirectory(prefix: "OCHistoryAutoPrune")
        defer { removeTemporaryTestDirectory(root) }
        let files = JournaledFileStore(root: root.appendingPathComponent("Temp", isDirectory: true))
        let store = HistoryStore(
            root: root.appendingPathComponent("History", isDirectory: true),
            files: files, retention: .oneDay, clock: { clock.now })
        let expired = try await store.record(imageDraft(name: "old", capturedAt: base))
        let fresh = try await store.record(imageDraft(name: "new", capturedAt: base.addingTimeInterval(23 * 3600)))
        clock.now = base.addingTimeInterval(25 * 3600)
        let listed = await store.entries()
        #expect(listed.map(\.id) == [fresh.id])
        #expect(await store.entry(id: expired.id) == nil)
    }
}
