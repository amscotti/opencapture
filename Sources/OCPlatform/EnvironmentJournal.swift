import Foundation

/// Journaled desktop-icon state for crash recovery: before a lease
/// mutates desktop state, the applier records the prior value;
/// release clears the journal. At launch, reconciliation restores
/// the recorded value only when the live value still matches what
/// the lease applied — a later user change wins over the journal,
/// so a forced kill never overwrites the user's current desktop.
/// No approved desktop-mutation mechanism exists yet, so nothing
/// writes this journal today; the value semantics stay pinned for
/// the first approved mechanism.
public struct EnvironmentJournal: Sendable, Equatable, Codable {
    /// The desktop-visibility value before the lease applied.
    public var originalCreateDesktop: Bool
    /// The value the lease applied (always false: hidden).
    public var appliedCreateDesktop: Bool

    public init(originalCreateDesktop: Bool, appliedCreateDesktop: Bool) {
        self.originalCreateDesktop = originalCreateDesktop
        self.appliedCreateDesktop = appliedCreateDesktop
    }

    /// The value to restore, or nil when the live value moved on and
    /// must be left alone.
    public func reconcile(currentCreateDesktop: Bool) -> Bool? {
        guard currentCreateDesktop == appliedCreateDesktop else {
            return nil
        }
        guard originalCreateDesktop != appliedCreateDesktop else {
            return nil
        }
        return originalCreateDesktop
    }
}

/// File persistence for the journal. One JSON file under managed
/// storage; absent file means no outstanding lease.
public struct EnvironmentJournalStore: Sendable {
    public var fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func `default`() -> EnvironmentJournalStore {
        EnvironmentJournalStore(
            fileURL: OCPaths.default().temp.appendingPathComponent("environment-lease.json"))
    }

    public func load() -> EnvironmentJournal? {
        guard let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        return try? JSONDecoder().decode(EnvironmentJournal.self, from: data)
    }

    public func save(_ journal: EnvironmentJournal) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(journal).write(to: fileURL, options: .atomic)
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
