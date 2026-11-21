import CoreGraphics
import Foundation
import OCCore

/// Durable capture history (HIST-01…06, image portions): per-item
/// directories holding a copied original, metadata, and a thumbnail,
/// plus a single rebuildable index.
///
/// ```
/// History/
/// ├─ index.json
/// └─ <uuid>/
///    ├─ metadata.json
///    ├─ thumbnail.png
///    └─ originals/
///       ├─ original.<ext>          (image kinds)
///       └─ <name>.ocproj/          (project kind, copied package)
/// ```
///
/// Every write stages through the injected `FileStore` and commits
/// atomically; a failed load never overwrites stored bytes. Pruning
/// only ever deletes item directories listed by (or scanned during) a
/// rebuild — foreign files under the root and assets owned by pins,
/// open documents, or saved projects are never touched.
public actor HistoryStore {
    /// Duplicate import deliveries inside this window collapse to the
    /// first entry, so a double-fired open event records once.
    public static let dedupeWindowSeconds: TimeInterval = 2
    /// Minimum elapsed time between automatic background prunes.
    static let autoPruneInterval: TimeInterval = 300

    /// Actor-isolated state shared with the access extension in
    /// HistoryStoreAccess.swift. Internal, never public.
    let root: URL
    let files: any FileStore
    let clock: @Sendable () -> Date
    var retention: HistoryRetention
    var index: HistoryIndex
    var loaded = false
    var lastPruneAt: Date?

    public init(
        root: URL,
        files: any FileStore,
        retention: HistoryRetention = .oneWeek,
        clock: @Sendable @escaping () -> Date = Date.init
    ) {
        self.root = root
        self.files = files
        self.retention = retention
        self.index = HistoryIndex()
        self.clock = clock
    }

    // MARK: - Configuration

    public func setRetention(_ retention: HistoryRetention) {
        self.retention = retention
    }

    public func currentRetention() -> HistoryRetention {
        retention
    }

    // MARK: - Load and rebuild

    /// Loads the index, rebuilding it from item directories when the
    /// file is missing or corrupt. Safe to call repeatedly.
    public func load() async -> HistoryRebuildReport {
        if loaded {
            return HistoryRebuildReport()
        }
        loaded = true
        let url = root.appendingPathComponent(HistoryLayout.indexFilename, isDirectory: false)
        let report: HistoryRebuildReport
        if let data = try? Data(contentsOf: url),
            let stored = try? JSONDecoder().decode(HistoryIndex.self, from: data),
            stored.version <= HistoryLayout.indexVersion
        {
            index = stored
            sortIndex()
            report = HistoryRebuildReport()
        } else {
            report = await rebuild()
        }
        await pruneIfDue()
        return report
    }

    /// Rescans item directories and rewrites the index. Reserved
    /// directories (quarantine) are never swept; see
    /// `HistoryRebuildSupport.scan`.
    public func rebuild() async -> HistoryRebuildReport {
        let result = HistoryRebuildSupport.scan(root: root)
        index = HistoryIndex(entries: result.entries)
        sortIndex()
        persistIndex()
        loaded = true
        return result.report
    }

    // MARK: - Record

    /// Records one capture or import. Recording while retention is `off`
    /// throws `historyDisabled`; kind/asset mismatches (a recording
    /// kind without a movie asset, an image kind with one) throw
    /// `historyCorrupt`. A duplicate `dedupeKey` inside the dedupe
    /// window returns the existing entry without writing.
    @discardableResult
    public func record(_ draft: HistoryDraft, retention: HistoryRetention? = nil) async throws -> HistoryEntry {
        _ = await load()
        let policy = try validatedPolicy(for: draft, override: retention)
        if let key = draft.dedupeKey, let existing = recentDuplicate(key: key, at: draft.capturedAt) {
            return existing
        }
        let id = UUID()
        let directory = root.appendingPathComponent(id.uuidString, isDirectory: true)
        let originals = directory.appendingPathComponent(HistoryLayout.originalsDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        let stored: StoredAsset
        do {
            stored = try await storeAsset(
                draft.asset, kind: draft.kind, originals: originals, filename: draft.filename)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        let entry = makeHistoryEntry(id: id, draft: draft, stored: stored, policy: policy)
        do {
            try await writeMetadata(entry, directory: directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        index.entries.insert(entry, at: 0)
        persistIndex()
        await pruneIfDue()
        return entry
    }

    /// Validates a draft and resolves the retention policy: `off`
    /// refuses everything, unavailable kinds refuse, and kind/asset
    /// mismatches refuse.
    private func validatedPolicy(for draft: HistoryDraft, override: HistoryRetention?) throws -> HistoryRetention {
        let policy = override ?? retention
        guard policy != .off else {
            throw OCError(code: .historyDisabled)
        }
        guard draft.kind.isAvailable else {
            throw OCError(code: .historyKindUnavailable, details: ["kind": draft.kind.rawValue])
        }
        guard !draft.displayName.isEmpty, !draft.filename.isEmpty else {
            throw OCError(code: .historyCorrupt, details: ["reason": "empty-name"])
        }
        guard historyAssetMatches(draft.kind, draft.asset) else {
            throw OCError(
                code: .historyCorrupt,
                details: ["reason": "kind-asset-mismatch", "kind": draft.kind.rawValue])
        }
        return policy
    }

    private func recentDuplicate(key: String, at date: Date) -> HistoryEntry? {
        index.entries.first {
            $0.dedupeKey == key && abs($0.capturedAt.timeIntervalSince(date)) <= Self.dedupeWindowSeconds
        }
    }

    private func storeAsset(
        _ asset: HistoryDraft.Asset, kind: HistoryItemKind, originals: URL, filename: String
    ) async throws -> StoredAsset {
        switch asset {
        case .image(let data, let image):
            return try await storeImageAsset(data: data, image: image, originals: originals, filename: filename)
        case .project(let sourceURL, let thumbnailData):
            return try await storeProjectAsset(
                sourceURL: sourceURL, thumbnailData: thumbnailData, originals: originals, kind: kind)
        case .movie(
            let sourceURL, let pixelWidth, let pixelHeight,
            let durationSeconds, let audioSummary, let thumbnailData):
            let facts = MovieStoreFacts(
                sourceURL: sourceURL, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                durationSeconds: durationSeconds, audioSummary: audioSummary,
                thumbnailData: thumbnailData)
            return try await storeMovieAsset(
                facts: facts, originals: originals, filename: filename)
        }
    }

    private func storeImageAsset(
        data: Data, image: CGImage, originals: URL, filename: String
    ) async throws -> StoredAsset {
        guard !data.isEmpty, image.width > 0, image.height > 0 else {
            throw OCError(code: .historyCorrupt, details: ["reason": "empty-image"])
        }
        guard data.count <= HistoryLayout.maxOriginalBytes else {
            throw OCError(
                code: .historyAssetTooLarge, details: ["bytes": String(data.count)])
        }
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        let safeExt = ext.isEmpty ? "png" : ext
        try await commitStaged(
            filename: "original.\(safeExt)", data: data,
            to: originals.appendingPathComponent("original.\(safeExt)", isDirectory: false))
        let thumbnail = try HistoryThumbnail.pngData(for: image)
        try await commitStaged(
            filename: HistoryLayout.thumbnailFilename, data: thumbnail,
            to: historyThumbnailURL(originals: originals))
        return StoredAsset(
            relativePath: "\(HistoryLayout.originalsDirectory)/original.\(safeExt)",
            byteCount: data.count, pixelWidth: image.width, pixelHeight: image.height)
    }

    private func storeProjectAsset(
        sourceURL: URL, thumbnailData: Data?, originals: URL, kind: HistoryItemKind
    ) async throws -> StoredAsset {
        let packageName = sourceURL.deletingPathExtension().lastPathComponent
        let safeName =
            packageName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "project" : packageName
        let destination = originals.appendingPathComponent("\(safeName).ocproj", isDirectory: true)
        let limit = kind == .studio ? HistoryLayout.maxStudioBytes : HistoryLayout.maxOriginalBytes
        let bytes = try copyHistoryPackage(from: sourceURL, to: destination, byteLimit: limit)
        if let thumbnail = thumbnailData, !thumbnail.isEmpty {
            try await commitStaged(
                filename: HistoryLayout.thumbnailFilename, data: thumbnail,
                to: historyThumbnailURL(originals: originals))
        }
        return StoredAsset(
            relativePath: "\(HistoryLayout.originalsDirectory)/\(safeName).ocproj",
            byteCount: bytes, pixelWidth: 0, pixelHeight: 0)
    }

    /// Copies a movie file into history ownership with its measured
    /// facts and thumbnail. Movies over the asset limit refuse with
    /// `historyAssetTooLarge` (bounded restore); the entry is never
    /// recorded without its bytes.
    private func storeMovieAsset(
        facts: MovieStoreFacts, originals: URL, filename: String
    ) async throws -> StoredAsset {
        guard
            facts.durationSeconds > 0, facts.pixelWidth > 0, facts.pixelHeight > 0,
            !facts.thumbnailData.isEmpty
        else {
            throw OCError(code: .historyCorrupt, details: ["reason": "empty-movie"])
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: facts.sourceURL.path)
        let bytes = (attributes?[.size] as? Int) ?? 0
        guard bytes > 0 else {
            throw OCError(code: .fileNotFound, details: ["url": facts.sourceURL.lastPathComponent])
        }
        guard bytes <= HistoryLayout.maxMovieBytes else {
            throw OCError(code: .historyAssetTooLarge, details: ["bytes": String(bytes)])
        }
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        let safeExt = ext.isEmpty ? "mp4" : ext
        let destination = originals.appendingPathComponent("original.\(safeExt)", isDirectory: false)
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: facts.sourceURL, to: destination)
        } catch {
            throw OCError(code: .fileCommitFailed, details: ["underlying": String(describing: error)])
        }
        try await commitStaged(
            filename: HistoryLayout.thumbnailFilename, data: facts.thumbnailData,
            to: historyThumbnailURL(originals: originals))
        return StoredAsset(
            relativePath: "\(HistoryLayout.originalsDirectory)/original.\(safeExt)",
            byteCount: bytes, pixelWidth: facts.pixelWidth, pixelHeight: facts.pixelHeight,
            durationSeconds: facts.durationSeconds, audioSummary: facts.audioSummary)
    }

    func writeMetadata(_ entry: HistoryEntry, directory: URL) async throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(entry)
        } catch {
            throw OCError(code: .historyCorrupt, details: ["reason": "metadata-encode"])
        }
        let destination = directory.appendingPathComponent(HistoryLayout.metadataFilename, isDirectory: false)
        try await commitStaged(filename: HistoryLayout.metadataFilename, data: data, to: destination)
    }

    /// Stages `data` through the file store and commits it to
    /// `destination`, cancelling the lease on failure.
    func commitStaged(filename: String, data: Data, to destination: URL) async throws {
        let staged = try await files.stage(filename: filename, data: data)
        do {
            try await files.commit(staged, to: destination)
        } catch {
            await files.cancel(staged)
            throw OCError(code: .fileCommitFailed, details: ["underlying": String(describing: error)])
        }
    }

}

