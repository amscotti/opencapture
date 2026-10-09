import AppKit
import Foundation
import OCCore

/// Holds the display awake for a recording (REC-13).
///
/// A `ProcessInfo` activity with `.idleDisplaySleepDisabled` keeps
/// the display lit (and therefore undimmed) while held. The hold
/// is process-scoped: a crash releases it automatically, which is
/// the crash-restore semantic — there is nothing stale to clear.
public final class DisplaySleepAssertion: @unchecked Sendable {
    private let lock = NSLock()
    private var token: NSObjectProtocol?

    public init() {}

    public var isHeld: Bool {
        lock.withLock { token != nil }
    }

    /// Acquires the hold (idempotent).
    public func acquire() {
        lock.withLock {
            guard token == nil else {
                return
            }
            token = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled, .suddenTerminationDisabled],
                reason: "OpenCapture recording in progress")
        }
    }

    /// Releases the hold (idempotent).
    public func release() {
        let held: NSObjectProtocol? = lock.withLock {
            let current = token
            token = nil
            return current
        }
        if let held {
            ProcessInfo.processInfo.endActivity(held)
        }
    }

    deinit {
        // Belt and braces: the process going away releases the
        // activity anyway, but a dropped holder must not outlive
        // its own lifetime either.
        if let held = token {
            ProcessInfo.processInfo.endActivity(held)
        }
    }
}

/// Journaled Focus-bridge invocation for crash recovery (REC-13).
///
/// Entering a Focus via the user's Shortcut cannot be undone by us
/// — we never knew the previous Focus state — so the journal
/// records the invocation and a clean exit clears it. At launch, a
/// leftover entry means the app died mid-recording and the Focus
/// may still be on: the app surfaces that as a notice, never as a
/// silent state change.
public struct FocusBridgeJournal: Sendable, Equatable, Codable {
    public var shortcutName: String
    public var startedAt: Date

    public init(shortcutName: String, startedAt: Date = Date()) {
        self.shortcutName = shortcutName
        self.startedAt = startedAt
    }
}

/// File persistence for the Focus-bridge journal. Absent file
/// means no outstanding bridge invocation.
public struct FocusBridgeJournalStore: Sendable {
    public var fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func `default`() -> FocusBridgeJournalStore {
        FocusBridgeJournalStore(
            fileURL: OCPaths.default().temp.appendingPathComponent("focus-bridge-lease.json"))
    }

    public func load() -> FocusBridgeJournal? {
        guard let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        return try? JSONDecoder().decode(FocusBridgeJournal.self, from: data)
    }

    public func save(_ journal: FocusBridgeJournal) throws {
        let data = try JSONEncoder().encode(journal)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

/// Runs the user's Focus Shortcut around a recording (REC-13).
///
/// Do-not-disturb has no public API, so the bridge shells out to
/// `/usr/bin/shortcuts run` with a user-configured shortcut name.
/// Configuring the name IS the consent: nothing runs when no name
/// is set. Entrance runs at lease acquisition; the optional exit
/// shortcut runs at release (when unset, the Focus stays on and
/// the setup surface says so). Failures degrade the clause —
/// never the recording.
public struct FocusBridge: Sendable {
    public var enterShortcutName: String?
    public var exitShortcutName: String?
    /// Absolute path of the `shortcuts` CLI. Injectable for tests.
    public var shortcutsExecutablePath: String
    public var journal: FocusBridgeJournalStore

    public init(
        enterShortcutName: String? = nil,
        exitShortcutName: String? = nil,
        shortcutsExecutablePath: String = "/usr/bin/shortcuts",
        journal: FocusBridgeJournalStore = FocusBridgeJournalStore.default()
    ) {
        self.enterShortcutName = enterShortcutName
        self.exitShortcutName = exitShortcutName
        self.shortcutsExecutablePath = shortcutsExecutablePath
        self.journal = journal
    }

    public var isConfigured: Bool {
        guard let name = enterShortcutName?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return !name.isEmpty
    }

    /// Runs the entrance shortcut and journals the invocation.
    public func enter() async throws {
        guard let name = enterShortcutName?.trimmingCharacters(in: .whitespacesAndNewlines),
            !name.isEmpty
        else {
            throw OCError(code: .focusBridgeFailed, details: ["reason": "no-shortcut-configured"])
        }
        try await runShortcut(named: name, phase: "enter")
        try? journal.save(FocusBridgeJournal(shortcutName: name))
    }

    /// Runs the exit shortcut (when configured) and clears the
    /// journal. Clearing is unconditional: a failed exit run must
    /// not leave a stale crash entry behind.
    public func exit() async throws {
        defer {
            journal.clear()
        }
        guard let name = exitShortcutName?.trimmingCharacters(in: .whitespacesAndNewlines),
            !name.isEmpty
        else {
            return
        }
        try await runShortcut(named: name, phase: "exit")
    }

    /// Next-launch crash recovery: a surviving journal means entrance
    /// ran but exit never did. Runs the exit shortcut (when
    /// configured) to restore the pre-recording state, then clears.
    /// Best-effort — Focus state has no query API, so a user change
    /// since the crash cannot be detected; exit shortcuts should be
    /// idempotent. Without an exit shortcut the entry clears and the
    /// Focus stays on, exactly as at a normal stop.
    public static func reconcile(
        store: FocusBridgeJournalStore, exitShortcutName: String?,
        shortcutsExecutablePath: String = "/usr/bin/shortcuts"
    ) async {
        guard store.load() != nil else {
            return
        }
        let name = exitShortcutName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty {
            store.clear()
            return
        }
        try? await FocusBridge(
            exitShortcutName: name, shortcutsExecutablePath: shortcutsExecutablePath,
            journal: store
        ).exit()
    }

    private func runShortcut(named name: String, phase: String) async throws {
        let executable = shortcutsExecutablePath
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = ["run", name]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                } catch {
                    continuation.resume(
                        throwing: OCError(
                            code: .focusBridgeFailed,
                            details: [
                                "phase": phase,
                                "reason": "launch-failed",
                                "underlying": String(describing: error),
                            ]))
                    return
                }
                process.waitUntilExit()
                continuation.resume(returning: process.terminationStatus)
            }
        }
        guard status == 0 else {
            throw OCError(
                code: .focusBridgeFailed,
                details: ["phase": phase, "reason": "exit-\(status)", "shortcut": name])
        }
    }
}

extension EnvironmentClause {
    /// Recording-only clauses, derived from settings at lease time.
    /// Display sleep and dimming share one assertion (holding the
    /// display awake prevents the dim step too); the Focus bridge
    /// runs the user's Shortcut when one is configured.
    public static var recordingClauses: [EnvironmentClause] {
        [.preventDisplaySleep, .disableDimming, .focusBridge]
    }
}
