import CoreGraphics
import Foundation
import OCCore
import OCHistory
import TestSupport
import Testing

func makeStore(
    retention: HistoryRetention = .oneWeek, now: Date = Date(timeIntervalSince1970: 1_800_000_000)
) throws -> (HistoryStore, URL) {
    let root = try makeTemporaryTestDirectory(prefix: "OCHistoryTest")
    let files = JournaledFileStore(root: root.appendingPathComponent("Temp", isDirectory: true))
    let store = HistoryStore(
        root: root.appendingPathComponent("History", isDirectory: true),
        files: files, retention: retention, clock: { now })
    return (store, root)
}

func imageDraft(
    kind: HistoryItemKind = .screenshot, name: String = "shot", capturedAt: Date? = nil,
    dedupeKey: String? = nil
) throws -> HistoryDraft {
    let image = try #require(SyntheticCaptureImage.quadrantCard(width: 64, height: 48))
    var draft = HistoryDraft(
        kind: kind, captureKind: kind == .screenshot ? .area : nil,
        displayName: name, filename: "\(name).png",
        sourceApp: "TestApp",
        asset: .image(data: Data("image-bytes-\(name)".utf8), image: image),
        exportedPath: nil, dedupeKey: dedupeKey)
    if let capturedAt {
        draft.capturedAt = capturedAt
    }
    return draft
}

