import CoreGraphics
import Foundation
import OCCore

/// What a history entry records. Studio project entries store the
/// self-contained `.ocproj` package (see `OCStudio`), so restore
/// reopens the project, never a stale export path.
public enum HistoryItemKind: String, Sendable, Hashable, Equatable, Codable, CaseIterable {
    case screenshot
    case scroll
    case importImage
    case project
    case recording
    case studio

    /// True for kinds the current build can record and restore.
    public var isAvailable: Bool {
        switch self {
        case .screenshot, .scroll, .importImage, .project, .recording, .studio:
            return true
        }
    }
}

/// One history entry: metadata plus relative asset paths inside the
/// owning item directory. The index and every item directory each hold
/// a copy, so a corrupt index rebuilds from the directories.
public struct HistoryEntry: Sendable, Hashable, Equatable, Codable {
    public var id: UUID
    public var capturedAt: Date
    public var kind: HistoryItemKind
    /// Capture kind for screenshot/scroll entries; nil for imports.
    public var captureKind: CaptureKind?
    public var displayName: String
    public var filename: String
    /// Front app at capture time, when known.
    public var sourceApp: String?
    public var byteCount: Int
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// Path of the restorable original relative to the item directory
    /// (a file for images, a copied `.ocproj` package for projects).
    public var originalRelativePath: String
    public var thumbnailRelativePath: String
    /// Last known user export location. Advisory only: restore never
    /// depends on it, which is what keeps moved/deleted exports
    /// restorable.
    public var exportedPath: String?
    /// Dedupe fingerprint (for example the import source path), when the
    /// record call supplied one. Nil entries never dedupe.
    public var dedupeKey: String?
    /// Expiry computed at record time from the retention in force. Nil
    /// means the entry predates expiry bookkeeping and never expires.
    public var expiresAt: Date?
    /// Measured duration in seconds (recording entries only).
    public var durationSeconds: Double?
    /// Short audio summary token (`MovieInfo.audioSummary`) for
    /// recording entries (nil for images).
    public var audioSummary: String?
    /// Absolute path of the retained editable source bundle for
    /// recording entries (nil when sources were not retained).
    /// Deleting or pruning the entry removes the whole bundle, so
    /// retained sources can never outlive their entry.
    public var retainedBundlePath: String?

    public init(
        id: UUID = UUID(),
        capturedAt: Date = Date(),
        kind: HistoryItemKind,
        captureKind: CaptureKind? = nil,
        displayName: String,
        filename: String,
        sourceApp: String? = nil,
        byteCount: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        originalRelativePath: String,
        thumbnailRelativePath: String = HistoryLayout.thumbnailFilename,
        exportedPath: String? = nil,
        dedupeKey: String? = nil,
        expiresAt: Date? = nil,
        durationSeconds: Double? = nil,
        audioSummary: String? = nil,
        retainedBundlePath: String? = nil
    ) {
        self.id = id
        self.capturedAt = capturedAt
        self.kind = kind
        self.captureKind = captureKind
        self.displayName = displayName
        self.filename = filename
        self.sourceApp = sourceApp
        self.byteCount = byteCount
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.originalRelativePath = originalRelativePath
        self.thumbnailRelativePath = thumbnailRelativePath
        self.exportedPath = exportedPath
        self.dedupeKey = dedupeKey
        self.expiresAt = expiresAt
        self.durationSeconds = durationSeconds
        self.audioSummary = audioSummary
        self.retainedBundlePath = retainedBundlePath
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        capturedAt = try container.decodeIfPresent(Date.self, forKey: .capturedAt) ?? Date()
        kind = try container.decode(HistoryItemKind.self, forKey: .kind)
        captureKind = try container.decodeIfPresent(CaptureKind.self, forKey: .captureKind)
        displayName = try container.decode(String.self, forKey: .displayName)
        filename = try container.decode(String.self, forKey: .filename)
        sourceApp = try container.decodeIfPresent(String.self, forKey: .sourceApp)
        byteCount = try container.decodeIfPresent(Int.self, forKey: .byteCount) ?? 0
        pixelWidth = try container.decodeIfPresent(Int.self, forKey: .pixelWidth) ?? 0
        pixelHeight = try container.decodeIfPresent(Int.self, forKey: .pixelHeight) ?? 0
        originalRelativePath = try container.decode(String.self, forKey: .originalRelativePath)
        thumbnailRelativePath =
            try container.decodeIfPresent(String.self, forKey: .thumbnailRelativePath)
            ?? HistoryLayout.thumbnailFilename
        exportedPath = try container.decodeIfPresent(String.self, forKey: .exportedPath)
        dedupeKey = try container.decodeIfPresent(String.self, forKey: .dedupeKey)
        expiresAt = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        audioSummary = try container.decodeIfPresent(String.self, forKey: .audioSummary)
        retainedBundlePath = try container.decodeIfPresent(String.self, forKey: .retainedBundlePath)
    }
}

