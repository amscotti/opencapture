import Foundation

/// Application Support layout for managed (app-owned) storage.
///
/// ```
/// ~/Library/Application Support/OpenCapture/
/// ├─ History/    capture history (managed copies + index)
/// ├─ Projects/   managed recovery/source projects
/// ├─ Pins/       pin state + independently retained assets
/// ├─ Sources/    retained recording source bundles (history-linked)
/// ├─ Temp/       leased/staged files
/// └─ Logs/       opt-in file logs
/// ```
/// User-selected export destinations are never under this root and are never
/// touched by managed cleanup.
public struct OCPaths: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// Standard root under the user's Application Support directory.
    public static func `default`() -> OCPaths {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let root = (base ?? FileManager.default.temporaryDirectory).appendingPathComponent(
            "OpenCapture", isDirectory: true)
        return OCPaths(root: root)
    }

    public var history: URL { root.appendingPathComponent("History", isDirectory: true) }
    public var projects: URL { root.appendingPathComponent("Projects", isDirectory: true) }
    public var pins: URL { root.appendingPathComponent("Pins", isDirectory: true) }
    public var temp: URL { root.appendingPathComponent("Temp", isDirectory: true) }
    /// Recording source-bundle staging lives in its own namespace under
    /// Temp so the journaled file store's Temp-root reconciliation can
    /// never mistake a stranded bundle for one of its payload files.
    /// Not in `allManaged`: recording staging creates it on demand and
    /// storage reporting already walks all of Temp.
    public var recordingsTemp: URL {
        temp.appendingPathComponent("Recordings", isDirectory: true)
    }
    public var logs: URL { root.appendingPathComponent("Logs", isDirectory: true) }
    public var sources: URL { root.appendingPathComponent("Sources", isDirectory: true) }

    /// All managed directories, for creation and storage reporting.
    public var allManaged: [URL] {
        [root, history, projects, pins, sources, temp, logs]
    }

    /// Creates the managed directories. Idempotent.
    public func ensureDirectories() throws {
        for directory in allManaged {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }
}
