import Foundation

/// Raw persistence seam behind the settings store. Backends hold one blob;
/// schema interpretation lives in `SettingsMigration`, never here.
public protocol SettingsBackend: Sendable {
    func load() async -> Data?
    func save(_ data: Data) async throws
}

/// `UserDefaults` backend. The suite defaults to `.standard`.
///
/// `UserDefaults` is thread-safe (documented), so sharing one instance
/// across the actor's executor hops is sound; the unchecked conformance
/// records exactly that platform guarantee.
public final class UserDefaultsSettingsBackend: SettingsBackend, @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "OCSettings.v1") {
        self.defaults = defaults
        self.key = key
    }

    public func load() async -> Data? {
        defaults.data(forKey: key)
    }

    public func save(_ data: Data) async throws {
        defaults.set(data, forKey: key)
    }
}

/// In-memory backend for tests and previews. Never touches disk.
public actor InMemorySettingsBackend: SettingsBackend {
    private var data: Data?

    public init(data: Data? = nil) {
        self.data = data
    }

    public func load() async -> Data? {
        data
    }

    public func save(_ data: Data) async throws {
        self.data = data
    }
}

/// Versioned preferences store. Single writer: every mutation goes through
/// `update`, which persists and then notifies subscribers exactly once.
/// Reads are cheap snapshots; subscribers receive the new snapshot after
/// each committed update.
public actor SettingsStore {
    private let backend: any SettingsBackend
    private var snapshot: OCSettingsSnapshot
    private var continuations: [UUID: AsyncStream<OCSettingsSnapshot>.Continuation] = [:]
    private var mutationInProgress = false
    private var pendingMutations: [CheckedContinuation<Void, Never>] = []

    /// Loads persisted state, migrating or falling back to defaults on
    /// corrupt data. A newer schema is kept byte-identical and surfaced via
    /// `loadError`; the in-memory snapshot is still usable defaults.
    public private(set) var loadError: SettingsError?

    /// Creates a store showing defaults. Call `reload()` to load persisted
    /// state; the split keeps composition synchronous for app startup.
    public init(backend: any SettingsBackend) {
        self.backend = backend
        self.snapshot = OCSettingsSnapshot.defaults
        self.loadError = nil
    }

    /// Loads persisted state into the snapshot and publishes it. Corrupt
    /// data falls back to defaults with `loadError` set; stored bytes are
    /// never overwritten by a failed load.
    public func reload() async {
        await acquireMutation()
        defer { releaseMutation() }
        let data = await backend.load()
        do {
            snapshot = try SettingsMigration.migrate(data)
            loadError = nil
        } catch let error as SettingsError {
            snapshot = OCSettingsSnapshot.defaults
            loadError = error
        } catch {
            snapshot = OCSettingsSnapshot.defaults
            loadError = .corrupt(details: String(describing: error))
        }
        for continuation in continuations.values {
            continuation.yield(snapshot)
        }
    }

    public func current() -> OCSettingsSnapshot {
        snapshot
    }

    /// Applies `mutate` to a copy, persists it, then publishes it. When
    /// persistence fails the in-memory snapshot is left unchanged and the
    /// error is thrown without notifying subscribers.
    @discardableResult
    public func update<Value: Sendable>(_ mutate: @Sendable (inout OCSettingsSnapshot) -> Value) async throws -> Value {
        // Actor isolation alone is not a transaction: backend.save can
        // suspend and let another writer copy the old snapshot.
        await acquireMutation()
        defer { releaseMutation() }
        // A refused load must not be overwritten by the first edit:
        // the stored bytes are newer/corrupt and update would replace
        // them with defaults-plus-one-change.
        if let loadError {
            throw loadError
        }
        var next = snapshot
        let result = mutate(&next)
        next.schemaVersion = SettingsSchemaVersion.current
        let data: Data
        do {
            data = try SettingsMigration.encode(next)
        } catch {
            throw SettingsError.backendFailure(details: String(describing: error))
        }
        do {
            try await backend.save(data)
        } catch {
            throw SettingsError.backendFailure(details: String(describing: error))
        }
        snapshot = next
        for continuation in continuations.values {
            continuation.yield(next)
        }
        return result
    }

    /// Restores one pane's keys to defaults through the normal update path.
    public func resetPane(_ pane: SettingsPane) async throws {
        try await update { $0 = pane.reset(in: $0) }
    }

    /// Subscribes to post-commit snapshots. The stream replays the current
    /// snapshot first, then yields each later commit. Terminating the stream
    /// unsubscribes. Buffering keeps only the newest value per subscriber.
    public func changes() -> AsyncStream<OCSettingsSnapshot> {
        let current = snapshot
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            continuation.yield(current)
            continuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeSubscriber(id) }
            }
        }
    }

    private func removeSubscriber(_ id: UUID) {
        continuations[id] = nil
    }

    private func acquireMutation() async {
        if !mutationInProgress {
            mutationInProgress = true
            return
        }
        await withCheckedContinuation { pendingMutations.append($0) }
    }

    private func releaseMutation() {
        if pendingMutations.isEmpty {
            mutationInProgress = false
        } else {
            pendingMutations.removeFirst().resume()
        }
    }
}
