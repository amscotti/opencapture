import Foundation
import OCCore
import OCPlatform
import UniformTypeIdentifiers

extension QAOModel {
    /// Captures the initiating flattened encoding or a leased movie file.
    /// A missing movie never degrades to exporting its poster (REC-15).
    func prepareDrag(id: UUID, resolving fileURL: (QAOItem) -> URL?) throws -> FileDragTransfer? {
        guard let item = item(id: id), let token = beginDrag(id: id) else { return nil }
        do {
            let source: FileDragContent.Source
            let type: UTType
            if item.isMovie {
                guard let url = fileURL(item) else {
                    throw OCError(code: .fileNotFound, details: ["file": item.filename])
                }
                source = .file(url)
                type = UTType(filenameExtension: (item.filename as NSString).pathExtension) ?? .data
            } else {
                source = .bytes(item.prepared.encoded.data)
                type = UTType(filenameExtension: item.prepared.encoded.format.fileExtension) ?? .data
            }
            let content = try FileDragContent(source: source, filename: item.filename, type: type)
            return FileDragTransfer(
                content: content,
                onDragEnded: { [weak self] in self?.finishDrag(token: token) },
                onRelease: { [weak self] in self?.releaseDrag(token: token) })
        } catch {
            releaseDrag(token: token)
            throw error
        }
    }

    /// Begins one drag/receiver lease for a retained card (QAO-03/08).
    /// The token distinguishes multiple transfers of the same item.
    public func beginDrag(id: UUID, now: Date = Date()) -> UUID? {
        guard item(id: id) != nil else { return nil }
        let token = UUID()
        activeDrags[token] = id
        dragTransfers[token] = id
        closeExpired(now: now)
        return token
    }

    /// Resumes the timer when the pointer drag ends. A promise receiver
    /// can still own the output until `releaseDrag` (QAO-03/08).
    public func finishDrag(token: UUID, now: Date = Date()) {
        guard activeDrags[token] != nil else { return }
        closeExpired(now: now)
        activeDrags[token] = nil
    }

    /// Releases a receiver lease exactly once, after its provider is done.
    public func releaseDrag(token: UUID, now: Date = Date()) {
        finishDrag(token: token, now: now)
        guard let id = dragTransfers.removeValue(forKey: token), !dragTransfers.values.contains(id) else { return }
        let pending = deferredDragCleanup.removeValue(forKey: id) ?? []
        for cleanup in pending { cleanup() }
    }

    /// Cleanup is delayed for every receiver still reading this card's
    /// files, even when close/overflow has removed the card (QAO-03/07).
    public func afterDragTransfers(for id: UUID, perform cleanup: @escaping () -> Void) {
        if dragTransfers.values.contains(id) {
            deferredDragCleanup[id, default: []].append(cleanup)
        } else {
            cleanup()
        }
    }
}