@Suite struct HistoryStoreTests {
    @Test func recordPersistsOriginalThumbnailAndMetadata() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let entry = try await store.record(imageDraft())
        #expect(entry.kind == .screenshot)
        #expect(entry.pixelWidth == 64)
        #expect(entry.pixelHeight == 48)
        let data = try await store.originalData(id: entry.id)
        #expect(data == Data("image-bytes-shot".utf8))
        let thumbnail = try await store.thumbnailData(id: entry.id)
        #expect(!thumbnail.isEmpty)
        #expect(await store.count() == 1)
    }

    @Test func offRetentionRefusesNewEntries() async throws {
        let (store, root) = try makeStore(retention: .off)
        defer { removeTemporaryTestDirectory(root) }
        await #expect(throws: OCError.self) {
            try await store.record(imageDraft())
        }
        #expect(await store.count() == 0)
    }

    @Test func mismatchedKindsRefuseWithoutWriting() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        // Studio records with a project asset (covered below) and
        // refuses mismatched assets, like every other kind.
        var studio = try imageDraft(kind: .studio)
        studio.displayName = HistoryItemKind.studio.rawValue
        do {
            try await store.record(studio)
            Issue.record("expected historyCorrupt for a studio kind with an image asset")
        } catch let error as OCError {
            #expect(error.code == .historyCorrupt)
        }
        var mismatched = try imageDraft(kind: .recording)
        mismatched.displayName = HistoryItemKind.recording.rawValue
        do {
            try await store.record(mismatched)
            Issue.record("expected historyCorrupt for a recording kind with an image asset")
        } catch let error as OCError {
            #expect(error.code == .historyCorrupt)
        }
        #expect(await store.count() == 0)
    }

    @Test func duplicateDedupeKeyInsideWindowRecordsOnce() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let first = try await store.record(imageDraft(dedupeKey: "/tmp/a.png"))
        let second = try await store.record(imageDraft(kind: .importImage, dedupeKey: "/tmp/a.png"))
        #expect(first.id == second.id)
        #expect(await store.count() == 1)
    }

    @Test func duplicateDedupeKeyOutsideWindowRecordsTwice() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        _ = try await store.record(imageDraft(capturedAt: base, dedupeKey: "/tmp/a.png"))
        _ = try await store.record(
            imageDraft(
                capturedAt: base.addingTimeInterval(HistoryStore.dedupeWindowSeconds + 1),
                dedupeKey: "/tmp/a.png"))
        #expect(await store.count() == 2)
    }

    @Test func pruneRemovesOnlyExpiredEntries() async throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let (store, root) = try makeStore(retention: .oneDay, now: base)
        defer { removeTemporaryTestDirectory(root) }
        let old = try await store.record(imageDraft(capturedAt: base))
        let fresh = try await store.record(
            imageDraft(
                name: "fresh",
                capturedAt: base.addingTimeInterval(23 * 3600)))
        // At base + 25h the first entry expired, the second did not.
        let report = await store.prune(now: base.addingTimeInterval(25 * 3600))
        #expect(report.removedIDs == [old.id])
        #expect(report.freedBytes > 0)
        #expect(await store.entry(id: old.id) == nil)
        #expect(await store.entry(id: fresh.id) != nil)
    }

    @Test func pruneBoundaryExpiresExactlyAtExpiry() async throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let (store, root) = try makeStore(retention: .oneDay, now: base)
        defer { removeTemporaryTestDirectory(root) }
        let entry = try await store.record(imageDraft(capturedAt: base))
        let expiry = try #require(entry.expiresAt)
        #expect(await store.prune(now: expiry.addingTimeInterval(-1)).removedIDs.isEmpty)
        #expect(await store.entry(id: entry.id) != nil)
        let report = await store.prune(now: expiry)
        #expect(report.removedIDs == [entry.id])
    }

    @Test func monthExpiryFollowsUTCCalendar() throws {
        let calendar = HistoryRetention.utcCalendar
        // Jan 31 + 1 month = Feb 28/29 on a UTC calendar, never March.
        let jan31 = try #require(
            calendar.date(
                from: DateComponents(
                    timeZone: TimeZone(identifier: "UTC"), year: 2026, month: 1, day: 31, hour: 12)))
        let expiry = try #require(HistoryRetention.oneMonth.expiresAt(capturedAt: jan31))
        let parts = calendar.dateComponents([.year, .month, .day], from: expiry)
        #expect(parts.year == 2026)
        #expect(parts.month == 2)
        #expect(parts.day == 28)
        #expect(HistoryRetention.off.expiresAt(capturedAt: jan31) == nil)
    }

    @Test func policyChangeKeepsStoredExpiry() async throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let (store, root) = try makeStore(retention: .oneDay, now: base)
        defer { removeTemporaryTestDirectory(root) }
        let entry = try await store.record(imageDraft(capturedAt: base))
        let storedExpiry = try #require(entry.expiresAt)
        await store.setRetention(.oneMonth)
        // The old entry still expires on its recorded day.
        let report = await store.prune(now: storedExpiry)
        #expect(report.removedIDs == [entry.id])
        // New entries use the new policy.
        let next = try await store.record(imageDraft(name: "next", capturedAt: base))
        let expected = try #require(HistoryRetention.oneMonth.expiresAt(capturedAt: base))
        #expect(next.expiresAt == expected)
    }

    @Test func entriesWithoutExpiryNeverPrune() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let historyRoot = root.appendingPathComponent("History", isDirectory: true)
        // A legacy entry with nil expiry, planted directly on disk.
        let id = UUID()
        let directory = historyRoot.appendingPathComponent(id.uuidString, isDirectory: true)
        let originals = directory.appendingPathComponent("originals", isDirectory: true)
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        try Data("legacy".utf8).write(to: originals.appendingPathComponent("original.png"))
        let entry = HistoryEntry(
            id: id, capturedAt: Date(timeIntervalSince1970: 1_000_000), kind: .screenshot,
            displayName: "legacy", filename: "legacy.png", byteCount: 6,
            pixelWidth: 64, pixelHeight: 48, originalRelativePath: "originals/original.png",
            expiresAt: nil)
        try JSONEncoder().encode(entry).write(
            to: directory.appendingPathComponent("metadata.json", isDirectory: false))
        let report = await store.rebuild()
        #expect(report.restored == 1)
        let pruned = await store.prune(now: Date.distantFuture)
        #expect(pruned.removedIDs.isEmpty)
        #expect(await store.count() == 1)
    }

    @Test func rehydrateRecreatesMissingExport() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let exportURL = root.appendingPathComponent("export.png", isDirectory: false)
        var draft = try imageDraft()
        draft.exportedPath = exportURL.path
        let entry = try await store.record(draft)
        // Simulate the user moving or deleting the export.
        #expect(!FileManager.default.fileExists(atPath: exportURL.path))
        let restored = try await store.rehydrate(id: entry.id)
        #expect(restored.path == exportURL.path)
        #expect(FileManager.default.fileExists(atPath: exportURL.path))
        #expect(try Data(contentsOf: exportURL) == Data("image-bytes-shot".utf8))
    }

    @Test func rehydrateLeavesExistingExportUntouched() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let exportURL = root.appendingPathComponent("export.png", isDirectory: false)
        try Data("user-bytes".utf8).write(to: exportURL)
        var draft = try imageDraft()
        draft.exportedPath = exportURL.path
        let entry = try await store.record(draft)
        _ = try await store.rehydrate(id: entry.id)
        #expect(try Data(contentsOf: exportURL) == Data("user-bytes".utf8))
    }

}

