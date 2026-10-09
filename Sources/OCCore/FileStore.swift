import Foundation

/// A staged output file: bytes held under a journaled lease until committed
/// to a final destination or cancelled. Staging is never a final destination.
public struct StagedFile: Sendable, Equatable, Codable {
    public let id: UUID
    public let fileURL: URL
    public let filename: String
    public let createdAt: Date

    public init(id: UUID, fileURL: URL, filename: String, createdAt: Date) {
        self.id = id
        self.fileURL = fileURL
        self.filename = filename
        self.createdAt = createdAt
    }
}

/// Staging/atomic-replacement/temp-lease policy for file output.
///
/// Every output action shares this contract: bytes are written to a staged
/// lease first, then atomically committed. A failed or cancelled commit
/// leaves any previous destination file intact and releases the lease.
public protocol FileStore: Sendable {
    /// Writes bytes to a new staged lease.
    func stage(filename: String, data: Data) async throws -> StagedFile
    /// Stages an existing file under a new lease (copy; the source is
    /// never moved). For large media that must not load into memory.
    func stageFile(filename: String, at sourceURL: URL) async throws -> StagedFile
    /// Atomically publishes a staged lease to its final destination.
    func commit(_ staged: StagedFile, to destination: URL) async throws
    /// Releases a staged lease without publishing it. Never throws.
    func cancel(_ staged: StagedFile) async
    /// Removes abandoned stages and stale journal entries. Returns removals.
    func reconcileAbandonedStages() async -> Int
    /// Currently leased stages, for introspection and recovery UI.
    func activeLeases() async -> [StagedFile]
}

