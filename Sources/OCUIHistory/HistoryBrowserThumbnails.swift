import Foundation

extension HistoryBrowserModel {
    /// Loads a visible row once and retains recently accessed thumbnails,
    /// including rows near the end of a long history (HIST-01).
    public func loadThumbnail(id: UUID) async {
        guard entries.contains(where: { $0.id == id }) else {
            return
        }
        if thumbnails[id] != nil {
            noteThumbnailAccess(id)
            return
        }
        let generation = thumbnailGeneration
        let pending = thumbnailLoads[id] ?? Task { [actions] in await actions.loadThumbnail(id) }
        thumbnailLoads[id] = pending
        let image = await pending.value
        guard thumbnailGeneration == generation else {
            return
        }
        thumbnailLoads[id] = nil
        guard entries.contains(where: { $0.id == id }), let image else {
            return
        }
        thumbnails[id] = image
        noteThumbnailAccess(id)
        while thumbnails.count > Self.maxCachedThumbnails, let oldest = thumbnailAccessOrder.first {
            thumbnailAccessOrder.removeFirst()
            thumbnails[oldest] = nil
        }
    }

    func invalidateThumbnailLoads() {
        thumbnailGeneration = UUID()
        for pending in thumbnailLoads.values {
            pending.cancel()
        }
        thumbnailLoads.removeAll()
    }

    private func noteThumbnailAccess(_ id: UUID) {
        thumbnailAccessOrder.removeAll { $0 == id }
        thumbnailAccessOrder.append(id)
    }
}
