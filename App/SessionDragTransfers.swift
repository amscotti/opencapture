import Foundation
import OCExport
import OCUIOverlay

extension SessionController {
    /// A managed snapshot makes a movie drag independent of later rename,
    /// save or trash of its user-owned export (QAO-03/REC-15).
    func dragSnapshotFile(for item: QAOItem) -> URL? {
        if let cached = dragFiles[item.id], FileManager.default.fileExists(atPath: cached.path) { return cached }
        guard let source = dragFile(for: item) else { return nil }
        if dragFiles[item.id] == source { return source }
        guard
            let root = item.prepared.staged?.fileURL.deletingLastPathComponent()
                ?? item.movie?.transientFileURL?.deletingLastPathComponent()
        else { return nil }
        let url = ExportDestination.uniqueURL(in: root, filename: item.filename)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: url)
            dragFiles[item.id] = url
            return url
        } catch {
            return nil
        }
    }
}