/// File-system FileStore with a journaled lease record.
///
/// Layout under `root`: `<uuid>.staging` payload files plus `journal.json`
/// listing live leases. Reconciliation deletes unleased payload *files*
/// and drops journal entries whose payload is gone; directories are
/// never this store's to remove.
public actor JournaledFileStore: FileStore {
    private let root: URL
    private let fileManager = FileManager()
    private var prepared = false

    public init(root: URL) {
        self.root = root
    }

    public func stage(filename: String, data: Data) async throws -> StagedFile {
        try prepareStagingRoot(filename: filename)
        let id = UUID()
        let staged = StagedFile(
            id: id,
            fileURL: root.appendingPathComponent("\(id.uuidString).staging", isDirectory: false),
            filename: filename,
            createdAt: Date()
        )
        do {
            try data.write(to: staged.fileURL, options: .atomic)
        } catch {
            throw OCError(
                code: .fileStageFailed,
                recovery: .retry,
                details: ["filename": filename, "underlying": String(describing: error)]
            )
        }
        var journal = readJournal()
        journal.append(staged)
        do {
            try writeJournal(journal)
        } catch {
            // The payload without a journal entry is an abandoned
            // stage; reconciliation removes it. The caller sees a
            // typed stage failure either way.
            throw OCError(
                code: .fileStageFailed,
                recovery: .retry,
                details: ["filename": filename, "underlying": String(describing: error)]
            )
        }
        return staged
    }

    public func stageFile(filename: String, at sourceURL: URL) async throws -> StagedFile {
        try prepareStagingRoot(filename: filename)
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw OCError(
                code: .fileNotFound,
                details: ["filename": filename])
        }
        let id = UUID()
        let staged = StagedFile(
            id: id,
            fileURL: root.appendingPathComponent("\(id.uuidString).staging", isDirectory: false),
            filename: filename,
            createdAt: Date()
        )
        do {
            if fileManager.fileExists(atPath: staged.fileURL.path) {
                try fileManager.removeItem(at: staged.fileURL)
            }
            try fileManager.copyItem(at: sourceURL, to: staged.fileURL)
        } catch {
            throw OCError(
                code: .fileStageFailed,
                recovery: .retry,
                details: ["filename": filename, "underlying": String(describing: error)]
            )
        }
        var journal = readJournal()
        journal.append(staged)
        do {
            try writeJournal(journal)
        } catch {
            throw OCError(
                code: .fileStageFailed,
                recovery: .retry,
                details: ["filename": filename, "underlying": String(describing: error)]
            )
        }
        return staged
    }

    public func commit(_ staged: StagedFile, to destination: URL) async throws {
        do {
            try prepare()
        } catch {
            throw OCError(
                code: .fileCommitFailed,
                recovery: .chooseDifferentLocation,
                details: ["underlying": String(describing: error)]
            )
        }
        guard isOwnedLease(staged) else {
            throw OCError(code: .fileCommitFailed, recovery: .retry, details: ["lease": staged.id.uuidString])
        }
        guard fileManager.fileExists(atPath: staged.fileURL.path) else {
            removeFromJournal(staged)
            throw OCError(code: .fileNotFound, recovery: .retry, details: ["lease": staged.id.uuidString])
        }
        guard staged.fileURL != destination else {
            throw OCError(code: .fileCommitFailed, recovery: .chooseDifferentLocation)
        }
        do {
            let parent = destination.deletingLastPathComponent()
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) {
                _ = try fileManager.replaceItemAt(destination, withItemAt: staged.fileURL)
            } else {
                try fileManager.moveItem(at: staged.fileURL, to: destination)
            }
        } catch let ocError as OCError {
            throw ocError
        } catch {
            throw OCError(
                code: .fileCommitFailed,
                recovery: .chooseDifferentLocation,
                details: ["underlying": String(describing: error)]
            )
        }
        removeFromJournal(staged)
    }

    public func cancel(_ staged: StagedFile) async {
        try? prepare()
        if isOwnedLease(staged) {
            try? fileManager.removeItem(at: staged.fileURL)
        }
        removeFromJournal(staged)
    }

    public func reconcileAbandonedStages() async -> Int {
        try? prepare()
        var removed = 0
        let journal = readJournal()
        let leasedNames = Set(journal.map { $0.fileURL.lastPathComponent })
        let payloads = (try? fileManager.contentsOfDirectory(atPath: root.path)) ?? []
        for name in payloads where name.hasSuffix(".staging") && !leasedNames.contains(name) {
            let url = root.appendingPathComponent(name, isDirectory: false)
            // Journaled payloads are always plain files. A directory
            // with this suffix belongs to another subsystem's staging
            // (recording source bundles) and is never this journal's
            // to remove: deleting it here has destroyed stranded but
            // complete recordings.
            var isDirectory = ObjCBool(false)
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
                !isDirectory.boolValue
            else {
                continue
            }
            try? fileManager.removeItem(at: url)
            removed += 1
        }
        let surviving = journal.filter { fileManager.fileExists(atPath: $0.fileURL.path) }
        removed += journal.count - surviving.count
        try? writeJournal(surviving)
        return removed
    }

    public func activeLeases() async -> [StagedFile] {
        try? prepare()
        return readJournal()
    }

    // MARK: - Private

    private func prepare() throws {
        if prepared {
            return
        }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        prepared = true
    }

    /// Staging-root creation as a typed stage failure. A full or
    /// read-only volume must surface `fileStageFailed`, never a raw
    /// Foundation error.
    private func prepareStagingRoot(filename: String) throws {
        do {
            try prepare()
        } catch {
            throw OCError(
                code: .fileStageFailed,
                recovery: .retry,
                details: ["filename": filename, "underlying": String(describing: error)]
            )
        }
    }

    private func isOwnedLease(_ staged: StagedFile) -> Bool {
        let rootPath = root.standardizedFileURL.path
        let filePath = staged.fileURL.standardizedFileURL.path
        return filePath.hasPrefix(rootPath + "/") && readJournal().contains(staged)
    }

    private var journalURL: URL {
        root.appendingPathComponent("journal.json", isDirectory: false)
    }

    private func readJournal() -> [StagedFile] {
        guard let data = try? Data(contentsOf: journalURL) else {
            return []
        }
        return (try? JSONDecoder().decode([StagedFile].self, from: data)) ?? []
    }

    private func writeJournal(_ leases: [StagedFile]) throws {
        let data = try JSONEncoder().encode(leases)
        try data.write(to: journalURL, options: .atomic)
    }

    private func removeFromJournal(_ staged: StagedFile) {
        let remaining = readJournal().filter { $0 != staged }
        try? writeJournal(remaining)
    }
}