/// On-disk layout constants for the history root.
public enum HistoryLayout {
    public static let indexFilename = "index.json"
    public static let metadataFilename = "metadata.json"
    public static let thumbnailFilename = "thumbnail.png"
    public static let originalsDirectory = "originals"
    public static let indexVersion = 1
    /// Largest single restorable original accepted (512 MiB).
    public static let maxOriginalBytes = 512 * 1024 * 1024
    /// Largest single movie original accepted (4 GiB). Long
    /// recordings are normal; images and projects keep the
    /// smaller bound.
    public static let maxMovieBytes = 4 * 1024 * 1024 * 1024
    /// Largest single Studio project accepted (4 GiB). Studio
    /// packages embed their video sources, so they share the movie
    /// bound rather than the annotation-project bound.
    public static let maxStudioBytes = 4 * 1024 * 1024 * 1024
    /// Thumbnail long edge in pixels.
    public static let thumbnailLongEdge = 384
    /// Reserved directory names under the history root that never hold
    /// item metadata and must never be swept or quarantined by rebuild.
    public static let reservedDirectoryNames: Set<String> = ["quarantine"]
}

/// The single rebuildable index. Entries newest-first.
public struct HistoryIndex: Sendable, Equatable, Codable {
    public var version: Int
    public var entries: [HistoryEntry]

    public init(version: Int = HistoryLayout.indexVersion, entries: [HistoryEntry] = []) {
        self.version = version
        self.entries = entries
    }
}

/// Everything `record` needs. Image kinds carry encoded original bytes
/// plus the decoded image (for the thumbnail); project kinds carry the
/// source package URL, which the store copies; recording kinds carry
/// the source movie URL (copied) plus measured facts and a thumbnail.
public struct HistoryDraft: Sendable {
    public enum Asset: Sendable {
        case image(data: Data, image: CGImage)
        case project(sourceURL: URL, thumbnailData: Data?)
        case movie(
            sourceURL: URL, pixelWidth: Int, pixelHeight: Int,
            durationSeconds: Double, audioSummary: String, thumbnailData: Data)
    }

    public var kind: HistoryItemKind
    public var captureKind: CaptureKind?
    public var displayName: String
    public var filename: String
    public var sourceApp: String?
    public var asset: Asset
    public var exportedPath: String?
    public var dedupeKey: String?
    public var capturedAt: Date
    /// Retained source bundle path to link to the entry (recording
    /// entries only). The store never copies the bundle; it only
    /// removes it when the entry goes away.
    public var retainedBundlePath: String?

    public init(
        kind: HistoryItemKind,
        captureKind: CaptureKind? = nil,
        displayName: String,
        filename: String,
        sourceApp: String? = nil,
        asset: Asset,
        exportedPath: String? = nil,
        dedupeKey: String? = nil,
        capturedAt: Date = Date(),
        retainedBundlePath: String? = nil
    ) {
        self.kind = kind
        self.captureKind = captureKind
        self.displayName = displayName
        self.filename = filename
        self.sourceApp = sourceApp
        self.asset = asset
        self.exportedPath = exportedPath
        self.dedupeKey = dedupeKey
        self.capturedAt = capturedAt
        self.retainedBundlePath = retainedBundlePath
    }
}

/// What `prune` removed.
public struct HistoryPruneReport: Sendable, Equatable {
    public var removedIDs: [UUID]
    public var freedBytes: Int

    public init(removedIDs: [UUID] = [], freedBytes: Int = 0) {
        self.removedIDs = removedIDs
        self.freedBytes = freedBytes
    }
}

/// What `rebuild` recovered from a corrupt or missing index.
public struct HistoryRebuildReport: Sendable, Equatable {
    public var restored: Int
    public var dropped: Int
    public var orphanedDirectoriesRemoved: Int

    public init(restored: Int = 0, dropped: Int = 0, orphanedDirectoriesRemoved: Int = 0) {
        self.restored = restored
        self.dropped = dropped
        self.orphanedDirectoriesRemoved = orphanedDirectoriesRemoved
    }
}

/// Logical storage accounting for the retention footer.
public struct HistoryStorageReport: Sendable, Equatable {
    public var itemCount: Int
    public var totalBytes: Int
    public var oldestCapturedAt: Date?

    public init(itemCount: Int = 0, totalBytes: Int = 0, oldestCapturedAt: Date? = nil) {
        self.itemCount = itemCount
        self.totalBytes = totalBytes
        self.oldestCapturedAt = oldestCapturedAt
    }
}