@Suite struct HistoryStoreLifecycleTests {
    @Test func corruptIndexRebuildsFromItemDirectories() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let first = try await store.record(imageDraft())
        let second = try await store.record(imageDraft(name: "second"))
        let historyRoot = root.appendingPathComponent("History", isDirectory: true)
        // Corrupt the index on disk.
        try Data("not-json".utf8).write(
            to: historyRoot.appendingPathComponent("index.json", isDirectory: false), options: .atomic)
        // A fresh store sees the corrupt index and rebuilds.
        let files = JournaledFileStore(root: root.appendingPathComponent("Temp", isDirectory: true))
        let reopened = HistoryStore(root: historyRoot, files: files)
        let report = await reopened.load()
        #expect(report.restored == 2)
        #expect(report.dropped == 0)
        #expect(await reopened.count() == 2)
        let ids = Set(await reopened.entries().map { $0.id })
        #expect(ids == [first.id, second.id])
    }

    @Test func rebuildDropsOrphanedDirectoriesAndKeepsForeignFiles() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let historyRoot = root.appendingPathComponent("History", isDirectory: true)
        _ = try await store.record(imageDraft())
        // Orphan: a directory with no metadata.
        let orphan = historyRoot.appendingPathComponent("orphan-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        try Data("junk".utf8).write(to: orphan.appendingPathComponent("junk.bin"))
        // Foreign file at the root: never ours to delete.
        let foreign = historyRoot.appendingPathComponent("foreign.txt", isDirectory: false)
        try Data("keep".utf8).write(to: foreign)
        let files = JournaledFileStore(root: root.appendingPathComponent("Temp", isDirectory: true))
        let reopened = HistoryStore(root: historyRoot, files: files)
        let report = await reopened.rebuild()
        #expect(report.restored == 1)
        #expect(report.dropped == 1)
        #expect(report.orphanedDirectoriesRemoved == 1)
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(FileManager.default.fileExists(atPath: foreign.path))
    }

    @Test func deleteAndClearRemoveOnlyOwnedDirectories() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let historyRoot = root.appendingPathComponent("History", isDirectory: true)
        let first = try await store.record(imageDraft())
        _ = try await store.record(imageDraft(name: "second"))
        let pinsRoot = root.appendingPathComponent("Pins", isDirectory: true)
        try FileManager.default.createDirectory(at: pinsRoot, withIntermediateDirectories: true)
        let pinAsset = pinsRoot.appendingPathComponent("pin.png", isDirectory: false)
        try Data("pin".utf8).write(to: pinAsset)
        await store.delete(id: first.id)
        #expect(await store.count() == 1)
        #expect(
            !FileManager.default.fileExists(
                atPath: historyRoot.appendingPathComponent(first.id.uuidString).path))
        await store.clear()
        #expect(await store.count() == 0)
        #expect(FileManager.default.fileExists(atPath: pinAsset.path))
    }

    @Test func projectDraftCopiesPackageForRestore() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let package = root.appendingPathComponent("work.ocproj", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("manifest".utf8).write(to: package.appendingPathComponent("manifest.json"))
        let draft = HistoryDraft(
            kind: .project, displayName: "work", filename: "work.ocproj",
            asset: .project(sourceURL: package, thumbnailData: Data("thumb".utf8)))
        let entry = try await store.record(draft)
        // Moving the source package cannot invalidate restore.
        try FileManager.default.removeItem(at: package)
        let owned = try await store.originalURL(id: entry.id)
        #expect(
            FileManager.default.fileExists(
                atPath: owned.appendingPathComponent("manifest.json").path))
    }

    @Test func studioDraftCopiesPackageForRestore() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let package = root.appendingPathComponent("edit.ocproj", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("manifest".utf8).write(to: package.appendingPathComponent("manifest.json"))
        let draft = HistoryDraft(
            kind: .studio, displayName: "edit", filename: "edit.ocproj",
            asset: .project(sourceURL: package, thumbnailData: Data("thumb".utf8)))
        let entry = try await store.record(draft)
        // Moving the source package cannot invalidate restore.
        try FileManager.default.removeItem(at: package)
        let owned = try await store.originalURL(id: entry.id)
        #expect(
            FileManager.default.fileExists(
                atPath: owned.appendingPathComponent("manifest.json").path))
    }

    @Test func renameUpdatesEntryAndExistingExport() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let exportURL = root.appendingPathComponent("old.png", isDirectory: false)
        try Data("user-bytes".utf8).write(to: exportURL)
        var draft = try imageDraft()
        draft.exportedPath = exportURL.path
        let entry = try await store.record(draft)
        try await store.rename(id: entry.id, displayName: "new")
        let renamed = try #require(await store.entry(id: entry.id))
        #expect(renamed.displayName == "new")
        #expect(renamed.exportedPath == root.appendingPathComponent("new.png").path)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("new.png").path))
    }

    @Test func renameSurvivesMissingExport() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        var draft = try imageDraft()
        draft.exportedPath = root.appendingPathComponent("gone.png").path
        let entry = try await store.record(draft)
        try await store.rename(id: entry.id, displayName: "new")
        let renamed = try #require(await store.entry(id: entry.id))
        #expect(renamed.displayName == "new")
    }

    @Test func pagingReturnsNewestFirstSlices() async throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        for index in 0..<5 {
            _ = try await store.record(
                imageDraft(
                    name: "shot-\(index)",
                    capturedAt: base.addingTimeInterval(TimeInterval(index))))
        }
        let page0 = await store.entries(page: 0, pageSize: 2)
        #expect(page0.map { $0.displayName } == ["shot-4", "shot-3"])
        let page2 = await store.entries(page: 2, pageSize: 2)
        #expect(page2.map { $0.displayName } == ["shot-0"])
        #expect(await store.entries(page: 9, pageSize: 2).isEmpty)
    }

    @Test func storageReportCountsOwnedBytesOnly() async throws {
        let (store, root) = try makeStore()
        defer { removeTemporaryTestDirectory(root) }
        let before = await store.storageReport()
        #expect(before.itemCount == 0)
        #expect(before.totalBytes == 0)
        _ = try await store.record(imageDraft())
        let after = await store.storageReport()
        #expect(after.itemCount == 1)
        #expect(after.totalBytes > 0)
        #expect(after.oldestCapturedAt != nil)
    }

    @Test func thumbnailRendersWithinLongEdge() throws {
        let image = try #require(SyntheticCaptureImage.quadrantCard(width: 800, height: 100))
        let data = try HistoryThumbnail.pngData(for: image)
        #expect(!data.isEmpty)
    }
}
