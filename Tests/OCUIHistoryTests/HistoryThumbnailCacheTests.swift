import AppKit
import Foundation
import OCHistory
import OCUIHistory
import Testing

@Suite @MainActor struct HistoryThumbnailCacheTests {
    @MainActor private final class PendingThumbnail {
        var requests = 0
        private var waiting: [CheckedContinuation<NSImage?, Never>] = []
        func load() async -> NSImage? {
            requests += 1
            return await withCheckedContinuation { waiting.append($0) }
        }
        func release() {
            let image = NSImage(size: NSSize(width: 2, height: 2))
            for pending in waiting { pending.resume(returning: image) }
            waiting.removeAll()
        }
    }
    private func entries(count: Int) -> [HistoryEntry] {
        (0..<count).map { index in
            HistoryEntry(
                kind: .screenshot, displayName: "shot-\(index)", filename: "shot-\(index).png",
                byteCount: 4, pixelWidth: 2, pixelHeight: 2,
                originalRelativePath: "originals/original.png")
        }
    }

    @Test func lateRowsStayVisibleAfterCacheEviction() async throws {
        let model = HistoryBrowserModel(
            actions: HistoryBrowserActions(loadThumbnail: { _ in
                await MainActor.run { NSImage(size: NSSize(width: 2, height: 2)) }
            }))
        model.entries = entries(count: HistoryBrowserModel.maxCachedThumbnails + 2)
        for entry in model.entries {
            await model.loadThumbnail(id: entry.id)
        }
        let latest = try #require(model.entries.last)
        #expect(model.thumbnails[latest.id] != nil, "HIST-01: a just-loaded visible row must survive eviction")
        #expect(model.thumbnails.count <= HistoryBrowserModel.maxCachedThumbnails)
        #expect(model.thumbnails[model.entries[0].id] == nil, "Evict old accesses, not all late rows")
    }

    @Test func recentlyAccessedRowsSurviveOldestAccessEviction() async throws {
        let model = HistoryBrowserModel(
            actions: HistoryBrowserActions(loadThumbnail: { _ in
                await MainActor.run { NSImage(size: NSSize(width: 2, height: 2)) }
            }))
        model.entries = entries(count: HistoryBrowserModel.maxCachedThumbnails + 1)
        for entry in model.entries.dropLast() {
            await model.loadThumbnail(id: entry.id)
        }
        let first = model.entries[0].id
        await model.loadThumbnail(id: first)
        let last = try #require(model.entries.last)
        await model.loadThumbnail(id: last.id)
        #expect(model.thumbnails[first] != nil)
        #expect(model.thumbnails[model.entries[1].id] == nil)
        #expect(model.thumbnails[last.id] != nil)
    }

    @Test func concurrentRequestsForOneRowShareOneLoad() async throws {
        let source = PendingThumbnail()
        let model = HistoryBrowserModel(actions: HistoryBrowserActions(loadThumbnail: { _ in await source.load() }))
        let entry = try #require(entries(count: 1).first)
        model.entries = [entry]
        let first = Task { await model.loadThumbnail(id: entry.id) }
        let second = Task { await model.loadThumbnail(id: entry.id) }
        for _ in 0..<100 where source.requests == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(source.requests == 1)
        source.release()
        await first.value
        await second.value
        #expect(model.thumbnails[entry.id] != nil)
    }

    @Test func refreshedRowsCannotBeRepopulatedByAnOldCompletion() async throws {
        let source = PendingThumbnail()
        let model = HistoryBrowserModel(
            actions: HistoryBrowserActions(reload: { [] }, loadThumbnail: { _ in await source.load() }))
        let entry = try #require(entries(count: 1).first)
        model.entries = [entry]
        let pending = Task { await model.loadThumbnail(id: entry.id) }
        for _ in 0..<100 where source.requests == 0 { try await Task.sleep(for: .milliseconds(5)) }
        await model.refresh()
        source.release()
        await pending.value
        #expect(model.entries.isEmpty && model.thumbnails.isEmpty)
    }
}
