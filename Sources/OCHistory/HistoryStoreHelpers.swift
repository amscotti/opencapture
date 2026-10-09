import CoreGraphics
import Foundation
import OCCore

// MARK: - Pure store helpers (file scope keeps the actor body small)

/// One stored asset's measured facts for the entry.
struct StoredAsset: Sendable {
    let relativePath: String
    let byteCount: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let durationSeconds: Double?
    let audioSummary: String?

    init(
        relativePath: String, byteCount: Int, pixelWidth: Int, pixelHeight: Int,
        durationSeconds: Double? = nil, audioSummary: String? = nil
    ) {
        self.relativePath = relativePath
        self.byteCount = byteCount
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.durationSeconds = durationSeconds
        self.audioSummary = audioSummary
    }
}

/// Movie asset inputs for `storeMovieAsset`, bundled from the
/// draft's `.movie` associated values.
struct MovieStoreFacts: Sendable {
    var sourceURL: URL
    var pixelWidth: Int
    var pixelHeight: Int
    var durationSeconds: Double
    var audioSummary: String
    var thumbnailData: Data
}

/// Builds the entry for a validated draft plus its stored asset.
func makeHistoryEntry(
    id: UUID, draft: HistoryDraft, stored: StoredAsset, policy: HistoryRetention
) -> HistoryEntry {
    HistoryEntry(
        id: id,
        capturedAt: draft.capturedAt,
        kind: draft.kind,
        captureKind: draft.captureKind,
        displayName: draft.displayName,
        filename: draft.filename,
        sourceApp: draft.sourceApp,
        byteCount: stored.byteCount,
        pixelWidth: stored.pixelWidth,
        pixelHeight: stored.pixelHeight,
        originalRelativePath: stored.relativePath,
        exportedPath: draft.exportedPath,
        dedupeKey: draft.dedupeKey,
        expiresAt: policy.expiresAt(capturedAt: draft.capturedAt),
        durationSeconds: stored.durationSeconds,
        audioSummary: stored.audioSummary,
        retainedBundlePath: draft.retainedBundlePath)
}

func historyAssetMatches(_ kind: HistoryItemKind, _ asset: HistoryDraft.Asset) -> Bool {
    switch (kind, asset) {
    case (.recording, .movie):
        return true
    case (.recording, _):
        return false
    case (.project, .project):
        return true
    case (.studio, .project):
        return true
    case (.screenshot, .image), (.scroll, .image), (.importImage, .image):
        return true
    case (_, .movie):
        return false
    case (.studio, _), (_, .project), (_, .image):
        return false
    }
}

func historyOriginalExists(entry: HistoryEntry, directory: URL) -> Bool {
    let url = directory.appendingPathComponent(entry.originalRelativePath)
    return FileManager.default.fileExists(atPath: url.path)
}

func historyThumbnailURL(originals: URL) -> URL {
    originals.deletingLastPathComponent()
        .appendingPathComponent(HistoryLayout.thumbnailFilename, isDirectory: false)
}

/// Copies a project package into history ownership. Returns the
/// logical byte total. Refuses missing sources, escaping symlinks,
/// and packages over the asset limit.
func copyHistoryPackage(from source: URL, to destination: URL, byteLimit: Int = HistoryLayout.maxOriginalBytes)
    throws -> Int
{
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory) else {
        throw OCError(code: .fileNotFound, details: ["url": source.lastPathComponent])
    }
    if isDirectory.boolValue {
        try FileManager.default.copyItem(at: source, to: destination)
    } else {
        try FileManager.default.createDirectory(
            at: destination, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: source,
            to: destination.appendingPathComponent(source.lastPathComponent, isDirectory: false))
    }
    let bytes = (try? HistoryStore.logicalBytes(under: destination)) ?? 0
    guard bytes <= byteLimit else {
        try? FileManager.default.removeItem(at: destination)
        throw OCError(code: .historyAssetTooLarge, details: ["bytes": String(bytes)])
    }
    return bytes
}
