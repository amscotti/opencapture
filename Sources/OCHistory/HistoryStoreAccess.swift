import CoreGraphics
import Foundation
import OCCore

/// Read, restore, rename, delete, prune, and storage queries for the
/// history store. Lives in an extension so the actor body stays under
/// the body-length rule; all state access remains actor-isolated.
extension HistoryStore {
    // MARK: - Read

    /// Newest-first entries, optionally filtered by kind, paged.
    public func entries(
        kind: HistoryItemKind? = nil, page: Int = 0, pageSize: Int = 100
    ) async -> [HistoryEntry] {
        _ = await load()
        await pruneIfDue()
        let filtered =
            kind == nil ? index.entries : index.entries.filter { $0.kind == kind }
        guard page >= 0, pageSize > 0 else {
            return []
        }
        let start = page * pageSize
        guard start < filtered.count else {
            return []
        }
        return Array(filtered[start..<min(start + pageSize, filtered.count)])
    }

    public func entry(id: UUID) async -> HistoryEntry? {
        _ = await load()
        return index.entries.first { $0.id == id }
    }

    public func latest() async -> HistoryEntry? {
        _ = await load()
        return index.entries.first
    }

    public func count() async -> Int {
        _ = await load()
        return index.entries.count
    }

    /// History-owned original bytes. Never touches the advisory export
    /// path, so moved or deleted exports stay restorable.
    public func originalData(id: UUID) async throws -> Data {
        let url = try await originalURL(id: id)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
            !isDirectory.boolValue
        else {
            throw OCError(code: .historyCorrupt, details: ["reason": "original-missing"])
        }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw OCError(code: .historyCorrupt, details: ["reason": "original-unreadable"])
        }
    }

    /// History-owned original location (a file for images, a copied
    /// package for projects).
    public func originalURL(id: UUID) async throws -> URL {
        _ = await load()
        guard let entry = index.entries.first(where: { $0.id == id }) else {
            throw OCError(code: .historyNotFound)
        }
        return root.appendingPathComponent(id.uuidString, isDirectory: true)
            .appendingPathComponent(entry.originalRelativePath)
    }

    public func thumbnailData(id: UUID) async throws -> Data {
        _ = await load()
        guard index.entries.contains(where: { $0.id == id }) else {
            throw OCError(code: .historyNotFound)
        }
        let url = root.appendingPathComponent(id.uuidString, isDirectory: true)
            .appendingPathComponent(HistoryLayout.thumbnailFilename, isDirectory: false)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            throw OCError(code: .historyCorrupt, details: ["reason": "thumbnail-missing"])
        }
        return data
    }

    // MARK: - Restore

    /// Recreates the exported file from the history-owned original when
    /// the export is missing, and returns the export URL. When the
    /// export still exists it is left untouched. Throws `fileNotFound`
    /// when the entry never recorded an export path.
    @discardableResult
    public func rehydrate(id: UUID) async throws -> URL {
        _ = await load()
        guard let entry = index.entries.first(where: { $0.id == id }) else {
            throw OCError(code: .historyNotFound)
        }
        guard let exported = entry.exportedPath, !exported.isEmpty else {
            throw OCError(code: .fileNotFound, details: ["reason": "no-export-path"])
        }
        let destination = URL(fileURLWithPath: exported)
        if FileManager.default.fileExists(atPath: destination.path) {
            return destination
        }
        let source = try await originalURL(id: id)
        try HistoryRestoreCopy.publish(source: source, to: destination)
        return destination
    }

    // MARK: - Rename and delete

    /// Renames the entry. When `renameExport` is set and the recorded
    /// export still exists, the file is renamed alongside; a missing
    /// export never fails the entry rename.
    public func rename(id: UUID, displayName: String, renameExport: Bool = true) async throws {
        _ = await load()
        guard let position = index.entries.firstIndex(where: { $0.id == id }) else {
            throw OCError(code: .historyNotFound)
        }
        guard !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OCError(code: .historyCorrupt, details: ["reason": "empty-name"])
        }
        if renameExport, let exported = index.entries[position].exportedPath, !exported.isEmpty {
            let source = URL(fileURLWithPath: exported)
            if FileManager.default.fileExists(atPath: source.path) {
                let ext = source.pathExtension
                // Sanitize the display name: a rename must never move
                // the export out of its folder (§5.6 path rules). The
                // module graph keeps OCSettings out of OCHistory, so
                // the path-safety subset lives here.
                let safeStem =
                    displayName
                    .replacingOccurrences(of: "/", with: "-")
                    .replacingOccurrences(of: ":", with: "-")
                let renamed =
                    ext.isEmpty
                    ? "\(safeStem)" : "\(safeStem).\(ext)"
                let destination = source.deletingLastPathComponent()
                    .appendingPathComponent(renamed, isDirectory: false)
                if source.path != destination.path {
                    do {
                        try FileManager.default.moveItem(at: source, to: destination)
                        // Only adopt the destination this move created;
                        // a pre-existing file at that name is somebody
                        // else's export, not this entry's.
                        index.entries[position].exportedPath = destination.path
                    } catch {
                        // Move failed (name collision, missing source):
                        // keep the recorded path as-is rather than
                        // adopting an unrelated existing file.
                    }
                }
            }
        }
        index.entries[position].displayName = displayName
        try await writeMetadata(
            index.entries[position],
            directory: root.appendingPathComponent(id.uuidString, isDirectory: true))
        persistIndex()
    }

    /// Deletes one entry, its item directory, and its retained
    /// source bundle when one is linked. Only those paths are
    /// removed: pin, project, and export assets are never touched.
    public func delete(id: UUID) async {
        _ = await load()
        let doomed = index.entries.first { $0.id == id }
        index.entries.removeAll { $0.id == id }
        try? FileManager.default.removeItem(
            at: root.appendingPathComponent(id.uuidString, isDirectory: true))
        removeRetainedBundle(for: doomed)
        persistIndex()
    }

    /// Deletes every entry and its item directory, returning the
    /// removed count. Foreign files under the root are left alone;
    /// linked retained bundles go with their entries.
    @discardableResult
    public func clear() async -> Int {
        _ = await load()
        let removed = index.entries.count
        for entry in index.entries {
            try? FileManager.default.removeItem(
                at: root.appendingPathComponent(entry.id.uuidString, isDirectory: true))
            removeRetainedBundle(for: entry)
        }
        index.entries = []
        persistIndex()
        return removed
    }

    // MARK: - Pruning

    /// Removes entries whose recorded expiry is at or before `now`
    /// (default: the injected clock). Entries without expiry never
    /// prune. Policy changes never rewrite stored expiry.
    @discardableResult
    public func prune(now: Date? = nil) async -> HistoryPruneReport {
        _ = await load()
        let moment = now ?? clock()
        var report = HistoryPruneReport()
        let expired = index.entries.filter { entry in
            guard let expiry = entry.expiresAt else {
                return false
            }
            return expiry <= moment
        }
        for entry in expired {
            let directory = root.appendingPathComponent(entry.id.uuidString, isDirectory: true)
            report.freedBytes += (try? Self.logicalBytes(under: directory)) ?? 0
            if let bundle = entry.retainedBundlePath {
                report.freedBytes +=
                    (try? Self.logicalBytes(under: URL(fileURLWithPath: bundle))) ?? 0
            }
            try? FileManager.default.removeItem(at: directory)
            removeRetainedBundle(for: entry)
            report.removedIDs.append(entry.id)
        }
        if !expired.isEmpty {
            let removed = Set(expired.map { $0.id })
            index.entries.removeAll { removed.contains($0.id) }
            persistIndex()
        }
        lastPruneAt = moment
        return report
    }

    func pruneIfDue() async {
        let moment = clock()
        if let lastPruneAt, moment.timeIntervalSince(lastPruneAt) < Self.autoPruneInterval {
            return
        }
        _ = await prune(now: moment)
    }

    // MARK: - Storage reporting

    /// Logical bytes summed over indexed item directories, linked
    /// retained bundles, and quarantine storage. Foreign files are
    /// excluded; APFS cloning means this is logical, not physical, usage.
    public func storageReport() async -> HistoryStorageReport {
        _ = await load()
        await pruneIfDue()
        var total = 0
        var countedBundles: Set<String> = []
        for entry in index.entries {
            let directory = root.appendingPathComponent(entry.id.uuidString, isDirectory: true)
            total += (try? Self.logicalBytes(under: directory)) ?? 0
            if let bundlePath = entry.retainedBundlePath, !bundlePath.isEmpty {
                let bundleURL = URL(fileURLWithPath: bundlePath).standardizedFileURL
                if countedBundles.insert(bundleURL.path).inserted {
                    total += (try? Self.logicalBytes(under: bundleURL)) ?? 0
                }
            }
        }
        for reserved in HistoryLayout.reservedDirectoryNames {
            let reservedURL = root.appendingPathComponent(reserved, isDirectory: true)
            total += (try? Self.logicalBytes(under: reservedURL)) ?? 0
        }
        return HistoryStorageReport(
            itemCount: index.entries.count,
            totalBytes: total,
            oldestCapturedAt: index.entries.last?.capturedAt)
    }

    // MARK: - Index maintenance

    func sortIndex() {
        index.entries.sort { $0.capturedAt > $1.capturedAt }
    }

    func persistIndex() {
        let url = root.appendingPathComponent(HistoryLayout.indexFilename, isDirectory: false)
        guard let data = try? JSONEncoder().encode(index) else {
            return
        }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    static func logicalBytes(under target: URL) throws -> Int {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory) else {
            return 0
        }
        if !isDirectory.boolValue {
            let values = try target.resourceValues(forKeys: [.fileSizeKey])
            return values.fileSize ?? 0
        }
        var total = 0
        guard let enumerator = FileManager.default.enumerator(at: target, includingPropertiesForKeys: [.fileSizeKey])
        else {
            return 0
        }
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            total += values.fileSize ?? 0
        }
        return total
    }

    /// Removes the retained source bundle linked to `entry`, if any.
    /// Best effort: a missing bundle is already the desired state. Only
    /// our own bundle packages (`.ocrec`) are eligible, and inside the
    /// standard app layout they must sit under the managed Sources
    /// root: a tampered entry can never turn pruning into arbitrary
    /// file deletion.
    func removeRetainedBundle(for entry: HistoryEntry?) {
        guard let path = entry?.retainedBundlePath, !path.isEmpty else {
            return
        }
        let target = URL(fileURLWithPath: path).standardizedFileURL
        guard target.pathExtension == "ocrec" else {
            return
        }
        let storeParent = root.deletingLastPathComponent().standardizedFileURL
        let managedRoot = storeParent.appendingPathComponent("Sources", isDirectory: true)
        if FileManager.default.fileExists(atPath: managedRoot.path) {
            guard target.path.hasPrefix(managedRoot.path + "/") else {
                return
            }
        }
        try? FileManager.default.removeItem(at: target)
    }
}