/// File-scope rebuild helpers, outside the actor body: stateless
/// filesystem predicates used only by `rebuild`.
enum HistoryRebuildSupport {
    /// Scans item directories under the history root into entries plus
    /// a rebuild report. Directories without readable metadata (and
    /// whose originals cannot anchor an entry) are removed as orphans;
    /// reserved directories and foreign files are left alone.
    static func scan(root: URL) -> (entries: [HistoryEntry], report: HistoryRebuildReport) {
        var report = HistoryRebuildReport()
        var entries: [HistoryEntry] = []
        let contents =
            (try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for url in contents {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            guard values?.isDirectory == true else {
                continue
            }
            // Reserved directories (quarantine) hold previously rescued
            // media without item metadata; sweeping them would destroy
            // exactly the data rebuild exists to protect.
            guard !HistoryLayout.reservedDirectoryNames.contains(url.lastPathComponent) else {
                continue
            }
            let metadataURL = url.appendingPathComponent(
                HistoryLayout.metadataFilename, isDirectory: false)
            guard
                let data = try? Data(contentsOf: metadataURL),
                let entry = try? JSONDecoder().decode(HistoryEntry.self, from: data),
                historyOriginalExists(entry: entry, directory: url)
            else {
                // Unreadable metadata still owns recoverable bytes when
                // an original survives: quarantine instead of deleting
                // so a corrupt index can never destroy retained media.
                if directoryHasAnyOriginal(url) {
                    report.dropped += 1
                    quarantineOrphan(url)
                    continue
                }
                report.dropped += 1
                try? FileManager.default.removeItem(at: url)
                report.orphanedDirectoriesRemoved += 1
                continue
            }
            entries.append(entry)
            report.restored += 1
        }
        return (entries, report)
    }

    /// True when the item directory still holds anything under its
    /// originals folder: unrecoverable directories are empty shells.
    static func directoryHasAnyOriginal(_ url: URL) -> Bool {
        let originals = url.appendingPathComponent(HistoryLayout.originalsDirectory, isDirectory: true)
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: originals.path) else {
            return false
        }
        return !contents.isEmpty
    }

    /// Moves an unrecoverable-index item aside for inspection instead
    /// of deleting it; rebuild counting treats it as dropped.
    static func quarantineOrphan(_ url: URL) {
        let quarantine = url.deletingLastPathComponent()
            .appendingPathComponent("quarantine", isDirectory: true)
        try? FileManager.default.createDirectory(at: quarantine, withIntermediateDirectories: true)
        var target = quarantine.appendingPathComponent(url.lastPathComponent, isDirectory: true)
        if FileManager.default.fileExists(atPath: target.path) {
            target = quarantine.appendingPathComponent(
                "\(UUID().uuidString)-\(url.lastPathComponent)", isDirectory: true)
        }
        try? FileManager.default.moveItem(at: url, to: target)
    }
}
